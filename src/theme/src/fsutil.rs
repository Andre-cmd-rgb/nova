//! Small filesystem and encoding helpers.

use std::fs::{self, File, OpenOptions, TryLockError};
use std::io::{self, ErrorKind, Read};
use std::os::fd::AsRawFd;
use std::os::unix::fs::{symlink, OpenOptionsExt};
use std::path::{Path, PathBuf};
use std::process;

use crate::error::{Context, Result};
use crate::sys::{O_NOCTTY, O_NOFOLLOW, O_NONBLOCK, O_PATH};

/// The most a decoder may write for Nova: a thumbnail (1536x864, a JPEG of
/// a megabyte or two) or a sample a few hundred pixels a side.
pub const DECODED_MOST: u64 = 8 << 20;

/// The image types the background and the picker can show (no BMP, which
/// libvips here cannot read).
pub fn is_image(path: &Path) -> bool {
    path.extension().and_then(|e| e.to_str()).is_some_and(|e| {
        ["jpg", "jpeg", "png", "webp", "gif", "svg"].contains(&e.to_ascii_lowercase().as_str())
    })
}

/// `name` with `suffix` appended, beside the original.
fn sibling(path: &Path, suffix: &str) -> PathBuf {
    let mut name = path.file_name().unwrap_or_default().to_owned();
    name.push(suffix);
    path.with_file_name(name)
}

/// Writes through a temporary file and a rename, so readers see the old
/// contents or the new ones, never a partial file.
pub fn write_atomic(path: &Path, contents: impl AsRef<[u8]>) -> Result<()> {
    let tmp = sibling(path, &format!(".{}.tmp", process::id()));
    fs::write(&tmp, contents)
        .and_then(|()| fs::rename(&tmp, path))
        .inspect_err(|_| {
            let _ = fs::remove_file(&tmp);
        })
        .context(path.display())
}

/// Points `link` at `target` with one rename, which is atomic for a symlink
/// replacing a symlink.
pub fn replace_symlink(target: &Path, link: &Path) -> Result<()> {
    let tmp = sibling(link, ".new");
    remove_if_present(&tmp).context(tmp.display())?;
    symlink(target, &tmp)
        .and_then(|()| fs::rename(&tmp, link))
        .context(link.display())
}

pub fn remove_if_present(path: &Path) -> io::Result<()> {
    match fs::remove_file(path) {
        Err(e) if e.kind() == ErrorKind::NotFound => Ok(()),
        other => other,
    }
}

/// Copies the files of `src` into `dst`, recursively, replacing files that
/// exist. Only folders and regular files are copied, each opened without
/// following a link: a link is left out, with a word (none for one that
/// leads nowhere, or for one of the names in `staged`, files at the top of
/// `src` the caller stages itself), and so is anything else. A theme's file
/// that is a link could name any file of the user's, an SSH key, which the
/// theme would then carry where others read it: GTK's folders, which
/// Flatpak apps are shown.
pub fn copy_tree(src: &Path, dst: &Path, staged: &[&str]) -> Result<()> {
    fs::create_dir_all(dst).context(dst.display())?;
    for entry in fs::read_dir(src).context(src.display())? {
        let entry = entry.context(src.display())?;
        let from = entry.path();
        let to = dst.join(entry.file_name());
        let kind = entry.file_type().context(from.display())?;
        if kind.is_symlink() {
            let quiet = staged.iter().any(|name| entry.file_name() == *name);
            if !quiet && fs::metadata(&from).is_ok() {
                eprintln!(
                    "nova-theme: {}: a link, which is not followed here",
                    from.display()
                );
            }
        } else if kind.is_dir() {
            copy_tree(&from, &to, &[])?;
        } else if kind.is_file() {
            // As the regular file it is now, no link followed (open_regular):
            // one made a pipe since the listing would hold the copy, and
            // `set` with the theme's lock, for good.
            let mut file = open_regular(&from, O_NOFOLLOW).context(from.display())?;
            let mut out = File::create(&to).context(to.display())?;
            io::copy(&mut file, &mut out).context(from.display())?;
        }
    }
    Ok(())
}

/// What a decoder wrote at <path>, in the folder of Nova's own it was given
/// (crate::sandbox): a regular file of at most <most> bytes, opened without
/// following a link (read_capped), so that nothing put at the path
/// meanwhile is read instead: a link to a file of the user's, a pipe that
/// would hold the read, a file without end.
pub fn read_decoded(path: &Path, most: u64) -> io::Result<Vec<u8>> {
    read_capped(path, most, O_NOFOLLOW)
}

/// A file of the user's, its links followed: a regular file of at most
/// <most> bytes (read_capped), never a pipe that would hold the read, a
/// device, or a file without end, whatever the path names by the time it is
/// opened.
pub fn read_regular(path: &Path, most: u64) -> io::Result<Vec<u8>> {
    read_capped(path, most, 0)
}

/// <path> as a regular file (open_regular, with <flags>), read to <most>
/// bytes at most.
fn read_capped(path: &Path, most: u64, flags: i32) -> io::Result<Vec<u8>> {
    let file = open_regular(path, flags)?;
    let meta = file.metadata()?;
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

/// <path> opened as a place only (O_PATH, with <flags>), checked to be a
/// regular file as opened, never by its path first, and only then opened for
/// reading, through that descriptor (/proc/self/fd), without waiting for a
/// pipe's writer or taking a terminal. A pipe or a device the path names,
/// put there meanwhile or named by a link, is never opened: opening one can
/// wake a pipe's writer, or a GPU asleep (/dev/nvidia0). The file read is
/// the one checked, whatever the path names by then.
pub fn open_regular(path: &Path, flags: i32) -> io::Result<File> {
    let place = OpenOptions::new()
        .read(true)
        .custom_flags(O_PATH | flags)
        .open(path)?;
    if !place.metadata()?.is_file() {
        return Err(io::Error::other("not a regular file"));
    }
    OpenOptions::new()
        .read(true)
        .custom_flags(O_NONBLOCK | O_NOCTTY)
        .open(format!("/proc/self/fd/{}", place.as_raw_fd()))
}

/// Files directly in `dir` that are images, sorted by name. A missing
/// directory has none.
pub fn images_in(dir: &Path) -> Vec<PathBuf> {
    let Ok(entries) = fs::read_dir(dir) else {
        return Vec::new();
    };
    let mut images: Vec<PathBuf> = entries
        .filter_map(|e| e.ok().map(|e| e.path()))
        .filter(|p| is_image(p) && p.is_file())
        .filter(|p| printable(p))
        .collect();
    images.sort();
    images
}

/// Whether <path> can be a field of a line nova-theme prints: UTF-8, with
/// no control character. Picker rows and `bg list` are lines of
/// tab-separated text, read in a terminal too, and a tab, a line break or
/// an escape in a path would make columns, rows or commands of its own.
pub fn printable(path: &Path) -> bool {
    path.to_str()
        .is_some_and(|s| !s.chars().any(char::is_control))
}

/// Holds the theme lock until dropped: one theme or background change at a
/// time, or two would race on the current/ links.
pub fn lock(path: &Path) -> Result<File> {
    if let Some(dir) = path.parent() {
        fs::create_dir_all(dir).context(dir.display())?;
    }
    let file = File::create(path).context(path.display())?;
    file.lock().context(path.display())?;
    Ok(file)
}

/// As lock(), without waiting: none while another holds it.
pub fn try_lock(path: &Path) -> Result<Option<File>> {
    if let Some(dir) = path.parent() {
        fs::create_dir_all(dir).context(dir.display())?;
    }
    let file = File::create(path).context(path.display())?;
    match file.try_lock() {
        Ok(()) => Ok(Some(file)),
        Err(TryLockError::WouldBlock) => Ok(None),
        Err(TryLockError::Error(e)) => Err(e).context(path.display()),
    }
}

pub fn base64(bytes: &[u8]) -> String {
    const ALPHABET: &[u8; 64] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    let mut out = String::with_capacity(bytes.len().div_ceil(3) * 4);
    for chunk in bytes.chunks(3) {
        let n = chunk
            .iter()
            .enumerate()
            .fold(0u32, |n, (i, &b)| n | u32::from(b) << (16 - 8 * i));
        for i in 0..4 {
            if i <= chunk.len() {
                out.push(ALPHABET[(n >> (18 - 6 * i) & 63) as usize] as char);
            } else {
                out.push('=');
            }
        }
    }
    out
}

/// FNV-1a: a stable hash for cache file names.
pub fn fnv1a(parts: &[&[u8]]) -> u64 {
    parts
        .iter()
        .flat_map(|p| p.iter())
        .fold(0xcbf2_9ce4_8422_2325, |h, &b| {
            (h ^ u64::from(b)).wrapping_mul(0x0100_0000_01b3)
        })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn encodes_base64_with_padding() {
        assert_eq!(base64(b""), "");
        assert_eq!(base64(b"f"), "Zg==");
        assert_eq!(base64(b"fo"), "Zm8=");
        assert_eq!(base64(b"foo"), "Zm9v");
        assert_eq!(base64(b"foobar\n"), "Zm9vYmFyCg==");
    }

    #[test]
    fn hashes_like_reference_fnv1a() {
        assert_eq!(fnv1a(&[b""]), 0xcbf2_9ce4_8422_2325);
        assert_eq!(fnv1a(&[b"a"]), 0xaf63_dc4c_8601_ec8c);
        assert_eq!(fnv1a(&[b"fo", b"obar"]), fnv1a(&[b"foobar"]));
    }

    /// A decoder's output is read as the regular file it is, never through
    /// a link, a pipe or past its cap.
    #[test]
    fn reads_what_a_decoder_wrote_as_a_regular_file_of_its_size() {
        let dir = std::env::temp_dir().join(format!("nova-theme-fsutil.{}", process::id()));
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(&dir).unwrap();
        fs::write(dir.join("made"), b"thumbnail").unwrap();
        fs::write(dir.join("secret"), b"key").unwrap();
        symlink(dir.join("secret"), dir.join("link")).unwrap();
        let fifo =
            std::ffi::CString::new(dir.join("pipe").into_os_string().into_encoded_bytes()).unwrap();
        extern "C" {
            fn mkfifo(path: *const std::ffi::c_char, mode: u32) -> i32;
        }
        // SAFETY: a valid path.
        assert_eq!(unsafe { mkfifo(fifo.as_ptr(), 0o600) }, 0);

        assert_eq!(read_decoded(&dir.join("made"), 9).unwrap(), b"thumbnail");
        assert!(read_decoded(&dir.join("made"), 8).is_err());
        assert!(read_decoded(&dir.join("link"), 100).is_err());
        assert!(read_decoded(&dir.join("pipe"), 100).is_err());
        assert!(read_decoded(&dir, 100).is_err());
        fs::remove_dir_all(&dir).unwrap();
    }

    /// A theme's file swapped for a pipe between the folder's listing and
    /// its open held copy_tree up for good, and `set` with the theme's lock:
    /// swapped again and again here (RENAME_EXCHANGE) while it copies, the
    /// copies all end.
    #[test]
    fn a_file_swapped_for_a_pipe_never_holds_a_copy_up() {
        use std::sync::atomic::{AtomicBool, Ordering};
        use std::sync::{mpsc, Arc};
        use std::time::Duration;
        extern "C" {
            fn mkfifo(path: *const std::ffi::c_char, mode: u32) -> i32;
            fn renameat2(
                olddirfd: i32,
                old: *const std::ffi::c_char,
                newdirfd: i32,
                new: *const std::ffi::c_char,
                flags: u32,
            ) -> i32;
        }
        const AT_FDCWD: i32 = -100;
        const RENAME_EXCHANGE: u32 = 2;
        let dir = std::env::temp_dir().join(format!("nova-theme-copy-race.{}", process::id()));
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(dir.join("theme")).unwrap();
        fs::create_dir_all(dir.join("aside")).unwrap();
        fs::write(dir.join("theme/colors.toml"), b"background = \"#000000\"\n").unwrap();
        let c =
            |p: PathBuf| std::ffi::CString::new(p.into_os_string().into_encoded_bytes()).unwrap();
        let (file, pipe) = (
            c(dir.join("theme/colors.toml")),
            c(dir.join("aside/colors.toml")),
        );
        // SAFETY: a valid path.
        assert_eq!(unsafe { mkfifo(pipe.as_ptr(), 0o600) }, 0);

        let stop = Arc::new(AtomicBool::new(false));
        let swapper = {
            let stop = stop.clone();
            std::thread::spawn(move || {
                while !stop.load(Ordering::Relaxed) {
                    // SAFETY: valid paths.
                    unsafe {
                        renameat2(
                            AT_FDCWD,
                            file.as_ptr(),
                            AT_FDCWD,
                            pipe.as_ptr(),
                            RENAME_EXCHANGE,
                        )
                    };
                }
            })
        };
        let (done, ended) = mpsc::channel();
        let (src, dst) = (dir.join("theme"), dir.join("stage"));
        std::thread::spawn(move || {
            for _ in 0..3000 {
                let _ = copy_tree(&src, &dst, &[]);
            }
            let _ = done.send(());
        });
        let ended = ended.recv_timeout(Duration::from_secs(5)).is_ok();
        stop.store(true, Ordering::Relaxed);
        swapper.join().unwrap();
        if !ended {
            // A copy waits on the pipe: a writer lets it go.
            for name in ["theme/colors.toml", "aside/colors.toml"] {
                let _ = OpenOptions::new()
                    .write(true)
                    .custom_flags(O_NONBLOCK)
                    .open(dir.join(name));
            }
        }
        assert!(ended, "a copy waited on a pipe");
        fs::remove_dir_all(&dir).unwrap();
    }

    #[test]
    fn recognises_images() {
        assert!(is_image(Path::new("/a/b.JPG")));
        assert!(is_image(Path::new("nova.svg")));
        assert!(!is_image(Path::new("colors.toml")));
        assert!(!is_image(Path::new("jpg")));
    }
}
