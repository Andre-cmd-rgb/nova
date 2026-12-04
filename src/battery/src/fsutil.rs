//! Files written whole or not at all, locks with a time limit, and the
//! programs on PATH.

use std::env;
use std::ffi::{OsStr, OsString};
use std::fs::{self, File, OpenOptions, TryLockError};
use std::io::{self, Write};
use std::os::unix::fs::{OpenOptionsExt, PermissionsExt};
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::thread;
use std::time::{Duration, Instant, SystemTime};

/// How old a temporary file of a writer that has ended is before it goes.
const LEFT_AFTER: Duration = Duration::from_secs(60);

/// Writes <path> through a temporary file beside it and a rename, so that a
/// reader (the shell follows `empty` as it changes) sees the old contents
/// or the new, and a cut in the middle leaves the old. A link is written
/// through, to where its chain of links leads (a config file kept with
/// one's dotfiles), and one to nothing yet makes what it names; the links
/// stay links. With <keep> a file there keeps its mode; a new one gets
/// <mode>, less the umask. A temporary file a writer that has ended left (a
/// power cut between the write and the rename) goes.
pub fn write_atomic(path: &Path, contents: &[u8], mode: u32, keep: bool) -> io::Result<()> {
    let target = through_links(path)?;
    let kept = if keep {
        fs::metadata(&target)
            .ok()
            .map(|m| m.permissions().mode() & 0o7777)
    } else {
        None
    };
    let name = target
        .file_name()
        .ok_or_else(|| io::Error::other("no file name"))?;
    let mut last = io::Error::other("no temporary file");
    for attempt in 0..100u32 {
        let mut tmp_name = OsString::from(".");
        tmp_name.push(name);
        tmp_name.push(format!(".{}.{attempt}", std::process::id()));
        let tmp = target.with_file_name(tmp_name);
        let file = OpenOptions::new()
            .write(true)
            .create_new(true)
            .mode(mode)
            .open(&tmp);
        let mut file = match file {
            Ok(f) => f,
            Err(e) if e.kind() == io::ErrorKind::AlreadyExists => {
                last = e;
                continue;
            }
            Err(e) => return Err(e),
        };
        let written = file
            .write_all(contents)
            .and_then(|()| match kept {
                Some(mode) => file.set_permissions(fs::Permissions::from_mode(mode)),
                None => Ok(()),
            })
            .and_then(|()| file.sync_all())
            .and_then(|()| fs::rename(&tmp, &target));
        if written.is_err() {
            let _ = fs::remove_file(&tmp);
        }
        if written.is_ok() {
            remove_left(&target);
        }
        return written;
    }
    Err(last)
}

/// Where <path> leads: through each link in turn, a relative one read from
/// its own folder, to the first name that is no link (a file, or nothing
/// yet). More than 40 links is a loop, as the kernel counts (ELOOP).
fn through_links(path: &Path) -> io::Result<PathBuf> {
    const ELOOP: i32 = 40;
    let mut at = path.to_path_buf();
    for _ in 0..=40 {
        match fs::symlink_metadata(&at) {
            Ok(m) if m.file_type().is_symlink() => {
                let to = fs::read_link(&at)?;
                at = match at.parent() {
                    Some(dir) => dir.join(to),
                    None => to,
                };
            }
            _ => return Ok(at),
        }
    }
    Err(io::Error::from_raw_os_error(ELOOP))
}

/// Removes the temporary files of <target> (".<name>.<pid>.<n>", the
/// numbers as written, with no leading zero) whose writer has ended: no
/// process of that number here, and the file a minute old. A writer still
/// running may be about to rename its own, and one whose process this one
/// cannot see (another pid namespace, another machine on a shared home, no
/// /proc) is told by the time alone: a write takes milliseconds.
fn remove_left(target: &Path) {
    let (Some(dir), Some(name)) = (target.parent(), target.file_name()) else {
        return;
    };
    let prefix = format!(".{}.", name.to_string_lossy());
    let Ok(entries) = fs::read_dir(dir) else {
        return;
    };
    for entry in entries.flatten() {
        let file = entry.file_name();
        let Some(rest) = file.to_str().and_then(|f| f.strip_prefix(&prefix)) else {
            continue;
        };
        let Some((pid, n)) = rest.split_once('.') else {
            continue;
        };
        let number = |s: &str| {
            !s.is_empty()
                && s.bytes().all(|c| c.is_ascii_digit())
                && (s == "0" || !s.starts_with('0'))
        };
        let old = entry
            .metadata()
            .and_then(|m| m.modified())
            .ok()
            .and_then(|at| SystemTime::now().duration_since(at).ok())
            .is_some_and(|age| age >= LEFT_AFTER);
        if number(pid) && pid != "0" && number(n) && old && !Path::new("/proc").join(pid).exists() {
            let _ = fs::remove_file(entry.path());
        }
    }
}

/// Opens <path> as a lock file and takes the lock on it, waiting at most
/// <wait>, as `flock -w`: the lock holds while the File is kept.
pub fn lock(path: &Path, wait: Duration) -> io::Result<File> {
    let file = OpenOptions::new()
        .write(true)
        .create(true)
        .truncate(true)
        .open(path)?;
    let until = Instant::now() + wait;
    loop {
        match file.try_lock() {
            Ok(()) => return Ok(file),
            Err(TryLockError::WouldBlock) if Instant::now() < until => {
                thread::sleep(Duration::from_millis(20))
            }
            Err(TryLockError::WouldBlock) => {
                return Err(io::Error::new(
                    io::ErrorKind::TimedOut,
                    format!("{} held for {} s", path.display(), wait.as_secs()),
                ))
            }
            Err(TryLockError::Error(e)) => return Err(e),
        }
    }
}

/// Where <name> is on PATH, as `command -v` finds it: the first entry that
/// is an executable file.
pub fn which(name: &str) -> Option<PathBuf> {
    if name.contains('/') {
        return executable(Path::new(name)).then(|| PathBuf::from(name));
    }
    let path = env::var_os("PATH")?;
    env::split_paths(&path)
        .map(|dir| {
            if dir.as_os_str().is_empty() {
                PathBuf::from(".")
            } else {
                dir
            }
            .join(name)
        })
        .find(|p| executable(p))
}

fn executable(path: &Path) -> bool {
    fs::metadata(path).is_ok_and(|m| m.is_file() && m.permissions().mode() & 0o111 != 0)
}

/// What <program> printed and whether it succeeded; None where it could not
/// be run. No input, and its errors go nowhere.
pub fn output<S: AsRef<OsStr>>(program: &str, args: &[S]) -> Option<(bool, Vec<u8>)> {
    let out = Command::new(program)
        .args(args)
        .stdin(Stdio::null())
        .stderr(Stdio::null())
        .output()
        .ok()?;
    Some((out.status.success(), out.stdout))
}

/// What a `$( )` makes of a program's output: trailing newlines gone.
pub fn chomp(mut bytes: Vec<u8>) -> Vec<u8> {
    while bytes.last() == Some(&b'\n') {
        bytes.pop();
    }
    bytes
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::testing::Scratch;

    #[test]
    fn writes_whole_keeps_the_mode_and_writes_through_a_link() {
        let s = Scratch::new();
        let file = s.path().join("empty");
        write_atomic(&file, b"one\n", 0o600, true).unwrap();
        assert_eq!(fs::read(&file).unwrap(), b"one\n");
        assert_eq!(
            fs::metadata(&file).unwrap().permissions().mode() & 0o777,
            0o600
        );
        fs::set_permissions(&file, fs::Permissions::from_mode(0o644)).unwrap();
        write_atomic(&file, b"two\n", 0o600, true).unwrap();
        assert_eq!(
            fs::metadata(&file).unwrap().permissions().mode() & 0o777,
            0o644
        );
        let real = s.path().join("dotfiles-config");
        fs::write(&real, "A=1\n").unwrap();
        let link = s.path().join("config");
        std::os::unix::fs::symlink(&real, &link).unwrap();
        write_atomic(&link, b"A=2\n", 0o600, true).unwrap();
        assert!(fs::symlink_metadata(&link)
            .unwrap()
            .file_type()
            .is_symlink());
        assert_eq!(fs::read(&real).unwrap(), b"A=2\n");
        // Nothing left beside them.
        assert_eq!(fs::read_dir(s.path()).unwrap().count(), 3);
    }

    #[test]
    fn a_temporary_file_a_cut_left_goes_at_the_next_write() {
        let s = Scratch::new();
        let file = s.path().join("deaths.tsv");
        // pid_max is 2^22 at most: no writer here has 4194305.
        let at = |name: &str| s.path().join(name);
        let left = at(".deaths.tsv.4194305.0");
        let fresh = at(".deaths.tsv.4194305.1");
        let zero = at(".deaths.tsv.04194305.0");
        let other = at(".deaths.tsv.4194305.0.not-ours");
        let running = at(&format!(".deaths.tsv.{}.9", std::process::id()));
        let two_minutes_ago = SystemTime::now() - Duration::from_secs(120);
        for f in [&left, &fresh, &zero, &other, &running] {
            fs::write(f, "cut\n").unwrap();
            if f != &fresh {
                File::options()
                    .write(true)
                    .open(f)
                    .unwrap()
                    .set_modified(two_minutes_ago)
                    .unwrap();
            }
        }
        write_atomic(&file, b"whole\n", 0o600, true).unwrap();
        assert_eq!(fs::read(&file).unwrap(), b"whole\n");
        assert!(!left.exists(), "a dead writer's goes");
        assert!(
            fresh.exists(),
            "one under a minute old stays: its writer may be one not seen here"
        );
        assert!(zero.exists(), "a number with a leading zero is no writer's");
        assert!(other.exists(), "a name that is not a temporary file stays");
        assert!(running.exists(), "a running writer's stays");
    }

    #[test]
    fn a_chain_of_links_is_followed_to_its_end_and_each_stays_a_link() {
        let s = Scratch::new();
        fs::create_dir_all(s.path().join("mid")).unwrap();
        fs::create_dir_all(s.path().join("dot")).unwrap();
        // config -> mid/link2 -> ../dot/final.conf (from mid), not made yet.
        let config = s.path().join("config");
        let link2 = s.path().join("mid/link2");
        std::os::unix::fs::symlink("mid/link2", &config).unwrap();
        std::os::unix::fs::symlink("../dot/final.conf", &link2).unwrap();
        write_atomic(&config, b"A=1\n", 0o600, true).unwrap();
        assert_eq!(fs::read(s.path().join("dot/final.conf")).unwrap(), b"A=1\n");
        for link in [&config, &link2] {
            assert!(fs::symlink_metadata(link).unwrap().file_type().is_symlink());
        }
        // And written again, through both, to the file that is there now.
        write_atomic(&config, b"A=2\n", 0o600, true).unwrap();
        assert_eq!(fs::read(s.path().join("dot/final.conf")).unwrap(), b"A=2\n");
        assert!(fs::symlink_metadata(&link2)
            .unwrap()
            .file_type()
            .is_symlink());
    }

    #[test]
    fn links_in_a_loop_are_refused_and_left_as_they_are() {
        let s = Scratch::new();
        let (a, b) = (s.path().join("a"), s.path().join("b"));
        std::os::unix::fs::symlink("b", &a).unwrap();
        std::os::unix::fs::symlink("a", &b).unwrap();
        let err = write_atomic(&a, b"x\n", 0o600, true).unwrap_err();
        assert_eq!(err.raw_os_error(), Some(40));
        assert!(fs::symlink_metadata(&a).unwrap().file_type().is_symlink());
        assert!(fs::symlink_metadata(&b).unwrap().file_type().is_symlink());
    }

    #[test]
    fn a_link_to_nothing_yet_makes_what_it_names() {
        let s = Scratch::new();
        let link = s.path().join("config");
        std::os::unix::fs::symlink("dotfiles-config", &link).unwrap();
        write_atomic(&link, b"A=1\n", 0o600, true).unwrap();
        assert_eq!(
            fs::read(s.path().join("dotfiles-config")).unwrap(),
            b"A=1\n"
        );
        assert!(fs::symlink_metadata(&link)
            .unwrap()
            .file_type()
            .is_symlink());
    }

    #[test]
    fn a_lock_held_elsewhere_is_waited_for_and_given_up() {
        let s = Scratch::new();
        let path = s.path().join(".lock");
        let held = lock(&path, Duration::from_secs(1)).unwrap();
        let t0 = Instant::now();
        assert!(lock(&path, Duration::from_millis(100)).is_err());
        assert!(t0.elapsed() >= Duration::from_millis(100));
        drop(held);
        assert!(lock(&path, Duration::from_millis(100)).is_ok());
    }
}
