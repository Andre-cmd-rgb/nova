//! A picture handed to `bg add`, opened once and copied from that one open
//! file: what is checked is what is copied, whatever is renamed or swapped
//! at its path meanwhile. The greeter's copy of the background
//! (`nova-theme greeter-copy`, which nova-theme-apply's mirror runs) and the
//! lock's backdrop, both readable by all, are made so too, of the file
//! `named_by` reaches: a link on the way is followed only where no app can
//! have made it (`Followed`). An app that can write to the Pictures folder
//! could otherwise turn the background shown into a link to an SSH key, and
//! the mirror would copy the key.
//!
//! An app's picture (the desktop portal's Set as Background) may be a link a
//! sandboxed app made in its own folder to a file it cannot read itself, an
//! SSH key, so for it no link is followed anywhere in the path
//! (openat2's RESOLVE_NO_SYMLINKS); the user's own (`nova theme bg add`,
//! Settings' Add…) may come through one. Either way it is a regular file of
//! at most `MOST` bytes that begins as a JPEG, PNG, GIF, WebP or SVG
//! does, and nothing else is copied: no device, pipe or /proc file, no key or
//! text named .jpg, and no BMP, which the libvips the thumbnails and colors
//! are made with cannot read.
//!
//! The folder it goes into is opened once too, and everything in it is done
//! through that open folder. For an app's picture the folder may not be a
//! link itself: an app that can write to the Pictures folder could otherwise
//! turn ~/Pictures/Wallpapers into a link to ~/.config/autostart.
//!
//! The copy is written to a hidden file in the folder, then given its name
//! with a rename that never replaces a file (RENAME_NOREPLACE, which FAT and
//! exFAT have too; where a file system lacks it, some FUSE ones, a hard
//! link, else a file made only if none is there, which a reader may see
//! half written), so nothing is written over. A hidden file a killed copy
//! left is removed by the next: one of a process that is gone, or of this
//! one's number, which an earlier process had. A file there already with the
//! same bytes is taken for the same picture; one compared is never a link
//! followed. Its name is the picture's own, without what would not show as
//! itself. What a picture is, and what shows as itself, kind.rs says.

use std::ffi::{c_char, CStr, CString, OsStr, OsString};
use std::fs::{self, File, OpenOptions};
use std::io::{self, ErrorKind, Read, Seek, SeekFrom, Write};
use std::os::fd::{AsFd, AsRawFd, FromRawFd, OwnedFd};
use std::os::unix::ffi::{OsStrExt, OsStringExt};
use std::os::unix::fs::{FileExt, MetadataExt, OpenOptionsExt};
use std::path::{Component, Path, PathBuf};
use std::process;

use crate::error::{bail, Context, Error, Result};
use crate::kind::{kind, shows_as_itself, HEAD, MOST};
use crate::paths::Paths;
use crate::sys::{
    O_CLOEXEC, O_CREAT, O_DIRECTORY, O_EXCL, O_NOCTTY, O_NOFOLLOW, O_NONBLOCK, O_PATH, O_RDONLY,
    O_RDWR, O_WRONLY, SYS_OPENAT2,
};

/// The longest name a file may have on Linux's file systems, in bytes.
const NAME_MAX: usize = 255;

const AT_FDCWD: i32 = -100;
const RESOLVE_NO_SYMLINKS: u64 = 0x04;
const RENAME_NOREPLACE: u32 = 1;
const EEXIST: i32 = 17;
const ENOTDIR: i32 = 20;
const EINVAL: i32 = 22;
const ELOOP: i32 = 40;
const ENAMETOOLONG: i32 = 36;
/// The most links one path is followed through, as the kernel's.
const LINKS_MAX: usize = 40;

#[repr(C)]
struct OpenHow {
    flags: u64,
    mode: u64,
    resolve: u64,
}

extern "C" {
    fn syscall(number: i64, ...) -> i64;
    fn openat(dirfd: i32, name: *const c_char, flags: i32, ...) -> i32;
    fn mkdirat(dirfd: i32, name: *const c_char, mode: u32) -> i32;
    fn renameat2(
        olddirfd: i32,
        old: *const c_char,
        newdirfd: i32,
        new: *const c_char,
        flags: u32,
    ) -> i32;
    fn linkat(
        olddirfd: i32,
        old: *const c_char,
        newdirfd: i32,
        new: *const c_char,
        flags: i32,
    ) -> i32;
    fn unlinkat(dirfd: i32, name: *const c_char, flags: i32) -> i32;
    fn readlinkat(dirfd: i32, name: *const c_char, buf: *mut u8, size: usize) -> isize;
}

/// A name within a folder, for the *at calls.
fn c_name(name: &OsStr) -> io::Result<CString> {
    CString::new(name.as_bytes()).map_err(|_| io::Error::from(ErrorKind::InvalidInput))
}

/// A name of a file in a folder, for Folder's own *at calls: never empty,
/// `.` or `..`, nor with a `/` in it, each of which reaches outside the
/// open folder, or into it through a link in it (`folder("a/b")` followed
/// a link `a`). Not c_name's rule: `reach` opens "/" with it.
fn entry_name(name: &OsStr) -> io::Result<CString> {
    let bytes = name.as_bytes();
    if bytes.is_empty() || bytes == b"." || bytes == b".." || bytes.contains(&b'/') {
        return Err(io::Error::new(
            ErrorKind::InvalidInput,
            format!("{:?} is no name of a file in a folder", name),
        ));
    }
    c_name(name)
}

/// What an *at call returned: the descriptor, or the error it set.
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

/// Whether links in a picture's path are followed.
#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum Links {
    Follow,
    Refuse,
}

/// A picture, open.
pub struct Picture {
    file: File,
    /// The path it was asked for by.
    asked: PathBuf,
    /// Where the file opened is.
    pub real: PathBuf,
    /// Its first bytes, read already.
    head: Vec<u8>,
    /// What it is, as a file name's extension.
    kind: &'static str,
}

/// Opens <path> as a picture to copy.
pub fn open(path: &Path, links: Links) -> Result<Picture> {
    let file = match links {
        Links::Follow => OpenOptions::new()
            .read(true)
            // A pipe would hold the open up until something wrote to it.
            .custom_flags(O_NONBLOCK | O_NOCTTY)
            .open(path),
        Links::Refuse => open_no_links(path),
    }
    .map_err(|e| match e.raw_os_error() {
        // A link where none may be.
        Some(ELOOP) => Error::new(format!(
            "{}: a link, which is not followed here",
            path.display()
        )),
        _ => Error::new(format!("{}: {e}", path.display())),
    })?;
    checked(file, path)
}

/// The picture open on the standard input (the desktop portal's, opened
/// once and named on its card), as open() gives one, read from its start:
/// what it is said to be is where the file is.
pub fn standard_input() -> Result<Picture> {
    let said = "the standard input";
    let file = File::from(io::stdin().as_fd().try_clone_to_owned().context(said)?);
    let Some(path) = fs::read_link("/proc/self/fd/0")
        .ok()
        .filter(|p| p.is_absolute())
    else {
        bail!("{said}: not a picture Nova can show (not a file)");
    };
    if file.metadata().context(said)?.is_file() {
        (&file).seek(SeekFrom::Start(0)).context(path.display())?;
    }
    checked(file, &path)
}

/// <file>, open, as a picture to copy: a regular file of `MOST` bytes at
/// most that begins as a picture does. <path> is what it is said to be.
fn checked(file: File, path: &Path) -> Result<Picture> {
    let meta = file.metadata().context(path.display())?;
    if !meta.is_file() {
        bail!(
            "{}: not a picture Nova can show (not a file)",
            path.display()
        );
    }
    if meta.len() > MOST {
        bail!("{}: larger than {} MB", path.display(), MOST >> 20);
    }
    let mut head = Vec::with_capacity(HEAD);
    (&file)
        .take(HEAD as u64)
        .read_to_end(&mut head)
        .context(path.display())?;
    let Some(kind) = kind(&head) else {
        bail!("{}: not a picture Nova can show", path.display());
    };
    let real = fs::read_link(format!("/proc/self/fd/{}", file.as_raw_fd()))
        .ok()
        .filter(|p| p.is_absolute())
        .unwrap_or_else(|| path.to_path_buf());
    Ok(Picture {
        file,
        asked: path.to_path_buf(),
        real,
        head,
        kind,
    })
}

/// The folders a link is followed in, for the greeter's copy and the
/// backdrop: those no app can make a link in. A folder of root's that only
/// root may write to (/ itself, where /home may be a link, and /usr); the
/// home folder itself, where ~/Pictures may be a link to a data drive; and
/// ~/.config and Nova's state folder, with what is in them (a dotfile
/// manager's links, and Nova's own current/background and current/theme).
/// Never one in the Pictures folder or another of the home's, which an app
/// given that folder writes to, nor one in /proc, whose links name a
/// process's files.
pub struct Followed {
    home: Option<PathBuf>,
    within: Vec<PathBuf>,
    proc: Option<u64>,
}

impl Followed {
    pub fn of(paths: &Paths) -> Followed {
        let real = |p: &Path| fs::canonicalize(p).ok();
        Followed {
            home: real(&paths.home),
            within: [paths.config.parent(), Some(paths.state.as_path())]
                .into_iter()
                .flatten()
                .filter_map(real)
                .collect(),
            proc: fs::metadata("/proc").ok().map(|m| m.dev()),
        }
    }

    /// Whether a link in <dir>, open, is followed.
    fn in_folder(&self, dir: &File) -> bool {
        let Ok(meta) = dir.metadata() else {
            return false;
        };
        if Some(meta.dev()) == self.proc {
            return false;
        }
        if meta.uid() == 0 && meta.mode() & 0o022 == 0 {
            return true;
        }
        let Some(path) = where_is(dir) else {
            return false;
        };
        self.home.as_ref() == Some(&path) || self.within.iter().any(|w| path.starts_with(w))
    }
}

/// Where the file or folder open as <file> is now.
fn where_is(file: &File) -> Option<PathBuf> {
    fs::read_link(format!("/proc/self/fd/{}", file.as_raw_fd()))
        .ok()
        .filter(|p| p.is_absolute())
}

/// One step of a path: from the root, up, or into a name.
enum Step {
    Root,
    Up,
    Into(std::ffi::OsString),
}

fn steps(path: &Path) -> Vec<Step> {
    let mut steps: Vec<Step> = path
        .components()
        .filter_map(|c| match c {
            Component::RootDir => Some(Step::Root),
            Component::ParentDir => Some(Step::Up),
            Component::Normal(name) => Some(Step::Into(name.to_owned())),
            Component::CurDir | Component::Prefix(_) => None,
        })
        .collect();
    // Taken from the end.
    steps.reverse();
    steps
}

/// The picture <link> names (current/background, or any path), reached one
/// folder at a time, each opened as it is reached and the next looked for in
/// that one open folder: a link is followed only in a folder `Followed`
/// allows, and read from the link opened, so that swapping a part of the
/// path for a link meanwhile reaches nothing more. The file opened is the
/// one checked, a picture as `open` checks one, and the one copied.
pub fn named_by(paths: &Paths, link: &Path) -> Result<Picture> {
    let (file, path) = reach(link, &Followed::of(paths))?;
    checked(file, &path)
}

/// <path> opened for reading as `named_by` reaches it, and where it is.
fn reach(path: &Path, followed: &Followed) -> Result<(File, PathBuf)> {
    let fail = |at: &Path, e: io::Error| Error::new(format!("{}: {e}", at.display()));
    let start = if path.is_absolute() { "/" } else { "." };
    let mut dir = open_path(AT_FDCWD, OsStr::new(start), O_DIRECTORY)
        .map_err(|e| fail(Path::new(start), e))?;
    let mut todo = steps(path);
    let mut links = 0;
    while let Some(step) = todo.pop() {
        let name = match step {
            Step::Root => OsStr::new("/").to_owned(),
            Step::Up => OsStr::new("..").to_owned(),
            Step::Into(name) => name,
        };
        // What is said of it: where it is.
        let at = match where_is(&dir) {
            Some(here) if name != "/" => here.join(&name),
            _ => PathBuf::from(&name),
        };
        let from = if name == "/" {
            AT_FDCWD
        } else {
            dir.as_raw_fd()
        };
        let file = open_path(from, &name, O_NOFOLLOW).map_err(|e| fail(&at, e))?;
        let meta = file.metadata().map_err(|e| fail(&at, e))?;
        if meta.file_type().is_symlink() {
            if !followed.in_folder(&dir) {
                bail!("{}: a link, which is not followed here", at.display());
            }
            links += 1;
            if links > LINKS_MAX {
                return Err(fail(&at, io::Error::from_raw_os_error(ELOOP)));
            }
            let target = read_link_open(&file).map_err(|e| fail(&at, e))?;
            // Its steps next, then what was left of the path.
            todo.extend(steps(&target));
            continue;
        }
        if todo.is_empty() {
            if !meta.is_file() {
                bail!("{}: not a picture Nova can show (not a file)", at.display());
            }
            // The very file looked at, opened for reading through its
            // descriptor.
            let read = OpenOptions::new()
                .read(true)
                .custom_flags(O_NONBLOCK | O_NOCTTY)
                .open(format!("/proc/self/fd/{}", file.as_raw_fd()))
                .map_err(|e| fail(&at, e))?;
            return Ok((read, at));
        }
        if !meta.is_dir() {
            return Err(fail(&at, io::Error::from_raw_os_error(ENOTDIR)));
        }
        dir = file;
    }
    bail!(
        "{}: not a picture Nova can show (not a file)",
        path.display()
    )
}

/// <name> in the folder <dir> (or AT_FDCWD) opened as a place only (O_PATH),
/// with <flags> besides.
fn open_path(dir: i32, name: &OsStr, flags: i32) -> io::Result<File> {
    let name = c_name(name)?;
    // SAFETY: an open folder (or AT_FDCWD) and a valid name.
    let fd = unsafe { openat(dir, name.as_ptr(), O_PATH | O_CLOEXEC | flags) };
    Ok(File::from(opened(fd)?))
}

/// What the link open as <link> (O_PATH, not followed) says.
fn read_link_open(link: &File) -> io::Result<PathBuf> {
    let mut buf = vec![0u8; 4096];
    // SAFETY: an open link, an empty name (the link itself), and a buffer of
    // the size given.
    let got = unsafe { readlinkat(link.as_raw_fd(), c"".as_ptr(), buf.as_mut_ptr(), buf.len()) };
    if got < 0 {
        return Err(io::Error::last_os_error());
    }
    let got = got as usize;
    if got >= buf.len() {
        return Err(io::Error::from_raw_os_error(ENAMETOOLONG));
    }
    buf.truncate(got);
    Ok(PathBuf::from(std::ffi::OsString::from_vec(buf)))
}

/// <path> opened for reading with no link followed in any part of it.
fn open_no_links(path: &Path) -> io::Result<File> {
    let name = CString::new(path.as_os_str().as_bytes())
        .map_err(|_| io::Error::from(ErrorKind::InvalidInput))?;
    let how = OpenHow {
        flags: (O_RDONLY | O_NONBLOCK | O_NOCTTY | O_CLOEXEC) as u64,
        mode: 0,
        resolve: RESOLVE_NO_SYMLINKS,
    };
    // SAFETY: a valid name and open_how, of the size given.
    let fd = unsafe {
        syscall(
            SYS_OPENAT2,
            AT_FDCWD as i64,
            name.as_ptr(),
            &how as *const OpenHow,
            std::mem::size_of::<OpenHow>(),
        )
    };
    Ok(File::from(opened(fd as i32)?))
}

/// A folder <name> in Nova's state folder (the thumbnails, the theme
/// picker's previews, the copies of Nova's wallpaper drawn for the screens),
/// opened refusing links from it down. Not ~/.cache, where they were: a
/// Flatpak app given `xdg-cache` may write there, and could turn a folder
/// into a link to one of the user's, whose files the pruning then deleted,
/// or put a file of its own where Nova would show or decode one.
///
/// Nova's state folder itself may be a link, as the folders above it may: a
/// home whose ~/.local/state is kept elsewhere is the user's choice, and
/// whatever could make that link could change the state folder itself. It
/// must never lead into a folder apps can write to (~/.cache, ~/Pictures):
/// nothing in it would be Nova's alone then.
pub fn state_folder(paths: &Paths, name: &str) -> Result<Folder> {
    Folder::open(&paths.state, Links::Follow)?.folder(name)
}

/// The folder pictures are copied into, open: what is done in it is done in
/// this folder, whatever its path comes to name meanwhile.
pub struct Folder {
    fd: OwnedFd,
    /// Its path, for what is said and for where a copy is.
    path: PathBuf,
}

impl Folder {
    /// Opens <dir>, made if it is missing. With Links::Refuse <dir> may not
    /// be a link itself; the folders above it are the user's own, and may.
    pub fn open(dir: &Path, links: Links) -> Result<Folder> {
        let (Some(above), Some(name)) = (dir.parent(), dir.file_name()) else {
            bail!("{}: not a folder to copy into", dir.display());
        };
        fs::create_dir_all(above).context(above.display())?;
        let above = File::open(above).context(above.display())?;
        Folder::open_in(above.as_fd(), name, links, dir.to_path_buf())
    }

    /// The folder <name> in it, made if it is missing, and never through a
    /// link: opened from a Folder refusing links, no part of its path below
    /// the user's own folders is one.
    pub fn folder(&self, name: &str) -> Result<Folder> {
        Folder::open_in(
            self.fd.as_fd(),
            OsStr::new(name),
            Links::Refuse,
            self.path.join(name),
        )
    }

    /// <name> in the open folder <above>, made if it is missing; <dir> is
    /// its path, for what is said of it.
    fn open_in(
        above: std::os::fd::BorrowedFd,
        name: &OsStr,
        links: Links,
        dir: PathBuf,
    ) -> Result<Folder> {
        let name = entry_name(name).context(dir.display())?;
        // SAFETY: an open folder and a valid name.
        if unsafe { mkdirat(above.as_raw_fd(), name.as_ptr(), 0o755) } != 0 {
            let e = io::Error::last_os_error();
            if e.raw_os_error() != Some(EEXIST) {
                return Err(e).context(dir.display());
            }
        }
        let nofollow = if links == Links::Refuse {
            O_NOFOLLOW
        } else {
            0
        };
        // SAFETY: as above.
        let fd = opened(unsafe {
            openat(
                above.as_raw_fd(),
                name.as_ptr(),
                O_RDONLY | O_DIRECTORY | O_CLOEXEC | nofollow,
            )
        })
        .map_err(|e| match e.raw_os_error() {
            // A link where none may be: O_DIRECTORY has it said as ENOTDIR.
            Some(ELOOP | ENOTDIR)
                if fs::symlink_metadata(&dir).is_ok_and(|m| m.file_type().is_symlink()) =>
            {
                Error::new(format!(
                    "{}: a link, which is not followed here",
                    dir.display()
                ))
            }
            Some(ENOTDIR) => Error::new(format!("{}: not a folder", dir.display())),
            _ => Error::new(format!("{}: {e}", dir.display())),
        })?;
        let folder = Folder { fd, path: dir };
        folder.clear_stale();
        Ok(folder)
    }

    /// The hidden copies a nova-theme killed midway left: by any process
    /// that is gone, or by one that had this one's number. None is made
    /// before this, and one process copies one picture at a time.
    fn clear_stale(&self) {
        let Ok(entries) = fs::read_dir(format!("/proc/self/fd/{}", self.fd.as_raw_fd())) else {
            return;
        };
        for entry in entries.flatten() {
            let name = entry.file_name();
            let Some(pid) = name
                .to_str()
                .and_then(|n| n.strip_prefix(".nova-theme-"))
                .and_then(|n| n.strip_suffix(".part"))
                .and_then(|n| n.split('-').next())
                .and_then(|n| n.parse::<u32>().ok())
            else {
                continue;
            };
            if pid == process::id() || !Path::new(&format!("/proc/{pid}")).exists() {
                let _ = self.unlink(&name);
            }
        }
    }

    /// Opens <name> in it, never following it if a link.
    fn open_at(&self, name: &OsStr, flags: i32, mode: u32) -> io::Result<File> {
        let name = entry_name(name)?;
        // SAFETY: an open folder and a valid name.
        let fd = unsafe {
            openat(
                self.fd.as_raw_fd(),
                name.as_ptr(),
                flags | O_NOFOLLOW | O_CLOEXEC,
                mode,
            )
        };
        Ok(File::from(opened(fd)?))
    }

    fn unlink(&self, name: &OsStr) -> io::Result<()> {
        let name = entry_name(name)?;
        // SAFETY: an open folder and a valid name.
        done(unsafe { unlinkat(self.fd.as_raw_fd(), name.as_ptr(), 0) })
    }

    /// What <name> in it is, a link not followed; None where nothing is.
    pub fn look(&self, name: &OsStr) -> io::Result<Option<fs::Metadata>> {
        match self.open_at(name, O_PATH, 0) {
            Ok(file) => file.metadata().map(Some),
            Err(e) if e.kind() == ErrorKind::NotFound => Ok(None),
            Err(e) => Err(e),
        }
    }

    /// Its path, as it was opened by.
    pub fn path(&self) -> &Path {
        &self.path
    }

    /// Whether <name> in it is a regular file, a link not followed.
    pub fn has_file(&self, name: &OsStr) -> bool {
        self.look(name)
            .is_ok_and(|meta| meta.is_some_and(|m| m.is_file()))
    }

    /// A new file <name> in it, to write: never one that is there already,
    /// a link included.
    pub fn create_new(&self, name: &OsStr) -> io::Result<File> {
        self.open_at(name, O_WRONLY | O_CREAT | O_EXCL, 0o644)
    }

    /// <from> in it named <to>, over what had that name: a link there is
    /// replaced, never followed.
    pub fn rename(&self, from: &OsStr, to: &OsStr) -> io::Result<()> {
        let (from, to) = (entry_name(from)?, entry_name(to)?);
        // SAFETY: an open folder and valid names.
        done(unsafe {
            renameat2(
                self.fd.as_raw_fd(),
                from.as_ptr(),
                self.fd.as_raw_fd(),
                to.as_ptr(),
                0,
            )
        })
    }

    /// <name> removed from it, a link as itself; a folder is left.
    pub fn remove(&self, name: &OsStr) -> io::Result<()> {
        self.unlink(name)
    }

    /// What the regular file <name> in it holds, of <most> bytes at most
    /// (a file planted there could be of any size); a link is not followed.
    pub fn read(&self, name: &OsStr, most: u64) -> io::Result<Vec<u8>> {
        let file = self.open_at(name, O_RDONLY | O_NONBLOCK | O_NOCTTY, 0)?;
        let meta = file.metadata()?;
        if !meta.is_file() {
            return Err(io::Error::other("not a file"));
        }
        let too_large = || io::Error::other(format!("larger than {most} bytes"));
        if meta.len() > most {
            return Err(too_large());
        }
        let mut bytes = Vec::with_capacity(meta.len() as usize);
        file.take(most + 1).read_to_end(&mut bytes)?;
        if bytes.len() as u64 > most {
            return Err(too_large());
        }
        Ok(bytes)
    }

    /// <name> in it, written whole with <bytes>, over what had that name (a
    /// link there replaced, never followed): first into a hidden file of its
    /// own, so that no reader sees it half written.
    pub fn write(&self, name: &OsStr, bytes: &[u8]) -> io::Result<()> {
        let mut part = Part::new(self)?;
        part.file.write_all(bytes)?;
        self.rename(OsStr::from_bytes(part.name.as_bytes()), name)?;
        part.kept = true;
        Ok(())
    }

    /// The names in it.
    pub fn names(&self) -> Vec<OsString> {
        fs::read_dir(format!("/proc/self/fd/{}", self.fd.as_raw_fd()))
            .map(|entries| entries.flatten().map(|e| e.file_name()).collect())
            .unwrap_or_default()
    }
}

/// The folder Nova's wallpaper is saved in (wallpaper::save).
impl crate::wallpaper::Folder for Folder {
    fn path(&self) -> &Path {
        Folder::path(self)
    }
    fn create_new(&self, name: &OsStr) -> io::Result<File> {
        Folder::create_new(self, name)
    }
    fn rename(&self, from: &OsStr, to: &OsStr) -> io::Result<()> {
        Folder::rename(self, from, to)
    }
    fn remove(&self, name: &OsStr) -> io::Result<()> {
        Folder::remove(self, name)
    }
}

impl Picture {
    /// What it is, as a file name's extension.
    pub fn kind(&self) -> &'static str {
        self.kind
    }

    pub fn metadata(&self) -> io::Result<fs::Metadata> {
        self.file.metadata()
    }

    /// Writes it all to <out>, the first bytes read already and the rest, of
    /// `MOST` bytes at most; a failure to write names <to>. How many there
    /// were.
    fn write_to(&mut self, out: &mut impl Write, to: &Path) -> Result<u64> {
        out.write_all(&self.head).context(to.display())?;
        let mut copied = self.head.len() as u64;
        let mut buf = vec![0; 1 << 16];
        loop {
            let got = match self.file.read(&mut buf) {
                Ok(0) => return Ok(copied),
                Ok(got) => got,
                Err(e) if e.kind() == ErrorKind::Interrupted => continue,
                Err(e) => return Err(e).context(self.asked.display()),
            };
            copied += got as u64;
            if copied > MOST {
                bail!("{}: larger than {} MB", self.asked.display(), MOST >> 20);
            }
            out.write_all(&buf[..got]).context(to.display())?;
        }
    }

    /// Writes it to <out> whole (`nova-theme greeter-copy`); a failure to
    /// write names <to>.
    pub fn copy_to(mut self, out: &mut impl Write, to: &Path) -> Result<()> {
        self.write_to(out, to)?;
        out.flush().context(to.display())
    }

    /// The name its copy takes: its own, what is not UTF-8 in it as � (as
    /// the portal's card said it), without what would not show as itself
    /// (kind.rs's rule, the card's: a line break or a terminal's escape
    /// would break a listing, a mark that turns text around shows a name
    /// ending in "gpj.exe" as "exe.jpg"), a space of another kind made a
    /// space, unless that leaves it hidden or empty; cut so that
    /// "name (9999).ext" still fits.
    fn name(&self) -> (String, String) {
        let own = self
            .asked
            .file_name()
            .map(|n| {
                n.to_string_lossy()
                    .chars()
                    .filter_map(|c| match c {
                        c if shows_as_itself(c) => Some(c),
                        c if c.is_whitespace() => Some(' '),
                        _ => None,
                    })
                    .collect::<String>()
            })
            .filter(|n| !n.is_empty() && !n.starts_with('.'));
        let name = own.unwrap_or_else(|| format!("picture.{}", self.kind));
        let (stem, extension) = match name.rfind('.') {
            Some(at) if at > 0 => (&name[..at], &name[at..]),
            _ => (name.as_str(), ""),
        };
        let mut room = NAME_MAX.saturating_sub(extension.len() + " (9999)".len());
        while room > 0 && !stem.is_char_boundary(room.min(stem.len())) {
            room -= 1;
        }
        (
            stem[..room.min(stem.len())].to_owned(),
            extension.to_owned(),
        )
    }

    /// Copies it into <folder> under its own name, or "name (2).ext" and on
    /// where another file has it; a file there with its bytes already is
    /// taken for it. Where the copy is.
    pub fn copy_into(mut self, folder: &Folder) -> Result<PathBuf> {
        let (stem, extension) = self.name();
        // What a failure to write says: where the copy was going.
        let to = folder.path.join(format!("{stem}{extension}"));
        let mut part = Part::new(folder).context(to.display())?;
        let copied = self.write_to(&mut part.file, &to)?;
        let mut n = 1;
        loop {
            let name = if n == 1 {
                format!("{stem}{extension}")
            } else {
                format!("{stem} ({n}){extension}")
            };
            let candidate = folder.path.join(&name);
            let name = OsStr::new(&name);
            if let Some(meta) = folder.look(name).context(candidate.display())? {
                if meta.is_file()
                    && meta.len() == copied
                    && same_bytes(&part.file, folder, name).unwrap_or(false)
                {
                    return Ok(candidate);
                }
                n += 1;
                continue;
            }
            match part.keep_as(name) {
                Ok(()) => return Ok(candidate),
                // Made there meanwhile: looked at again.
                Err(e) if e.kind() == ErrorKind::AlreadyExists => continue,
                Err(e) => return Err(e).context(candidate.display()),
            }
        }
    }
}

/// Whether <part> and <name> in <folder> hold the same bytes; <name> is
/// not followed if a link.
fn same_bytes(part: &File, folder: &Folder, name: &OsStr) -> io::Result<bool> {
    let mut b = folder.open_at(name, O_RDONLY | O_NONBLOCK | O_NOCTTY, 0)?;
    if !b.metadata()?.is_file() {
        return Ok(false);
    }
    let (mut x, mut y) = (vec![0; 1 << 16], vec![0; 1 << 16]);
    let mut at = 0;
    loop {
        let got = read_full_at(part, &mut x, at)?;
        if got != read_full(&mut b, &mut y)? || x[..got] != y[..got] {
            return Ok(false);
        }
        if got == 0 {
            return Ok(true);
        }
        at += got as u64;
    }
}

/// Reads from <at> until <buf> is full or the file ends.
fn read_full_at(file: &File, buf: &mut [u8], at: u64) -> io::Result<usize> {
    let mut got = 0;
    while got < buf.len() {
        match file.read_at(&mut buf[got..], at + got as u64) {
            Ok(0) => break,
            Ok(n) => got += n,
            Err(e) if e.kind() == ErrorKind::Interrupted => {}
            Err(e) => return Err(e),
        }
    }
    Ok(got)
}

/// Reads until <buf> is full or the file ends.
fn read_full(file: &mut File, buf: &mut [u8]) -> io::Result<usize> {
    let mut got = 0;
    while got < buf.len() {
        match file.read(&mut buf[got..]) {
            Ok(0) => break,
            Ok(n) => got += n,
            Err(e) if e.kind() == ErrorKind::Interrupted => {}
            Err(e) => return Err(e),
        }
    }
    Ok(got)
}

/// A number no other process can guess: the standard library's hash keys,
/// which it draws from the kernel's random numbers.
fn unguessable() -> u64 {
    use std::hash::{BuildHasher, Hasher};
    std::collections::hash_map::RandomState::new()
        .build_hasher()
        .finish()
}

/// The copy being written, hidden in the folder, removed unless it is kept.
struct Part<'a> {
    folder: &'a Folder,
    name: CString,
    file: File,
    kept: bool,
}

impl<'a> Part<'a> {
    /// A hidden file of this process's number; one there already that
    /// could not be cleared (a folder of that name, say) is passed over for
    /// the next name, "-2" to "-16", then for names no app can guess, so that
    /// folders an app put there for each number stop no copy.
    fn new(folder: &'a Folder) -> io::Result<Part<'a>> {
        let mut n = 1;
        loop {
            let name = match n {
                1 => format!(".nova-theme-{}.part", process::id()),
                2..=16 => format!(".nova-theme-{}-{n}.part", process::id()),
                _ => format!(".nova-theme-{}-{:016x}.part", process::id(), unguessable()),
            };
            match folder.open_at(OsStr::new(&name), O_RDWR | O_CREAT | O_EXCL, 0o644) {
                Ok(file) => {
                    return Ok(Part {
                        folder,
                        name: c_name(OsStr::new(&name))?,
                        file,
                        kept: false,
                    })
                }
                Err(e) if e.kind() == ErrorKind::AlreadyExists && n < 32 => n += 1,
                Err(e) => return Err(e),
            }
        }
    }

    /// Gives it the name <to>, which no file may have.
    fn keep_as(&mut self, to: &OsStr) -> io::Result<()> {
        let dir = self.folder.fd.as_raw_fd();
        let name = entry_name(to)?;
        // SAFETY: an open folder and two valid names.
        let renamed = unsafe {
            renameat2(
                dir,
                self.name.as_ptr(),
                dir,
                name.as_ptr(),
                RENAME_NOREPLACE,
            )
        };
        if renamed == 0 {
            self.kept = true;
            return Ok(());
        }
        let e = io::Error::last_os_error();
        if e.raw_os_error() != Some(EINVAL) {
            return Err(e);
        }
        // A file system without the flag: a hard link, which never replaces
        // a file either, then the part let go (on drop).
        // SAFETY: as above.
        let linked = unsafe { linkat(dir, self.name.as_ptr(), dir, name.as_ptr(), 0) };
        if linked == 0 {
            return Ok(());
        }
        let e = io::Error::last_os_error();
        if e.kind() == ErrorKind::AlreadyExists {
            return Err(e);
        }
        // Nor hard links (some FUSE file systems): the file made only if none
        // is there, and the copy written into it.
        self.write_as(to, &name)
    }

    fn write_as(&self, to: &OsStr, name: &CStr) -> io::Result<()> {
        let mut out = self
            .folder
            .open_at(to, O_WRONLY | O_CREAT | O_EXCL, 0o644)?;
        let mut buf = vec![0; 1 << 16];
        let mut at = 0;
        let written = loop {
            match read_full_at(&self.file, &mut buf, at) {
                Ok(0) => break Ok(()),
                Ok(got) => {
                    if let Err(e) = out.write_all(&buf[..got]) {
                        break Err(e);
                    }
                    at += got as u64;
                }
                Err(e) => break Err(e),
            }
        };
        if written.is_err() {
            // Ours, made just now: no half picture is left.
            // SAFETY: an open folder and a valid name.
            unsafe { unlinkat(self.folder.fd.as_raw_fd(), name.as_ptr(), 0) };
        }
        written
    }
}

impl Drop for Part<'_> {
    fn drop(&mut self) {
        if !self.kept {
            // SAFETY: an open folder and a valid name.
            unsafe { unlinkat(self.folder.fd.as_raw_fd(), self.name.as_ptr(), 0) };
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// A folder opened from a Folder refusing links is reached through no
    /// link below the user's own folders; a file is written whole over what
    /// had its name, a link replaced and not followed.
    #[test]
    fn a_folder_in_a_folder_is_reached_through_no_link() {
        let dir = std::env::temp_dir().join(format!("nova-folder-{}", process::id()));
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(dir.join("theirs")).unwrap();
        fs::create_dir_all(dir.join("home")).unwrap();
        std::os::unix::fs::symlink(dir.join("theirs"), dir.join("home/nova")).unwrap();
        let said = Folder::open(&dir.join("home/nova"), Links::Refuse)
            .err()
            .unwrap()
            .message;
        assert!(
            said.ends_with("home/nova: a link, which is not followed here"),
            "{said}"
        );

        fs::remove_file(dir.join("home/nova")).unwrap();
        let nova = Folder::open(&dir.join("home/nova"), Links::Refuse).unwrap();
        std::os::unix::fs::symlink(dir.join("theirs"), dir.join("home/nova/thumbnails")).unwrap();
        let said = nova.folder("thumbnails").err().unwrap().message;
        assert!(
            said.ends_with("nova/thumbnails: a link, which is not followed here"),
            "{said}"
        );

        let previews = nova.folder("previews").unwrap();
        assert_eq!(previews.path(), dir.join("home/nova/previews"));
        fs::write(dir.join("theirs/secret"), "key").unwrap();
        std::os::unix::fs::symlink(
            dir.join("theirs/secret"),
            dir.join("home/nova/previews/a.svg"),
        )
        .unwrap();
        assert!(previews.read(OsStr::new("a.svg"), 64).is_err());
        previews.write(OsStr::new("a.svg"), b"<svg/>").unwrap();
        assert_eq!(previews.read(OsStr::new("a.svg"), 64).unwrap(), b"<svg/>");
        assert_eq!(fs::read(dir.join("theirs/secret")).unwrap(), b"key");
        assert_eq!(previews.names(), [OsString::from("a.svg")]);
        fs::remove_dir_all(&dir).unwrap();
    }

    /// A name with a / went through a link in the folder (`folder("a/b")`
    /// and `write("a/x")` with `a` a link to a folder of the user's made
    /// and wrote there), and `..` out of it: each of Folder's own calls
    /// takes a plain name only.
    #[test]
    fn a_folder_takes_plain_names_only() {
        let dir = std::env::temp_dir().join(format!("nova-folder-names-{}", process::id()));
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(dir.join("theirs")).unwrap();
        fs::write(dir.join("secret"), "key").unwrap();
        let folder = Folder::open(&dir.join("nova"), Links::Refuse).unwrap();
        std::os::unix::fs::symlink(dir.join("theirs"), dir.join("nova/a")).unwrap();
        folder.write(OsStr::new("x"), b"mine").unwrap();
        for name in ["", ".", "..", "a/b", "a/x", "a/", "../secret", "/tmp"] {
            let n = OsStr::new(name);
            assert!(folder.folder(name).is_err(), "folder({name:?})");
            assert!(folder.write(n, b"x").is_err(), "write({name:?})");
            assert!(folder.read(n, 64).is_err(), "read({name:?})");
            assert!(folder.look(n).is_err(), "look({name:?})");
            assert!(!folder.has_file(n), "has_file({name:?})");
            assert!(folder.create_new(n).is_err(), "create_new({name:?})");
            assert!(folder.remove(n).is_err(), "remove({name:?})");
            assert!(
                folder.rename(OsStr::new("x"), n).is_err(),
                "rename(x, {name:?})"
            );
            assert!(
                folder.rename(n, OsStr::new("y")).is_err(),
                "rename({name:?}, y)"
            );
        }
        assert_eq!(fs::read_dir(dir.join("theirs")).unwrap().count(), 0);
        assert_eq!(fs::read(dir.join("secret")).unwrap(), b"key");
        assert_eq!(folder.read(OsStr::new("x"), 64).unwrap(), b"mine");
        fs::remove_dir_all(&dir).unwrap();
    }

    /// A file in a folder is read to its cap at most: one planted there
    /// could be of any size.
    #[test]
    fn a_file_in_a_folder_is_read_to_its_cap_at_most() {
        let dir = std::env::temp_dir().join(format!("nova-folder-cap-{}", process::id()));
        let _ = fs::remove_dir_all(&dir);
        let folder = Folder::open(&dir.join("nova"), Links::Refuse).unwrap();
        folder.write(OsStr::new("nine"), b"123456789").unwrap();
        assert_eq!(folder.read(OsStr::new("nine"), 9).unwrap(), b"123456789");
        let said = folder.read(OsStr::new("nine"), 8).unwrap_err();
        assert_eq!(said.to_string(), "larger than 8 bytes");
        fs::remove_dir_all(&dir).unwrap();
    }

    #[test]
    fn without_renames_that_keep_or_hard_links_the_copy_is_made_only_where_none_is() {
        let dir = std::env::temp_dir().join(format!("nova-picture-{}", process::id()));
        let _ = fs::remove_dir_all(&dir);
        let folder = Folder::open(&dir.join("Wallpapers"), Links::Refuse).unwrap();
        let mut part = Part::new(&folder).unwrap();
        part.file.write_all(b"the sea").unwrap();
        // What a file system with neither leaves: a file written into one
        // made just now.
        let name = c_name(OsStr::new("sea.jpg")).unwrap();
        part.write_as(OsStr::new("sea.jpg"), &name).unwrap();
        assert_eq!(
            fs::read(dir.join("Wallpapers/sea.jpg")).unwrap(),
            b"the sea"
        );
        // Never over one that is there.
        let again = part.write_as(OsStr::new("sea.jpg"), &name).unwrap_err();
        assert_eq!(again.kind(), ErrorKind::AlreadyExists);
        assert_eq!(
            fs::read(dir.join("Wallpapers/sea.jpg")).unwrap(),
            b"the sea"
        );
        drop(part);
        let left: Vec<_> = fs::read_dir(dir.join("Wallpapers"))
            .unwrap()
            .flatten()
            .map(|e| e.file_name())
            .collect();
        assert_eq!(left, ["sea.jpg"]);
        fs::remove_dir_all(&dir).unwrap();
    }

    #[test]
    fn a_hidden_copy_of_this_process_number_is_an_earlier_ones_and_never_stops_a_copy() {
        let dir = std::env::temp_dir().join(format!("nova-picture-pid-{}", process::id()));
        let _ = fs::remove_dir_all(&dir);
        let wallpapers = dir.join("Wallpapers");
        fs::create_dir_all(&wallpapers).unwrap();
        // Left by a process that had this number, or put there by an app.
        let own = wallpapers.join(format!(".nova-theme-{}.part", process::id()));
        let numbered = wallpapers.join(format!(".nova-theme-{}-3.part", process::id()));
        fs::write(&own, b"half a picture").unwrap();
        fs::write(&numbered, b"half another").unwrap();
        let folder = Folder::open(&wallpapers, Links::Refuse).unwrap();
        assert!(!own.exists() && !numbered.exists());
        // One that cannot be cleared, a folder, is passed over.
        fs::create_dir(&own).unwrap();
        let part = Part::new(&folder).unwrap();
        assert_eq!(
            part.name.to_str().unwrap(),
            format!(".nova-theme-{}-2.part", process::id())
        );
        drop(part);
        // Folders an app put there under every name of this number: a name
        // no one can guess.
        for n in 2..=16 {
            fs::create_dir(wallpapers.join(format!(".nova-theme-{}-{n}.part", process::id())))
                .unwrap();
        }
        let part = Part::new(&folder).unwrap();
        let name = part.name.to_str().unwrap().to_owned();
        let random = name
            .strip_prefix(&format!(".nova-theme-{}-", process::id()))
            .and_then(|n| n.strip_suffix(".part"))
            .unwrap();
        assert_eq!(random.len(), 16, "{name}");
        drop(part);
        fs::remove_dir_all(&dir).unwrap();
    }

    #[test]
    fn a_copys_name_is_its_own_without_what_would_not_show_as_itself() {
        let dir = std::env::temp_dir().join(format!("nova-picture-name-{}", process::id()));
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(&dir).unwrap();
        let copied_as = |name: &OsStr| {
            let path = dir.join(name);
            fs::write(&path, b"\xff\xd8\xff\xe0\0\x10JFIF\0").unwrap();
            let (stem, extension) = open(&path, Links::Refuse).unwrap().name();
            fs::remove_file(&path).unwrap();
            format!("{stem}{extension}")
        };
        assert_eq!(
            copied_as(OsStr::new("sea\u{202e}gpj.exe.jpg")),
            "seagpj.exe.jpg"
        );
        assert_eq!(
            copied_as(OsStr::new("\u{2067}a\u{2069}\u{200f}b\u{61c}\u{200e}.jpg")),
            "ab.jpg"
        );
        assert_eq!(copied_as(OsStr::new("\u{202e}.jpg")), "picture.jpg");
        // What the portal's card shows as �, by the same rule (kind.rs): a
        // zero width, a soft hyphen, a private character; a space of another
        // kind (macOS's screenshots have U+202F before "PM") is a space.
        assert_eq!(
            copied_as(OsStr::new("s\u{200b}e\u{ad}a\u{e000}\u{feff}.jpg")),
            "sea.jpg"
        );
        assert_eq!(
            copied_as(OsStr::new("at 1.00.00\u{202f}PM\tsea\u{a0}2.jpg")),
            "at 1.00.00 PM sea 2.jpg"
        );
        assert_eq!(
            copied_as(OsStr::from_bytes(b"caf\xe9.jpg")),
            "caf\u{fffd}.jpg"
        );
        fs::remove_dir_all(&dir).unwrap();
    }

    // A picture is copied under a name of the kinds the folders' pictures
    // are listed by (fsutil::is_image), and of no other.
    #[test]
    fn a_picture_copied_is_named_as_the_folders_list_them() {
        let others = [
            "bmp", "tif", "tiff", "avif", "heic", "jxl", "ico", "txt", "",
        ];
        for kind in crate::kind::NAMES.iter().chain(&others) {
            for name in [format!("a.{kind}"), format!("a.{}", kind.to_uppercase())] {
                let path = Path::new(&name);
                assert_eq!(
                    crate::kind::named(path),
                    crate::fsutil::is_image(path),
                    "{name}"
                );
            }
        }
    }
}
