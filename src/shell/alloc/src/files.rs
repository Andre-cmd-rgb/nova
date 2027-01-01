//! Files Qt must not open.
//!
//! An app's icon is drawn on the shell's main thread, and an SVG may name
//! other files, a picture or a style sheet, which Qt reads whole: a pipe
//! without a writer would stop the shell for good, a device or a file of many
//! gigabytes fill its memory. So what Qt opens to read is a file: a pipe, a
//! device and a file past any picture's size are refused, as one the user may
//! not read would be, and a file another program holds a lease on is not
//! waited for.

use std::ffi::{c_char, c_int, c_uint, c_void, CStr, OsStr};
use std::fs::File;
use std::mem::{transmute, ManuallyDrop};
use std::os::fd::FromRawFd;
use std::os::unix::ffi::OsStrExt;
use std::os::unix::fs::{FileTypeExt, MetadataExt};
use std::path::Path;
use std::sync::OnceLock;

// Linux's, on x86-64.
const O_ACCMODE: c_int = 0o3;
const O_NONBLOCK: c_int = 0o4000;
const O_DIRECTORY: c_int = 0o200_000;
const O_PATH: c_int = 0o10_000_000;
const F_GETFL: c_int = 3;
const F_SETFL: c_int = 4;
const EACCES: c_int = 13;
const ENOSYS: c_int = 38;

extern "C" {
    fn fcntl(fd: c_int, what: c_int, ...) -> c_int;
    #[link_name = "close"]
    fn close_fd(fd: c_int) -> c_int;
    fn __errno_location() -> *mut c_int;
}

pub fn close(fd: c_int) {
    // SAFETY: the caller's own descriptor, which it uses no more.
    unsafe { close_fd(fd) };
}

fn refused(why: c_int) -> c_int {
    // SAFETY: errno is the thread's own.
    unsafe { *__errno_location() = why };
    -1
}

/// The largest file read whole: past any picture and style sheet. Fonts are
/// read by their own library, a part at a time.
const LARGEST: u64 = 64 << 20;
const FONTS: [&str; 5] = ["ttf", "otf", "ttc", "otc", "pcf"];

/// Whether <fd>, opened as <path>, is a file to read.
fn readable(fd: c_int, path: &Path) -> bool {
    // SAFETY: open just now, and left open.
    let file = ManuallyDrop::new(unsafe { File::from_raw_fd(fd) });
    let Ok(what) = file.metadata() else {
        return true;
    };
    let kind = what.file_type();
    if kind.is_char_device() {
        // /dev/null, random and urandom.
        return [0x103, 0x108, 0x109].contains(&what.rdev());
    }
    let font = path
        .extension()
        .and_then(OsStr::to_str)
        .is_some_and(|end| FONTS.contains(&end));
    !kind.is_fifo() && !kind.is_block_device() && (font || !kind.is_file() || what.len() <= LARGEST)
}

type Open = unsafe extern "C" fn(*const c_char, c_int, c_uint) -> c_int;

/// libc's, which Qt opens its files with, but for what is not to be read.
///
/// # Safety
///
/// As libc's: <path> is a C string. (C has <mode> after an ellipsis, which
/// x86-64 passes in the same place.)
#[no_mangle]
pub unsafe extern "C" fn open64(path: *const c_char, flags: c_int, mode: c_uint) -> c_int {
    static REAL: OnceLock<Option<Open>> = OnceLock::new();
    let Some(real) =
        REAL.get_or_init(|| transmute::<*mut c_void, Option<Open>>(crate::next(c"open64")))
    else {
        return refused(ENOSYS);
    };
    if path.is_null() || flags & (O_ACCMODE | O_NONBLOCK | O_DIRECTORY | O_PATH) != 0 {
        return real(path, flags, mode);
    }
    // Opened without waiting, then looked at: a look first could be answered
    // with one file and the opening with another.
    let fd = real(path, flags | O_NONBLOCK, mode);
    if fd < 0 {
        return fd;
    }
    if !readable(
        fd,
        Path::new(OsStr::from_bytes(CStr::from_ptr(path).to_bytes())),
    ) {
        close(fd);
        return refused(EACCES);
    }
    fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) & !O_NONBLOCK);
    fd
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::ffi::CString;

    extern "C" {
        fn mkfifo(path: *const c_char, mode: c_uint) -> c_int;
    }

    /// Opens <path> to read, as Qt does, and says whether it could.
    fn opens(path: &Path) -> bool {
        let path = CString::new(path.as_os_str().as_bytes()).unwrap();
        // SAFETY: a C string.
        let fd = unsafe { open64(path.as_ptr(), 0, 0) };
        if fd < 0 {
            return false;
        }
        // SAFETY: just opened.
        assert_eq!(unsafe { fcntl(fd, F_GETFL) } & O_NONBLOCK, 0);
        close(fd);
        true
    }

    #[test]
    fn only_a_file_of_a_pictures_size_is_opened_to_read() {
        let folder = std::env::temp_dir().join(format!("nova-shell-files-{}", std::process::id()));
        std::fs::create_dir_all(&folder).unwrap();
        let at = |name: &str| folder.join(name);
        std::fs::write(at("icon.svg"), "<svg/>").unwrap();
        for name in ["sheet.css", "large.ttf"] {
            File::create(at(name))
                .unwrap()
                .set_len(LARGEST + 1)
                .unwrap();
        }
        let pipe = CString::new(at("pipe").as_os_str().as_bytes()).unwrap();
        // SAFETY: a C string.
        assert_eq!(unsafe { mkfifo(pipe.as_ptr(), 0o600) }, 0);
        std::os::unix::fs::symlink(at("pipe"), at("link.png")).unwrap();

        assert!(opens(&at("icon.svg")));
        assert!(opens(&at("large.ttf")));
        assert!(!opens(&at("sheet.css")));
        // Neither waits for the pipe's writer.
        assert!(!opens(&at("pipe")));
        assert!(!opens(&at("link.png")));
        assert!(!opens(&at("none")));
        assert!(opens(Path::new("/dev/null")));
        assert!(!opens(Path::new("/dev/zero")));
        assert!(opens(&folder));
        std::fs::remove_dir_all(&folder).unwrap();
    }

    #[test]
    fn writing_is_libcs() {
        let path = std::env::temp_dir().join(format!("nova-shell-written-{}", std::process::id()));
        let name = CString::new(path.as_os_str().as_bytes()).unwrap();
        // SAFETY: a C string; O_WRONLY | O_CREAT.
        let fd = unsafe { open64(name.as_ptr(), 0o101, 0o600) };
        assert!(fd >= 0);
        close(fd);
        assert_eq!(std::fs::metadata(&path).unwrap().mode() & 0o777, 0o600);
        std::fs::remove_file(&path).unwrap();
    }
}
