// nova-sessiond: what the session watches for as long as it runs, in one small
// process. Each duty is a thread, asleep in poll() until D-Bus, the journal,
// Hyprland or a file has something for it, so that at rest nothing here runs
// (tests/quiet.rs):
//
//   idle-inhibitors    org.freedesktop.ScreenSaver, for the apps that keep the screen on
//   sleep-lock         the lock before sleep, the lid and the power button, logind's Lock
//   clock-watch        the shell told of a wake, a clock that was set, a new time zone
//   crash-watch        "… quit unexpectedly", with Reopen, for an app a crash took away
//   display-watch      the panel and the X11 scale, as displays come and go
//   automount          removable drives mounted, while somebody has unlocked
//   bluetooth-pairing  the questions of a pairing, on the shell's card
//   network-password   a network that connects by itself and lacks its password
//   printing           a printer out of paper, a held job's password, while jobs are queued
//   keyring-prompts    the keyring's, gpg's and ssh's questions, on the card
//   file-chooser       the desktop portal: files to open and save, Set as wallpaper, Inhibit
//   screen-sharing     the desktop portal's ScreenCast: who asks, what is shared, and its end
//   camera-watch       which apps hold a camera, for the shell's privacy indicator
//   sound-watch        PipeWire and WirePlumber, started again once systemd gave them up
//
// A duty that fails says why and starts again after a pause, longer each time
// in a row; the others go on. nova-sessiond.service runs it.

mod apps;
mod automount;
mod bluetooth;
mod camera;
mod clock;
mod common;
mod crash;
mod displays;
mod download;
mod exchange;
// What an app is called by its file's name, as the menu has it.
#[path = "../../../shell/app-library/src/file_name.rs"]
mod file_name;
mod filechooser;
mod hypr;
mod idle;
mod inhibit;
mod keyring;
// What nova-theme takes for a picture, and which characters show as
// themselves: its own file, so that the two agree.
#[path = "../../../theme/src/kind.rs"]
mod kind;
mod network;
mod printing;
mod prompt;
mod screencast;
mod share;
mod sleep;
mod sound;
#[cfg(test)]
mod testing;
mod wallpaper;

use std::ffi::c_int;
use std::thread;
use std::time::{Duration, Instant};

use common::{Backoff, Context};

#[global_allocator]
static MEMORY: common::Emptied = common::Emptied;

type Duty = fn(&Context) -> Result<(), String>;

const DUTIES: [(&str, Duty); 14] = [
    (idle::DUTY, idle::run),
    (sleep::DUTY, sleep::run),
    (clock::DUTY, clock::run),
    (crash::DUTY, crash::run),
    (displays::DUTY, displays::run),
    (automount::DUTY, automount::run),
    (bluetooth::DUTY, bluetooth::run),
    (network::DUTY, network::run),
    (printing::DUTY, printing::run),
    (keyring::DUTY, keyring::run),
    (filechooser::DUTY, filechooser::run),
    (screencast::DUTY, screencast::run),
    (camera::DUTY, camera::run),
    (sound::DUTY, sound::run),
];

/// Runs a duty again after each failure: 2 s after the first in a row, up to
/// a minute; a duty that ran for a minute before it failed starts over at 2 s.
fn supervise(name: &'static str, duty: Duty, ctx: Context) {
    let mut backoff = Backoff::new(Duration::from_secs(2), Duration::from_secs(60));
    loop {
        let started = Instant::now();
        match duty(&ctx) {
            Ok(()) => return,
            Err(e) => say!(name, "{e}"),
        }
        if started.elapsed() > Duration::from_secs(60) {
            backoff = Backoff::new(Duration::from_secs(2), Duration::from_secs(60));
        }
        thread::sleep(backoff.pause());
    }
}

// The signals that stop the daemon, waited for on the main thread: blocked in
// every thread (the duties inherit the mask), and taken with sigwait.
#[repr(C)]
struct SigSet([u64; 16]);

extern "C" {
    fn sigemptyset(set: *mut SigSet) -> c_int;
    fn sigaddset(set: *mut SigSet, signal: c_int) -> c_int;
    fn pthread_sigmask(how: c_int, set: *const SigSet, old: *mut SigSet) -> c_int;
    fn sigwait(set: *const SigSet, signal: *mut c_int) -> c_int;
}
const SIG_BLOCK: c_int = 0;
const SIGINT: c_int = 2;
const SIGTERM: c_int = 15;

fn main() {
    common::keep_memory_private();
    // The same program is the screen-sharing portal's picker, the file picker
    // of Nova's own programs and what a downloaded app opens with, under other
    // names: the card's code once.
    let called = std::env::args_os()
        .next()
        .map(std::path::PathBuf::from)
        .and_then(|p| p.file_name().map(|n| n.to_string_lossy().into_owned()));
    match called.as_deref() {
        Some("nova-share-picker") => std::process::exit(share::main()),
        Some("nova-file-picker") => std::process::exit(filechooser::main()),
        Some("nova-open-download") => std::process::exit(download::main()),
        _ => {}
    }
    let ctx = match Context::from_env() {
        Ok(ctx) => ctx,
        Err(e) => {
            eprintln!("nova-sessiond: {e}");
            std::process::exit(1);
        }
    };
    let mut stopping = SigSet([0; 16]);
    // SAFETY: a sigset_t-sized buffer, filled and used by the C library only.
    unsafe {
        sigemptyset(&mut stopping);
        sigaddset(&mut stopping, SIGTERM);
        sigaddset(&mut stopping, SIGINT);
        pthread_sigmask(SIG_BLOCK, &stopping, std::ptr::null_mut());
    }
    for (name, duty) in DUTIES {
        let ctx = ctx.clone();
        // Small stacks: the duties hold little, and a thread's stack is its own memory.
        let started = thread::Builder::new()
            .name(name.into())
            .stack_size(256 * 1024)
            .spawn(move || supervise(name, duty, ctx));
        if let Err(e) = started {
            say!(name, "could not start: {e}");
        }
    }
    let mut signal = 0;
    // SAFETY: the set made above and a valid pointer.
    unsafe { sigwait(&stopping, &mut signal) };
    // Stopped, it holds the screen awake for nobody: the shell counts idle
    // time again, and says no app holds a camera. logind's inhibitor goes
    // with the process.
    idle::clean_up(&ctx);
    camera::clean_up(&ctx);
    std::process::exit(0);
}
