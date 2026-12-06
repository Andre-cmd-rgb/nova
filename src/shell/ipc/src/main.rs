//! nova-shell: calls a function of the running shell over its IPC, the
//! shell's own (target shell) or a plugin's. Scripts, keys, the shell's
//! own processes and nova-session-guard's wait for the lock run it, many
//! times a minute.
//!
//! It was a script that ran `qs ipc call`, under timeout: three programs,
//! the last a Quickshell that loads Qt to send one short message. This
//! sends it itself, to the socket Quickshell listens on (quickshell.rs),
//! and words what comes back as the script did, with the same arguments,
//! output and exit status, and the same time limit (NOVA_SHELL_IPC_TIMEOUT,
//! 2s by default, as timeout(1) reads it).
//!
//! What it does not know how to read before it sends anything (another
//! Quickshell's files, two shells to choose from, a time limit written
//! another way, a word qs would read otherwise) it leaves to `qs ipc` as the
//! script ran it: the same words, from the same qs. So does a shell that
//! closes the connection without a word, which is what Quickshell does with
//! a command it does not have: the function was not run. And so does an
//! answer that the arguments did not fit (ArgParseFailed), which qs words
//! with the function's definition: it was not run either. An answer it
//! cannot read once the call is sent is never sent again: the function may
//! have run, and a toggle sent twice undoes itself. NOVA_SHELL_IPC_CLIENT=qs
//! always asks qs, for the tests that compare the two.

mod md5;
mod quickshell;

use std::env;
use std::ffi::{OsStr, OsString};
use std::io::{Read, Write};
use std::os::unix::ffi::OsStrExt;
use std::os::unix::fs::MetadataExt;
use std::os::unix::net::UnixStream;
use std::os::unix::process::ExitStatusExt;
use std::path::{Path, PathBuf};
use std::process::{self, Command, Stdio};
use std::sync::atomic::{AtomicBool, Ordering};
use std::thread;
use std::time::Duration;

use quickshell::{Answer, Lookup};

extern "C" {
    fn getuid() -> u32;
    fn signal(signum: i32, handler: usize) -> usize;
}

const SIGPIPE: i32 = 13;
const SIG_DFL: usize = 0;

const USAGE: &str = "\
Usage: nova-shell [-q] <target> <method> [args...]

Calls a function of the running shell over its IPC: the shell's own (target
shell) or a plugin's. It does not start the shell.

  -q  Print nothing and exit 0 whatever happens: for a caller that only
      nudges the shell, and does not mind if it is not there.

For example:
  nova-shell shell ping
  nova-shell shell listPlugins
  nova-shell shell toggle nova.menu '{\"menu\":\"root\"}'
  nova-shell -q nova.indicators refresh
";

/// How a call went, worded by finish().
enum Outcome {
    /// What was printed, as the script read it: `$(qs …)`.
    Reply(Vec<u8>),
    NotRunning,
    NotResponding,
    /// A call that was sent, with an answer that could not be read.
    Unreadable,
}

/// Set by whichever of the call and the time limit ends first.
static ENDED: AtomicBool = AtomicBool::new(false);

fn main() {
    let mut args: Vec<OsString> = env::args_os().skip(1).collect();
    let quiet = args.first().is_some_and(|arg| arg == "-q");
    if quiet {
        args.remove(0);
    }
    if args
        .first()
        .is_none_or(|arg| arg == "-h" || arg == "--help")
    {
        print!("{USAGE}");
        process::exit(0);
    }
    if args.len() < 2 {
        // Words it does not take: status 2, and quiet under -q too.
        if quiet {
            process::exit(0);
        }
        eprintln!("Usage: nova-shell <target> <method> [args...]");
        process::exit(2);
    }
    let mut config = env::var_os("NOVA_PATH")
        .filter(|path| !path.is_empty())
        .unwrap_or_else(|| "/usr/share/nova".into());
    config.push("/shell");
    let mut config_file = config.clone();
    config_file.push("/shell.qml");
    if !Path::new(&config_file).is_file() {
        let mut message = b"the shell's config is not there: ".to_vec();
        message.extend_from_slice(config_file.as_bytes());
        die(quiet, &message);
    }

    // qs finds the shell by its Wayland display. Run from outside the
    // session (over ssh, from a TTY: nova-restart-shell, and the migrations
    // it runs), there is none: it is the compositor's newest socket.
    let display = env::var_os("WAYLAND_DISPLAY")
        .filter(|name| !name.is_empty())
        .or_else(newest_display);

    // A menu summoned or toggled without a payload gets an empty one.
    if args.len() == 3 && args[0] == "shell" && (args[1] == "summon" || args[1] == "toggle") {
        args.push("{}".into());
    }

    let limit = env::var_os("NOVA_SHELL_IPC_TIMEOUT")
        .filter(|value| !value.is_empty())
        .unwrap_or_else(|| "2s".into());
    let fast = env::var_os("NOVA_SHELL_IPC_CLIENT").is_none_or(|client| client != "qs");
    let direct = if fast {
        direct(&config_file, display.as_deref(), &limit, &args, quiet)
    } else {
        None
    };
    // The time limit ended it first. Left to qs, it is timeout(1)'s from here.
    if ENDED.swap(true, Ordering::SeqCst) {
        park();
    }
    let outcome = direct.unwrap_or_else(|| via_qs(&config, display.as_deref(), &limit, &args));
    finish(quiet, outcome);
}

/// The call made here, or None for one left to qs.
fn direct(
    config_file: &OsStr,
    display: Option<&OsStr>,
    limit: &OsStr,
    args: &[OsString],
    quiet: bool,
) -> Option<Outcome> {
    let limit = seconds(limit.to_str()?)?;
    // What qs reads as a word of its own, or as none.
    let words: Vec<String> = args
        .iter()
        .map(|arg| arg.to_str().map(str::to_owned))
        .collect::<Option<_>>()?;
    if words.iter().any(|word| word.is_empty() || word == "--") {
        return None;
    }
    // The config file's whole path, as QFileInfo::absoluteFilePath() writes it.
    let config = absolute(config_file.to_str()?)?;
    let display = match display {
        Some(name) => format!("wayland/{}", name.to_str()?),
        None => match env::var("DISPLAY") {
            Ok(name) if !name.is_empty() => format!("x11/{name}"),
            Ok(_) | Err(env::VarError::NotPresent) => "unk".to_owned(),
            Err(env::VarError::NotUnicode(_)) => return None,
        },
    };
    let runtime = runtime_dir();

    if !limit.is_zero() {
        thread::spawn(move || {
            thread::sleep(limit);
            if !ENDED.swap(true, Ordering::SeqCst) {
                finish(quiet, Outcome::NotResponding);
            }
        });
    }

    let socket = match quickshell::find(&runtime, &config, &display) {
        Lookup::Socket(socket) => socket,
        Lookup::NotRunning => return Some(Outcome::NotRunning),
        Lookup::Unknown => return None,
    };
    let Ok(mut stream) = UnixStream::connect(&socket) else {
        return Some(Outcome::NotRunning);
    };
    if stream
        .write_all(&quickshell::call(&words[0], &words[1], &words[2..]))
        .is_err()
    {
        // Closed before it had the whole command: nothing was run.
        return None;
    }
    let mut answer = Vec::new();
    let mut chunk = [0u8; 4096];
    loop {
        match stream.read(&mut chunk) {
            Ok(0) | Err(_) if answer.is_empty() => return None,
            Ok(0) | Err(_) => return Some(Outcome::Unreadable),
            Ok(count) => answer.extend_from_slice(&chunk[..count]),
        }
        let reply: &[u8] = match quickshell::answer(&answer) {
            Answer::Partial => continue,
            Answer::BadArguments => return None,
            Answer::Unknown => return Some(Outcome::Unreadable),
            Answer::NotReady => b"Not ready to accept queries yet.",
            Answer::NoTarget => b"Target not found.",
            Answer::NoFunction => b"Function not found.",
            Answer::Done(None) => b"",
            Answer::Done(Some(value)) => return Some(Outcome::Reply(captured(value.into_bytes()))),
        };
        return Some(Outcome::Reply(reply.to_vec()));
    }
}

/// The call as the script made it: qs, under timeout(1).
fn via_qs(config: &OsStr, display: Option<&OsStr>, limit: &OsStr, args: &[OsString]) -> Outcome {
    let mut qs = Command::new("timeout");
    qs.arg("--kill-after=1s")
        .arg(limit)
        .args(["qs", "ipc", "-n", "-p"])
        .arg(config)
        .args(["call", "--"])
        .args(args);
    qs.stdout(Stdio::piped()).stderr(Stdio::null());
    if let Some(display) = display {
        qs.env("WAYLAND_DISPLAY", display);
    }
    // A shell's status: 127 for a command it did not find, 128 and the
    // signal for one a signal ended.
    let (status, stdout) = match qs.output() {
        Ok(output) => (
            output
                .status
                .code()
                .unwrap_or_else(|| 128 + output.status.signal().unwrap_or(0)),
            output.stdout,
        ),
        Err(_) => (127, Vec::new()),
    };
    match status {
        0 => Outcome::Reply(captured(stdout)),
        124 | 137 => Outcome::NotResponding,
        _ => Outcome::NotRunning,
    }
}

/// What `$( )` makes of a program's output: no NUL bytes, no newlines at
/// the end.
fn captured(mut output: Vec<u8>) -> Vec<u8> {
    output.retain(|&byte| byte != 0);
    while output.last() == Some(&b'\n') {
        output.pop();
    }
    output
}

/// How it went, read from what qs printed. qs fails only when it reaches no
/// shell; a shell that refuses the call (no such target or function, the
/// wrong arguments) says so on stdout, with a 0. A shell still starting
/// answers "Not ready", with a 0 too: a ping would count it up, and the next
/// call take its answer for a result.
fn finish(quiet: bool, outcome: Outcome) -> ! {
    let reply = match outcome {
        Outcome::NotRunning => die(quiet, b"the shell is not running"),
        Outcome::NotResponding => die(quiet, b"the shell is not responding"),
        Outcome::Unreadable => die(quiet, b"the shell's answer could not be read"),
        Outcome::Reply(reply) => reply,
    };
    if reply == b"Target not found." || reply == b"Function not found." {
        die(quiet, &reply);
    }
    if reply.starts_with(b"Too few arguments provided")
        || reply.starts_with(b"Too many arguments provided")
    {
        die(quiet, &reply);
    }
    if reply.starts_with(b"Not ready to accept queries yet") {
        die(quiet, b"the shell is not ready");
    }
    if !quiet && !reply.is_empty() {
        // The script printed it with bash's echo, which takes a reply made
        // of -n, -e and -E alone for its options.
        let options =
            reply.len() > 1 && reply[0] == b'-' && reply[1..].iter().all(|b| b"neE".contains(b));
        let mut out = Vec::new();
        if !options {
            out.extend_from_slice(&reply);
        }
        if !(options && reply.contains(&b'n')) {
            out.push(b'\n');
        }
        // A reader that has gone ends it, as it would have ended the script.
        unsafe { signal(SIGPIPE, SIG_DFL) };
        let _ = std::io::stdout().write_all(&out);
    }
    process::exit(0)
}

fn die(quiet: bool, message: &[u8]) -> ! {
    if quiet {
        process::exit(0);
    }
    let mut line = b"nova-shell: ".to_vec();
    line.extend_from_slice(message);
    line.push(b'\n');
    let _ = std::io::stderr().write_all(&line);
    process::exit(1)
}

/// Waits for the other half to end the program.
fn park() -> ! {
    loop {
        thread::park();
    }
}

/// $XDG_RUNTIME_DIR, or the one systemd makes for this user.
fn runtime_dir() -> PathBuf {
    match env::var_os("XDG_RUNTIME_DIR").filter(|dir| !dir.is_empty()) {
        Some(dir) => dir.into(),
        None => format!("/run/user/{}", unsafe { getuid() }).into(),
    }
}

/// The newest wayland-<n> socket in the runtime folder: the name of the
/// first of the newest, in the order bash's glob lists them.
fn newest_display() -> Option<OsString> {
    let mut names: Vec<OsString> = std::fs::read_dir(runtime_dir())
        .ok()?
        .filter_map(|entry| entry.ok().map(|entry| entry.file_name()))
        .filter(|name| {
            name.as_bytes()
                .strip_prefix(b"wayland-")
                .is_some_and(|rest| rest.first().is_some_and(u8::is_ascii_digit))
        })
        .collect();
    names.sort();
    let mut newest: Option<(OsString, (i64, i64))> = None;
    for name in names {
        let Ok(meta) = std::fs::metadata(runtime_dir().join(&name)) else {
            continue;
        };
        if !std::os::unix::fs::FileTypeExt::is_socket(&meta.file_type()) {
            continue;
        }
        let time = (meta.mtime(), meta.mtime_nsec());
        if newest.as_ref().is_none_or(|(_, best)| time > *best) {
            newest = Some((name, time));
        }
    }
    newest.map(|(name, _)| name)
}

/// A whole path with nothing for Qt's cleanPath() to change but repeated
/// slashes; None for one with . or .. in it, which qs is left to read.
fn absolute(path: &str) -> Option<String> {
    let whole = if path.starts_with('/') {
        path.to_owned()
    } else {
        format!("{}/{path}", env::current_dir().ok()?.to_str()?)
    };
    let parts: Vec<&str> = whole.split('/').filter(|part| !part.is_empty()).collect();
    if parts.iter().any(|part| *part == "." || *part == "..") {
        return None;
    }
    Some(format!("/{}", parts.join("/")))
}

/// A time limit as timeout(1) reads it: a number, and s, m, h or d. Zero is
/// none. None for one written any other way, which timeout is left to read.
fn seconds(limit: &str) -> Option<Duration> {
    let (number, unit) = match limit.as_bytes().last()? {
        b's' => (&limit[..limit.len() - 1], 1.0),
        b'm' => (&limit[..limit.len() - 1], 60.0),
        b'h' => (&limit[..limit.len() - 1], 3600.0),
        b'd' => (&limit[..limit.len() - 1], 86400.0),
        _ => (limit, 1.0),
    };
    let (whole, fraction) = number.split_once('.').unwrap_or((number, ""));
    let digits = |part: &str| part.bytes().all(|b| b.is_ascii_digit());
    if whole.is_empty() && fraction.is_empty() || !digits(whole) || !digits(fraction) {
        return None;
    }
    let value: f64 = number.parse().ok()?;
    Some(Duration::try_from_secs_f64(value * unit).unwrap_or(Duration::MAX))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn time_limits_as_timeout_reads_them() {
        assert_eq!(seconds("2s"), Some(Duration::from_secs(2)));
        assert_eq!(seconds("0.2s"), Some(Duration::from_millis(200)));
        assert_eq!(seconds("3"), Some(Duration::from_secs(3)));
        assert_eq!(seconds("1m"), Some(Duration::from_secs(60)));
        assert_eq!(seconds(".5"), Some(Duration::from_millis(500)));
        assert_eq!(seconds("0"), Some(Duration::ZERO));
        for other in ["", "s", ".", "1e3", "-1", "1x", "inf", " 2s", "2ms"] {
            assert_eq!(seconds(other), None, "{other:?}");
        }
    }

    #[test]
    fn paths_as_qt_cleans_them() {
        assert_eq!(
            absolute("/usr/share/nova/shell/shell.qml").as_deref(),
            Some("/usr/share/nova/shell/shell.qml")
        );
        assert_eq!(
            absolute("/usr/share/nova//shell/shell.qml").as_deref(),
            Some("/usr/share/nova/shell/shell.qml")
        );
        assert_eq!(absolute("/usr/./share/shell.qml"), None);
        assert_eq!(absolute("/usr/share/../shell.qml"), None);
    }

    #[test]
    fn output_as_command_substitution_keeps_it() {
        assert_eq!(captured(b"ok\n\n".to_vec()), b"ok");
        assert_eq!(captured(b"a\0b\nc\n".to_vec()), b"ab\nc");
        assert_eq!(captured(b"\n".to_vec()), b"");
    }
}
