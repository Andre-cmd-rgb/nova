//! A folder of Nova's in ~/.cache, reached through no link.
//!
//! ~/.cache is not Nova's alone: a Flatpak app given `xdg-cache` may write
//! there. One could turn ~/.cache/nova, or a folder in it, into a link to a
//! folder of the user's, whose files Nova's pruning would then delete, or put
//! a link where Nova writes a file. So each folder Nova keeps there (the
//! pickers' thumbnails, the theme picker's previews, the adaptive theme's
//! colors) is opened once, refused when it or ~/.cache/nova is a link or is
//! not this user's own, and each file in it is read, written and removed
//! through that open folder, never through a link. Those who prune it remove
//! only the names they make there, and opening it removes the hidden files a
//! nova-theme killed while it wrote left. The theme picker opens its previews'
//! folder in the runtime folder the same way where the cache's is refused.

use std::ffi::{c_char, c_int, CStr, CString, OsStr, OsString};
use std::fs::{self, File, Metadata};
use std::io::{self, ErrorKind, Read, Write};
use std::os::fd::{AsRawFd, FromRawFd};
use std::os::unix::ffi::OsStrExt;
use std::os::unix::fs::MetadataExt;
use std::path::{Path, PathBuf};
use std::process;
use std::sync::atomic::{AtomicUsize, Ordering};

use crate::error::{Context, Error, Result};

#[cfg(not(target_arch = "x86_64"))]
compile_error!(
    "src/theme/src/cachedir.rs has open(2)'s flags for x86_64 only: a port \
     adds its architecture's (from the kernel's asm/fcntl.h)"
);

// open(2)'s flags as x86_64 has them. Another architecture's differ (arm64
// has O_DIRECTORY and O_NOFOLLOW where these are O_DIRECT and O_LARGEFILE),
// so this does not build there rather than follow the link it means to refuse.
const O_RDONLY: c_int = 0;
const O_WRONLY: c_int = 0o1;
const O_CREAT: c_int = 0o100;
const O_EXCL: c_int = 0o200;
const O_NOCTTY: c_int = 0o400;
const O_NONBLOCK: c_int = 0o4000;
const O_DIRECTORY: c_int = 0o200000;
const O_NOFOLLOW: c_int = 0o400000;
const O_CLOEXEC: c_int = 0o2000000;
const O_PATH: c_int = 0o10000000;
const ENOENT: i32 = 2;
const ENOTDIR: i32 = 20;
const ELOOP: i32 = 40;

extern "C" {
    fn openat(dirfd: c_int, name: *const c_char, flags: c_int, ...) -> c_int;
    fn mkdirat(dirfd: c_int, name: *const c_char, mode: u32) -> c_int;
    fn unlinkat(dirfd: c_int, name: *const c_char, flags: c_int) -> c_int;
    fn renameat(olddirfd: c_int, old: *const c_char, newdirfd: c_int, new: *const c_char) -> c_int;
    fn geteuid() -> u32;
}

pub struct CacheDir {
    dir: File,
    path: PathBuf,
}

impl CacheDir {
    /// The folder <name> in Nova's cache folder <cache> (~/.cache/nova), each
    /// made if it is missing. ~/.cache itself may be a link, as the user set
    /// it up; ~/.cache/nova and <name> may not.
    pub fn open(cache: &Path, name: &str) -> Result<CacheDir> {
        let (Some(above), Some(nova)) = (cache.parent(), cache.file_name()) else {
            return Err(Error::new(format!("{}: no folder", cache.display())));
        };
        fs::create_dir_all(above).context(above.display())?;
        let above = File::open(above).context(above.display())?;
        let nova = folder_in(&above, nova, cache)?;
        let path = cache.join(name);
        let dir = folder_in(&nova, OsStr::new(name), &path)?;
        let folder = CacheDir { dir, path };
        folder.clear_stale_parts();
        Ok(folder)
    }

    /// The hidden files a nova-theme killed while it wrote left in it
    /// (write's `.nova.<pid>.<n>.part`): each of a process that is gone. A
    /// live one's is still being written, and this one's own are write's.
    fn clear_stale_parts(&self) {
        for name in self.names() {
            let Some(pid) = part_writer(&name) else {
                continue;
            };
            if pid != process::id() && !Path::new(&format!("/proc/{pid}")).exists() {
                let _ = self.remove(&name);
            }
        }
    }

    pub fn path(&self) -> &Path {
        &self.path
    }

    /// The regular file <name> in it, as it is: None for a link, a folder or
    /// anything else.
    pub fn file(&self, name: &OsStr) -> Option<Metadata> {
        let name = c_name(name).ok()?;
        open_at(&self.dir, &name, O_PATH | O_NOFOLLOW, 0)
            .and_then(|file| file.metadata())
            .ok()
            .filter(Metadata::is_file)
    }

    /// Up to <max> bytes of the regular file <name> in it. A link is not
    /// followed, nor a pipe waited on.
    pub fn read(&self, name: &OsStr, max: u64) -> io::Result<Vec<u8>> {
        let name = c_name(name)?;
        let file = open_at(
            &self.dir,
            &name,
            O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_NOCTTY,
            0,
        )?;
        if !file.metadata()?.is_file() {
            return Err(io::Error::other("not a regular file"));
        }
        let mut bytes = Vec::new();
        file.take(max).read_to_end(&mut bytes)?;
        Ok(bytes)
    }

    /// <name> in it, written whole with <bytes>: into a hidden file made new
    /// there, then renamed over <name>. A reader sees all of it or what was
    /// there before, and a link at <name> is replaced, never followed.
    pub fn write(&self, name: &OsStr, bytes: &[u8]) -> io::Result<()> {
        static PARTS: AtomicUsize = AtomicUsize::new(0);
        let name = c_name(name)?;
        let part = CString::new(format!(
            ".nova.{}.{}.part",
            process::id(),
            PARTS.fetch_add(1, Ordering::Relaxed)
        ))
        .map_err(|_| io::Error::from(ErrorKind::InvalidInput))?;
        // One a killed nova-theme of the same number left.
        let _ = unlink_at(&self.dir, &part);
        let mut file = open_at(
            &self.dir,
            &part,
            O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW,
            0o644,
        )?;
        let written = file.write_all(bytes).and_then(|()| {
            let fd = self.dir.as_raw_fd();
            // SAFETY: an open folder and two valid names.
            match unsafe { renameat(fd, part.as_ptr(), fd, name.as_ptr()) } {
                0 => Ok(()),
                _ => Err(io::Error::last_os_error()),
            }
        });
        if written.is_err() {
            let _ = unlink_at(&self.dir, &part);
        }
        written
    }

    /// The names in it, read through the open folder.
    pub fn names(&self) -> Vec<OsString> {
        fs::read_dir(format!("/proc/self/fd/{}", self.dir.as_raw_fd()))
            .map(|entries| {
                entries
                    .filter_map(|e| e.ok().map(|e| e.file_name()))
                    .collect()
            })
            .unwrap_or_default()
    }

    /// Removes <name> from it: a link itself, never what it names.
    pub fn remove(&self, name: &OsStr) -> io::Result<()> {
        unlink_at(&self.dir, &c_name(name)?)
    }
}

/// The process that wrote <name>, when it is a name write() gives its hidden
/// file: `.nova.<pid>.<n>.part`.
fn part_writer(name: &OsStr) -> Option<u32> {
    let rest = name
        .to_str()?
        .strip_prefix(".nova.")?
        .strip_suffix(".part")?;
    let (pid, n) = rest.split_once('.')?;
    let digits = |s: &str| !s.is_empty() && s.bytes().all(|b| b.is_ascii_digit());
    if !digits(n) || !digits(pid) {
        return None;
    }
    pid.parse().ok()
}

/// A name in a folder: no slash, not `.` or `..`, no NUL.
fn c_name(name: &OsStr) -> io::Result<CString> {
    let bytes = name.as_bytes();
    if bytes.is_empty() || bytes.contains(&b'/') || bytes == b"." || bytes == b".." {
        return Err(io::Error::from(ErrorKind::InvalidInput));
    }
    CString::new(bytes).map_err(|_| io::Error::from(ErrorKind::InvalidInput))
}

fn open_at(dir: &File, name: &CStr, flags: c_int, mode: u32) -> io::Result<File> {
    // SAFETY: an open folder and a valid name; the mode is read with O_CREAT.
    let fd = unsafe { openat(dir.as_raw_fd(), name.as_ptr(), flags | O_CLOEXEC, mode) };
    if fd < 0 {
        return Err(io::Error::last_os_error());
    }
    // SAFETY: a new descriptor, owned by nothing else.
    Ok(unsafe { File::from_raw_fd(fd) })
}

fn unlink_at(dir: &File, name: &CStr) -> io::Result<()> {
    // SAFETY: an open folder and a valid name.
    match unsafe { unlinkat(dir.as_raw_fd(), name.as_ptr(), 0) } {
        0 => Ok(()),
        _ => Err(io::Error::last_os_error()),
    }
}

/// The folder <name> in the open folder <above>, made if it is missing, at
/// <path>; refused when it is a link, no folder, or not this user's own.
fn folder_in(above: &File, name: &OsStr, path: &Path) -> Result<File> {
    let fail = |what: &dyn std::fmt::Display| Error::new(format!("{}: {what}", path.display()));
    let c = c_name(name).map_err(|e| fail(&e))?;
    // SAFETY: an open folder and a valid name.
    let made = match unsafe { mkdirat(above.as_raw_fd(), c.as_ptr(), 0o755) } {
        0 => Ok(()),
        _ => Err(io::Error::last_os_error()),
    };
    let dir = open_at(above, &c, O_RDONLY | O_DIRECTORY | O_NOFOLLOW, 0).map_err(|e| {
        match e.raw_os_error() {
            // O_DIRECTORY says a link is no folder.
            Some(ENOTDIR | ELOOP) => {
                let link = open_at(above, &c, O_PATH | O_NOFOLLOW, 0)
                    .and_then(|f| f.metadata())
                    .is_ok_and(|m| m.file_type().is_symlink());
                fail(&if link {
                    "a link, which is not followed here"
                } else {
                    "not a folder"
                })
            }
            Some(ENOENT) => fail(&made.err().unwrap_or(e)),
            _ => fail(&e),
        }
    })?;
    // SAFETY: geteuid has no preconditions and cannot fail.
    let me = unsafe { geteuid() };
    if dir.metadata().map_err(|e| fail(&e))?.uid() != me {
        return Err(fail(&"not this user's own, so it is not used"));
    }
    Ok(dir)
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::os::unix::fs::symlink;

    fn scratch(name: &str) -> PathBuf {
        let dir = std::env::temp_dir().join(format!("nova-cachedir-{name}.{}", process::id()));
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(dir.join("Documents")).unwrap();
        fs::write(dir.join("Documents/thesis.odt"), "precious").unwrap();
        dir
    }

    #[test]
    fn a_link_at_nova_or_at_the_folder_is_refused() {
        let dir = scratch("links");
        let cache = dir.join("cache/nova");
        fs::create_dir_all(dir.join("cache")).unwrap();
        symlink(dir.join("Documents"), &cache).unwrap();
        let said = CacheDir::open(&cache, "thumbnails").err().unwrap().message;
        assert!(
            said.ends_with("cache/nova: a link, which is not followed here"),
            "{said}"
        );
        assert!(!dir.join("Documents/thumbnails").exists());

        fs::remove_file(&cache).unwrap();
        fs::create_dir(&cache).unwrap();
        symlink(dir.join("Documents"), cache.join("thumbnails")).unwrap();
        let said = CacheDir::open(&cache, "thumbnails").err().unwrap().message;
        assert!(
            said.ends_with("nova/thumbnails: a link, which is not followed here"),
            "{said}"
        );
        fs::write(cache.join("adaptive"), "").unwrap();
        let said = CacheDir::open(&cache, "adaptive").err().unwrap().message;
        assert!(said.ends_with("nova/adaptive: not a folder"), "{said}");

        let made = CacheDir::open(&cache, "theme-previews").unwrap();
        assert_eq!(made.path(), cache.join("theme-previews"));
        assert!(cache.join("theme-previews").is_dir());
        fs::remove_dir_all(&dir).unwrap();
    }

    #[test]
    fn a_folder_of_another_users_is_refused() {
        // A folder in / that is not this user's (in a test's sandbox, /usr
        // may be): nothing is made in /, which is not either.
        // SAFETY: geteuid has no preconditions and cannot fail.
        let me = unsafe { geteuid() };
        let Some(theirs) = ["/proc", "/sys", "/dev", "/etc"]
            .into_iter()
            .find(|dir| fs::symlink_metadata(dir).is_ok_and(|m| m.is_dir() && m.uid() != me))
        else {
            return;
        };
        let said = CacheDir::open(Path::new(theirs), "nova")
            .err()
            .unwrap()
            .message;
        assert_eq!(
            said,
            format!("{theirs}: not this user's own, so it is not used")
        );
    }

    #[test]
    fn files_are_read_written_and_removed_through_no_link() {
        let dir = scratch("files");
        let cache = dir.join("cache/nova");
        let folder = CacheDir::open(&cache, "theme-previews").unwrap();
        let theirs = dir.join("Documents/thesis.odt");
        let at = |name: &str| cache.join("theme-previews").join(name);
        symlink(&theirs, at("nord.svg")).unwrap();

        assert!(folder.file(OsStr::new("nord.svg")).is_none());
        assert!(folder.read(OsStr::new("nord.svg"), 64).is_err());
        folder.write(OsStr::new("nord.svg"), b"<svg/>").unwrap();
        assert_eq!(fs::read(&theirs).unwrap(), b"precious");
        assert!(fs::symlink_metadata(at("nord.svg")).unwrap().is_file());
        assert!(folder.file(OsStr::new("nord.svg")).is_some());
        assert_eq!(folder.read(OsStr::new("nord.svg"), 64).unwrap(), b"<svg/>");
        assert_eq!(folder.read(OsStr::new("nord.svg"), 2).unwrap(), b"<s");
        assert_eq!(folder.names(), [OsString::from("nord.svg")]);

        symlink(&theirs, at("gone.svg")).unwrap();
        folder.remove(OsStr::new("gone.svg")).unwrap();
        assert!(fs::symlink_metadata(at("gone.svg")).is_err());
        assert_eq!(fs::read(&theirs).unwrap(), b"precious");
        for name in ["", ".", "..", "a/b"] {
            assert!(folder.remove(OsStr::new(name)).is_err(), "{name}");
        }
        fs::remove_dir_all(&dir).unwrap();
    }

    #[test]
    fn a_part_a_killed_writer_left_goes_when_the_folder_is_opened() {
        let dir = scratch("parts");
        let cache = dir.join("cache/nova");
        drop(CacheDir::open(&cache, "adaptive").unwrap());
        let at = |name: &str| cache.join("adaptive").join(name);
        // No process has a number above the kernel's most, 4194304; pid 1
        // is there in any pid namespace, and this one's are its own.
        let gone = ".nova.4194305.0.part";
        let link = ".nova.4194306.3.part";
        let mine = format!(".nova.{}.7.part", process::id());
        let kept = [
            mine.as_str(),
            ".nova.1.0.part",
            ".nova.x.0.part",
            ".nova.4194305.part",
            "4194305.0.part",
            "0123456789abcdef.toml",
        ];
        fs::write(at(gone), "half").unwrap();
        symlink(dir.join("Documents/thesis.odt"), at(link)).unwrap();
        for name in kept {
            fs::write(at(name), "x").unwrap();
        }
        let folder = CacheDir::open(&cache, "adaptive").unwrap();
        assert!(fs::symlink_metadata(at(gone)).is_err());
        assert!(fs::symlink_metadata(at(link)).is_err());
        assert_eq!(
            fs::read(dir.join("Documents/thesis.odt")).unwrap(),
            b"precious"
        );
        for name in kept {
            assert!(at(name).is_file(), "{name} is gone");
        }
        // And what is written there now is whole.
        folder.write(OsStr::new("a.toml"), b"new").unwrap();
        assert_eq!(fs::read(at("a.toml")).unwrap(), b"new");
        fs::remove_dir_all(&dir).unwrap();
    }
}
