//! A picture another program names, copied where the shell may load it.
//!
//! The file named may be a pipe or a device, which Qt, opening it, waits on
//! for good; a file another program holds a lease on, which an open waits
//! on; an SVG that names such a file, which Qt's SVG reader opens. So the
//! shell loads only a copy made here, and only of a picture that names no
//! other file:
//!
//!   - the file is looked at without opening it (O_PATH), a regular file
//!     alone, then opened by that look without waiting (O_NONBLOCK: a lease
//!     refuses it at once) and checked again as opened; 5 MiB at most (a
//!     thumbnail's 64 MiB), read within 1 s (3 s), as a mount may hang:
//!     the read runs on a thread of its own, let go of at its time;
//!   - kept as it is when its first bytes are a picture's that names no
//!     file (header::picture_type), else drawn as a PNG by librsvg from its
//!     standard input, where it has no file of its own to find another by,
//!     in Nova's sandbox; what does not draw gets no copy;
//!   - for a room (a thumbnail's, a tray icon's), kept as it is when its
//!     header says it is twice the room a side at most, refused when it says
//!     it is past 16384 by 16384, else drawn no larger than the room by vips
//!     in the sandbox;
//!   - what a decoder draws is taken only as a PNG its header says is the
//!     size asked for at most, a regular file and not a link: a decoder a
//!     crafted file took over could leave any picture there;
//!   - written in a folder of the job's own beside the copy, made new, where
//!     no file or link anyone left is followed, and moved into place whole,
//!     the user's alone to read (umask 077, main.rs), as the file named may
//!     be any the user can read (a key, through a link).

use std::ffi::{OsStr, OsString};
use std::fs::{self, File, OpenOptions};
use std::io::{self, Read, Seek, SeekFrom};
use std::os::fd::AsRawFd;
use std::os::unix::ffi::{OsStrExt, OsStringExt};
use std::os::unix::fs::{DirBuilderExt, MetadataExt, OpenOptionsExt, PermissionsExt};
use std::path::{Path, PathBuf};
use std::sync::mpsc;
use std::thread;
use std::time::Duration;

use crate::header;
use crate::sandbox;
use crate::sys::{O_NOCTTY, O_NOFOLLOW, O_NONBLOCK, O_PATH};

/// What a file job reads at most, and a thumbnail's.
pub const PICTURE_LIMIT: u64 = 5 << 20;
pub const THUMB_LIMIT: u64 = 64 << 20;
/// A picture says it is this many pixels at most (16384 by 16384): one that
/// says more is refused by its header, before anything decodes it.
const THUMB_PIXELS: u64 = 1 << 28;
/// The address space librsvg and vips may take: an SVG whose pattern makes
/// it 3 GB is refused; vips, two threads of it, streams a picture through in
/// far less, but its libraries alone take half of this.
const DRAW_MEMORY: u64 = 1 << 30;
/// What a picture drawn without a room is drawn at, a side at most.
const UNROOMED: u32 = 512;
const SECOND: Duration = Duration::from_secs(1);
const THUMB_TIME: Duration = Duration::from_secs(3);

extern "C" {
    fn getrandom(buf: *mut u8, len: usize, flags: u32) -> isize;
}

/// A side of a room or a thumbnail, as given: 1 to 4096, in digits, the
/// first not 0.
pub fn side(text: &OsStr) -> Option<u32> {
    let b = text.as_bytes();
    if b.is_empty() || b.len() > 4 || b[0] == b'0' || !b.iter().all(u8::is_ascii_digit) {
        return None;
    }
    let px = b.iter().fold(0u32, |n, d| n * 10 + (d - b'0') as u32);
    (px <= 4096).then_some(px)
}

/// The room a job's picture is for: none, or a side (`side`). Err for one
/// given that is none (0, 5000, a word): the job says no.
pub fn room(given: Option<&OsStr>) -> Result<Option<u32>, ()> {
    match given {
        None => Ok(None),
        Some(text) => side(text).map(Some).ok_or(()),
    }
}

/// <path> looked at without opening it (O_PATH, which opens nothing: a
/// device's open can do things), a link followed only when <follow> says,
/// then, when it is a regular file of <limit> bytes at most, opened by that
/// look with O_NONBLOCK (a lease refuses the open at once) and O_NOCTTY,
/// and checked again as opened: still a regular file, and the one looked at.
fn open_regular(path: &Path, follow: bool, limit: u64) -> Option<File> {
    let nofollow = if follow { 0 } else { O_NOFOLLOW };
    let look = OpenOptions::new()
        .read(true)
        .custom_flags(O_PATH | nofollow)
        .open(path)
        .ok()?;
    let seen = look.metadata().ok()?;
    if !seen.is_file() || seen.len() > limit {
        return None;
    }
    let file = OpenOptions::new()
        .read(true)
        .custom_flags(O_NONBLOCK | O_NOCTTY)
        .open(format!("/proc/self/fd/{}", look.as_raw_fd()))
        .ok()?;
    let now = file.metadata().ok()?;
    (now.is_file() && (now.dev(), now.ino()) == (seen.dev(), seen.ino())).then_some(file)
}

/// The first of <names> that is a regular file of <limit> bytes at most
/// (open_regular, links followed), read into <into> from its start; false
/// for none. One that grows past <limit> as it is read, or cannot be read
/// whole, is no copy, and the next is tried.
fn copy_first(names: &[PathBuf], into: &File, limit: u64) -> bool {
    for name in names {
        let Some(file) = open_regular(name, true, limit) else {
            continue;
        };
        if into.set_len(0).is_err() || (&*into).seek(SeekFrom::Start(0)).is_err() {
            return false;
        }
        match io::copy(&mut (&file).take(limit + 1), &mut &*into) {
            Ok(n) if n <= limit => return true,
            _ => {}
        }
    }
    let _ = into.set_len(0);
    false
}

/// copy_first, within <time>: on a thread of its own, let go of at its time
/// (a mount that hangs), the job then said no. What it would still write
/// goes to <into>, a file of the job's own, which the job removes.
fn read_first(names: Vec<PathBuf>, into: File, limit: u64, time: Duration) -> bool {
    let (sent, heard) = mpsc::channel();
    let reader = thread::Builder::new().stack_size(256 << 10).spawn(move || {
        let _ = sent.send(copy_first(&names, &into, limit));
    });
    reader.is_ok() && heard.recv_timeout(time).unwrap_or(false)
}

/// A folder of the job's own beside the copy it makes, for what it reads
/// before it is a copy, as `mktemp -d <to's folder>/.copy.XXXXXX` makes one:
/// new, the user's alone. Emptied and removed when the job is done.
pub struct Work {
    dir: PathBuf,
}

impl Work {
    pub fn beside(to: &OsStr) -> io::Result<Work> {
        let to = to.as_bytes();
        let base = match to.iter().rposition(|&b| b == b'/') {
            Some(at) => &to[..at],
            None => to,
        };
        const LETTERS: &[u8] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789";
        for _ in 0..100 {
            let mut random = [0u8; 6];
            // SAFETY: a buffer of the size given.
            if unsafe { getrandom(random.as_mut_ptr(), random.len(), 0) } != random.len() as isize {
                return Err(io::Error::last_os_error());
            }
            let mut name = base.to_vec();
            name.extend(b"/.copy.");
            name.extend(random.iter().map(|r| LETTERS[*r as usize % LETTERS.len()]));
            let dir = PathBuf::from(OsString::from_vec(name));
            match fs::DirBuilder::new().mode(0o700).create(&dir) {
                Ok(()) => return Ok(Work { dir }),
                Err(e) if e.kind() == io::ErrorKind::AlreadyExists => continue,
                Err(e) => return Err(e),
            }
        }
        Err(io::ErrorKind::AlreadyExists.into())
    }

    /// The file a picture is read to.
    pub fn read(&self) -> PathBuf {
        self.dir.join("read")
    }

    /// A PNG drawn of it.
    fn png(&self) -> PathBuf {
        self.dir.join("read.png")
    }

    /// The folder a decoder may write in.
    fn drawn(&self) -> PathBuf {
        self.dir.join("drawn")
    }

    /// The file a picture is read to, made new.
    fn create_read(&self) -> io::Result<File> {
        create_new(&self.read())
    }

    /// The decoder's folder, made new.
    fn create_drawn(&self) -> io::Result<PathBuf> {
        let drawn = self.drawn();
        fs::DirBuilder::new().mode(0o700).create(&drawn)?;
        Ok(drawn)
    }
}

impl Drop for Work {
    fn drop(&mut self) {
        let _ = fs::remove_file(self.read());
        let _ = fs::remove_file(self.png());
        let _ = fs::remove_dir_all(self.drawn());
        let _ = fs::remove_dir(&self.dir);
    }
}

/// <path> made new for writing, the user's alone, never through a link.
fn create_new(path: &Path) -> io::Result<File> {
    OpenOptions::new()
        .write(true)
        .create_new(true)
        .mode(0o600)
        .custom_flags(O_NOFOLLOW)
        .open(path)
}

/// The first bytes of the job's own file <path>.
fn head(path: &Path) -> Vec<u8> {
    let mut head = Vec::new();
    if let Ok(file) = OpenOptions::new()
        .read(true)
        .custom_flags(O_NOFOLLOW | O_NONBLOCK)
        .open(path)
    {
        let _ = file.take(32).read_to_end(&mut head);
    }
    head
}

/// The size the job's own file <path> says it is, by its header.
fn header_size(path: &Path) -> Option<(u64, u64)> {
    let mut file = OpenOptions::new()
        .read(true)
        .custom_flags(O_NOFOLLOW | O_NONBLOCK)
        .open(path)
        .ok()?;
    header::size(&mut file)
}

/// Whether the PNG at <path> a decoder drew may be loaded: a regular file,
/// not a link, whose first bytes are a PNG's and whose header says it is
/// <px> a side at most. The file checked, open, to tell it from another put
/// in its place after.
fn fits(path: &Path, px: u32) -> Option<File> {
    let mut file = open_regular(path, false, u64::MAX)?;
    let mut head = Vec::new();
    (&file).take(32).read_to_end(&mut head).ok()?;
    if header::picture_type(&head) != Some("png") {
        return None;
    }
    file.seek(SeekFrom::Start(0)).ok()?;
    let (width, height) = header::size(&mut file)?;
    (width <= px as u64 && height <= px as u64).then_some(file)
}

/// Whether <path> is the file <file> is open on.
fn is(path: &Path, file: &File) -> bool {
    match (fs::symlink_metadata(path), file.metadata()) {
        (Ok(a), Ok(b)) => (a.dev(), a.ino()) == (b.dev(), b.ino()),
        _ => false,
    }
}

/// The job's file drawn as an SVG is, by librsvg from its standard input,
/// where it has no file of its own to find another by and loads none, as a
/// PNG <px> a side at most, within <time>: in Nova's sandbox, which sees the
/// job's file, read-only, and an empty folder beside it, and nothing else of
/// the user's, nor the network, as what is taken for an SVG is any file
/// whose first bytes are no picture's (a picker's download); its memory
/// capped, what it writes 64 MiB at most.
fn draw(work: &Work, px: u32, time: Duration) -> bool {
    let Ok(drawn) = work.create_drawn() else {
        return false;
    };
    let (Ok(input), Ok(output)) = (File::open(work.read()), create_new(&work.png())) else {
        return false;
    };
    let side = px.to_string();
    let status = sandbox::decoder("rsvg-convert", &work.read(), &drawn, &[])
        .args([
            "--width",
            &side,
            "--height",
            &side,
            "--keep-aspect-ratio",
            "--format",
            "png",
        ])
        .stdin(input)
        .stdout(output)
        .time(time)
        .memory(DRAW_MEMORY)
        .file_size(THUMB_LIMIT)
        .status();
    status.is_ok_and(|s| s.success()) && fits(&work.png(), px).is_some()
}

/// The job's picture drawn as a PNG <px> a side at most by vipsthumbnail,
/// turned as a camera says (an EXIF orientation), a GIF's or a WebP's first
/// frame: in Nova's sandbox, which sees the job's file, read-only, and a
/// folder of its own beside it to write in, and nothing else of the user's,
/// nor the network; its memory capped, its files 64 MiB at most, within 3 s,
/// and nothing of it left running after. What it leaves is taken only as
/// `fits` says. A picture vips has no reader for (a BMP: its own goes
/// through ImageMagick, which Nova does not install) is drawn as none.
fn shrink(work: &Work, px: u32) -> bool {
    let Ok(drawn) = work.create_drawn() else {
        return false;
    };
    let made = drawn.join("thumb.png");
    let status = sandbox::decoder("vipsthumbnail", &work.read(), &drawn, &[])
        .arg(work.read())
        .args([
            "--vips-concurrency=2",
            "--size",
            &format!("{px}x{px}>"),
            "-o",
        ])
        .arg(&made)
        .time(THUMB_TIME)
        .memory(DRAW_MEMORY)
        .file_size(THUMB_LIMIT)
        .status();
    if !status.is_ok_and(|s| s.success()) {
        return false;
    }
    let Some(checked) = fits(&made, px) else {
        return false;
    };
    fs::rename(&made, work.png()).is_ok() && is(&work.png(), &checked)
}

/// The job's picture as it may be shown in a room <px> a side: itself when
/// its header says it is 4 times <px> squared pixels at most (twice the room
/// a side), as Qt decodes it at the room's size sooner than anything would
/// draw it smaller; else drawn by vips (shrink): one past that, one whose
/// size the header does not say (a TIFF), an AVIF or a HEIC. One whose
/// header says it is more than THUMB_PIXELS is refused at once.
fn pixels(work: &Work, px: u32) -> Option<PathBuf> {
    if let Some((width, height)) = header_size(&work.read()) {
        let pixels = width * height;
        if pixels > THUMB_PIXELS {
            return None;
        }
        if pixels <= 4 * px as u64 * px as u64 {
            return Some(work.read());
        }
    }
    shrink(work, px).then(|| work.png())
}

/// The job's file put at <to> as a picture the shell may load, for a room
/// <px> a side when one is given: one picture_type knows as it is, or with a
/// room as `pixels` says; anything else drawn as an SVG (draw), the room's
/// size at most, 512 px without one, within 1 s.
pub fn place(work: &Work, to: &Path, px: Option<u32>) -> bool {
    let kept = if header::picture_type(&head(&work.read())).is_none() {
        if !draw(work, px.unwrap_or(UNROOMED), SECOND) {
            return false;
        }
        work.png()
    } else if let Some(px) = px {
        match pixels(work, px) {
            Some(kept) => kept,
            None => return false,
        }
    } else {
        work.read()
    };
    fs::rename(kept, to).is_ok()
}

/// The job's file put at <to> as a thumbnail for <px> a side: a picture
/// thumb_type knows as `pixels` says, anything else drawn as an SVG, within
/// 3 s.
fn place_thumb(work: &Work, px: u32, to: &Path) -> bool {
    let kept = if header::thumb_type(&head(&work.read())).is_some() {
        match pixels(work, px) {
            Some(kept) => kept,
            None => return false,
        }
    } else {
        if !draw(work, px, THUMB_TIME) {
            return false;
        }
        work.png()
    };
    fs::rename(kept, to).is_ok()
}

/// The first of <names> that is a regular file, copied to <to> as a picture
/// the shell may load, for <room>; false when none is, it is past 5 MiB, did
/// not come within 1 s, or is no picture.
fn copy_first_of(room: Option<&OsStr>, to: &OsStr, names: Vec<PathBuf>) -> bool {
    let Ok(px) = self::room(room) else {
        return false;
    };
    let Ok(work) = Work::beside(to) else {
        return false;
    };
    let Ok(into) = work.create_read() else {
        return false;
    };
    read_first(names, into, PICTURE_LIMIT, SECOND) && place(&work, Path::new(to), px)
}

/// `file <from> <to>`: <from> copied to <to>, for <room> if given.
pub fn file(from: &OsStr, to: &OsStr, room: Option<&OsStr>) -> bool {
    copy_first_of(room, to, vec![PathBuf::from(from)])
}

/// `thumb <px> <from> <to>`: a thumbnail of <from> for <px> a side, at <to>:
/// read as a file is, 64 MiB at most within 3 s, and put in place by
/// place_thumb.
pub fn thumb(px: &OsStr, from: &OsStr, to: &OsStr) -> bool {
    let Some(px) = side(px) else {
        return false;
    };
    let Ok(work) = Work::beside(to) else {
        return false;
    };
    let Ok(into) = work.create_read() else {
        return false;
    };
    read_first(vec![PathBuf::from(from)], into, THUMB_LIMIT, THUMB_TIME)
        && place_thumb(&work, px, Path::new(to))
}

/// An icon's name as an icon theme names its icons: no folder, no scheme.
fn plain_name(name: &[u8]) -> bool {
    let first = |b: &u8| b.is_ascii_alphanumeric() || *b == b'_';
    !name.is_empty()
        && name.len() <= 255
        && first(&name[0])
        && name[1..]
            .iter()
            .all(|b| first(b) || matches!(b, b'.' | b'+' | b'-'))
}

/// `icon <dirs> <name> <to>`: the icon <name> an app keeps in <dirs> (a
/// tray icon's IconThemePath, folders with : between, those not absolute
/// left out), copied to <to>, for <room> if given: the first of its files
/// there that is one, as Quickshell looks for it, <dir>/<name>, else with a
/// picture's ending.
pub fn icon(dirs: &OsStr, name: &OsStr, to: &OsStr, room: Option<&OsStr>) -> bool {
    if !plain_name(name.as_bytes()) {
        return false;
    }
    let list = dirs.as_bytes();
    let list = &list[..list.iter().position(|&b| b == b'\n').unwrap_or(list.len())];
    let mut files = Vec::new();
    for dir in list.split(|&b| b == b':').filter(|d| d.starts_with(b"/")) {
        for ending in ["", ".png", ".svg", ".xpm"] {
            let mut path = dir.to_vec();
            path.push(b'/');
            path.extend(name.as_bytes());
            path.extend(ending.as_bytes());
            files.push(PathBuf::from(OsString::from_vec(path)));
        }
    }
    !files.is_empty() && copy_first_of(room, to, files)
}

/// `clear <dir>`: <dir> made, the user's alone, and emptied (a shell's first
/// run). A link in it is removed, never followed.
pub fn clear(dir: &OsStr) {
    let dir = Path::new(dir);
    if fs::create_dir_all(dir).is_err()
        || fs::set_permissions(dir, fs::Permissions::from_mode(0o700)).is_err()
    {
        return;
    }
    let Ok(entries) = fs::read_dir(dir) else {
        return;
    };
    for entry in entries.flatten() {
        let path = entry.path();
        if entry.file_type().is_ok_and(|t| t.is_dir()) {
            let _ = fs::remove_dir_all(path);
        } else {
            let _ = fs::remove_file(path);
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_side_is_1_to_4096_in_plain_digits() {
        let sides: Vec<_> = [
            "1", "64", "4096", "4097", "0", "064", "", "x", "12345", "+64", " 64",
        ]
        .iter()
        .map(|s| side(OsStr::new(s)))
        .collect();
        assert_eq!(
            sides,
            [
                Some(1),
                Some(64),
                Some(4096),
                None,
                None,
                None,
                None,
                None,
                None,
                None,
                None
            ]
        );
        assert_eq!(room(None), Ok(None));
        assert_eq!(room(Some(OsStr::new("32"))), Ok(Some(32)));
        assert_eq!(room(Some(OsStr::new(""))), Err(()));
    }

    #[test]
    fn an_icons_name_is_a_plain_one() {
        for good in ["app", "org.app.Name", "a+b-c_d", "_x", "9"] {
            assert!(plain_name(good.as_bytes()), "{good}");
        }
        for bad in ["", ".hidden", "../x", "a/b", "-x", "a b", &"a".repeat(256)] {
            assert!(!plain_name(bad.as_bytes()), "{bad}");
        }
    }
}
