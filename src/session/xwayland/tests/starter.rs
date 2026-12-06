//! The starter as Hyprland runs it, with a compositor, an Xwayland and a
//! settings pass of the test's own: nothing starts until an app connects, the
//! settings run before the compositor hears that X is ready, and anything
//! that is not Hyprland's X server gets Xwayland unchanged. Hyprland is a
//! shell started by that name. No display, no
//! session: a scratch runtime directory and scripts on a PATH of the test's.

use std::fs;
use std::io::Read;
use std::os::fd::{AsRawFd, OwnedFd};
use std::os::unix::net::{UnixListener, UnixStream};
use std::os::unix::process::CommandExt;
use std::path::{Path, PathBuf};
use std::process::{Child, Command};
use std::sync::atomic::{AtomicU32, Ordering};
use std::time::{Duration, Instant};

use nova_sd::testing::runnable;

extern "C" {
    fn fcntl(fd: i32, command: i32, argument: i32) -> i32;
    fn kill(pid: i32, signal: i32) -> i32;
}

static SCRATCHES: AtomicU32 = AtomicU32::new(0);

struct Session {
    dir: PathBuf,
    apps: PathBuf,
    ready: fs::File,
    compositor: Option<UnixStream>,
    child: Child,
    given: Vec<String>,
}

fn inherited(fd: &impl AsRawFd) -> i32 {
    assert_eq!(unsafe { fcntl(fd.as_raw_fd(), 2, 0) }, 0);
    fd.as_raw_fd()
}

fn wait_for(what: &str, mut holds: impl FnMut() -> bool) {
    let deadline = Instant::now() + Duration::from_secs(10);
    while !holds() {
        assert!(Instant::now() < deadline, "never: {what}");
        std::thread::sleep(Duration::from_millis(5));
    }
}

/// Who runs the starter: a parent named Hyprland (a shell by that name, which
/// starts it and closes its own copies of what it handed over, as Hyprland
/// does), or anyone else (the test itself, as gamescope would).
#[derive(Clone, Copy, PartialEq)]
enum Parent {
    Hyprland,
    Another,
}

/// Starts the starter with Hyprland's command line, from `parent`, with
/// NOVA_XWAYLAND set to `mode` in its environment.
fn start(parent: Parent, mode: Option<&str>) -> Session {
    start_with(parent, mode, &[], |_| {})
}

/// The same, with <env> in its environment as well and <before> run on the
/// scratch directory first.
fn start_with(
    parent: Parent,
    mode: Option<&str>,
    env: &[(&str, &str)],
    before: impl FnOnce(&Path),
) -> Session {
    let dir = std::env::temp_dir().join(format!(
        "nova-xwayland-{}-{}",
        std::process::id(),
        SCRATCHES.fetch_add(1, Ordering::SeqCst)
    ));
    let _ = fs::remove_dir_all(&dir);
    for sub in ["bin", "run/nova", "out"] {
        fs::create_dir_all(dir.join(sub)).unwrap();
    }
    // The kernel names a process after the file it was started from.
    std::os::unix::fs::symlink("/bin/bash", dir.join("Hyprland")).unwrap();
    // The Xwayland after the starter on PATH: says what it was given, closes
    // the settings' socket (no X server is behind it here), says it is ready
    // and stays.
    runnable(
        &dir.join("bin/Xwayland"),
        "#!/bin/bash\nprintf '%s\\n' \"${__EGL_VENDOR_LIBRARY_FILENAMES-unset}\" >\"$OUT/egl\"\n\
         printf '%s\\n' \"$@\" >\"$OUT/arguments.new\"\nmv \"$OUT/arguments.new\" \"$OUT/arguments\"\n\
         while (($#)); do case $1 in -displayfd) ready=$2 ;; -initfd) init=$2 ;; esac; shift; done\n\
         [[ -z ${init:-} ]] || eval \"exec $init>&-\"\n\
         [[ -z ${ready:-} ]] || eval \"printf '7\\n' >&$ready; exec $ready>&-\"\nexec sleep 60\n",
    );
    // The settings pass: what it found, what it was given and holds, and
    // that it took its time.
    runnable(
        &dir.join("bin/nova-hyprland-x11-scale"),
        "#!/bin/bash\nls \"$XDG_RUNTIME_DIR/nova\" >\"$OUT/state\"\necho \"$DISPLAY\" >\"$OUT/display\"\n\
         echo \"$*\" >\"$OUT/pass-arguments\"\nls /proc/$$/fd >\"$OUT/fds\"\nsleep 0.3\n: >\"$OUT/settled\"\n",
    );
    let apps = dir.join("run/X7");
    let sockets = [
        UnixListener::bind(&apps).unwrap(),
        UnixListener::bind(dir.join("run/X7_")).unwrap(),
    ];
    let (ready_read, ready_write) = std::io::pipe().unwrap();
    let (manager, _manager_end) = UnixStream::pair().unwrap();
    let (compositor, wayland) = UnixStream::pair().unwrap();
    let ready_write = OwnedFd::from(ready_write);
    let given: Vec<String> = format!(
        ":7 -rootless -core -listenfd {} -listenfd {} -displayfd {} -wm {}",
        inherited(&sockets[0]),
        inherited(&sockets[1]),
        inherited(&ready_write),
        inherited(&manager)
    )
    .split(' ')
    .map(String::from)
    .collect();
    let starter = env!("CARGO_BIN_EXE_nova-xwayland");
    let mut command = match parent {
        Parent::Another => {
            let mut command = Command::new(starter);
            command.arg0("Xwayland");
            command
        }
        Parent::Hyprland => {
            let mut command = Command::new(dir.join("Hyprland"));
            command.args([
                "-c",
                "\"$0\" \"$@\" & child=$!\n\
                 for fd in /proc/$$/fd/*; do fd=${fd##*/}; ((fd > 2)) && eval \"exec $fd>&-\" 2>/dev/null; done\n\
                 wait \"$child\"",
                starter,
            ]);
            command
        }
    };
    command
        .args(&given)
        .process_group(0)
        .env_clear()
        .env("PATH", format!("{}:/usr/bin", dir.join("bin").display()))
        .env("XDG_RUNTIME_DIR", dir.join("run"))
        .env("OUT", dir.join("out"))
        .env("DISPLAY", ":7")
        .env("WAYLAND_SOCKET", inherited(&wayland).to_string())
        .stderr(fs::File::create(dir.join("out/said")).unwrap());
    if let Some(mode) = mode {
        command.env("NOVA_XWAYLAND", mode);
    }
    command.envs(env.iter().copied());
    before(&dir);
    let child = command.spawn().unwrap();
    // The compositor's ends stay here; the X server's are the child's alone.
    drop((sockets, ready_write, manager, wayland));
    Session {
        dir,
        apps,
        ready: fs::File::from(OwnedFd::from(ready_read)),
        compositor: Some(compositor),
        child,
        given,
    }
}

impl Session {
    fn out(&self, name: &str) -> PathBuf {
        self.dir.join("out").join(name)
    }
    fn state(&self, name: &str) -> PathBuf {
        self.dir.join("run/nova").join(name)
    }
    fn arguments(&self) -> Vec<String> {
        fs::read_to_string(self.out("arguments"))
            .unwrap()
            .lines()
            .map(String::from)
            .collect()
    }
}

impl Drop for Session {
    fn drop(&mut self) {
        // The parent and everything it started: the starter, its Xwayland.
        unsafe { kill(-(self.child.id() as i32), 15) };
        let _ = self.child.wait();
        let _ = fs::remove_dir_all(&self.dir);
    }
}

#[test]
fn nothing_starts_until_an_app_connects_and_the_settings_come_first() {
    let mut session = start(Parent::Hyprland, None);
    wait_for("the waiting mark", || {
        session.state("xwayland-7.wait").exists()
    });
    std::thread::sleep(Duration::from_millis(200));
    assert!(
        !session.out("arguments").exists(),
        "Xwayland started with no app"
    );
    assert!(!session.state("xwayland-7.init").exists());
    assert!(session.child.try_wait().unwrap().is_none());

    // The first X11 app: its connection waits in the socket's queue.
    let _app = UnixStream::connect(&session.apps).unwrap();
    let mut word = [0u8; 2];
    session.ready.read_exact(&mut word).unwrap();
    assert_eq!(&word, b"7\n");
    // Said in the journal: which app woke it, this test.
    let said = fs::read_to_string(session.out("said")).unwrap();
    assert!(
        said.contains("nova-xwayland: woken by ")
            && said.contains(&format!(" (pid {}, started by ", std::process::id())),
        "{said}"
    );
    // The compositor hears "ready" only after the settings pass has ended.
    assert!(
        session.out("settled").exists(),
        "ready was passed on before the settings"
    );

    // Xwayland got Hyprland's command line with ready rerouted and a socket for the settings.
    let arguments = session.arguments();
    assert_eq!(arguments.len(), session.given.len() + 3);
    assert_eq!(arguments[arguments.len() - 3], "-noreset");
    assert_eq!(arguments[arguments.len() - 2], "-initfd");
    let ready_at = session
        .given
        .iter()
        .position(|a| a == "-displayfd")
        .unwrap()
        + 1;
    assert_ne!(arguments[ready_at], session.given[ready_at]);
    for (index, argument) in session.given.iter().enumerate() {
        if index != ready_at {
            assert_eq!(&arguments[index], argument);
        }
    }
    // The settings pass found the socket and no waiting mark, and the session's DISPLAY.
    assert_eq!(
        fs::read_to_string(session.out("state")).unwrap(),
        "xwayland-7.init\n"
    );
    assert_eq!(fs::read_to_string(session.out("display")).unwrap(), ":7\n");
    assert_eq!(
        fs::read_to_string(session.out("pass-arguments")).unwrap(),
        "--new-server\n"
    );
    // And none of what Hyprland handed over: the apps' sockets, the window
    // manager's, the ready pipe, the Wayland connection.
    let held: Vec<String> = fs::read_to_string(session.out("fds"))
        .unwrap()
        .lines()
        .map(String::from)
        .collect();
    let numbers = |flag: &str| -> Vec<String> {
        session
            .given
            .iter()
            .enumerate()
            .filter(|(_, a)| *a == flag)
            .map(|(i, _)| session.given[i + 1].clone())
            .collect()
    };
    for flag in ["-listenfd", "-displayfd", "-wm"] {
        for fd in numbers(flag) {
            assert!(
                !held.contains(&fd),
                "the settings pass holds {flag} {fd}: {held:?}"
            );
        }
    }
    // The starter is Xwayland now: the same process, still there.
    assert!(session.child.try_wait().unwrap().is_none());
}

#[test]
fn it_ends_with_the_compositor_having_started_nothing() {
    let mut session = start(Parent::Hyprland, None);
    wait_for("the waiting mark", || {
        session.state("xwayland-7.wait").exists()
    });
    session.compositor.take();
    wait_for("the starter's end", || {
        session.child.try_wait().unwrap().is_some()
    });
    assert!(session.child.wait().unwrap().success());
    assert!(!session.state("xwayland-7.wait").exists());
    assert!(!session.out("arguments").exists());
}

#[test]
fn an_x_server_that_does_not_start_is_told_to_the_compositor_as_a_closed_pipe() {
    let mut session = start(Parent::Hyprland, None);
    // An Xwayland that ends at once, with nothing said.
    runnable(&session.dir.join("bin/Xwayland"), "#!/bin/bash\nexit 1\n");
    wait_for("the waiting mark", || {
        session.state("xwayland-7.wait").exists()
    });
    let _app = UnixStream::connect(&session.apps).unwrap();
    let mut word = Vec::new();
    session.ready.read_to_end(&mut word).unwrap();
    assert!(
        word.is_empty(),
        "ready was said for an X server that never was"
    );
    assert!(!session.out("settled").exists());
    // Its settings' socket goes with it: nobody would answer there.
    assert!(!session.state("xwayland-7.init").exists());
    assert!(!session.state("xwayland-7.wait").exists());
}

#[test]
fn what_an_earlier_starter_of_the_display_left_goes_with_hyprlands_next_start_alone() {
    // A starter killed asleep leaves its mark, an X server that ended its
    // socket: stale with Hyprland's next start of that display. An X server
    // of anyone else's on the same number (`Xwayland :7 -version`, a second
    // one that will not get the display) is no reason to touch them.
    for parent in [Parent::Another, Parent::Hyprland] {
        let stale = |dir: &Path| {
            fs::write(dir.join("run/nova/xwayland-7.wait"), b"").unwrap();
            fs::write(dir.join("run/nova/xwayland-7.init"), b"").unwrap();
        };
        let mut session = start_with(parent, Some("eager"), &[], stale);
        let mut word = [0u8; 2];
        session.ready.read_exact(&mut word).unwrap();
        if parent == Parent::Another {
            assert!(
                session.state("xwayland-7.init").exists()
                    && session.state("xwayland-7.wait").exists(),
                "anyone else's start leaves Hyprland's marks alone"
            );
        } else {
            assert!(!session.state("xwayland-7.wait").exists());
            // Nova's made its own, the one the settings pass found.
            assert_eq!(
                fs::read_to_string(session.out("state")).unwrap(),
                "xwayland-7.init\n"
            );
        }
    }
}

#[test]
fn without_a_socket_for_the_settings_they_come_once_the_apps_are_let_in() {
    // Something that is no socket where the settings' socket goes: it
    // cannot be made, and the X server starts without it.
    let mut session = start_with(Parent::Hyprland, None, &[], |dir| {
        fs::create_dir(dir.join("run/nova/xwayland-7.init")).unwrap()
    });
    wait_for("the waiting mark", || {
        session.state("xwayland-7.wait").exists()
    });
    let _app = UnixStream::connect(&session.apps).unwrap();
    let mut word = [0u8; 2];
    session.ready.read_exact(&mut word).unwrap();
    assert!(
        !session.arguments().iter().any(|a| a == "-initfd"),
        "{:?}",
        session.arguments()
    );
    // The settings pass runs all the same, after the word.
    wait_for("the settings pass", || session.out("settled").exists());
    assert_eq!(
        fs::read_to_string(session.out("pass-arguments")).unwrap(),
        "--new-server\n"
    );
}

#[test]
fn anyone_elses_xwayland_starts_at_once_and_unchanged() {
    // Not Hyprland's child (gamescope's, or a person's): no waiting, and no
    // settings pass, whatever the session's environment says: gamescope run
    // in a session that set eager has it too, and its X server is not the
    // desktop's.
    for mode in [None, Some("eager")] {
        let mut session = start(Parent::Another, mode);
        let mut word = [0u8; 2];
        session.ready.read_exact(&mut word).unwrap();
        assert_eq!(session.arguments(), session.given, "{mode:?}");
        assert!(!session.state("xwayland-7.wait").exists());
        assert!(!session.out("settled").exists(), "{mode:?}");
        assert!(!session.out("state").exists(), "{mode:?}");
        assert!(session.child.try_wait().unwrap().is_none());
    }
}

#[test]
fn eager_in_the_environment_turns_the_waiting_off_and_keeps_the_settings_first() {
    let mut session = start(Parent::Hyprland, Some("eager"));
    // No app has connected.
    let mut word = [0u8; 2];
    session.ready.read_exact(&mut word).unwrap();
    assert!(
        session.out("settled").exists(),
        "ready was passed on before the settings"
    );
    assert_eq!(session.arguments()[session.given.len() + 1], "-initfd");
    assert_eq!(
        fs::read_to_string(session.out("state")).unwrap(),
        "xwayland-7.init\n"
    );
}

/// Hyprland started on the discrete card too, for a display plugged into it,
/// has NVIDIA's EGL driver in its environment alone (nova-hw-desktop-gpus),
/// and starts its X server before its session hands the apps' list back: the
/// X server, an app's, gets the apps' list, whoever started it.
#[test]
fn the_x_server_gets_the_apps_egl_drivers_not_the_compositors() {
    let nvidia = "/usr/share/glvnd/egl_vendor.d/10_nvidia.json";
    let mesa = "/usr/share/glvnd/egl_vendor.d/50_mesa.json";
    let both = format!("{nvidia}:{mesa}");
    for parent in [Parent::Hyprland, Parent::Another] {
        let mut session = start_with(
            parent,
            Some("eager"),
            &[
                ("__EGL_VENDOR_LIBRARY_FILENAMES", &both),
                ("NOVA_APPS_EGL_VENDOR_LIBRARY_FILENAMES", mesa),
            ],
            |_| {},
        );
        let mut word = [0u8; 2];
        session.ready.read_exact(&mut word).unwrap();
        assert_eq!(
            fs::read_to_string(session.out("egl")).unwrap(),
            format!("{mesa}\n")
        );
    }
    // A session with no such card: its own list, or none, as it was.
    for (given, expected) in [(Some(mesa), mesa), (None, "unset")] {
        let env: Vec<(&str, &str)> = given
            .map(|list| ("__EGL_VENDOR_LIBRARY_FILENAMES", list))
            .into_iter()
            .collect();
        let mut session = start_with(Parent::Hyprland, Some("eager"), &env, |_| {});
        let mut word = [0u8; 2];
        session.ready.read_exact(&mut word).unwrap();
        assert_eq!(
            fs::read_to_string(session.out("egl")).unwrap(),
            format!("{expected}\n")
        );
    }
}

/// Run as a stand-in for a GPU process (below), with the socket to connect
/// to in its environment: it connects and ends well only once the other end
/// closes the connection. Run as a test of its own, it does nothing.
#[test]
fn gpu_process_stand_in() {
    let Some(socket) = std::env::var_os("NOVA_XWAYLAND_TEST_CONNECT") else {
        // lint-patterns: returned a stand-in the tests below run, with NOVA_XWAYLAND_TEST_CONNECT
        return;
    };
    let mut connection = UnixStream::connect(socket).unwrap();
    // Said, for a test that needs it in the queue before the starter looks.
    if let Some(mark) = std::env::var_os("NOVA_XWAYLAND_TEST_CONNECTED") {
        fs::write(mark, b"").unwrap();
    }
    connection
        .set_read_timeout(Some(Duration::from_secs(10)))
        .unwrap();
    let mut byte = [0u8; 1];
    assert_eq!(connection.read(&mut byte).expect("never closed"), 0);
}

/// This test binary as a process whose command line is <line>, all in
/// argv[0] as Chrome writes its own, connecting to <socket>.
fn stand_in(line: &str, socket: &Path) -> Child {
    stand_in_command(line, socket).spawn().unwrap()
}

/// The same, back once its connection waits in the socket's queue.
fn queued_stand_in(line: &str, socket: &Path, session: &Session) -> Child {
    let mark = session.out(&format!(
        "connected-{}",
        SCRATCHES.fetch_add(1, Ordering::SeqCst)
    ));
    let child = stand_in_command(line, socket)
        .env("NOVA_XWAYLAND_TEST_CONNECTED", &mark)
        .spawn()
        .unwrap();
    wait_for("the GPU process's connection", || mark.exists());
    child
}

fn stand_in_command(line: &str, socket: &Path) -> Command {
    let mut command = Command::new(std::env::current_exe().unwrap());
    command
        .arg0(line)
        .args([
            "--exact",
            "gpu_process_stand_in",
            "--test-threads=1",
            "--quiet",
        ])
        .env("NOVA_XWAYLAND_TEST_CONNECT", socket)
        .stdout(std::process::Stdio::null());
    command
}

const GPU_ON_WAYLAND: &str =
    "/opt/google/chrome/chrome --type=gpu-process --ozone-platform=wayland";

/// The fields of /proc/<pid>/stat after its name, the state first.
fn stat(pid: i32) -> Vec<String> {
    fs::read_to_string(format!("/proc/{pid}/stat"))
        .ok()
        .and_then(|stat| {
            stat.rsplit_once(") ")
                .map(|(_, rest)| rest.split(' ').map(String::from).collect())
        })
        .unwrap_or_default()
}

/// The starter itself: the one child of the shell named Hyprland, there
/// once it has made its mark.
fn starter(session: &Session) -> i32 {
    let parent = session.child.id().to_string();
    fs::read_dir("/proc")
        .unwrap()
        .flatten()
        .filter_map(|entry| entry.file_name().to_str()?.parse::<i32>().ok())
        .find(|pid| stat(*pid).get(1) == Some(&parent))
        .expect("the starter, the shell's child")
}

/// The CPU time the process has had, user and system, in the kernel's clock
/// ticks (hundredths of a second).
fn cpu_ticks(pid: i32) -> u64 {
    let stat = stat(pid);
    stat[11].parse::<u64>().unwrap() + stat[12].parse::<u64>().unwrap()
}

/// Runs <what> with the starter stopped, so that the connections it makes
/// wait in the queue unseen, as they would if they came all at once, and
/// then lets the starter go on.
fn while_stopped<T>(starter: i32, what: impl FnOnce() -> T) -> T {
    unsafe { kill(starter, 19) }; // SIGSTOP
    wait_for("the starter stopped", || {
        stat(starter).first().is_some_and(|state| state == "T")
    });
    let done = what();
    unsafe { kill(starter, 18) }; // SIGCONT
    done
}

/// Whether the connection is open with nothing to read: still waiting for
/// its X server.
fn waits_for_its_server(connection: &UnixStream) -> bool {
    connection.set_nonblocking(true).unwrap();
    let mut reader = connection;
    let mut byte = [0u8; 1];
    matches!(
        reader.read(&mut byte),
        Err(error) if error.kind() == std::io::ErrorKind::WouldBlock
    )
}

#[test]
fn a_gpu_process_on_wayland_is_turned_away_and_the_next_app_wakes_the_server() {
    let mut session = start(Parent::Hyprland, None);
    wait_for("the waiting mark", || {
        session.state("xwayland-7.wait").exists()
    });
    // Chrome's GPU process on Wayland, asking X for NVIDIA's driver as it
    // starts: its connection is closed, and it goes on.
    let gpu = "/opt/google/chrome/chrome --type=gpu-process --ozone-platform=wayland --render-node-override=/dev/dri/renderD128";
    for _ in 0..3 {
        let status = stand_in(gpu, &session.apps).wait().unwrap();
        assert!(status.success(), "its connection was never closed");
    }
    std::thread::sleep(Duration::from_millis(200));
    assert!(
        !session.out("arguments").exists(),
        "a GPU process on Wayland started the X server"
    );
    assert!(session.state("xwayland-7.wait").exists());
    assert!(session.child.try_wait().unwrap().is_none());
    // Said in the journal, once a process, and never as a waking.
    let said = fs::read_to_string(session.out("said")).unwrap();
    assert_eq!(
        said.matches("nova-xwayland: not woken by ").count(),
        3,
        "{said}"
    );
    assert!(
        said.contains("a GPU process on Wayland, asking X only for NVIDIA's driver"),
        "{said}"
    );
    assert!(!said.contains("nova-xwayland: woken by"), "{said}");

    // One on X11 draws through X: it is an app, and wakes the server.
    let mut x11 = stand_in(
        "/opt/google/chrome/chrome --type=gpu-process --ozone-platform=x11",
        &session.apps,
    );
    let mut word = [0u8; 2];
    session.ready.read_exact(&mut word).unwrap();
    assert_eq!(&word, b"7\n");
    assert!(session.out("arguments").exists());
    let said = fs::read_to_string(session.out("said")).unwrap();
    assert!(said.contains("nova-xwayland: woken by "), "{said}");
    // Its connection is Xwayland's to take: the stand-in Xwayland here takes
    // none, and the test is done with it.
    unsafe { kill(x11.id() as i32, 15) };
    let _ = x11.wait();
}

#[test]
fn an_app_behind_a_gpu_process_wakes_the_server_and_keeps_its_connection() {
    let mut session = start(Parent::Hyprland, None);
    wait_for("the waiting mark", || {
        session.state("xwayland-7.wait").exists()
    });
    // An app connected first; a GPU process on Wayland after it. Neither is
    // taken by the starter: the app's is Xwayland's, and so is all behind it.
    let app = UnixStream::connect(&session.apps).unwrap();
    let mut gpu = stand_in(
        "/opt/google/chrome/chrome --type=gpu-process --ozone-platform=wayland",
        &session.apps,
    );
    let mut word = [0u8; 2];
    session.ready.read_exact(&mut word).unwrap();
    assert_eq!(&word, b"7\n");
    // The app's connection is still open, waiting for its X server.
    app.set_nonblocking(true).unwrap();
    let mut byte = [0u8; 1];
    assert_eq!(
        (&app).read(&mut byte).unwrap_err().kind(),
        std::io::ErrorKind::WouldBlock
    );
    let said = fs::read_to_string(session.out("said")).unwrap();
    assert!(!said.contains("not woken by"), "{said}");
    unsafe { kill(gpu.id() as i32, 15) };
    let _ = gpu.wait();
}

#[test]
fn a_connection_whose_app_has_gone_wakes_the_server_and_nothing_spins() {
    let mut session = start(Parent::Hyprland, None);
    wait_for("the waiting mark", || {
        session.state("xwayland-7.wait").exists()
    });
    let starter = starter(&session);
    // An app gone before the starter could name it (killed as it starts, a
    // check that connects and leaves): its connection stays in the queue,
    // and the kernel no longer says whose it was. Not a GPU process's, as
    // far as anyone can tell: the X server starts, as for any app.
    while_stopped(starter, || {
        drop(UnixStream::connect(&session.apps).unwrap());
    });
    let before = cpu_ticks(starter);
    std::thread::sleep(Duration::from_secs(1));
    let spent = cpu_ticks(starter) - before;
    assert!(
        spent < 25,
        "the starter spun: {spent} hundredths of a second of CPU in one second"
    );
    wait_for("the X server's start", || session.out("arguments").exists());
    let mut word = [0u8; 2];
    session.ready.read_exact(&mut word).unwrap();
    assert_eq!(&word, b"7\n");
    let said = fs::read_to_string(session.out("said")).unwrap();
    assert!(!said.contains("not woken by"), "{said}");
}

#[test]
fn a_connection_whose_app_has_gone_ahead_of_a_gpu_process_wakes_the_server() {
    let mut session = start(Parent::Hyprland, None);
    wait_for("the waiting mark", || {
        session.state("xwayland-7.wait").exists()
    });
    let starter = starter(&session);
    // The connection `accept` takes next is the gone app's, whatever waits
    // behind it: the GPU process's is never closed in its place.
    let mut gpu = while_stopped(starter, || {
        drop(UnixStream::connect(&session.apps).unwrap());
        queued_stand_in(GPU_ON_WAYLAND, &session.apps, &session)
    });
    let mut word = [0u8; 2];
    session.ready.read_exact(&mut word).unwrap();
    assert_eq!(&word, b"7\n");
    let said = fs::read_to_string(session.out("said")).unwrap();
    assert!(!said.contains("was not one"), "{said}");
    assert!(!said.contains("not woken by"), "{said}");
    // The GPU process's connection is Xwayland's to answer: still open.
    std::thread::sleep(Duration::from_millis(200));
    assert!(
        gpu.try_wait().unwrap().is_none(),
        "its connection was closed"
    );
    unsafe { kill(gpu.id() as i32, 15) };
    let _ = gpu.wait();
}

#[test]
fn a_gpu_process_on_one_socket_is_turned_away_and_an_app_on_the_other_wakes_the_server() {
    let mut session = start(Parent::Hyprland, None);
    wait_for("the waiting mark", || {
        session.state("xwayland-7.wait").exists()
    });
    let starter = starter(&session);
    // Hyprland's two sockets, the file and the abstract one: a GPU process
    // waits on the first, an app on the second, both before the starter looks.
    let (mut gpu, app) = while_stopped(starter, || {
        let gpu = queued_stand_in(GPU_ON_WAYLAND, &session.apps, &session);
        (
            gpu,
            UnixStream::connect(session.dir.join("run/X7_")).unwrap(),
        )
    });
    assert!(
        gpu.wait().unwrap().success(),
        "the GPU process's connection was never closed"
    );
    let mut word = [0u8; 2];
    session.ready.read_exact(&mut word).unwrap();
    assert_eq!(&word, b"7\n");
    assert!(waits_for_its_server(&app), "the app's connection was taken");
    let said = fs::read_to_string(session.out("said")).unwrap();
    assert_eq!(
        said.matches("nova-xwayland: not woken by ").count(),
        1,
        "{said}"
    );
    assert!(said.contains("nova-xwayland: woken by "), "{said}");
}

#[test]
fn a_connection_a_gpu_process_shares_with_an_app_wakes_the_server() {
    let mut session = start(Parent::Hyprland, None);
    wait_for("the waiting mark", || {
        session.state("xwayland-7.wait").exists()
    });
    let starter = starter(&session);
    // The app's connection, held by a process that looks like a GPU process
    // on Wayland as well: not all its holders are, so it is an app's.
    let (app, mut holder) = while_stopped(starter, || {
        let app = UnixStream::connect(&session.apps).unwrap();
        let holder = Command::new("/usr/bin/sleep")
            .arg0(GPU_ON_WAYLAND)
            .arg("60")
            .stdin(OwnedFd::from(app.try_clone().unwrap()))
            .spawn()
            .unwrap();
        (app, holder)
    });
    let mut word = [0u8; 2];
    session.ready.read_exact(&mut word).unwrap();
    assert_eq!(&word, b"7\n");
    assert!(waits_for_its_server(&app), "the app's connection was taken");
    let said = fs::read_to_string(session.out("said")).unwrap();
    assert!(!said.contains("not woken by"), "{said}");
    unsafe { kill(holder.id() as i32, 15) };
    let _ = holder.wait();
}
