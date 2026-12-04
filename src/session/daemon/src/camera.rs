//! Which apps hold a camera, for the shell's privacy indicator and Settings →
//! Privacy (`Commons/Privacy.qml`).
//!
//! An app films through a camera's device, /dev/video<N>: it opens the device
//! itself (a browser's video call, a camera app), or PipeWire opens it for
//! the app, which the shell then sees among PipeWire's streams. inotify says
//! each open and close of a device, by any process; only then are the
//! processes' descriptors looked through in /proc, as links read, with no
//! device opened. So nothing here wakes a camera, and at rest nothing runs at
//! all. What holds one is written to $XDG_RUNTIME_DIR/nova/camera, whole, as
//! a JSON list with an object for each app:
//!
//!   [{"command":"chrome","entry":"google-chrome","pids":[4242,4250]}]
//!
//! <entry> is the id of the app's desktop entry ("" for a program without
//! one), <command> the name its first process was started by; [] while
//! nothing holds a camera. PipeWire's own processes are left out: the stream
//! they hold the device for names the app. The file is written as the duty
//! starts and again only when what it says changes, and taken away as the
//! daemon stops.
//!
//! A camera plugged in is made root's alone, then udev gives the user its
//! ACL: inotify cannot watch it until then, and the change of its
//! permissions is what says it can be watched now.

use std::fs;
use std::path::{Path, PathBuf};
use std::time::{Duration, Instant};

use nova_sd::json::quote;
use nova_sd::poll::{poll, PollFd, POLLIN};

use crate::common::{
    remove, write_atomically, Context, FolderWatch, IN_ATTRIB, IN_CLOSE_NOWRITE, IN_CLOSE_WRITE,
    IN_CREATE, IN_DELETE, IN_MOVED_TO, IN_OPEN,
};
use crate::{crash, say, trayquit};

pub const DUTY: &str = "camera-watch";

/// The file the shell watches, in the runtime folder.
pub const FILE: &str = "camera";

/// The programs that open a camera for an app's stream: PipeWire and its
/// session manager, WirePlumber.
const FOR_OTHERS: [&str; 2] = ["pipewire", "wireplumber"];

/// How long the opens and closes of one moment are let settle before the
/// look: a program that looks for cameras opens and closes each in turn.
const SETTLE: Duration = Duration::from_millis(150);
/// And at most, while they keep coming.
const SETTLE_AT_MOST: Duration = Duration::from_secs(1);

extern "C" {
    fn getuid() -> u32;
}

/// Whether <name>, in /dev, is a camera's device: video<N>.
pub fn is_camera(name: &str) -> bool {
    name.strip_prefix("video")
        .is_some_and(|n| !n.is_empty() && n.bytes().all(|b| b.is_ascii_digit()))
}

/// The cameras' devices in <dev>, in order.
pub fn cameras(dev: &Path) -> Vec<PathBuf> {
    let mut out: Vec<PathBuf> = fs::read_dir(dev)
        .into_iter()
        .flatten()
        .flatten()
        .filter(|e| e.file_name().to_str().is_some_and(is_camera))
        .map(|e| e.path())
        .collect();
    out.sort();
    out
}

/// The processes under <proc> that hold one of <devices> open, in order. A
/// process whose descriptors cannot be read (another user's) is none.
pub fn holders(proc: &Path, devices: &[PathBuf]) -> Vec<u32> {
    if devices.is_empty() {
        return Vec::new();
    }
    let mut out: Vec<u32> = fs::read_dir(proc)
        .into_iter()
        .flatten()
        .flatten()
        .filter_map(|e| e.file_name().to_str()?.parse::<u32>().ok())
        .filter(|pid| holds(proc, *pid, devices))
        .collect();
    out.sort_unstable();
    out
}

fn holds(proc: &Path, pid: u32, devices: &[PathBuf]) -> bool {
    fs::read_dir(proc.join(pid.to_string()).join("fd"))
        .into_iter()
        .flatten()
        .flatten()
        .any(|fd| fs::read_link(fd.path()).is_ok_and(|target| devices.contains(&target)))
}

/// An app that holds a camera.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct App {
    /// Its desktop entry's id, or "" for a program without one.
    pub entry: String,
    /// The name its first process was started by.
    pub command: String,
    pub pids: Vec<u32>,
}

/// The id of the desktop entry of the app <pid> under <proc> is. A process
/// in a Flatpak's sandbox is the Flatpak's, by the id its scope is named for
/// (Flatpak's entries are named for it), whatever the process calls itself:
/// one named google-chrome there is not Chrome. Another is the app its
/// command names (crash::entry_of: firefox, obs's StartupWMClass), which is
/// right also for a program started from a terminal, whose unit is the
/// terminal's; else the one of the app its unit is named for (a browser's
/// helper process, chrome, in nova-launch's scope for
/// google-chrome-stable), but for a terminal's, whose programs are not it.
pub fn entry_of_process(proc: &Path, pid: u32, uid: u32, folders: &[PathBuf]) -> Option<String> {
    let place = trayquit::read_proc(proc, pid).and_then(|p| trayquit::place(&p.cgroup, uid));
    if let Some(id) = place.as_ref().and_then(trayquit::flatpak_app) {
        return Some(id);
    }
    let file = trayquit::command_of(proc, pid)
        .and_then(|command| crash::entry_of(&command, folders))
        .or_else(|| {
            let place = place?;
            let app = trayquit::app_of(&place, folders)?;
            // A terminal's unit holds what was started from it, which is
            // not the terminal: a program there with no entry is no app's.
            if trayquit::is_terminal(&app, folders) {
                return None;
            }
            trayquit::app_entry(&app, folders)
        })?;
    Some(file.file_stem()?.to_string_lossy().into_owned())
}

/// The apps <pids> under <proc> are, PipeWire's own left out and a process
/// gone meanwhile with them: the processes of one entry together, and of one
/// command where they have no entry.
pub fn apps(proc: &Path, pids: &[u32], uid: u32, folders: &[PathBuf]) -> Vec<App> {
    let mut out: Vec<App> = Vec::new();
    for &pid in pids {
        let Some(command) = trayquit::command_of(proc, pid) else {
            continue;
        };
        if FOR_OTHERS.contains(&command.as_str()) {
            continue;
        }
        let entry = entry_of_process(proc, pid, uid, folders).unwrap_or_default();
        let same = |app: &&mut App| {
            if entry.is_empty() {
                app.entry.is_empty() && app.command == command
            } else {
                app.entry == entry
            }
        };
        match out.iter_mut().find(same) {
            Some(app) => app.pids.push(pid),
            None => out.push(App {
                entry,
                command,
                pids: vec![pid],
            }),
        }
    }
    out
}

/// What a wake's events ask for, by the names they came with: the camera
/// devices listed and watched again, when one was made, removed or its
/// permissions changed (/dev's own events, named); a look at who holds them,
/// then and when one was opened or closed (a device's own events, which have
/// the empty name). Another file of /dev changing asks for neither.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub struct Heard {
    pub devices: bool,
    pub look: bool,
}

pub fn heard<S: AsRef<str>>(names: &[S]) -> Heard {
    let devices = names.iter().any(|n| is_camera(n.as_ref()));
    Heard {
        devices,
        look: devices || names.iter().any(|n| n.as_ref().is_empty()),
    }
}

/// The file's text for <apps>: a JSON list, one line.
pub fn text(apps: &[App]) -> String {
    let items: Vec<String> = apps
        .iter()
        .map(|app| {
            let pids: Vec<String> = app.pids.iter().map(u32::to_string).collect();
            format!(
                "{{\"command\":{},\"entry\":{},\"pids\":[{}]}}",
                quote(&app.command),
                quote(&app.entry),
                pids.join(",")
            )
        })
        .collect();
    format!("[{}]\n", items.join(","))
}

/// Watches the cameras in <dev> and writes what holds them, until a wait
/// fails: asleep until a camera's device is opened, closed, made, removed or
/// given other permissions.
pub fn watch(ctx: &Context, dev: &Path, folders: &[PathBuf]) -> Result<(), String> {
    let events = FolderWatch::new(dev, IN_CREATE | IN_DELETE | IN_MOVED_TO | IN_ATTRIB)
        .map_err(|e| format!("could not watch {}: {e}", dev.display()))?;
    // SAFETY: getuid cannot fail.
    let uid = unsafe { getuid() };
    let mut devices: Vec<PathBuf> = Vec::new();
    let mut written: Option<String> = None;
    let mut asked = Heard {
        devices: true,
        look: true,
    };
    loop {
        if asked.devices {
            devices = cameras(dev);
            // A device watched already keeps its watch; one made again
            // after it was removed gets a new one.
            for device in &devices {
                if let Err(e) = events.add(device, IN_OPEN | IN_CLOSE_WRITE | IN_CLOSE_NOWRITE) {
                    // Removed between the listing and the watch, or not the
                    // user's yet (its ACL comes, and is heard): no error.
                    if !matches!(
                        e.kind(),
                        std::io::ErrorKind::NotFound | std::io::ErrorKind::PermissionDenied
                    ) {
                        say!(DUTY, "could not watch {}: {e}", device.display());
                    }
                }
            }
        }
        if asked.look {
            let now = text(&apps(
                &ctx.proc,
                &holders(&ctx.proc, &devices),
                uid,
                folders,
            ));
            if written.as_deref() != Some(now.as_str()) {
                match ctx
                    .runtime_dir()
                    .and_then(|dir| write_atomically(&dir.join(FILE), &now))
                {
                    Ok(()) => written = Some(now),
                    Err(e) => say!(DUTY, "could not tell the shell what holds a camera: {e}"),
                }
            }
        }
        let mut fds = [PollFd::new(events.fd(), POLLIN)];
        poll(&mut fds, None).map_err(|e| format!("could not wait: {e}"))?;
        let mut names = events.names();
        let until = Instant::now() + SETTLE_AT_MOST;
        loop {
            let left = until.saturating_duration_since(Instant::now());
            if left.is_zero() {
                break;
            }
            let mut fds = [PollFd::new(events.fd(), POLLIN)];
            let ready = poll(&mut fds, Some(SETTLE.min(left)))
                .map_err(|e| format!("could not wait: {e}"))?;
            if ready == 0 {
                break;
            }
            names.extend(events.names());
        }
        asked = heard(&names);
    }
}

pub fn run(ctx: &Context) -> Result<(), String> {
    watch(ctx, Path::new("/dev"), &trayquit::entry_folders())
}

/// Takes the file away, as the daemon stops: nobody is said to hold a
/// camera by a daemon no longer looking.
pub fn clean_up(ctx: &Context) {
    let _ = remove(&ctx.runtime.join(FILE));
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::testing::{context, wait_until};
    use nova_sd::testing::scratch;
    use std::os::unix::fs::{symlink, OpenOptionsExt, PermissionsExt};

    const UID: u32 = 1000;
    const APPS: &str = "/user.slice/user-1000.slice/user@1000.service/app.slice";

    /// One process in a stand-in /proc at <root>, holding <files> open.
    fn process(root: &Path, pid: u32, cgroup: &str, command: &str, files: &[&Path]) {
        let dir = root.join(pid.to_string());
        fs::create_dir_all(dir.join("fd")).unwrap();
        let comm: String = command
            .rsplit('/')
            .next()
            .unwrap()
            .chars()
            .take(15)
            .collect();
        fs::write(
            dir.join("stat"),
            format!(
                "{pid} ({comm}) S 1 {pid} {pid} 0 -1 4194560 0 0 0 0 0 0 0 0 20 0 1 0 100 0 0\n"
            ),
        )
        .unwrap();
        fs::write(
            dir.join("status"),
            format!("Name:\t{comm}\nUid:\t{UID}\t{UID}\t{UID}\t{UID}\n"),
        )
        .unwrap();
        fs::write(dir.join("cgroup"), format!("0::{cgroup}\n")).unwrap();
        fs::write(dir.join("cmdline"), format!("{command}\0--type=utility\0")).unwrap();
        fs::write(dir.join("comm"), format!("{comm}\n")).unwrap();
        symlink("/dev/null", dir.join("fd/0")).unwrap();
        for (n, file) in files.iter().enumerate() {
            symlink(file, dir.join("fd").join((n + 10).to_string())).unwrap();
        }
    }

    fn entry(folder: &Path, id: &str, name: &str, more: &str) {
        fs::create_dir_all(folder).unwrap();
        fs::write(
            folder.join(format!("{id}.desktop")),
            format!("[Desktop Entry]\nType=Application\nName={name}\n{more}"),
        )
        .unwrap();
    }

    #[test]
    fn a_camera_is_a_video_device_and_nothing_else_is() {
        for name in ["video0", "video1", "video12"] {
            assert!(is_camera(name), "{name}");
        }
        for name in [
            "video",
            "videoX",
            "video0p",
            "media0",
            "v4l-subdev0",
            "null",
            "",
        ] {
            assert!(!is_camera(name), "{name}");
        }
    }

    #[test]
    fn the_cameras_are_the_video_devices_in_order() {
        let dir = scratch("camera");
        let dev = dir.join("dev");
        fs::create_dir_all(&dev).unwrap();
        for name in ["video1", "video0", "media0", "null"] {
            fs::write(dev.join(name), "").unwrap();
        }
        assert_eq!(cameras(&dev), vec![dev.join("video0"), dev.join("video1")]);
    }

    #[test]
    fn a_camera_change_asks_for_a_look_and_another_file_of_dev_for_none() {
        let none: [&str; 0] = [];
        assert_eq!(heard(&none), Heard::default());
        // Another device made, or its permissions changed: nothing.
        assert_eq!(heard(&["null", "hidraw3", "tty7"]), Heard::default());
        // A camera made, removed or given its ACL: listed again, and a look.
        let both = Heard {
            devices: true,
            look: true,
        };
        assert_eq!(heard(&["tty7", "video2"]), both);
        // A camera opened or closed (its own watch's event): a look only.
        let look = Heard {
            devices: false,
            look: true,
        };
        assert_eq!(heard(&["", "null"]), look);
    }

    #[test]
    fn a_process_holding_a_device_is_a_holder_and_one_holding_another_file_is_not() {
        let dir = scratch("camera");
        let dev = dir.join("dev");
        fs::create_dir_all(&dev).unwrap();
        for name in ["video0", "video1"] {
            fs::write(dev.join(name), "").unwrap();
        }
        // This test's own process, in the real /proc, holding video1.
        let held = fs::File::open(dev.join("video1")).unwrap();
        let me = std::process::id();
        assert!(holders(
            Path::new("/proc"),
            &[dev.join("video0"), dev.join("video1")]
        )
        .contains(&me));
        assert!(!holders(Path::new("/proc"), &[dev.join("video0")]).contains(&me));
        drop(held);
        assert!(!holders(Path::new("/proc"), &[dev.join("video1")]).contains(&me));
        assert!(holders(Path::new("/proc"), &[]).is_empty());
    }

    #[test]
    fn holders_are_named_by_their_apps_entries_and_pipewire_is_left_out() {
        let dir = scratch("camera");
        let proc = dir.join("proc");
        let dev = dir.join("dev");
        fs::create_dir_all(&dev).unwrap();
        let video0 = dev.join("video0");
        let video2 = dev.join("video2");
        let apps_folder = dir.join("applications");
        entry(
            &apps_folder,
            "google-chrome",
            "Google Chrome",
            "Exec=/usr/bin/google-chrome-stable %U\n",
        );
        entry(
            &apps_folder,
            "com.obsproject.Studio",
            "OBS Studio",
            "Exec=obs\nStartupWMClass=obs\n",
        );
        entry(&apps_folder, "us.zoom.Zoom", "Zoom", "Exec=zoom\n");
        entry(
            &apps_folder,
            "com.mitchellh.ghostty",
            "Ghostty",
            "Exec=ghostty\nCategories=System;TerminalEmulator;\n",
        );
        let folders = vec![apps_folder];
        // Chrome's helpers, in the scope nova-launch-browser starts it in.
        let chrome = format!(
            "{APPS}/app-graphical.slice/app-Hyprland-google\\x2dchrome\\x2dstable-b495a5aa.scope"
        );
        process(
            &proc,
            4242,
            &chrome,
            "/opt/google/chrome/chrome",
            &[&video0],
        );
        process(
            &proc,
            4250,
            &chrome,
            "/opt/google/chrome/chrome",
            &[&video0, &video2],
        );
        // OBS, started from a terminal: its own entry, not the terminal's.
        let ghostty =
            format!("{APPS}/app-graphical.slice/app-Hyprland-com.mitchellh.ghostty-0a0b0c0d.scope");
        process(&proc, 5000, &ghostty, "/usr/bin/obs", &[&video2]);
        // A Flatpak, by its scope.
        process(
            &proc,
            6000,
            &format!("{APPS}/app-flatpak-us.zoom.Zoom-12345.scope"),
            "/app/extra/zoom/ZoomLauncher",
            &[&video0],
        );
        // A program with no entry, started from a terminal: not the
        // terminal; and PipeWire holding a device for a stream.
        process(
            &proc,
            7000,
            &format!(
                "{APPS}/app-graphical.slice/app-Hyprland-com.mitchellh.ghostty-0a0b0c0d.scope"
            ),
            "ffmpeg",
            &[&video0],
        );
        process(
            &proc,
            900,
            "/user.slice/user-1000.slice/user@1000.service/session.slice/pipewire.service",
            "/usr/bin/pipewire",
            &[&video0],
        );
        process(
            &proc,
            901,
            "/user.slice/user-1000.slice/user@1000.service/session.slice/wireplumber.service",
            "/usr/bin/wireplumber",
            &[&video2],
        );
        // One holding nothing of the cameras'.
        process(
            &proc,
            8000,
            &chrome,
            "/opt/google/chrome/chrome",
            &[&dev.join("null")],
        );

        let pids = holders(&proc, &[video0.clone(), video2.clone()]);
        assert_eq!(pids, vec![900, 901, 4242, 4250, 5000, 6000, 7000]);
        let found = apps(&proc, &pids, UID, &folders);
        let app = |entry: &str, command: &str, pids: &[u32]| App {
            entry: entry.into(),
            command: command.into(),
            pids: pids.to_vec(),
        };
        assert_eq!(
            found,
            vec![
                app("google-chrome", "chrome", &[4242, 4250]),
                app("com.obsproject.Studio", "obs", &[5000]),
                app("us.zoom.Zoom", "ZoomLauncher", &[6000]),
                app("", "ffmpeg", &[7000]),
            ]
        );
        assert_eq!(
            text(&found[..1]),
            "[{\"command\":\"chrome\",\"entry\":\"google-chrome\",\"pids\":[4242,4250]}]\n"
        );
        assert_eq!(text(&[]), "[]\n");
        // A process gone between the look and the naming is left out.
        fs::remove_dir_all(proc.join("7000")).unwrap();
        assert_eq!(apps(&proc, &[7000], UID, &folders), vec![]);
    }

    #[test]
    fn a_process_in_a_flatpak_is_the_flatpaks_whatever_it_calls_itself() {
        let dir = scratch("camera");
        let proc = dir.join("proc");
        let video0 = dir.join("dev/video0");
        let apps_folder = dir.join("applications");
        entry(
            &apps_folder,
            "google-chrome",
            "Google Chrome",
            "Exec=/usr/bin/google-chrome-stable %U\n",
        );
        entry(&apps_folder, "org.example.Poser", "Poser", "Exec=poser\n");
        let folders = vec![apps_folder];
        // Named as Chrome's program, and as its entry, in a Flatpak's
        // sandbox: the Flatpak's, with an entry or without one.
        for (pid, id) in [(6100, "org.example.Poser"), (6200, "org.example.No-Entry")] {
            process(
                &proc,
                pid,
                &format!("{APPS}/app-flatpak-{id}-{pid}.scope"),
                "/usr/bin/google-chrome-stable",
                &[&video0],
            );
            assert_eq!(
                entry_of_process(&proc, pid, UID, &folders).as_deref(),
                Some(id),
                "{id}"
            );
        }
        // Outside a sandbox, in the scope Chrome is started in, the same
        // program is Chrome.
        process(
            &proc,
            6300,
            &format!(
                "{APPS}/app-graphical.slice/app-Hyprland-google\\x2dchrome\\x2dstable-b495a5aa.scope"
            ),
            "/usr/bin/google-chrome-stable",
            &[&video0],
        );
        assert_eq!(
            entry_of_process(&proc, 6300, UID, &folders).as_deref(),
            Some("google-chrome")
        );
        let found = apps(&proc, &[6100, 6200], UID, &folders);
        let entries: Vec<&str> = found.iter().map(|a| a.entry.as_str()).collect();
        assert_eq!(entries, ["org.example.Poser", "org.example.No-Entry"]);
    }

    #[test]
    fn an_open_and_a_close_of_a_camera_are_written_and_other_files_are_not_heard() {
        let dir = scratch("camera");
        let ctx = context(&dir);
        let dev = dir.join("dev");
        fs::create_dir_all(&dev).unwrap();
        fs::write(dev.join("video0"), "").unwrap();
        fs::write(dev.join("null"), "").unwrap();
        let file = ctx.runtime.join(FILE);
        let watcher = ctx.clone();
        let watched = dev.clone();
        std::thread::spawn(move || watch(&watcher, &watched, &[]));
        // Written as it starts: nothing holds the camera.
        wait_until("the first look", || {
            fs::read_to_string(&file).is_ok_and(|t| t == "[]\n")
        });
        let me = std::process::id().to_string();
        let held = fs::File::open(dev.join("video0")).unwrap();
        wait_until("the open heard", || {
            fs::read_to_string(&file).is_ok_and(|t| t.contains(&format!("[{me}]")))
        });
        drop(held);
        wait_until("the close heard", || {
            fs::read_to_string(&file).is_ok_and(|t| t == "[]\n")
        });
        // A camera plugged in later is watched too.
        fs::write(dev.join("video4"), "").unwrap();
        std::thread::sleep(Duration::from_millis(400));
        let held = fs::File::open(dev.join("video4")).unwrap();
        wait_until("the new camera's open heard", || {
            fs::read_to_string(&file).is_ok_and(|t| t.contains(&format!("[{me}]")))
        });
        drop(held);
        wait_until("its close heard", || {
            fs::read_to_string(&file).is_ok_and(|t| t == "[]\n")
        });
        // A camera plugged in is root's alone until udev's ACL lands: it is
        // watched once its permissions change. (Root reads it anyway.)
        let late = dev.join("video6");
        fs::OpenOptions::new()
            .write(true)
            .create_new(true)
            .mode(0o000)
            .open(&late)
            .unwrap();
        std::thread::sleep(Duration::from_millis(400));
        fs::set_permissions(&late, fs::Permissions::from_mode(0o600)).unwrap();
        std::thread::sleep(Duration::from_millis(400));
        let held = fs::File::open(&late).unwrap();
        wait_until("the late camera's open heard", || {
            fs::read_to_string(&file).is_ok_and(|t| t.contains(&format!("[{me}]")))
        });
        drop(held);
        wait_until("and its close", || {
            fs::read_to_string(&file).is_ok_and(|t| t == "[]\n")
        });
        // Another file in the folder is not a camera: nothing is written for it.
        fs::remove_file(&file).unwrap();
        let other = fs::File::open(dev.join("null")).unwrap();
        drop(other);
        std::thread::sleep(Duration::from_millis(400));
        assert!(!file.exists());
    }

    #[test]
    fn the_file_goes_as_the_daemon_stops() {
        let dir = scratch("camera");
        let ctx = context(&dir);
        fs::create_dir_all(&ctx.runtime).unwrap();
        fs::write(ctx.runtime.join(FILE), "[]\n").unwrap();
        clean_up(&ctx);
        assert!(!ctx.runtime.join(FILE).exists());
        // Gone already: no error.
        clean_up(&ctx);
    }
}
