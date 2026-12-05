//! What Nova's Rust tests share. A bus of a test's own: a dbus-daemon on a
//! socket in a fresh folder, which nothing else is on, gone with the test.
//! Tests never use the user's session bus or the system bus. A scratch
//! folder, gone with its value. A file a test runs (a stand-in for a
//! program, a script), written so that no other test holds it open. And
//! `needs`, for a test that needs what a computer may lack.

use std::io::{BufRead, BufReader, Write};
use std::ops::Deref;
use std::path::{Path, PathBuf};
use std::process::{Child, Command, Stdio};
use std::sync::atomic::{AtomicU32, Ordering};

pub struct PrivateBus {
    pub address: String,
    pub dir: Scratch,
    daemon: Child,
}

static NEXT: AtomicU32 = AtomicU32::new(0);

/// A folder of the test's own under the temporary one, gone with it: when
/// the value is dropped, at the end of the test, the folder goes, whatever
/// is in it. A test that passes or fails leaves nothing in /tmp (each run of
/// the suite left a few hundred, and a day's runs filled the user's quota
/// there). It reads as the folder's path wherever a &Path is taken.
pub struct Scratch(PathBuf);

/// For a test that needs what this computer lacks (a program, a zone
/// database): says so, for the test to return, as Rust has no skip. Under
/// NOVA_STRICT_TESTS, which CI sets, it panics instead: CI installs what
/// each such test needs, and a test that returned there would pass what
/// never ran, which cargo shows no differently from a test that did (as
/// tests/unit/test_helper.bash's needs does for the bats tests).
/// `return needs("systemd-journal-remote, to write a journal with")`.
pub fn needs(what: &str) {
    if std::env::var_os("NOVA_STRICT_TESTS").is_some_and(|value| !value.is_empty()) {
        panic!(
            "needs {what}, which CI has: under NOVA_STRICT_TESTS a test fails rather than skips"
        );
    }
    eprintln!("skipped: needs {what}");
}

/// A new scratch folder, named for what it holds.
pub fn scratch(what: &str) -> Scratch {
    let dir = std::env::temp_dir().join(format!(
        "nova-sd-{what}-{}-{}",
        std::process::id(),
        NEXT.fetch_add(1, Ordering::Relaxed)
    ));
    let _ = std::fs::remove_dir_all(&dir);
    std::fs::create_dir_all(&dir).expect("a scratch folder");
    Scratch(dir)
}

impl Scratch {
    /// The folder's path, for what keeps one of its own.
    pub fn path(&self) -> &Path {
        &self.0
    }
}

impl Deref for Scratch {
    type Target = Path;
    fn deref(&self) -> &Path {
        &self.0
    }
}

impl AsRef<Path> for Scratch {
    fn as_ref(&self) -> &Path {
        &self.0
    }
}

impl Drop for Scratch {
    fn drop(&mut self) {
        let _ = std::fs::remove_dir_all(&self.0);
    }
}

/// Writes <text> to the file at <path> (its folder there already) and makes
/// it runnable, from a child of its own. A file the test's process opens for
/// writing is open in every child another of its threads (another test)
/// forks while it is, until that child starts its program; running the file
/// then fails with "Text file busy" (ETXTBSY), and a test fails now and then
/// with nothing wrong. Written by a child, it was never open in the test's
/// process. tools/lint-patterns finds a test that makes a file runnable
/// itself.
pub fn runnable(path: &Path, text: &str) {
    let mut writer = Command::new("/bin/sh")
        .args(["-c", "cat >\"$1\" && chmod 755 \"$1\"", "sh"])
        .arg(path)
        .stdin(Stdio::piped())
        .spawn()
        .expect("sh, to write a runnable file");
    // Closed as the statement ends: the end of the text.
    writer
        .stdin
        .take()
        .expect("its input")
        .write_all(text.as_bytes())
        .expect("the text handed over");
    let status = writer.wait().expect("sh ran");
    assert!(
        status.success(),
        "{} written and made runnable",
        path.display()
    );
}

impl PrivateBus {
    /// A new bus; none where dbus-daemon is not installed, for the test to
    /// return (`needs`: under NOVA_STRICT_TESTS it panics instead).
    pub fn start() -> Option<PrivateBus> {
        let dir = scratch("bus");
        let config = dir.join("bus.conf");
        std::fs::write(
            &config,
            format!(
                r#"<!DOCTYPE busconfig PUBLIC "-//freedesktop//DTD D-Bus Bus Configuration 1.0//EN"
 "http://www.freedesktop.org/standards/dbus/1.0/busconfig.dtd">
<busconfig>
  <type>session</type>
  <listen>unix:path={}/socket</listen>
  <auth>EXTERNAL</auth>
  <policy context="default">
    <allow send_destination="*" eavesdrop="true"/>
    <allow eavesdrop="true"/>
    <allow own="*"/>
  </policy>
</busconfig>
"#,
                dir.display()
            ),
        )
        .expect("the private bus's config written");
        let mut daemon = match Command::new("dbus-daemon")
            .arg(format!("--config-file={}", config.display()))
            .args(["--nofork", "--print-address=1"])
            .stdin(Stdio::null())
            .stdout(Stdio::piped())
            .stderr(Stdio::null())
            .spawn()
        {
            Ok(daemon) => daemon,
            Err(_) => {
                needs("dbus-daemon, to run a private bus with");
                return None;
            }
        };
        let mut line = String::new();
        BufReader::new(daemon.stdout.take().expect("dbus-daemon's output"))
            .read_line(&mut line)
            .expect("dbus-daemon's address read");
        Some(PrivateBus {
            address: line.trim().to_owned(),
            dir,
            daemon,
        })
    }
}

impl Drop for PrivateBus {
    fn drop(&mut self) {
        // The daemon first, then its folder, as the fields drop after this.
        let _ = self.daemon.kill();
        let _ = self.daemon.wait();
    }
}

#[cfg(test)]
mod tests {
    use super::{needs, runnable, scratch};
    use std::os::unix::fs::PermissionsExt;
    use std::process::Command;
    use std::sync::atomic::{AtomicBool, Ordering};
    use std::sync::Arc;

    // needs, in this test program run again for the test below alone: a
    // test that needs what is missing returns, saying so, and fails under
    // NOVA_STRICT_TESTS (but not where it is set and empty).
    #[test]
    fn a_test_that_needs_what_is_missing_returns_saying_so_and_fails_under_nova_strict_tests() {
        let run = |strict: Option<&str>| {
            let mut child = Command::new(std::env::current_exe().unwrap());
            child
                .args(["--exact", "testing::tests::needs_what_no_computer_has"])
                .args(["--include-ignored", "--nocapture", "--test-threads=1"])
                .env("NOVA_SD_NEEDS_CHILD", "1")
                .env_remove("NOVA_STRICT_TESTS");
            if let Some(value) = strict {
                child.env("NOVA_STRICT_TESTS", value);
            }
            let out = child.output().expect("the test program runs");
            let text = String::from_utf8_lossy(&out.stdout).into_owned()
                + &String::from_utf8_lossy(&out.stderr);
            (out.status.success(), text)
        };
        for strict in [None, Some("")] {
            let (passed, text) = run(strict);
            assert!(passed, "{text}");
            assert!(
                text.contains("skipped: needs a thing no computer has"),
                "{text}"
            );
            assert!(text.contains("1 passed"), "{text}");
        }
        let (passed, text) = run(Some("1"));
        assert!(!passed, "{text}");
        assert!(
            text.contains("needs a thing no computer has, which CI has: under NOVA_STRICT_TESTS a test fails rather than skips"),
            "{text}"
        );
        assert!(text.contains("1 failed"), "{text}");
    }

    #[test]
    #[ignore = "run by the test above, in a program of its own"]
    fn needs_what_no_computer_has() {
        if std::env::var_os("NOVA_SD_NEEDS_CHILD").is_none() {
            return;
        }
        needs("a thing no computer has");
    }

    #[test]
    fn a_scratch_folder_goes_with_its_value_whatever_it_holds() {
        let dir = scratch("scratch");
        let path = dir.path().to_path_buf();
        std::fs::create_dir_all(dir.join("a/b")).unwrap();
        std::fs::write(dir.join("a/b/c"), "x").unwrap();
        assert!(path.is_dir());
        drop(dir);
        assert!(!path.exists());
    }

    // Other threads start programs all the while, as other tests do: one of
    // them forked as a file was open for writing in this process held it
    // open until its exec, and the file then failed to run.
    #[test]
    fn a_runnable_file_runs_at_once_while_other_threads_start_programs() {
        let dir = scratch("runnable");
        let done = Arc::new(AtomicBool::new(false));
        let starters: Vec<_> = (0..4)
            .map(|_| {
                let done = done.clone();
                std::thread::spawn(move || {
                    while !done.load(Ordering::Relaxed) {
                        let _ = Command::new("/bin/true").status();
                    }
                })
            })
            .collect();
        for n in 0..200 {
            let path = dir.join(format!("run-{n}"));
            runnable(&path, &format!("#!/bin/sh\necho {n}\n"));
            let out = Command::new(&path).output().expect("it runs");
            assert_eq!(String::from_utf8_lossy(&out.stdout), format!("{n}\n"));
        }
        done.store(true, Ordering::Relaxed);
        for starter in starters {
            starter.join().unwrap();
        }
        let mode = std::fs::metadata(dir.join("run-0"))
            .unwrap()
            .permissions()
            .mode();
        assert_eq!(mode & 0o777, 0o755);
    }
}
