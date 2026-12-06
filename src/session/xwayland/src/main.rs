//! nova-xwayland, installed as /usr/lib/nova/bin/Xwayland: the X server
//! starts when the first X11 app comes, and its settings are in place before
//! that app is let in.
//!
//! Hyprland opens the X sockets itself and names them in DISPLAY, then runs
//! `Xwayland :N -rootless -core -listenfd A -listenfd B -displayfd D -wm W`
//! from PATH as it starts, whether or not an X11 app ever comes: 25 MB of
//! memory and 6 MiB of graphics memory at rest, in every session. Nova's
//! commands come first on the session's PATH, so Hyprland runs this instead:
//!
//! 1. It waits, asleep, on the sockets Hyprland handed over. A connection
//!    waits in the socket's queue, where the kernel keeps it.
//! 2. With the first app's it becomes Xwayland (the next one on PATH), given
//!    `-noreset` and one more socket, `-initfd`, at
//!    $XDG_RUNTIME_DIR/nova/xwayland-N.init.
//!    Xwayland listens there at once, and on the apps' sockets only when
//!    the window manager has come (WM_S0), which is Hyprland's own, started
//!    when Xwayland says it is ready on `-displayfd`.
//! 3. So the word on `-displayfd` is held back: a helper takes it, runs
//!    `nova-hyprland-x11-scale --new-server` through the `-initfd` socket
//!    (Xft.dpi in the resources, xsettingsd with the scale, the theme and the
//!    cursor), waits until XSETTINGS has an owner when the pass says
//!    xsettingsd is coming, and only then passes the word on.
//!    Hyprland starts its window manager, Xwayland opens the apps' sockets,
//!    and the app that woke it finds the scale and the theme already there.
//!    Toolkits read them once, as they start (Qt and SDL the resources,
//!    Chrome and Electron the XSETTINGS): set a moment later, the first app
//!    of every session would be drawn at half its size.
//!
//! It says in the session's journal which app woke it (its name, pid,
//! parent and program), asked of the kernel before Xwayland takes the
//! connection (waker.rs).
//!
//! A GPU process of Chromium's on Wayland (Chrome's, Brave's, an Electron
//! app's) connects as it starts only to ask for NVIDIA's own X driver, which
//! no Xwayland has, and woke the X server for the whole session with every
//! browser opened. While the X server sleeps its connection is closed, the
//! question fails as it would have failed with the server there, and the
//! starter sleeps on, saying so in the journal ("not woken by"). Only the
//! connection first in a queue is ever taken, and only once the kernel has
//! named the process that made it: an app's is left for Xwayland, and so is
//! one nobody can name (its app gone before it was asked, a kernel without
//! unix_diag), which starts the X server as an app's does.
//!
//! While it waits, $XDG_RUNTIME_DIR/nova/xwayland-N.wait says so:
//! nova-hyprland-x11-scale then writes the settings down and wakes nothing.
//! Before this has begun (Hyprland runs it seconds after it names the
//! display) there is no mark, and the command tells only an X server it
//! finds running on N, never this program waiting: the settings come with
//! the server, from the pass above.
//! Both files go whenever a starter begins on display N (its X server is
//! the only one there can be), and before any start without them: one left
//! by a starter that was killed asleep, or by an X server that ended, is
//! gone with the next X server, and until then there is none on N to wake.
//! Without the settings' socket (it could not be made), the settings pass
//! runs all the same, once the apps are let in.
//!
//! Anything else that runs `Xwayland` (gamescope starts one of its own and
//! waits for it before it starts the game) gets Xwayland, unchanged, whatever
//! its environment says: only a child of Hyprland given sockets to listen on
//! is Nova's. Under Hyprland, NOVA_XWAYLAND=eager in the environment turns
//! the waiting off and keeps the rest: the X server starts with the session,
//! its settings in place before any app.

mod waker;
mod x11;

use std::env;
use std::ffi::OsString;
use std::fs;
use std::io::{self, Read, Write};
use std::os::fd::{AsRawFd, FromRawFd, IntoRawFd, OwnedFd, RawFd};
use std::os::unix::fs::PermissionsExt;
use std::os::unix::net::UnixListener;
use std::os::unix::process::CommandExt;
use std::path::{Path, PathBuf};
use std::process::{self, Command, Stdio};
use std::time::{Duration, Instant};

#[repr(C)]
struct PollFd {
    fd: i32,
    events: i16,
    revents: i16,
}

const POLLIN: i16 = 0x001;
const POLLERR: i16 = 0x008;
const POLLHUP: i16 = 0x010;
const F_SETFD: i32 = 2;
const FD_CLOEXEC: i32 = 1;
const F_SETFL: i32 = 4;
const O_NONBLOCK: i32 = 0o4000;
const PR_SET_PDEATHSIG: i32 = 1;
const SIGTERM: u64 = 15;
const SOCK_CLOEXEC: i32 = 0o2000000;
const SOL_SOCKET: i32 = 1;
const SO_PEERCRED: i32 = 17;

extern "C" {
    fn poll(fds: *mut PollFd, count: u64, timeout: i32) -> i32;
    fn fork() -> i32;
    fn waitpid(pid: i32, status: *mut i32, options: i32) -> i32;
    fn fcntl(fd: i32, command: i32, argument: i32) -> i32;
    fn prctl(option: i32, argument: u64, a3: u64, a4: u64, a5: u64) -> i32;
    fn getppid() -> i32;
    fn close(fd: i32) -> i32;
    fn accept4(fd: i32, address: *mut u8, length: *mut u32, flags: i32) -> i32;
    fn getsockopt(fd: i32, level: i32, name: i32, value: *mut u8, length: *mut u32) -> i32;
    fn _exit(code: i32) -> !;
}

/// The settings pass may take this long before the app is let in without it.
const SETTINGS_PATIENCE: Duration = Duration::from_secs(5);

/// What Hyprland's command line says, as far as the waiting needs it.
#[derive(Debug, PartialEq)]
struct Plan {
    /// The display's number: N of `:N`.
    display: String,
    /// The sockets the apps connect to.
    listen: Vec<RawFd>,
    /// Where Xwayland writes that it is ready, and the argument that names it.
    ready: RawFd,
    ready_argument: usize,
    /// The window manager's socket, Xwayland's alone.
    manager: RawFd,
}

impl Plan {
    /// None for a command line that is not a compositor's with sockets to
    /// listen on, a window manager to wait for and a word to send when ready.
    fn from_arguments(arguments: &[OsString]) -> Option<Plan> {
        let text = |index: usize| arguments.get(index).and_then(|a| a.to_str());
        let number = |index: usize| {
            text(index)
                .and_then(|a| a.parse::<RawFd>().ok())
                .filter(|fd| *fd > 2)
        };
        let mut display = None;
        let (mut listen, mut ready, mut manager, mut settings) = (Vec::new(), None, None, false);
        let mut index = 0;
        while index < arguments.len() {
            match text(index)? {
                "-listenfd" | "-listen" => listen.push(number(index + 1)?),
                "-displayfd" => ready = Some((number(index + 1)?, index + 1)),
                "-wm" => manager = number(index + 1),
                "-initfd" => settings = true,
                name if name.starts_with(':') && display.is_none() => {
                    let digits = &name[1..];
                    if digits.is_empty() || !digits.bytes().all(|b| b.is_ascii_digit()) {
                        return None;
                    }
                    display = Some(digits.to_string());
                    index += 1;
                    continue;
                }
                _ => {
                    index += 1;
                    continue;
                }
            }
            index += 2;
        }
        let (ready, ready_argument) = ready?;
        // A compositor that brings its own -initfd runs its own settings.
        if listen.is_empty() || settings {
            return None;
        }
        Some(Plan {
            display: display?,
            listen,
            ready,
            ready_argument,
            manager: manager?,
        })
    }

    /// Xwayland's arguments: ready goes to the helper, the settings get a
    /// socket of their own, and the server stays as it is when its last
    /// client leaves. Without -noreset it starts over then, and cannot: the
    /// Wayland connection it was given is spent. Started Hyprland's way that
    /// never comes up, its window manager being the first client and the
    /// last; here xrdb comes and goes before the window manager is let in.
    fn arguments(
        &self,
        given: &[OsString],
        ready: RawFd,
        settings: Option<RawFd>,
    ) -> Vec<OsString> {
        let mut arguments = given.to_vec();
        arguments[self.ready_argument] = ready.to_string().into();
        if !given.iter().any(|argument| argument == "-noreset") {
            arguments.push("-noreset".into());
        }
        if let Some(settings) = settings {
            arguments.push("-initfd".into());
            arguments.push(settings.to_string().into());
        }
        arguments
    }
}

/// The display's number of any X server's command line: N of its first `:N`.
fn display_of(arguments: &[OsString]) -> Option<String> {
    let name = arguments
        .iter()
        .filter_map(|a| a.to_str())
        .find(|a| a.starts_with(':'))?;
    let digits = &name[1..];
    (!digits.is_empty() && digits.bytes().all(|b| b.is_ascii_digit())).then(|| digits.to_string())
}

/// Where the starter of display <display> keeps its marks under <state>: the
/// settings' socket, and the mark that it waits.
fn marks(state: &Path, display: &str) -> (PathBuf, PathBuf) {
    (
        state.join(format!("xwayland-{display}.init")),
        state.join(format!("xwayland-{display}.wait")),
    )
}

/// Xwayland as it was asked for, its marks gone first: a socket nobody would
/// answer on, a mark that says it waits.
fn fall_back(arguments: &[OsString], marks: &(PathBuf, PathBuf)) -> ! {
    let _ = fs::remove_file(&marks.0);
    let _ = fs::remove_file(&marks.1);
    become_xwayland(arguments)
}

fn say(message: &str) {
    eprintln!("nova-xwayland: {message}");
}

/// The Xwayland after this one on PATH; /usr/bin's if PATH has none.
fn real_xwayland() -> PathBuf {
    let own = env::current_exe().and_then(fs::canonicalize).ok();
    env::var_os("PATH")
        .into_iter()
        .flat_map(|path| env::split_paths(&path).collect::<Vec<_>>())
        .map(|dir| dir.join("Xwayland"))
        .find(|candidate| {
            let Ok(real) = fs::canonicalize(candidate) else {
                return false;
            };
            Some(&real) != own.as_ref()
                && fs::metadata(&real)
                    .map(|m| m.is_file() && m.permissions().mode() & 0o111 != 0)
                    .unwrap_or(false)
        })
        .unwrap_or_else(|| PathBuf::from("/usr/bin/Xwayland"))
}

/// The EGL drivers an app gets: the driver of a card that is Hyprland's alone
/// (one it was started with for a display plugged into it, or one the session
/// names itself after another card) is in Hyprland's environment only, with
/// the apps' list beside it (nova-hw-desktop-gpus). Hyprland starts this
/// before its session hands that list on (data/hypr/autostart.lua), and the X
/// server is an app's: NVIDIA's EGL in it would hold a discrete card awake for
/// the whole session.
fn apps_egl_vendors() -> Option<OsString> {
    env::var_os("NOVA_APPS_EGL_VENDOR_LIBRARY_FILENAMES").filter(|list| !list.is_empty())
}

/// Becomes Xwayland with these arguments; returns only if that failed.
fn become_xwayland(arguments: &[OsString]) -> ! {
    let xwayland = real_xwayland();
    let mut command = Command::new(&xwayland);
    if let Some(vendors) = apps_egl_vendors() {
        command.env("__EGL_VENDOR_LIBRARY_FILENAMES", vendors);
    }
    let error = command.arg0("Xwayland").args(arguments).exec();
    say(&format!("could not start {}: {error}", xwayland.display()));
    process::exit(1);
}

/// When the X server starts: with the first app, with the session, or (for
/// anyone but Hyprland) as plain Xwayland, at once and unchanged.
#[derive(PartialEq)]
enum Start {
    WithAnApp,
    WithTheSession,
    Plain,
}

/// The parent decides first: an X server of anyone but Hyprland (gamescope's,
/// started in a session whose environment says eager) is not Nova's to set up.
/// NOVA_XWAYLAND only chooses between the two starts under Hyprland.
fn start() -> Start {
    let parent = unsafe { getppid() };
    match fs::read_to_string(format!("/proc/{parent}/comm")) {
        Ok(comm) if comm.trim() == "Hyprland" => {}
        _ => return Start::Plain,
    }
    match env::var("NOVA_XWAYLAND").as_deref() {
        Ok("eager") => Start::WithTheSession,
        _ => Start::WithAnApp,
    }
}

/// Sleeps until an app has connected to one of the sockets (true), or the
/// compositor has gone (false). A connection stays in the socket's queue.
fn wait_for_an_app(listen: &[RawFd], compositor: Option<RawFd>) -> bool {
    let mut fds: Vec<PollFd> = listen
        .iter()
        .map(|fd| PollFd {
            fd: *fd,
            events: POLLIN,
            revents: 0,
        })
        .collect();
    // No events asked for: the kernel still says when the other end closed.
    if let Some(fd) = compositor {
        fds.push(PollFd {
            fd,
            events: 0,
            revents: 0,
        });
    }
    loop {
        let ready = unsafe { poll(fds.as_mut_ptr(), fds.len() as u64, -1) };
        if ready < 0 {
            if io::Error::last_os_error().kind() == io::ErrorKind::Interrupted {
                continue;
            }
            return false;
        }
        if compositor.is_some()
            && fds
                .last()
                .is_some_and(|fd| fd.revents & (POLLHUP | POLLERR) != 0)
        {
            return false;
        }
        if fds[..listen.len()]
            .iter()
            .any(|fd| fd.revents & POLLIN != 0)
        {
            return true;
        }
        if fds[..listen.len()].iter().any(|fd| fd.revents != 0) {
            return false;
        }
    }
}

/// The pid of the process that made this connection, as the kernel has it.
fn peer(connection: RawFd) -> Option<u32> {
    // struct ucred: pid, uid, gid.
    let mut credentials = [0u32; 3];
    let mut length = std::mem::size_of_val(&credentials) as u32;
    let found = unsafe {
        getsockopt(
            connection,
            SOL_SOCKET,
            SO_PEERCRED,
            credentials.as_mut_ptr().cast(),
            &mut length,
        )
    };
    (found == 0 && credentials[0] != 0).then_some(credentials[0])
}

/// Closes, while the X server sleeps, each connection first in a queue that
/// comes from a GPU process of Chromium's on Wayland (waker.rs): it opens X
/// only to ask for NVIDIA's own X driver, which no Xwayland has, so the
/// answer is no either way. Its XOpenDisplay fails at once, and the browser
/// goes on as it would with the X server there. Only what waits first is
/// taken, the connection `accept` takes next, and only once <first> (the
/// kernel, waker::first) has said whose it is. Sleep on (true) only with
/// every queue empty, as poll finds it; start the X server (false) for any
/// other connection first in a queue, an app's or one nobody can name (its
/// app gone, or a kernel that cannot say), which is left for Xwayland.
fn turn_away_gpu_processes(
    listen: &[RawFd],
    told: &mut Vec<u32>,
    first: impl Fn(RawFd) -> waker::First,
) -> bool {
    for &socket in listen {
        // Whether a connection waits is poll's to say, not the kernel's
        // list: one left in a queue would wake the next poll at once, and
        // the starter would spin with the server asleep.
        while waits(socket) {
            let pids = match first(socket) {
                waker::First::Held(pids)
                    if pids.iter().all(|pid| waker::draws_on_wayland_alone(*pid)) =>
                {
                    pids
                }
                _ => return false,
            };
            let connection = unsafe {
                accept4(
                    socket,
                    std::ptr::null_mut(),
                    std::ptr::null_mut(),
                    SOCK_CLOEXEC,
                )
            };
            if connection < 0 {
                return false;
            }
            let made_by = peer(connection);
            unsafe { close(connection) };
            // Taken in the order the kernel listed it, so never another's.
            let Some(pid) = made_by.filter(|pid| pids.contains(pid)) else {
                say("a connection taken as a GPU process's was not one; the X server starts");
                return false;
            };
            if !told.contains(&pid) {
                told.push(pid);
                say(&format!(
                    "not woken by {}: a GPU process on Wayland, asking X only for NVIDIA's driver",
                    waker::describe(pid)
                ));
            }
        }
    }
    true
}

/// Whether a connection waits in the queue of the listening socket, asked at
/// once. Where poll fails, perhaps: what is first in the queue decides.
fn waits(socket: RawFd) -> bool {
    let mut fd = PollFd {
        fd: socket,
        events: POLLIN,
        revents: 0,
    };
    let ready = unsafe { poll(&mut fd, 1, 0) };
    ready < 0 || (ready > 0 && fd.revents & POLLIN != 0)
}

/// The settings pass for a new X server, given until <deadline>: whether it
/// ended well having started xsettingsd ("xsettingsd" on its output), whose
/// settings are then still to come.
fn settings_pass(deadline: Instant) -> bool {
    let mut child = match Command::new("nova-hyprland-x11-scale")
        .arg("--new-server")
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .spawn()
    {
        Ok(child) => child,
        Err(error) => {
            say(&format!("could not run nova-hyprland-x11-scale: {error}"));
            return false;
        }
    };
    loop {
        match child.try_wait() {
            Ok(Some(status)) => {
                if !status.success() {
                    say(&format!("nova-hyprland-x11-scale failed ({status}); the app starts without the X11 settings"));
                    return false;
                }
                // What it said before it ended, read without waiting on what
                // it started, which may hold the pipe still.
                let mut said = Vec::new();
                if let Some(out) = child.stdout.take() {
                    let fd = OwnedFd::from(out);
                    unsafe { fcntl(fd.as_raw_fd(), F_SETFL, O_NONBLOCK) };
                    let _ = fs::File::from(fd).read_to_end(&mut said);
                }
                return String::from_utf8_lossy(&said)
                    .lines()
                    .any(|line| line == "xsettingsd");
            }
            Ok(None) if Instant::now() < deadline => std::thread::sleep(Duration::from_millis(5)),
            _ => {
                say("the X11 settings took too long; the app starts without waiting for them");
                let _ = child.kill();
                let _ = child.wait();
                return false;
            }
        }
    }
}

/// The helper's whole life: Xwayland's word that it is ready, the settings
/// through their own socket (<socket>), XSETTINGS owned when xsettingsd is
/// coming, and the word passed on. Without the socket the word goes first and
/// the settings after, once the apps are let in. Without the word (Xwayland
/// did not start) it ends with `to` closed, which is how Hyprland learns of a
/// start that failed, and the socket goes with it.
fn settle_settings(mut from: fs::File, mut to: fs::File, socket: Option<&Path>) -> io::Result<()> {
    let mut word = Vec::new();
    let mut byte = [0u8; 1];
    while !word.ends_with(b"\n") {
        if from.read(&mut byte)? == 0 {
            if let Some(socket) = socket {
                let _ = fs::remove_file(socket);
            }
            return Err(io::Error::new(
                io::ErrorKind::UnexpectedEof,
                "Xwayland ended before it was ready",
            ));
        }
        word.push(byte[0]);
    }
    let deadline = Instant::now() + SETTINGS_PATIENCE;
    let Some(socket) = socket else {
        to.write_all(&word)?;
        drop(to);
        settings_pass(deadline);
        return Ok(());
    };
    // xsettingsd is started, not yet heard: wait until it holds the settings.
    // After a pass that failed, or started none, nobody is coming, and the
    // app is not kept.
    if settings_pass(deadline) {
        if let Err(error) = x11::wait_for_owner(socket, "_XSETTINGS_S0", deadline) {
            say(&format!(
                "XSETTINGS has no owner ({error}); the app starts without them"
            ));
        }
    }
    to.write_all(&word)
}

fn main() {
    let arguments: Vec<OsString> = env::args_os().skip(1).collect();
    let start = start();
    let state = env::var_os("XDG_RUNTIME_DIR")
        .filter(|dir| !dir.is_empty())
        .map(|dir| PathBuf::from(dir).join("nova"));
    // The X server Hyprland starts on display N is the only one there: what
    // an earlier starter of N left is stale, whichever way this one starts.
    // An X server of anyone else's (gamescope's, `Xwayland :0 -version`, a
    // second one on a display taken) leaves the marks of Hyprland's alone.
    let display = display_of(&arguments);
    if let (Some(state), Some(display), true) = (&state, &display, start != Start::Plain) {
        let (socket, waiting) = marks(state, display);
        let _ = fs::remove_file(socket);
        let _ = fs::remove_file(waiting);
    }
    let plan = match Plan::from_arguments(&arguments) {
        Some(plan) if start != Start::Plain => plan,
        _ => become_xwayland(&arguments),
    };
    let Some(state) = state else {
        become_xwayland(&arguments)
    };
    let marks = marks(&state, &plan.display);
    let (socket, waiting) = (&marks.0, &marks.1);
    let _ = fs::create_dir_all(&state);
    let compositor = env::var("WAYLAND_SOCKET")
        .ok()
        .and_then(|fd| fd.parse::<RawFd>().ok());
    if start == Start::WithAnApp {
        if fs::write(waiting, b"").is_err() {
            fall_back(&arguments, &marks);
        }
        // Gone with the compositor: told by the kernel when it ends, and by
        // its end of the Wayland socket closing.
        unsafe { prctl(PR_SET_PDEATHSIG, SIGTERM, 0, 0, 0) };
        let mut told = Vec::new();
        loop {
            if !wait_for_an_app(&plan.listen, compositor) {
                let _ = fs::remove_file(waiting);
                process::exit(0);
            }
            if !turn_away_gpu_processes(&plan.listen, &mut told, waker::first) {
                break;
            }
        }
        // Said in the session's journal, so an app that wakes the server
        // with no X11 window to show for it is found at once.
        let apps = waker::waiting(&plan.listen);
        if apps.is_empty() {
            say("woken by an app this session cannot see");
        }
        for app in apps {
            say(&format!("woken by {app}"));
        }
    }

    // The settings' socket first, then the mark off: from here
    // nova-hyprland-x11-scale talks to X through the socket. Without one it
    // talks to X as any app does, once the apps are let in.
    let settings = match UnixListener::bind(socket) {
        Ok(listener) => Some(OwnedFd::from(listener)),
        Err(error) => {
            say(&format!(
                "no socket for the settings at {} ({error}); they come once the apps are let in",
                socket.display()
            ));
            let _ = fs::remove_file(socket);
            None
        }
    };
    let _ = fs::remove_file(waiting);
    let Ok((ready_read, ready_write)) = io::pipe() else {
        fall_back(&arguments, &marks)
    };
    let ready_write = OwnedFd::from(ready_write);

    // The helper is nobody's child once its parent has gone, so it leaves no
    // zombie under Xwayland: a child that ends at once, and its child.
    let child = unsafe { fork() };
    if child == 0 {
        if unsafe { fork() } != 0 {
            unsafe { _exit(0) };
        }
        // Not its to hold: Xwayland's sockets, the window manager's and the
        // Wayland connection; and Hyprland's ready pipe is its own, not what
        // it runs (the settings pass, xrdb, systemctl).
        for fd in plan
            .listen
            .iter()
            .copied()
            .chain([plan.manager])
            .chain(compositor)
        {
            unsafe { close(fd) };
        }
        unsafe { fcntl(plan.ready, F_SETFD, FD_CLOEXEC) };
        let has_socket = settings.is_some();
        drop(settings);
        drop(ready_write);
        unsafe { prctl(PR_SET_PDEATHSIG, 0, 0, 0, 0) };
        let to = unsafe { fs::File::from_raw_fd(plan.ready) };
        let code = match settle_settings(
            fs::File::from(OwnedFd::from(ready_read)),
            to,
            has_socket.then_some(socket.as_path()),
        ) {
            Ok(()) => 0,
            Err(error) => {
                say(&error.to_string());
                1
            }
        };
        unsafe { _exit(code) };
    }
    if child < 0 {
        say("could not fork the settings helper");
        fall_back(&arguments, &marks);
    }
    let mut status = 0;
    unsafe { waitpid(child, &mut status, 0) };
    drop(ready_read);
    // The helper alone holds Hyprland's end now: a start that fails closes it.
    unsafe { close(plan.ready) };
    // Xwayland inherits the ones it was not given by Hyprland.
    let (ready, settings) = (
        ready_write.into_raw_fd(),
        settings.map(IntoRawFd::into_raw_fd),
    );
    for fd in [Some(ready), settings].into_iter().flatten() {
        unsafe { fcntl(fd, F_SETFD, 0) };
    }
    unsafe { prctl(PR_SET_PDEATHSIG, 0, 0, 0, 0) };
    become_xwayland(&plan.arguments(&arguments, ready, settings));
}

#[cfg(test)]
mod tests {
    use super::*;

    fn arguments(text: &str) -> Vec<OsString> {
        text.split_whitespace().map(OsString::from).collect()
    }

    #[test]
    fn a_connection_in_a_queue_is_never_slept_on_whatever_the_kernel_lists() {
        use std::os::linux::net::SocketAddrExt;
        use std::os::unix::net::{SocketAddr, UnixStream};
        let name = format!("nova-xwayland-queue-{}", process::id());
        let address = SocketAddr::from_abstract_name(name).unwrap();
        let listener = UnixListener::bind_addr(&address).unwrap();
        let listen = [listener.as_raw_fd()];
        let mut told = Vec::new();
        // Nothing waits: sleep on, and nothing is asked.
        assert!(turn_away_gpu_processes(&listen, &mut told, |_| {
            panic!("asked of an empty queue")
        }));
        // Something waits that the kernel lists as nothing, or that nobody
        // can name: the X server starts, and the connection is left for it.
        let _app = UnixStream::connect_addr(&address).unwrap();
        assert!(!turn_away_gpu_processes(&listen, &mut told, |_| {
            waker::First::Nobody
        }));
        assert!(!turn_away_gpu_processes(&listen, &mut told, |_| {
            waker::First::Unknown
        }));
        assert!(waits(listener.as_raw_fd()));
        assert!(told.is_empty());
    }

    #[test]
    fn hyprlands_command_line_is_a_plan() {
        let given = arguments(":1 -rootless -core -listenfd 41 -listenfd 42 -displayfd 47 -wm 46");
        let plan = Plan::from_arguments(&given).expect("a plan");
        assert_eq!(
            plan,
            Plan {
                display: "1".into(),
                listen: vec![41, 42],
                ready: 47,
                ready_argument: 8,
                manager: 46
            }
        );
        let rewritten = plan.arguments(&given, 50, Some(51));
        assert_eq!(rewritten, arguments(":1 -rootless -core -listenfd 41 -listenfd 42 -displayfd 50 -wm 46 -noreset -initfd 51"));
        // Said once, by whoever said it.
        let given = arguments(":1 -rootless -noreset -listenfd 41 -displayfd 47 -wm 46");
        let plan = Plan::from_arguments(&given).expect("a plan");
        assert_eq!(
            plan.arguments(&given, 50, Some(51)),
            arguments(":1 -rootless -noreset -listenfd 41 -displayfd 50 -wm 46 -initfd 51")
        );
        // No socket for the settings: none named.
        assert_eq!(
            plan.arguments(&given, 50, None),
            arguments(":1 -rootless -noreset -listenfd 41 -displayfd 50 -wm 46")
        );
    }

    #[test]
    fn any_x_servers_display_is_its_first_colon_number() {
        assert_eq!(display_of(&arguments(":7 -rootless")), Some("7".into()));
        assert_eq!(
            display_of(&arguments("-rootless :12 :13")),
            Some("12".into())
        );
        // gamescope's picks one with -displayfd and names none.
        assert_eq!(display_of(&arguments("-rootless -displayfd 5")), None);
        assert_eq!(display_of(&arguments(":x")), None);
    }

    #[test]
    fn a_command_line_without_the_sockets_a_manager_and_a_ready_word_is_left_alone() {
        // By hand, or a test: nothing to wait on.
        assert_eq!(Plan::from_arguments(&arguments(":7")), None);
        assert_eq!(Plan::from_arguments(&arguments("-version")), None);
        // No window manager to hold the apps back for.
        assert_eq!(
            Plan::from_arguments(&arguments(":1 -rootless -listenfd 41 -displayfd 47")),
            None
        );
        // Nobody to tell.
        assert_eq!(
            Plan::from_arguments(&arguments(":1 -rootless -listenfd 41 -wm 46")),
            None
        );
        // A compositor with a settings pass of its own (GNOME's).
        assert_eq!(
            Plan::from_arguments(&arguments(
                ":1 -rootless -listenfd 41 -displayfd 47 -wm 46 -initfd 9"
            )),
            None
        );
        // Not descriptors: the standard ones, or words.
        assert_eq!(
            Plan::from_arguments(&arguments(":1 -listenfd 1 -displayfd 47 -wm 46")),
            None
        );
        assert_eq!(
            Plan::from_arguments(&arguments(":1 -listenfd x -displayfd 47 -wm 46")),
            None
        );
        assert_eq!(
            Plan::from_arguments(&arguments(":one -listenfd 41 -displayfd 47 -wm 46")),
            None
        );
    }
}
