//! A decoder run on a picture from outside, in nova-sandboxed.
//!
//! The backgrounds folder holds what was put there, downloads among them,
//! and the picker makes a thumbnail of each one before any is chosen. libvips
//! reads every format it knows, so it runs where it sees that one file and a
//! folder of its own to write in, and nothing else of the account's, nor the
//! network (src/cli/bin/nova-sandboxed). Without the sandbox it does not run:
//! no thumbnail, rather than one made outside.
//!
//! A picture may also take a decoder forever, or gigabytes (an SVG whose
//! filter or pattern is huge): each runs for TIME at most and maps MEMORY at
//! most, as Commons/picture-copy.sh holds the shell's, and is killed with
//! all it started past that. `bg list --thumbnails`, which Settings and the
//! shell's background run, then ends, the picture without a thumbnail.

use std::env;
use std::ffi::{OsStr, OsString};
use std::io;
use std::os::unix::process::CommandExt;
use std::path::{self, Path, PathBuf};
use std::process::{Command, ExitStatus, Stdio};
use std::thread;
use std::time::{Duration, Instant};

extern "C" {
    fn geteuid() -> u32;
    fn setrlimit(resource: i32, limit: *const Limit) -> i32;
    fn kill(pid: i32, signal: i32) -> i32;
}

/// A decoder's time: a wallpaper of 50 megapixels takes vips a second or
/// two on one thread.
const TIME: Duration = Duration::from_secs(10);
/// The memory it may map (its address space), libraries and all: vips
/// streams a picture through in far less.
const MEMORY: u64 = 2 << 30;

#[repr(C)]
struct Limit {
    soft: u64,
    hard: u64,
}
const RLIMIT_CORE: i32 = 4;
const RLIMIT_AS: i32 = 9;
const SIGKILL: i32 = 9;

/// The helper: Nova's, or a test's (NOVA_SANDBOXED, never read as root).
fn helper() -> PathBuf {
    // SAFETY: geteuid has no preconditions and cannot fail.
    let root = unsafe { geteuid() } == 0;
    env::var_os("NOVA_SANDBOXED")
        .filter(|v| !v.is_empty() && !root)
        .map(PathBuf::from)
        .unwrap_or_else(|| PathBuf::from("/usr/lib/nova/bin/nova-sandboxed"))
}

/// A decoder to run: its arguments given, then status().
pub struct Decoder {
    command: Command,
    time: Duration,
}

/// `program` (given its arguments next), run on `file` with `folder` the one
/// place it may write; `vars` are set for it, the sandbox starting with none.
/// It reads nothing from its standard input and says nothing.
pub fn decoder(program: &str, file: &Path, folder: &Path, vars: &[(&str, &str)]) -> Decoder {
    let absolute = |p: &Path| path::absolute(p).unwrap_or_else(|_| p.to_path_buf());
    let mut command = Command::new(helper());
    command.arg(absolute(file)).arg(absolute(folder)).arg("env");
    for (name, value) in vars {
        let mut pair = OsString::from(name);
        pair.push("=");
        pair.push(value);
        command.arg(pair);
    }
    command.arg(program);
    Decoder::new(command, TIME)
}

impl Decoder {
    fn new(mut command: Command, time: Duration) -> Decoder {
        command
            .stdin(Stdio::null())
            .stdout(Stdio::null())
            .stderr(Stdio::null())
            // A group of its own, all of it killed at its time.
            .process_group(0);
        // SAFETY: setrlimit is async-signal-safe, and touches nothing of
        // the parent's.
        unsafe {
            command.pre_exec(|| {
                for (resource, most) in [(RLIMIT_AS, MEMORY), (RLIMIT_CORE, 0)] {
                    let limit = Limit {
                        soft: most,
                        hard: most,
                    };
                    if setrlimit(resource, &limit) != 0 {
                        return Err(io::Error::last_os_error());
                    }
                }
                Ok(())
            });
        }
        Decoder { command, time }
    }

    pub fn arg(&mut self, arg: impl AsRef<OsStr>) -> &mut Decoder {
        self.command.arg(arg);
        self
    }

    pub fn args<I, S>(&mut self, args: I) -> &mut Decoder
    where
        I: IntoIterator<Item = S>,
        S: AsRef<OsStr>,
    {
        self.command.args(args);
        self
    }

    /// Runs it to its end, or until its time is up: then it is killed, with
    /// everything it started in its group (bubblewrap's sandbox ends with
    /// it), and ends as killed, never as a success.
    pub fn status(&mut self) -> io::Result<ExitStatus> {
        let mut child = self.command.spawn()?;
        let started = Instant::now();
        let mut pause = Duration::from_millis(1);
        loop {
            if let Some(status) = child.try_wait()? {
                return Ok(status);
            }
            if started.elapsed() >= self.time {
                if let Ok(group) = i32::try_from(child.id()) {
                    // SAFETY: a plain call; the group is the child's own.
                    unsafe { kill(-group, SIGKILL) };
                }
                let _ = child.kill();
                return child.wait();
            }
            thread::sleep(pause);
            pause = (pause * 2).min(Duration::from_millis(20));
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn shell(script: &str, time: Duration) -> Decoder {
        let mut command = Command::new("/bin/sh");
        command.args(["-c", script]);
        Decoder::new(command, time)
    }

    #[test]
    fn a_decoder_that_never_ends_is_killed_at_its_time_with_what_it_started() {
        let pids = std::env::temp_dir().join(format!("nova-decoder-test.{}", std::process::id()));
        let started = Instant::now();
        let status = shell(
            &format!("sleep 600 & echo $! >'{}'; exec sleep 600", pids.display()),
            Duration::from_millis(300),
        )
        .status()
        .unwrap();
        assert!(!status.success());
        assert!(started.elapsed() < Duration::from_secs(5));
        let left = std::fs::read_to_string(&pids).unwrap();
        let _ = std::fs::remove_file(&pids);
        // Killed and, its parent gone, reaped: no longer there, or a zombie
        // init has yet to reap. A SIGKILL takes effect when the process is
        // next scheduled, so on a busy machine (CI) it can still read as
        // running for a moment: give it up to 2 s, far below its 600.
        let dead = |state: &str| {
            state.is_empty() || state.split(") ").nth(1).is_some_and(|s| s.starts_with('Z'))
        };
        let stat = format!("/proc/{}/stat", left.trim());
        let waited = Instant::now();
        let mut state = std::fs::read_to_string(&stat).unwrap_or_default();
        while !dead(&state) && waited.elapsed() < Duration::from_secs(2) {
            thread::sleep(Duration::from_millis(10));
            state = std::fs::read_to_string(&stat).unwrap_or_default();
        }
        assert!(dead(&state), "{state}");
    }

    #[test]
    fn a_decoder_maps_two_gib_at_most_and_dumps_no_core() {
        let out = std::env::temp_dir().join(format!("nova-decoder-limits.{}", std::process::id()));
        let status = shell(
            &format!("ulimit -v >'{0}'; ulimit -c >>'{0}'", out.display()),
            TIME,
        )
        .status()
        .unwrap();
        assert!(status.success());
        let said = std::fs::read_to_string(&out).unwrap();
        let _ = std::fs::remove_file(&out);
        assert_eq!(said, format!("{}\n0\n", MEMORY / 1024));
    }
}
