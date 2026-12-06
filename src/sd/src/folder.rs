//! A folder of Nova's files, opened once, with everything in it done through
//! that open folder, and no link ever followed below the folder it starts
//! from: for one another program could put a link or a pipe in.
//!
//! A link put in place of a folder or a file Nova writes would have Nova
//! write over what it leads to (an SSH key's authorized_keys, .bashrc), and
//! a pipe put in place of a file it reads would have it wait for good. So:
//!
//! - The folder it starts from (the App Center's: `$XDG_STATE_HOME/nova`) is
//!   the user's own, and is followed as it is. Every folder below it is
//!   opened from the one above, none of them a link, and made (0700) where it
//!   is missing.
//! - A file is written whole: to a new file of its own, made only where
//!   nothing is (O_EXCL, a link there too), then renamed over the name,
//!   which replaces a link there rather than following it.
//! - A file is read only where it is one: not a link, a pipe or a device,
//!   and up to a size.
//! - A folder of files is put in place of another whole, and the old one
//!   removed through the folder it is in: a link in it is removed, never
//!   followed.
//! - A folder that is only cleared (`find`) is never made, and in it a file
//!   is removed only where it is one, and a folder only once it is empty: a
//!   link there stays.
//! - What a process killed midway left (a name beginning `.nova-`, then the
//!   process's number) goes when the folder is next opened. The names Nova
//!   writes under first carry 64 bits no other program can guess, so none
//!   can take them all first; one taken is passed over, never written
//!   through.
//!
//! The flags are x86_64's, which Nova is built for alone.

use std::collections::hash_map::RandomState;
use std::ffi::{c_char, CString, OsStr};
use std::fs::{self, File};
use std::hash::{BuildHasher, Hasher};
use std::io::{self, ErrorKind, Read, Write};
use std::os::fd::{AsRawFd, FromRawFd, OwnedFd};
use std::os::unix::ffi::OsStrExt;
use std::os::unix::fs::DirBuilderExt;
use std::path::{Component, Path, PathBuf};
use std::process;
use std::sync::atomic::{AtomicU64, Ordering};

#[cfg(not(target_arch = "x86_64"))]
compile_error!("nova_sd::folder's open flags are x86_64's");

const O_RDONLY: i32 = 0;
const O_WRONLY: i32 = 0o1;
const O_CREAT: i32 = 0o100;
const O_EXCL: i32 = 0o200;
const O_NOCTTY: i32 = 0o400;
const O_NONBLOCK: i32 = 0o4000;
const O_DIRECTORY: i32 = 0o200000;
const O_NOFOLLOW: i32 = 0o400000;
const O_CLOEXEC: i32 = 0o2000000;
const O_PATH: i32 = 0o10000000;
const AT_FDCWD: i32 = -100;
const AT_REMOVEDIR: i32 = 0x200;
const RENAME_EXCHANGE: u32 = 2;
const ENOENT: i32 = 2;
const EEXIST: i32 = 17;
const ENOTDIR: i32 = 20;
const EINVAL: i32 = 22;
const ELOOP: i32 = 40;

/// How deep a folder is removed: Nova's are one deep (the catalog's pages).
const DEPTH: usize = 8;

extern "C" {
    fn openat(dirfd: i32, name: *const c_char, flags: i32, ...) -> i32;
    fn mkdirat(dirfd: i32, name: *const c_char, mode: u32) -> i32;
    fn renameat(olddirfd: i32, old: *const c_char, newdirfd: i32, new: *const c_char) -> i32;
    fn renameat2(
        olddirfd: i32,
        old: *const c_char,
        newdirfd: i32,
        new: *const c_char,
        flags: u32,
    ) -> i32;
    fn unlinkat(dirfd: i32, name: *const c_char, flags: i32) -> i32;
}

/// The files this process has begun, for their names.
static BEGUN: AtomicU64 = AtomicU64::new(0);

/// 64 bits no other program can guess: <n> hashed (SipHash) under the keys
/// std draws from the kernel's randomness for this process.
fn unguessable(n: u64) -> u64 {
    let mut hasher = RandomState::new().build_hasher();
    hasher.write_u64(n);
    hasher.finish()
}

/// A folder, open.
pub struct Folder {
    fd: OwnedFd,
    path: PathBuf,
}

/// <e>, said of <path>.
fn at(path: &Path, e: io::Error) -> io::Error {
    io::Error::new(e.kind(), format!("{}: {e}", path.display()))
}

/// <e> opening <path> with no link followed: a link said as one.
fn link_or(path: &Path, e: io::Error) -> io::Error {
    match e.raw_os_error() {
        // O_DIRECTORY has a link said as ENOTDIR.
        Some(ELOOP | ENOTDIR)
            if fs::symlink_metadata(path).is_ok_and(|m| m.file_type().is_symlink()) =>
        {
            io::Error::new(
                ErrorKind::InvalidInput,
                format!("{}: a link, which is not followed here", path.display()),
            )
        }
        _ => at(path, e),
    }
}

fn c_path(path: &OsStr) -> io::Result<CString> {
    CString::new(path.as_bytes()).map_err(|_| io::Error::from(ErrorKind::InvalidInput))
}

/// A name of a file in a folder: no folder in it, and not . or ..
fn c_name(name: &OsStr) -> io::Result<CString> {
    let bytes = name.as_bytes();
    if bytes.is_empty() || bytes == b"." || bytes == b".." || bytes.contains(&b'/') {
        return Err(io::Error::new(
            ErrorKind::InvalidInput,
            format!("{}: not a name of a file", name.to_string_lossy()),
        ));
    }
    c_path(name)
}

/// What an *at call that opens returned: the descriptor, or the error.
fn opened(fd: i32) -> io::Result<OwnedFd> {
    if fd < 0 {
        return Err(io::Error::last_os_error());
    }
    // SAFETY: a descriptor just opened, and ours alone.
    Ok(unsafe { OwnedFd::from_raw_fd(fd) })
}

/// The error of a call that returns 0 or -1.
fn done(result: i32) -> io::Result<()> {
    if result == 0 {
        Ok(())
    } else {
        Err(io::Error::last_os_error())
    }
}

impl Folder {
    /// Opens <below> in <base>: <base> as it is (an absolute path, made if it
    /// is missing), then each folder of <below> from the one above, made
    /// (0700) where it is missing, none of them a link. <below> is folders'
    /// names alone ("nova/apps"), "" for <base> itself.
    pub fn open(base: &Path, below: &Path) -> io::Result<Folder> {
        let folder = Folder::walk(base, below, true)?.ok_or_else(|| {
            io::Error::new(ErrorKind::NotFound, format!("{}: not made", base.display()))
        })?;
        folder.clear_stale();
        Ok(folder)
    }

    /// Opens <below> in <base> as `open` does, but makes nothing and clears
    /// nothing: None where <base> or a folder of <below> is not there. For
    /// a folder of Nova's that is only read or removed (what an older Nova
    /// kept in the cache).
    pub fn find(base: &Path, below: &Path) -> io::Result<Option<Folder>> {
        Folder::walk(base, below, false)
    }

    /// <below> in <base>, each folder of it made where it is missing when
    /// <make>, and otherwise None where one is not there.
    fn walk(base: &Path, below: &Path, make: bool) -> io::Result<Option<Folder>> {
        if !base.is_absolute() {
            return Err(io::Error::new(
                ErrorKind::InvalidInput,
                format!("{}: not an absolute path", base.display()),
            ));
        }
        if make {
            fs::DirBuilder::new()
                .recursive(true)
                .mode(0o700)
                .create(base)
                .map_err(|e| at(base, e))?;
        }
        let name = c_path(base.as_os_str()).map_err(|e| at(base, e))?;
        // SAFETY: a valid name.
        let mut fd = match opened(unsafe {
            openat(AT_FDCWD, name.as_ptr(), O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        }) {
            Ok(fd) => fd,
            Err(e) if !make && e.raw_os_error() == Some(ENOENT) => return Ok(None),
            Err(e) => return Err(at(base, e)),
        };
        let mut path = base.to_path_buf();
        for part in below.components() {
            let name = match part {
                Component::Normal(name) => name,
                Component::CurDir => continue,
                _ => {
                    return Err(io::Error::new(
                        ErrorKind::InvalidInput,
                        format!("{}: not folders below another", below.display()),
                    ))
                }
            };
            path.push(name);
            let name = c_name(name).map_err(|e| at(&path, e))?;
            // SAFETY: an open folder and a valid name.
            if make && unsafe { mkdirat(fd.as_raw_fd(), name.as_ptr(), 0o700) } != 0 {
                let e = io::Error::last_os_error();
                if e.raw_os_error() != Some(EEXIST) {
                    return Err(at(&path, e));
                }
            }
            // SAFETY: as above.
            fd = match opened(unsafe {
                openat(
                    fd.as_raw_fd(),
                    name.as_ptr(),
                    O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC,
                )
            }) {
                Ok(fd) => fd,
                Err(e) if !make && e.raw_os_error() == Some(ENOENT) => return Ok(None),
                Err(e) => return Err(link_or(&path, e)),
            };
        }
        Ok(Some(Folder { fd, path }))
    }

    /// Its path, as it was opened by: for what is said, and for a reader
    /// that opens a file in it by its path.
    pub fn path(&self) -> &Path {
        &self.path
    }

    /// <name> in it written whole: what reads it finds what was there or
    /// <bytes>, never part of them, and a link there is replaced.
    pub fn write(&self, name: &str, bytes: &[u8]) -> io::Result<()> {
        let to = self.path.join(name);
        c_name(OsStr::new(name)).map_err(|e| at(&to, e))?;
        let (part, mut file) = self
            .begin(|part| self.create(part))
            .map_err(|e| at(&to, e))?;
        let wrote = file
            .write_all(bytes)
            .and_then(|()| self.rename(&part, name));
        drop(file);
        if wrote.is_err() {
            let _ = self.unlink(&part);
        }
        wrote.map_err(|e| at(&to, e))
    }

    /// What <name> in it holds, where it is a file, of at most <most> bytes;
    /// None where nothing is there. A link, a pipe, a device or a folder
    /// there is an error, and none is followed or waited on.
    pub fn read(&self, name: &str, most: u64) -> io::Result<Option<Vec<u8>>> {
        let from = self.path.join(name);
        let c = c_name(OsStr::new(name)).map_err(|e| at(&from, e))?;
        // SAFETY: an open folder and a valid name.
        let fd = unsafe {
            openat(
                self.fd.as_raw_fd(),
                c.as_ptr(),
                O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_NOCTTY | O_CLOEXEC,
            )
        };
        let file = match opened(fd) {
            Ok(fd) => File::from(fd),
            Err(e) if e.raw_os_error() == Some(ENOENT) => return Ok(None),
            Err(e) => return Err(link_or(&from, e)),
        };
        if !file.metadata().map_err(|e| at(&from, e))?.is_file() {
            return Err(io::Error::new(
                ErrorKind::InvalidData,
                format!("{}: not a file", from.display()),
            ));
        }
        let mut bytes = Vec::new();
        file.take(most.saturating_add(1))
            .read_to_end(&mut bytes)
            .map_err(|e| at(&from, e))?;
        if bytes.len() as u64 > most {
            return Err(io::Error::new(
                ErrorKind::InvalidData,
                format!("{}: larger than {most} bytes", from.display()),
            ));
        }
        Ok(Some(bytes))
    }

    /// Whether <name> in it is a file, a link not followed.
    pub fn is_file(&self, name: &str) -> bool {
        self.look(name).is_some_and(|t| t.is_file())
    }

    /// Whether <name> in it is a folder, a link not followed.
    pub fn is_dir(&self, name: &str) -> bool {
        self.look(name).is_some_and(|t| t.is_dir())
    }

    /// The folder <name> in it made anew of <files> (name, text), put in
    /// place of the one there whole, so that a reader finds the old set of
    /// files or the new; the old one is removed.
    pub fn replace_folder(&self, name: &str, files: &[(String, String)]) -> io::Result<()> {
        let to = self.path.join(name);
        c_name(OsStr::new(name)).map_err(|e| at(&to, e))?;
        let (new, ()) = self.begin(|new| self.mkdir(new)).map_err(|e| at(&to, e))?;
        let made = self.child(&new).and_then(|folder| {
            for (file, text) in files {
                c_name(OsStr::new(file))?;
                folder.create(file)?.write_all(text.as_bytes())?;
            }
            Ok(())
        });
        let placed = made.and_then(|()| match self.exchange(&new, name) {
            // <new> holds the old one now.
            Ok(()) => Ok(()),
            Err(e) if e.raw_os_error() == Some(ENOENT) => self.rename(&new, name),
            // A file system without RENAME_EXCHANGE: the old one aside, then
            // the new one in its place.
            Err(e) if e.raw_os_error() == Some(EINVAL) => {
                let (old, ()) = self.begin(|old| self.rename(name, old))?;
                if let Err(e) = self.rename(&new, name) {
                    let _ = self.rename(&old, name);
                    return Err(e);
                }
                let _ = self.remove(&old, 0);
                Ok(())
            }
            Err(e) => Err(e),
        });
        let _ = self.remove(&new, 0);
        placed.map_err(|e| at(&to, e))
    }

    /// <make> done with a name of this process's own,
    /// `.nova-<pid>-<n>-<64 bits>`, one that nothing in it has: one taken
    /// already (another put a file or a link there first) is passed over for
    /// the next, a few times. Without the bits, which no other program can
    /// guess, another could take the next few names first, and every write
    /// would fail.
    fn begin<T>(&self, make: impl Fn(&str) -> io::Result<T>) -> io::Result<(String, T)> {
        let mut tries = 0;
        loop {
            let n = BEGUN.fetch_add(1, Ordering::Relaxed);
            let name = format!(".nova-{}-{n}-{:016x}", process::id(), unguessable(n));
            match make(&name) {
                Ok(made) => return Ok((name, made)),
                Err(e) if e.raw_os_error() == Some(EEXIST) && tries < 16 => tries += 1,
                Err(e) => return Err(e),
            }
        }
    }

    /// A new file <name> in it, the user's alone, made only where nothing
    /// is.
    fn create(&self, name: &str) -> io::Result<File> {
        let c = c_name(OsStr::new(name))?;
        // SAFETY: an open folder and a valid name.
        let fd = unsafe {
            openat(
                self.fd.as_raw_fd(),
                c.as_ptr(),
                O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC,
                0o600,
            )
        };
        Ok(File::from(opened(fd)?))
    }

    fn mkdir(&self, name: &str) -> io::Result<()> {
        let c = c_name(OsStr::new(name))?;
        // SAFETY: an open folder and a valid name.
        done(unsafe { mkdirat(self.fd.as_raw_fd(), c.as_ptr(), 0o700) })
    }

    /// The folder <name> in it, open, where it is one and no link.
    pub fn child(&self, name: &str) -> io::Result<Folder> {
        let path = self.path.join(name);
        let c = c_name(OsStr::new(name))?;
        // SAFETY: an open folder and a valid name.
        let fd = opened(unsafe {
            openat(
                self.fd.as_raw_fd(),
                c.as_ptr(),
                O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC,
            )
        })
        .map_err(|e| link_or(&path, e))?;
        Ok(Folder { fd, path })
    }

    fn rename(&self, from: &str, to: &str) -> io::Result<()> {
        let (from, to) = (c_name(OsStr::new(from))?, c_name(OsStr::new(to))?);
        let fd = self.fd.as_raw_fd();
        // SAFETY: an open folder and valid names.
        done(unsafe { renameat(fd, from.as_ptr(), fd, to.as_ptr()) })
    }

    /// <a> and <b> swapped, at once.
    fn exchange(&self, a: &str, b: &str) -> io::Result<()> {
        let (a, b) = (c_name(OsStr::new(a))?, c_name(OsStr::new(b))?);
        let fd = self.fd.as_raw_fd();
        // SAFETY: an open folder and valid names.
        done(unsafe { renameat2(fd, a.as_ptr(), fd, b.as_ptr(), RENAME_EXCHANGE) })
    }

    fn unlink(&self, name: &str) -> io::Result<()> {
        let c = c_name(OsStr::new(name))?;
        // SAFETY: an open folder and a valid name.
        done(unsafe { unlinkat(self.fd.as_raw_fd(), c.as_ptr(), 0) })
    }

    /// What <name> in it is, a link not followed; None where nothing is.
    fn look(&self, name: &str) -> Option<fs::FileType> {
        let c = c_name(OsStr::new(name)).ok()?;
        // SAFETY: an open folder and a valid name.
        let fd = opened(unsafe {
            openat(
                self.fd.as_raw_fd(),
                c.as_ptr(),
                O_PATH | O_NOFOLLOW | O_CLOEXEC,
            )
        })
        .ok()?;
        File::from(fd).metadata().ok().map(|m| m.file_type())
    }

    /// The names in it (those that are UTF-8).
    pub fn names(&self) -> Vec<String> {
        fs::read_dir(format!("/proc/self/fd/{}", self.fd.as_raw_fd()))
            .map(|entries| {
                entries
                    .flatten()
                    .filter_map(|e| e.file_name().into_string().ok())
                    .collect()
            })
            .unwrap_or_default()
    }

    /// <name> in it removed: a folder with what is in it, <depth> folders
    /// deep at most, through the folders themselves; a link, never what it
    /// leads to.
    fn remove(&self, name: &str, depth: usize) -> io::Result<()> {
        if self.look(name).is_some_and(|t| t.is_dir()) {
            if depth >= DEPTH {
                return Err(io::Error::new(
                    ErrorKind::InvalidInput,
                    format!("{}: folders too deep", self.path.join(name).display()),
                ));
            }
            let folder = self.child(name)?;
            for inside in folder.names() {
                let _ = folder.remove(&inside, depth + 1);
            }
            let c = c_name(OsStr::new(name))?;
            // SAFETY: an open folder and a valid name.
            done(unsafe { unlinkat(self.fd.as_raw_fd(), c.as_ptr(), AT_REMOVEDIR) })
        } else {
            self.unlink(name)
        }
    }

    /// <name> in it removed where it is a file: a link, a folder, a pipe or
    /// a device there is left as it is, and nothing is followed. Whether a
    /// file was removed. (Should another put a link in the file's place
    /// between the look and the removal, it is the link that goes, never
    /// what it leads to.)
    pub fn remove_file(&self, name: &str) -> io::Result<bool> {
        if !self.is_file(name) {
            return Ok(false);
        }
        self.unlink(name).map(|()| true)
    }

    /// The folder <name> in it removed where it is empty; a link there is
    /// no folder, and is left.
    pub fn remove_empty(&self, name: &str) -> io::Result<()> {
        let c = c_name(OsStr::new(name))?;
        // SAFETY: an open folder and a valid name.
        done(unsafe { unlinkat(self.fd.as_raw_fd(), c.as_ptr(), AT_REMOVEDIR) })
    }

    /// Whether <other> is this same folder, by whatever path each was
    /// opened.
    pub fn same(&self, other: &Folder) -> bool {
        use std::os::unix::fs::MetadataExt;
        let id = |folder: &Folder| {
            folder
                .fd
                .try_clone()
                .and_then(|fd| File::from(fd).metadata())
                .map(|m| (m.dev(), m.ino()))
        };
        matches!((id(self), id(other)), (Ok(a), Ok(b)) if a == b)
    }

    /// What a process of Nova's left as it was killed: `.nova-<pid>-…` of a
    /// process that is gone.
    fn clear_stale(&self) {
        for name in self.names() {
            let Some(pid) = name
                .strip_prefix(".nova-")
                .and_then(|rest| rest.split('-').next())
                .and_then(|pid| pid.parse::<u32>().ok())
            else {
                continue;
            };
            if pid != process::id() && !Path::new(&format!("/proc/{pid}")).exists() {
                let _ = self.remove(&name, 0);
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::os::unix::fs::{symlink, PermissionsExt};

    fn scratch(name: &str) -> PathBuf {
        let dir = std::env::temp_dir().join(format!("nova-sd-folder-{name}-{}", process::id()));
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(&dir).unwrap();
        dir
    }

    /// The names in <dir>, sorted.
    fn listed(dir: &Path) -> Vec<String> {
        let mut names: Vec<String> = fs::read_dir(dir)
            .unwrap()
            .flatten()
            .map(|e| e.file_name().into_string().unwrap())
            .collect();
        names.sort();
        names
    }

    #[test]
    fn the_folders_below_are_made_the_users_alone_and_written_whole() {
        let dir = scratch("made");
        let folder = Folder::open(&dir, Path::new("nova/apps")).unwrap();
        assert_eq!(folder.path(), dir.join("nova/apps"));
        let mode = fs::metadata(dir.join("nova")).unwrap().permissions().mode();
        assert_eq!(mode & 0o777, 0o700);
        folder.write("list.json", b"{}").unwrap();
        folder.write("list.json", b"[]").unwrap();
        assert_eq!(fs::read(dir.join("nova/apps/list.json")).unwrap(), b"[]");
        let mode = fs::metadata(dir.join("nova/apps/list.json"))
            .unwrap()
            .permissions()
            .mode();
        assert_eq!(mode & 0o777, 0o600);
        // Nothing of the writing left beside it.
        assert_eq!(listed(&dir.join("nova/apps")), ["list.json"]);
        assert_eq!(
            folder.read("list.json", 2).unwrap().as_deref(),
            Some(&b"[]"[..])
        );
        assert!(folder.read("gone.json", 2).unwrap().is_none());
        assert!(folder.read("list.json", 1).is_err());
        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn a_link_in_place_of_any_folder_below_is_refused_and_nothing_is_written_where_it_leads() {
        let dir = scratch("links");
        let elsewhere = dir.join("elsewhere");
        fs::create_dir_all(elsewhere.join("apps")).unwrap();
        fs::create_dir_all(dir.join("base")).unwrap();
        // The first folder below a link, then the last.
        symlink(&elsewhere, dir.join("base/nova")).unwrap();
        let e = Folder::open(&dir.join("base"), Path::new("nova/apps"))
            .err()
            .unwrap();
        assert!(
            e.to_string().contains("a link, which is not followed here"),
            "{e}"
        );
        fs::remove_file(dir.join("base/nova")).unwrap();
        fs::create_dir(dir.join("base/nova")).unwrap();
        symlink(elsewhere.join("apps"), dir.join("base/nova/apps")).unwrap();
        assert!(Folder::open(&dir.join("base"), Path::new("nova/apps")).is_err());
        assert!(listed(&elsewhere.join("apps")).is_empty());
        // .. is no folder below.
        assert!(Folder::open(&dir.join("base"), Path::new("nova/../elsewhere")).is_err());
        assert!(Folder::open(Path::new("relative"), Path::new("")).is_err());
        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn the_folder_started_from_is_the_users_own_and_followed() {
        let dir = scratch("base");
        fs::create_dir_all(dir.join("real")).unwrap();
        symlink(dir.join("real"), dir.join("cache")).unwrap();
        let folder = Folder::open(&dir.join("cache"), Path::new("nova")).unwrap();
        folder.write("update-check", b"1 v1").unwrap();
        assert!(dir.join("real/nova/update-check").is_file());
        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn a_link_in_place_of_a_file_is_replaced_not_written_through_nor_read() {
        let dir = scratch("file-link");
        let victim = dir.join("authorized_keys");
        fs::write(&victim, "ssh-ed25519 mine").unwrap();
        let folder = Folder::open(&dir, Path::new("cache")).unwrap();
        symlink(&victim, dir.join("cache/update-check")).unwrap();
        assert!(folder.read("update-check", 100).is_err());
        assert!(!folder.is_file("update-check"));
        folder.write("update-check", b"1 v1").unwrap();
        assert_eq!(fs::read_to_string(&victim).unwrap(), "ssh-ed25519 mine");
        assert!(!fs::symlink_metadata(dir.join("cache/update-check"))
            .unwrap()
            .file_type()
            .is_symlink());
        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn a_pipe_is_not_waited_on() {
        let dir = scratch("pipe");
        let folder = Folder::open(&dir, Path::new("")).unwrap();
        let made = std::process::Command::new("mkfifo")
            .arg(dir.join("update-check"))
            .status()
            .unwrap();
        assert!(made.success());
        assert!(folder.read("update-check", 100).is_err());
        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn a_folder_is_replaced_whole_and_a_link_put_in_its_place_is_removed_not_followed() {
        let dir = scratch("pages");
        let folder = Folder::open(&dir, Path::new("apps")).unwrap();
        let one = |name: &str| vec![(name.to_string(), "{}".to_string())];
        folder.replace_folder("pages", &one("a.json")).unwrap();
        assert!(dir.join("apps/pages/a.json").is_file());
        folder.replace_folder("pages", &one("b.json")).unwrap();
        assert_eq!(listed(&dir.join("apps/pages")), ["b.json"]);
        // A link to a folder of the user's in its place: that folder keeps
        // its files.
        let home = dir.join("home");
        fs::create_dir(&home).unwrap();
        fs::write(home.join(".bashrc"), "mine").unwrap();
        fs::remove_dir_all(dir.join("apps/pages")).unwrap();
        symlink(&home, dir.join("apps/pages")).unwrap();
        folder.replace_folder("pages", &one("c.json")).unwrap();
        assert_eq!(listed(&home), [".bashrc"]);
        assert_eq!(listed(&dir.join("apps/pages")), ["c.json"]);
        // Nothing of the writing left beside it.
        assert_eq!(listed(&dir.join("apps")), ["pages"]);
        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn names_another_took_first_stop_no_write_and_none_is_written_through() {
        let dir = scratch("planted");
        let folder = Folder::open(&dir, Path::new("apps")).unwrap();
        let victim = dir.join("victim");
        fs::write(&victim, "mine").unwrap();
        // Every name of this process's a count alone would give it next,
        // with room for the other tests', each a link to a file of the
        // user's.
        let next = BEGUN.load(Ordering::Relaxed);
        for n in 0..next + 1024 {
            symlink(
                &victim,
                dir.join(format!("apps/.nova-{}-{n}", process::id())),
            )
            .unwrap();
        }
        folder.write("list.json", b"{}").unwrap();
        folder
            .replace_folder("pages", &[("a.json".to_string(), "{}".to_string())])
            .unwrap();
        assert_eq!(fs::read(dir.join("apps/list.json")).unwrap(), b"{}");
        assert!(dir.join("apps/pages/a.json").is_file());
        assert_eq!(fs::read_to_string(&victim).unwrap(), "mine");
        // No two names alike, nor guessable from the count.
        let (a, ()) = folder.begin(|_| Ok(())).unwrap();
        let (b, ()) = folder.begin(|_| Ok(())).unwrap();
        assert_ne!(a.rsplit('-').next(), b.rsplit('-').next());
        assert_eq!(a.rsplit('-').next().unwrap().len(), 16);
        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn what_a_process_that_is_gone_left_goes_and_nothing_else() {
        let dir = scratch("stale");
        fs::create_dir_all(dir.join("apps/.nova-999999999-0.new")).unwrap();
        fs::write(dir.join("apps/.nova-999999999-0.new/a.json"), "{}").unwrap();
        fs::write(dir.join("apps/.nova-999999999-1.part"), "{").unwrap();
        let mine = format!(".nova-{}-0.part", process::id());
        fs::write(dir.join("apps").join(&mine), "{").unwrap();
        fs::write(dir.join("apps/.nova-notes"), "kept").unwrap();
        fs::write(dir.join("apps/list.json"), "{}").unwrap();
        Folder::open(&dir, Path::new("apps")).unwrap();
        let mut kept = vec![mine, ".nova-notes".to_string(), "list.json".to_string()];
        kept.sort();
        assert_eq!(listed(&dir.join("apps")), kept);
        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn a_folder_found_is_never_made_and_a_link_below_is_refused() {
        let dir = scratch("find");
        assert!(Folder::find(&dir.join("cache"), Path::new("nova/apps"))
            .unwrap()
            .is_none());
        fs::create_dir_all(dir.join("cache/nova")).unwrap();
        assert!(Folder::find(&dir.join("cache"), Path::new("nova/apps"))
            .unwrap()
            .is_none());
        assert_eq!(listed(&dir.join("cache/nova")), Vec::<String>::new());
        fs::create_dir_all(dir.join("elsewhere")).unwrap();
        symlink(dir.join("elsewhere"), dir.join("cache/nova/apps")).unwrap();
        assert!(Folder::find(&dir.join("cache"), Path::new("nova/apps")).is_err());
        fs::remove_file(dir.join("cache/nova/apps")).unwrap();
        fs::create_dir(dir.join("cache/nova/apps")).unwrap();
        // Found, and what a process that is gone left there is not cleared.
        fs::write(dir.join("cache/nova/apps/.nova-999999999-0.part"), "{").unwrap();
        let found = Folder::find(&dir.join("cache"), Path::new("nova/apps"))
            .unwrap()
            .unwrap();
        assert_eq!(found.path(), dir.join("cache/nova/apps"));
        assert_eq!(found.names(), [".nova-999999999-0.part"]);
        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn only_a_file_or_an_empty_folder_is_removed_and_no_link_is_followed() {
        let dir = scratch("remove");
        let folder = Folder::open(&dir, Path::new("apps")).unwrap();
        fs::write(dir.join("mine"), "kept").unwrap();
        fs::create_dir_all(dir.join("theirs")).unwrap();
        fs::write(dir.join("theirs/file"), "kept").unwrap();
        fs::write(dir.join("apps/list.json"), "{}").unwrap();
        symlink(dir.join("mine"), dir.join("apps/catalog.json")).unwrap();
        symlink(dir.join("theirs"), dir.join("apps/pages")).unwrap();
        fs::create_dir_all(dir.join("apps/full")).unwrap();
        fs::write(dir.join("apps/full/a.json"), "{}").unwrap();
        fs::create_dir_all(dir.join("apps/empty")).unwrap();
        assert!(folder.remove_file("list.json").unwrap());
        assert!(!folder.remove_file("list.json").unwrap());
        assert!(!folder.remove_file("catalog.json").unwrap());
        assert!(!folder.remove_file("full").unwrap());
        assert!(folder.remove_empty("pages").is_err());
        assert!(folder.remove_empty("full").is_err());
        folder.remove_empty("empty").unwrap();
        assert_eq!(listed(&dir.join("apps")), ["catalog.json", "full", "pages"]);
        assert_eq!(fs::read_to_string(dir.join("mine")).unwrap(), "kept");
        assert_eq!(listed(&dir.join("theirs")), ["file"]);
        // The same folder by another path; another folder is not.
        let again = Folder::open(&dir, Path::new("apps")).unwrap();
        assert!(folder.same(&again));
        assert!(!folder.same(&folder.child("full").unwrap()));
        let _ = fs::remove_dir_all(&dir);
    }
}
