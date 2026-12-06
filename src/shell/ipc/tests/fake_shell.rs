//! nova-shell against a made-up Quickshell: its runtime folder laid out as
//! Quickshell 0.3.2 lays it out, a lock this test process holds, and a
//! socket that answers with the bytes each test gives it. qs is never
//! there: timeout, through which the client runs `qs ipc` for what it
//! leaves to it, is a stand-in that logs its words and prints QS_ANSWER.
//! tests/unit/cli/shell-ipc.bats runs it against a real Quickshell.

use std::fs::{self, File, OpenOptions};
use std::io::{Read, Write};
use std::os::fd::AsRawFd;
use std::os::unix::fs::{symlink, PermissionsExt};
use std::os::unix::net::UnixListener;
use std::path::{Path, PathBuf};
use std::process::{Command, Output};
use std::sync::mpsc;
use std::thread;
use std::time::{Duration, Instant};

extern "C" {
    fn fcntl(fd: i32, cmd: i32, ...) -> i32;
}

#[repr(C)]
struct Flock {
    l_type: i16,
    l_whence: i16,
    l_start: i64,
    l_len: i64,
    l_pid: i32,
}

const F_SETLK: i32 = 6;
const F_WRLCK: i16 = 1;

fn string(out: &mut Vec<u8>, text: &str) {
    let units: Vec<u16> = text.encode_utf16().collect();
    out.extend_from_slice(&((units.len() * 2) as u32).to_be_bytes());
    for unit in units {
        out.extend_from_slice(&unit.to_be_bytes());
    }
}

/// What a call's bytes are, written out here on their own.
fn call(words: &[&str]) -> Vec<u8> {
    let mut out = vec![3];
    string(&mut out, words[0]);
    string(&mut out, words[1]);
    out.extend_from_slice(&((words.len() - 2) as u32).to_be_bytes());
    for word in &words[2..] {
        string(&mut out, word);
    }
    out
}

fn completed(value: Option<&str>) -> Vec<u8> {
    let mut out = vec![5, value.is_none() as u8];
    string(&mut out, value.unwrap_or(""));
    out
}

/// An InstanceInfo as Quickshell 0.3.2 writes it, and `extra` after it.
fn info(id: &str, config: &str, display: &str, extra: &[u8]) -> Vec<u8> {
    let mut out = Vec::new();
    for text in [id, config, "shellid", "org.quickshell"] {
        string(&mut out, text);
    }
    out.extend([
        0, 0, 0, 0, 0, 0x25, 0x8e, 0xc5, 0x02, 0xcd, 0x5e, 0xa1, 0x00,
    ]);
    out.extend(1234i32.to_be_bytes());
    string(&mut out, display);
    out.extend_from_slice(extra);
    out
}

struct Fake {
    root: PathBuf,
    runtime: PathBuf,
    share: PathBuf,
    _lock: Option<File>,
    seen: Option<mpsc::Receiver<Vec<u8>>>,
}

/// How the made-up shell answers a connection.
enum Serve {
    With(Vec<u8>),
    /// Reads the call, and closes without a word.
    Close,
    /// Reads the call, and never answers.
    Hang,
}

impl Fake {
    fn new(name: &str) -> Fake {
        let root = std::env::temp_dir().join(format!("nova-shell-{}-{name}", std::process::id()));
        let _ = fs::remove_dir_all(&root);
        let runtime = root.join("run");
        let share = root.join("share");
        fs::create_dir_all(share.join("shell")).unwrap();
        fs::write(share.join("shell/shell.qml"), "").unwrap();
        fs::create_dir_all(root.join("bin")).unwrap();
        nova_sd::testing::runnable(
            &root.join("bin/timeout"),
            "#!/bin/sh\necho \"$*\" >>\"$QS_CALLS\"\nprintf '%s\\n' \"$QS_ANSWER\"\n",
        );
        fs::create_dir(&runtime).unwrap();
        // lint-patterns: runnable a folder, the runtime one, made private
        fs::set_permissions(&runtime, fs::Permissions::from_mode(0o700)).unwrap();
        Fake {
            root,
            runtime,
            share,
            _lock: None,
            seen: None,
        }
    }

    fn config(&self) -> String {
        format!("{}/shell/shell.qml", self.share.display())
    }

    /// A shell running as `id`, its lock (an InstanceInfo) held while `live`.
    fn instance(&mut self, id: &str, live: bool, lock: &[u8]) -> PathBuf {
        let base = self.runtime.join("quickshell");
        for dir in ["by-path", "by-shell/shellid", "by-id"] {
            fs::create_dir_all(base.join(dir)).unwrap();
        }
        let canonical = fs::canonicalize(&base).unwrap();
        let md5 = md5_of(&self.config());
        let _ = symlink(
            canonical.join("by-shell/shellid"),
            base.join("by-path").join(md5),
        );
        symlink(
            canonical.join("by-id").join(id),
            base.join("by-shell/shellid").join(id),
        )
        .unwrap();
        let dir = base.join("by-id").join(id);
        fs::create_dir(&dir).unwrap();
        fs::write(dir.join("instance.lock"), lock).unwrap();
        if live {
            let file = OpenOptions::new()
                .read(true)
                .write(true)
                .open(dir.join("instance.lock"))
                .unwrap();
            let lock = Flock {
                l_type: F_WRLCK,
                l_whence: 0,
                l_start: 0,
                l_len: 0,
                l_pid: 0,
            };
            assert_eq!(
                unsafe { fcntl(file.as_raw_fd(), F_SETLK, &lock as *const Flock) },
                0
            );
            self._lock = Some(file);
        }
        dir
    }

    /// The usual: one live shell on wayland-1 that answers with `serve`.
    fn shell(name: &str, serve: Serve) -> Fake {
        let mut fake = Fake::new(name);
        let lock = info("abc123", &fake.config(), "wayland/wayland-1", &[]);
        let dir = fake.instance("abc123", true, &lock);
        fake.listen(&dir.join("ipc.sock"), serve);
        fake
    }

    fn listen(&mut self, socket: &Path, serve: Serve) {
        let listener = UnixListener::bind(socket).unwrap();
        let (sender, receiver) = mpsc::channel();
        thread::spawn(move || {
            let Ok((mut stream, _)) = listener.accept() else {
                return;
            };
            let mut call = vec![0u8; 4096];
            let count = stream.read(&mut call).unwrap_or(0);
            call.truncate(count);
            let _ = sender.send(call);
            match serve {
                Serve::With(answer) => {
                    let _ = stream.write_all(&answer);
                }
                Serve::Close => {}
                Serve::Hang => thread::sleep(Duration::from_secs(30)),
            }
        });
        self.seen = Some(receiver);
    }

    fn run(&self, args: &[&str], env: &[(&str, &str)]) -> Output {
        let mut command = Command::new(env!("CARGO_BIN_EXE_nova-shell"));
        command
            .args(args)
            .env_clear()
            .env("PATH", self.root.join("bin"))
            .env("NOVA_PATH", &self.share)
            .env("XDG_RUNTIME_DIR", &self.runtime)
            .env("WAYLAND_DISPLAY", "wayland-1")
            .env("QS_CALLS", self.root.join("qs-calls"))
            .env("QS_ANSWER", "from qs");
        for (name, value) in env {
            command.env(name, value);
        }
        command.output().unwrap()
    }

    /// The bytes the made-up shell was sent, if it was reached.
    fn sent(&self) -> Option<Vec<u8>> {
        self.seen
            .as_ref()?
            .recv_timeout(Duration::from_secs(5))
            .ok()
    }

    /// Whether the made-up shell was never reached: the client has ended,
    /// so a connection it made has been accepted by now.
    fn untouched(&self) -> bool {
        self.seen
            .as_ref()
            .is_none_or(|seen| seen.recv_timeout(Duration::from_millis(100)).is_err())
    }

    /// What `timeout` (so qs) was asked, a line a time.
    fn qs_calls(&self) -> String {
        fs::read_to_string(self.root.join("qs-calls")).unwrap_or_default()
    }
}

impl Drop for Fake {
    fn drop(&mut self) {
        let _ = fs::remove_dir_all(&self.root);
    }
}

/// md5sum's, as Quickshell names by-path's folder.
fn md5_of(text: &str) -> String {
    let mut md5sum = Command::new("/usr/bin/md5sum")
        .stdin(std::process::Stdio::piped())
        .stdout(std::process::Stdio::piped())
        .spawn()
        .unwrap();
    md5sum
        .stdin
        .take()
        .unwrap()
        .write_all(text.as_bytes())
        .unwrap();
    let out = md5sum.wait_with_output().unwrap();
    String::from_utf8(out.stdout).unwrap()[..32].to_owned()
}

fn said(output: &Output) -> (i32, String, String) {
    (
        output.status.code().unwrap(),
        String::from_utf8_lossy(&output.stdout).into_owned(),
        String::from_utf8_lossy(&output.stderr).into_owned(),
    )
}

#[test]
fn a_call_goes_to_the_shells_socket_and_its_answer_is_printed() {
    let fake = Fake::shell("answer", Serve::With(completed(Some("secure"))));
    let output = fake.run(&["lock", "state"], &[]);
    assert_eq!(said(&output), (0, "secure\n".to_owned(), String::new()));
    assert_eq!(fake.sent().unwrap(), call(&["lock", "state"]));
    assert_eq!(fake.qs_calls(), "");
}

#[test]
fn a_menu_summoned_with_no_payload_gets_one() {
    let fake = Fake::shell("summon", Serve::With(completed(None)));
    let output = fake.run(&["shell", "summon", "nova.menu"], &[]);
    assert_eq!(said(&output), (0, String::new(), String::new()));
    assert_eq!(
        fake.sent().unwrap(),
        call(&["shell", "summon", "nova.menu", "{}"])
    );
}

#[test]
fn an_answer_is_printed_as_the_scripts_echo_printed_it() {
    for (value, printed) in [
        ("a\nb\n\n", "a\nb\n"),
        ("", ""),
        ("-n", ""),
        ("-e", "\n"),
        ("-x", "-x\n"),
        ("é", "é\n"),
    ] {
        let fake = Fake::shell("echo", Serve::With(completed(Some(value))));
        assert_eq!(
            said(&fake.run(&["t", "f"], &[])),
            (0, printed.to_owned(), String::new()),
            "{value:?}"
        );
    }
}

#[test]
fn a_call_the_shell_refuses_is_said_with_a_1_and_quiet_under_q() {
    for (answer, words) in [
        (vec![2], "Target not found."),
        (vec![3], "Function not found."),
        (vec![1], "the shell is not ready"),
    ] {
        let fake = Fake::shell("refused", Serve::With(answer.clone()));
        assert_eq!(
            said(&fake.run(&["t", "f"], &[])),
            (1, String::new(), format!("nova-shell: {words}\n"))
        );
        let fake = Fake::shell("refused-q", Serve::With(answer));
        assert_eq!(
            said(&fake.run(&["-q", "t", "f"], &[])),
            (0, String::new(), String::new())
        );
    }
    // An answer worded as qs words a refusal is one, as the script read it.
    let fake = Fake::shell(
        "worded",
        Serve::With(completed(Some("Function not found."))),
    );
    assert_eq!(said(&fake.run(&["t", "f"], &[])).0, 1);
}

#[test]
fn no_shell_is_said_without_asking_qs() {
    let not_running = (
        1,
        String::new(),
        "nova-shell: the shell is not running\n".to_owned(),
    );
    // No Quickshell folder at all.
    let fake = Fake::new("none");
    assert_eq!(said(&fake.run(&["shell", "ping"], &[])), not_running);
    // One that has ended: its lock is no longer held.
    let mut fake = Fake::new("dead");
    let lock = info("dead1", &fake.config(), "wayland/wayland-1", &[]);
    fake.instance("dead1", false, &lock);
    assert_eq!(said(&fake.run(&["shell", "ping"], &[])), not_running);
    // One on another display.
    let fake = Fake::shell("display", Serve::With(completed(Some("pong"))));
    assert_eq!(
        said(&fake.run(&["shell", "ping"], &[("WAYLAND_DISPLAY", "wayland-2")])),
        not_running
    );
    assert_eq!(fake.qs_calls(), "");
}

#[test]
fn a_shell_that_does_not_answer_in_time_is_not_responding() {
    let fake = Fake::shell("hang", Serve::Hang);
    let started = Instant::now();
    let output = fake.run(&["shell", "ping"], &[("NOVA_SHELL_IPC_TIMEOUT", "0.3s")]);
    assert_eq!(
        said(&output),
        (
            1,
            String::new(),
            "nova-shell: the shell is not responding\n".to_owned()
        )
    );
    assert!(started.elapsed() < Duration::from_secs(5));
    assert_eq!(fake.qs_calls(), "");
}

#[test]
fn what_was_not_run_is_left_to_qs() {
    let config_dir = |fake: &Fake| format!("{}/shell", fake.share.display());
    // Arguments that did not fit, which qs words with the definition.
    let fake = Fake::shell("args", Serve::With(vec![4, 0]));
    assert_eq!(
        said(&fake.run(&["t", "f", "x"], &[])),
        (0, "from qs\n".to_owned(), String::new())
    );
    assert_eq!(
        fake.qs_calls(),
        format!(
            "--kill-after=1s 2s qs ipc -n -p {} call -- t f x\n",
            config_dir(&fake)
        )
    );
    // A connection closed without a word: a command the shell does not have.
    let fake = Fake::shell("closed", Serve::Close);
    assert_eq!(said(&fake.run(&["t", "f"], &[])).1, "from qs\n");
    // A lock with a field more: another Quickshell's. Not even connected to.
    let mut fake = Fake::new("format");
    let lock = info("new1", &fake.config(), "wayland/wayland-1", &[0, 0, 0, 0]);
    let dir = fake.instance("new1", true, &lock);
    fake.listen(
        &dir.join("ipc.sock"),
        Serve::With(completed(Some("direct"))),
    );
    assert_eq!(said(&fake.run(&["t", "f"], &[])).1, "from qs\n");
    assert!(fake.untouched());
    // Words qs would read otherwise, and a time limit written another way.
    let fake = Fake::shell("words", Serve::With(completed(Some("direct"))));
    assert_eq!(said(&fake.run(&["t", "f", ""], &[])).1, "from qs\n");
    assert_eq!(said(&fake.run(&["t", "f", "--"], &[])).1, "from qs\n");
    assert_eq!(
        said(&fake.run(&["t", "f"], &[("NOVA_SHELL_IPC_TIMEOUT", "1e1")])).1,
        "from qs\n"
    );
    assert_eq!(
        said(&fake.run(&["t", "f"], &[("NOVA_SHELL_IPC_CLIENT", "qs")])).1,
        "from qs\n"
    );
    assert!(fake.untouched());
    // What qs says is read as the script read it.
    let fake = Fake::new("qs-words");
    for (answer, code) in [
        ("Target not found.", 1),
        ("Not ready to accept queries yet.", 1),
        ("ok", 0),
    ] {
        let output = fake.run(
            &["t", "f"],
            &[("NOVA_SHELL_IPC_CLIENT", "qs"), ("QS_ANSWER", answer)],
        );
        assert_eq!(said(&output).0, code, "{answer}");
    }
}

#[test]
fn an_answer_it_cannot_read_is_never_sent_again() {
    for answer in [vec![9], vec![5, 0, 0, 0, 0, 2, 0, b'a', 7]] {
        let fake = Fake::shell("unknown", Serve::With(answer));
        let output = fake.run(&["shell", "toggle", "nova.menu", "{}"], &[]);
        assert_eq!(
            said(&output),
            (
                1,
                String::new(),
                "nova-shell: the shell's answer could not be read\n".to_owned()
            )
        );
        assert_eq!(fake.qs_calls(), "");
    }
}

#[test]
fn another_users_folder_or_one_others_may_write_to_is_never_used() {
    let fake = Fake::shell("open", Serve::With(completed(Some("pong"))));
    // lint-patterns: runnable a folder, the runtime one, opened to all
    fs::set_permissions(&fake.runtime, fs::Permissions::from_mode(0o777)).unwrap();
    assert_eq!(
        said(&fake.run(&["shell", "ping"], &[])).2,
        "nova-shell: the shell is not running\n"
    );
    // lint-patterns: runnable a folder, the runtime one, made private again
    fs::set_permissions(&fake.runtime, fs::Permissions::from_mode(0o700)).unwrap();
    let id_dir = fake.runtime.join("quickshell/by-id/abc123");
    // lint-patterns: runnable a folder, the instance's, others may write to
    fs::set_permissions(&id_dir, fs::Permissions::from_mode(0o757)).unwrap();
    assert_eq!(
        said(&fake.run(&["shell", "ping"], &[])).2,
        "nova-shell: the shell is not running\n"
    );
    assert!(fake.untouched());
    assert_eq!(fake.qs_calls(), "");
}

#[test]
fn a_link_laid_out_otherwise_is_not_followed() {
    let fake = Fake::shell("link", Serve::With(completed(Some("pong"))));
    let link = fake.runtime.join("quickshell/by-shell/shellid/abc123");
    fs::remove_file(&link).unwrap();
    symlink(fake.root.join("elsewhere"), &link).unwrap();
    assert_eq!(said(&fake.run(&["shell", "ping"], &[])).1, "from qs\n");
    assert!(fake.untouched());
}
