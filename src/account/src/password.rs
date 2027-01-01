// nova-password-change: Settings' Change password (PasswordSheet.qml). The
// three passwords come on stdin, each ended by a NUL: the current one, the
// new one and the new one again. One line of JSON goes out, {"ok", "error",
// "note"}, and the status is 0 once the password is changed.
//
// passwd changes the account's password, on a terminal of its own: PAM
// throws away what a pipe sends ahead of a prompt. The login keyring is
// changed with it from here, since no stock PAM file does and Nova edits no
// other package's. Nothing else is told a password, and every copy held here
// is wiped.
//
// The change is made by a second process of this program's. The shell kills
// what it started as Settings closes, which between the account's password
// and the keyring's would leave the two apart. Until passwd has its last
// answer the second ends with the first; from then on it finishes.
//
// NOVA_PASSWD names the passwd to run, for the tests.

use std::cmp::Reverse;
use std::env;
use std::ffi::{c_char, c_int, c_ulong, c_void};
use std::fs::File;
use std::io::{self, Read, Write};
use std::os::fd::{AsFd, AsRawFd, FromRawFd};
use std::os::unix::net::UnixStream;
use std::os::unix::process::CommandExt;
use std::path::PathBuf;
use std::process::{Command, ExitCode};
use std::time::{Duration, Instant};

#[repr(C)]
struct PollFd {
    fd: c_int,
    events: i16,
    revents: i16,
}

// The C library's calls that std has not.
extern "C" {
    fn openpty(
        ours: *mut c_int,
        theirs: *mut c_int,
        name: *mut c_char,
        settings: *const c_void,
        size: *const c_void,
    ) -> c_int;
    fn login_tty(terminal: c_int) -> c_int;
    fn close(fd: c_int) -> c_int;
    fn poll(fds: *mut PollFd, count: c_ulong, timeout: c_int) -> c_int;
    fn signal(signal: c_int, handler: usize) -> usize;
    fn prctl(option: c_int, ...) -> c_int;
    fn explicit_bzero(bytes: *mut c_void, count: usize);
}

const POLLIN: i16 = 1;
const SIGTERM: c_int = 15;
const SIG_IGN: usize = 1;
const PR_SET_PDEATHSIG: c_int = 1;
const PR_SET_DUMPABLE: c_int = 4;
const NO: c_ulong = 0;

const WORK: &str = "--work";
const LONGEST: usize = 1024;
const MISSING: &str = "Enter all three passwords.";
const DIFFERENT: &str = "The new passwords are not the same.";

/// Bytes wiped as they are let go. Their room is made once, since a Vec that
/// grows leaves a copy behind.
struct Secret(Vec<u8>);

impl Secret {
    fn with_room(room: usize) -> Secret {
        Secret(Vec::with_capacity(room))
    }
}

impl Drop for Secret {
    fn drop(&mut self) {
        // SAFETY: the vector's own room, all of it.
        unsafe { explicit_bzero(self.0.as_mut_ptr().cast(), self.0.capacity()) }
    }
}

/// The three passwords, a byte at a time: a buffered read would keep a copy.
fn read_passwords(mut from: impl Read) -> Result<[Secret; 3], String> {
    let mut passwords = [(); 3].map(|()| Secret::with_room(LONGEST));
    for password in &mut passwords {
        loop {
            let mut byte = [0];
            from.read_exact(&mut byte).map_err(|_| MISSING)?;
            match byte[0] {
                0 => break,
                1..=31 | 127 => return Err("A password cannot hold that character.".into()),
                _ if password.0.len() == LONGEST => return Err("That password is too long.".into()),
                byte => password.0.push(byte),
            }
        }
    }
    if passwords.iter().any(|password| password.0.is_empty()) {
        return Err(MISSING.into());
    }
    if passwords[1].0 != passwords[2].0 {
        return Err(DIFFERENT.into());
    }
    Ok(passwords)
}

#[derive(Debug, Clone, Copy, PartialEq)]
enum Prompt {
    Current,
    New,
    Repeat,
}

/// The first prompt for a password in what passwd <said>, as PAM's modules
/// word them, and where it ends.
fn prompt(said: &[u8]) -> Option<(Prompt, usize)> {
    const ASKED: &[u8] = b"password:";
    let said = said.to_ascii_lowercase();
    let holds = |line: &[u8], word: &str| line.windows(word.len()).any(|w| w == word.as_bytes());
    for at in 0..said.len() {
        if !said[at..].starts_with(ASKED) {
            continue;
        }
        let line = said[..at].rsplit(|b| matches!(b, b'\r' | b'\n')).next()?;
        // "Retype new password:" has both words.
        for (word, kind) in [
            ("retype", Prompt::Repeat),
            ("current", Prompt::Current),
            ("new", Prompt::New),
        ] {
            if holds(line, word) {
                return Some((kind, at + ASKED.len()));
            }
        }
    }
    None
}

/// Why it did not work, from the first thing passwd <said> that is no prompt,
/// with no password in it, should passwd say one back.
fn reason(said: &[u8], sent: usize, passwords: &[Secret; 3]) -> String {
    let said = String::from_utf8_lossy(said).replace('\r', "\n");
    let why = said
        .lines()
        .filter(|line| prompt(line.as_bytes()).is_none())
        .map(|line| line.trim().trim_start_matches("passwd:").trim_start())
        .map(|line| line.trim_start_matches("BAD PASSWORD:").trim())
        .find(|line| {
            !line.is_empty()
                && !line.starts_with("Changing password")
                && !line.ends_with("unchanged")
        });
    let Some(why) = why else {
        return "The password could not be changed. Try again.".into();
    };
    let lower = why.to_ascii_lowercase();
    let says = |word| lower.contains(word);
    if sent <= 1 && (says("authentication") || says("incorrect") || says("wrong")) {
        return "The current password is not right.".into();
    }
    if says("not match") {
        return DIFFERENT.into();
    }
    let mut longest: Vec<&Secret> = passwords.iter().collect();
    longest.sort_by_key(|password| Reverse(password.0.len()));
    let mut why = why.to_string();
    for password in longest {
        why = why.replace(&*String::from_utf8_lossy(&password.0), "[hidden]");
    }
    why.chars().take(160).collect()
}

/// A new terminal: our end of it and passwd's.
fn terminal() -> io::Result<(File, File)> {
    let (mut ours, mut theirs) = (-1, -1);
    let (name, none) = (std::ptr::null_mut(), std::ptr::null());
    // SAFETY: two valid out-pointers; no name, settings or size asked.
    if unsafe { openpty(&mut ours, &mut theirs, name, none, none) } < 0 {
        return Err(io::Error::last_os_error());
    }
    // SAFETY: both just made, and nobody else's.
    Ok(unsafe { (File::from_raw_fd(ours), File::from_raw_fd(theirs)) })
}

/// Whether <file> has something to read before <deadline>.
fn readable(file: &File, deadline: Instant) -> bool {
    let left = deadline.saturating_duration_since(Instant::now());
    let mut fd = PollFd {
        fd: file.as_raw_fd(),
        events: POLLIN,
        revents: 0,
    };
    // SAFETY: one pollfd, as said.
    unsafe { poll(&mut fd, 1, left.as_millis() as c_int) > 0 }
}

/// passwd, each of its prompts answered in turn.
fn change_account(passwords: &[Secret; 3]) -> Result<(), String> {
    let cannot = |_| "Could not start the password change.".to_string();
    let (mut ours, theirs) = terminal().map_err(cannot)?;
    // By its path: a passwd earlier in PATH (~/.local/bin) would be handed
    // the current password.
    let program = env::var_os("NOVA_PASSWD");
    let mut passwd = Command::new(program.unwrap_or("/usr/bin/passwd".into()));
    passwd.env("LC_ALL", "C");
    let (our_end, their_end) = (ours.as_raw_fd(), theirs.as_raw_fd());
    // passwd holding our end too would not end with this process, as it does
    // when Settings cancels: its terminal hangs up.
    // SAFETY: system calls alone, on descriptors open until spawn is done.
    unsafe {
        passwd.pre_exec(move || {
            close(our_end);
            match login_tty(their_end) {
                0 => Ok(()),
                _ => Err(io::Error::last_os_error()),
            }
        });
    }
    let mut passwd = passwd.spawn().map_err(cannot)?;
    drop(theirs);

    let (mut said, mut looked, mut sent) = (Vec::new(), 0, 0);
    let deadline = Instant::now() + Duration::from_secs(45);
    let ended = 'talk: loop {
        if said.len() > 16384 || !readable(&ours, deadline) {
            break false;
        }
        let mut chunk = [0; 4096];
        // An error is passwd's end closed, after the last thing it said.
        match ours.read(&mut chunk) {
            Ok(got) if got > 0 => said.extend_from_slice(&chunk[..got]),
            _ => break true,
        }
        while let Some((kind, end)) = prompt(&said[looked..]) {
            looked += end;
            // An account without a password yet is asked for the new one first.
            if sent == 0 && kind == Prompt::New {
                sent = 1;
            }
            // Out of turn, it asks again for one it did not take.
            if [Prompt::Current, Prompt::New, Prompt::Repeat].get(sent) != Some(&kind) {
                break 'talk false;
            }
            if kind == Prompt::Repeat {
                // SAFETY: no handler of ours, only the signal ignored.
                unsafe { signal(SIGTERM, SIG_IGN) };
            }
            let mut answer = Secret::with_room(LONGEST + 1);
            answer.0.extend_from_slice(&passwords[sent].0);
            answer.0.push(b'\n');
            if ours.write_all(&answer.0).is_err() {
                break 'talk false;
            }
            sent += 1;
        }
    };
    if !ended {
        let _ = passwd.kill();
    }
    match passwd.wait() {
        Ok(status) if status.success() && sent == 3 => Ok(()),
        _ => Err(reason(&said, sent, passwords)),
    }
}

/// gnome-keyring's login keyring given the new password too, asked as its own
/// PAM module asks, so that the next login still opens it. False for a
/// keyring whose password was another: it keeps it, and gnome-keyring asks
/// for it at the next login.
fn change_keyring(old: &Secret, new: &Secret) -> io::Result<bool> {
    const CHANGE: u32 = 2;
    let runtime = env::var_os("XDG_RUNTIME_DIR").ok_or(io::ErrorKind::NotFound)?;
    let mut daemon = UnixStream::connect(PathBuf::from(runtime).join("keyring/control"))?;
    daemon.set_read_timeout(Some(Duration::from_secs(10)))?;
    daemon.set_write_timeout(Some(Duration::from_secs(10)))?;
    let size = |bytes: usize| (bytes as u32).to_be_bytes();
    let length = 16 + old.0.len() + new.0.len();
    let mut ask = Secret::with_room(length + 1);
    for part in [
        &[0u8][..], // what the daemon reads our user with
        &size(length),
        &CHANGE.to_be_bytes(),
        &size(old.0.len()),
        &old.0,
        &size(new.0.len()),
        &new.0,
    ] {
        ask.0.extend_from_slice(part);
    }
    daemon.write_all(&ask.0)?;
    // Its length, and 0 for done.
    let mut reply = [0; 8];
    daemon.read_exact(&mut reply)?;
    Ok(reply[4..] == [0; 4])
}

/// What is left to do by hand: only KWallet can give a wallet a new password,
/// and a keyring may have <kept> its own.
fn note(kept: bool) -> &'static str {
    let folder = |name| env::var_os(name).map(PathBuf::from);
    let data = match folder("XDG_DATA_HOME") {
        Some(data) => data,
        None => folder("HOME").unwrap_or_default().join(".local/share"),
    };
    if data.join("kwalletd/kdewallet.kwl").exists() {
        "KWallet keeps its old password. Give it the new one in KWalletManager."
    } else if kept && data.join("keyrings/login.keyring").exists() {
        "Saved passwords keep their old password. You are asked for it at the next login."
    } else {
        ""
    }
}

fn change() -> Result<&'static str, String> {
    let stdin = io::stdin().as_fd().try_clone_to_owned();
    let passwords = read_passwords(File::from(stdin.map_err(|_| MISSING)?))?;
    change_account(&passwords)?;
    let followed = change_keyring(&passwords[0], &passwords[1]);
    Ok(note(matches!(followed, Ok(false))))
}

fn json(text: &str) -> String {
    text.chars()
        .map(|c| match c {
            '"' | '\\' => format!("\\{c}"),
            c if c < ' ' => " ".into(),
            c => c.into(),
        })
        .collect()
}

/// The second process, and how it ended.
fn in_its_own() -> io::Result<ExitCode> {
    let mut work = Command::new(env::current_exe()?);
    // SAFETY: a system call alone.
    unsafe {
        work.arg(WORK).pre_exec(|| {
            prctl(PR_SET_PDEATHSIG, SIGTERM as c_ulong);
            Ok(())
        });
    }
    Ok(ExitCode::from(u8::from(!work.status()?.success())))
}

fn main() -> ExitCode {
    let mut result = Err("Could not start the password change.".into());
    if env::args().nth(1).as_deref() == Some(WORK) {
        // No core dump, and no other program of the user's reads its memory.
        // SAFETY: a flag of this process's own.
        unsafe { prctl(PR_SET_DUMPABLE, NO) };
        result = change();
    } else if let Ok(code) = in_its_own() {
        return code;
    }
    let (ok, error, note) = match result {
        Ok(note) => (true, String::new(), note),
        Err(error) => (false, error, ""),
    };
    // Nobody may be there to hear it any more.
    let _ = writeln!(
        io::stdout(),
        r#"{{"ok": {ok}, "error": "{}", "note": "{note}"}}"#,
        json(&error)
    );
    ExitCode::from(u8::from(!ok))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn prompts_as_pam_words_them() {
        assert_eq!(prompt(b"Current password: "), Some((Prompt::Current, 17)));
        assert_eq!(
            prompt(b"(current) UNIX password:"),
            Some((Prompt::Current, 24))
        );
        assert_eq!(prompt(b"Enter new UNIX password:"), Some((Prompt::New, 24)));
        assert_eq!(prompt(b"Retype new password: "), Some((Prompt::Repeat, 20)));
        assert_eq!(
            prompt(b"BAD PASSWORD: too short\r\nNew password: "),
            Some((Prompt::New, 38))
        );
        assert_eq!(prompt(b"Curr"), None);
        assert_eq!(prompt(b"Changing password for anna."), None);
    }

    #[test]
    fn a_reason_says_what_passwd_said_and_never_a_password() {
        let passwords = ["old", "old one", "old one"].map(|p| Secret(p.into()));
        let why = |said: &str, sent| reason(said.as_bytes(), sent, &passwords);
        assert_eq!(why("passwd: rejected old one\n", 3), "rejected [hidden]");
        assert_eq!(
            why("Current password: \r\nBAD PASSWORD: It is too short\r\n", 2),
            "It is too short"
        );
        assert_eq!(
            why("passwd: Authentication token manipulation error\n", 1),
            "The current password is not right."
        );
        assert_eq!(why("Sorry, passwords do not match.\n", 3), DIFFERENT);
        assert_eq!(
            why(
                "Changing password for anna.\npasswd: password unchanged\n",
                3
            ),
            "The password could not be changed. Try again."
        );
    }
}
