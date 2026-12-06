//! nova-picture-copy: the shell's one copy of a picture another program
//! names, so that Qt never opens the file itself (Commons/Pictures.qml).
//!
//! The program names the picture: an MPRIS player's cover, a tray icon's, a
//! notification's, a file copied, a file a picker or Quick Look shows. Qt
//! would load it as it is, and it may be a pipe or a device, which Qt,
//! opening it, waits on for good (the shell's picture loading, or its whole
//! main thread through Quickshell's icon provider), a file another program
//! holds a lease on, or an SVG that names such a file. copy.rs says how a
//! copy is made, web.rs how a cover is fetched, header.rs how a picture is
//! told by its first bytes. It was Commons/picture-copy.sh, which ran
//! Python twice for a picture kept by its size; this does the same in one
//! process, a picture or a batch of them in milliseconds.
//!
//! Its jobs, each answered "ok" or "no" on a line of its own, in order:
//!
//!   file <from> <to>             the picture file <from>
//!   thumb <px> <from> <to>       a thumbnail of the file <from> for <px> a
//!                                side, 64 MiB at most (a picker's, Quick
//!                                Look's)
//!   web <url> <to>               the picture at the https address <url>
//!   icon <dirs> <name> <to>      the icon <name> an app keeps outside an
//!                                icon theme (a tray icon's IconThemePath,
//!                                folders with : between)
//!   room <px>                    the next job's picture is for a room <px>
//!                                a side, 1 to 4096 (says nothing)
//!   clear <dir>                  <dir> made, the user's alone, and emptied
//!                                (a shell's first run; says nothing)
//!   drop <file>                  a copy no longer kept (says nothing)
//!
//! A job missing its words ends the run (2), as does one it does not know.

#[path = "../../../theme/src/sandbox.rs"]
mod sandbox;
// The flags of open(2), as nova-theme has them: the one table of them.
#[path = "../../../theme/src/sys.rs"]
#[allow(dead_code)]
mod sys;

mod copy;
mod header;
mod web;

use std::ffi::OsString;
use std::io::{self, Write};
use std::process::ExitCode;
use std::sync::atomic::{AtomicU64, Ordering};

const USAGE: &str = "\
Usage: nova-picture-copy <job>...

  file <from> <to>          copy the picture file <from> to <to>
  thumb <px> <from> <to>    a thumbnail of <from> for <px> a side, at <to>
  web <url> <to>            fetch the picture at the https address <url>
  icon <dirs> <name> <to>   copy the icon <name> from the folders <dirs> (: between)
  room <px>                 the next job's picture is for a room <px> a side
  clear <dir>               make <dir>, the user's alone, and empty it
  drop <file>               remove a copy no longer kept

Each file, thumb, web and icon job says ok or no on a line of its own.
";

/// The address space this program reads and checks pictures in (a GIF is
/// read whole, a thumbnail's 64 MiB at most): one that would take more is
/// refused rather than take gigabytes. Its decoders have theirs (copy.rs),
/// and curl and busctl the one it started with (FIRST_MEMORY).
const OWN_MEMORY: u64 = 256 << 20;

/// The address space this program started with, its soft limit.
pub static FIRST_MEMORY: AtomicU64 = AtomicU64::new(u64::MAX);

#[repr(C)]
struct Limit {
    soft: u64,
    hard: u64,
}
const RLIMIT_CORE: i32 = 4;
const RLIMIT_AS: i32 = 9;

extern "C" {
    fn umask(mask: u32) -> u32;
    fn getrlimit(resource: i32, limit: *mut Limit) -> i32;
    fn setrlimit(resource: i32, limit: *const Limit) -> i32;
}

/// The address space's soft limit set to <soft> (no more than its hard
/// one). Async-signal-safe: a child's too, before it runs (web.rs).
pub fn memory(soft: u64) -> io::Result<()> {
    let mut limit = Limit { soft: 0, hard: 0 };
    // SAFETY: a struct of the size the call writes.
    if unsafe { getrlimit(RLIMIT_AS, &mut limit) } != 0 {
        return Err(io::Error::last_os_error());
    }
    limit.soft = soft.min(limit.hard);
    // SAFETY: as above.
    if unsafe { setrlimit(RLIMIT_AS, &limit) } != 0 {
        return Err(io::Error::last_os_error());
    }
    Ok(())
}

/// What is read and written made the user's alone (umask 077), its own
/// memory capped and no core dump of it: a picture it read could be any
/// file the user can read, a key through a link.
fn hold() {
    // SAFETY: plain calls; the structs are of the size they read and write.
    unsafe {
        umask(0o077);
        let mut limit = Limit { soft: 0, hard: 0 };
        if getrlimit(RLIMIT_AS, &mut limit) == 0 {
            FIRST_MEMORY.store(limit.soft, Ordering::Relaxed);
        }
        let none = Limit { soft: 0, hard: 0 };
        setrlimit(RLIMIT_CORE, &none);
    }
    let _ = memory(OWN_MEMORY);
}

fn main() -> ExitCode {
    let args: Vec<OsString> = std::env::args_os().skip(1).collect();
    if args.is_empty() {
        eprint!("{USAGE}");
        return ExitCode::from(2);
    }
    if args[0] == "--help" || args[0] == "-h" {
        print!("{USAGE}");
        return ExitCode::SUCCESS;
    }
    hold();
    let mut out = io::stdout().lock();
    let mut say = |ok: bool| {
        let _ = writeln!(out, "{}", if ok { "ok" } else { "no" });
        let _ = out.flush();
    };
    // The room the next job's picture is for, as given.
    let mut room: Option<&OsString> = None;
    let mut at = 0;
    while at < args.len() {
        let words = |n: usize| (at + n <= args.len()).then(|| &args[at + 1..at + n]);
        let job = args[at].to_string_lossy();
        let n = match job.as_ref() {
            "room" | "clear" | "drop" => 2,
            "file" | "web" => 3,
            "thumb" | "icon" => 4,
            _ => {
                eprintln!("nova-picture-copy: no job named {job}");
                return ExitCode::from(2);
            }
        };
        let Some(w) = words(n) else {
            return ExitCode::from(2);
        };
        let given = room.take().map(|r| r.as_os_str());
        match job.as_ref() {
            "room" => room = Some(&w[0]),
            "file" => say(copy::file(&w[0], &w[1], given)),
            "thumb" => say(copy::thumb(&w[0], &w[1], &w[2])),
            "web" => say(web::fetch(&w[0], &w[1], given)),
            "icon" => say(copy::icon(&w[0], &w[1], &w[2], given)),
            "clear" => copy::clear(&w[0]),
            _ => {
                let _ = std::fs::remove_file(&w[0]);
            }
        }
        at += n;
    }
    ExitCode::SUCCESS
}
