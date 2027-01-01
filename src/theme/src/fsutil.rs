//! Small filesystem and encoding helpers.

use std::fs::{self, File};
use std::io;
use std::os::unix::fs::{symlink, MetadataExt};
use std::path::{Path, PathBuf};
use std::process;

use crate::error::{Context, Result};
use crate::kind;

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

/// Points `link` at `target` with one rename.
pub fn replace_symlink(target: &Path, link: &Path) -> Result<()> {
    replace_symlinks(&[(target, link)])
}

/// Points each link at its target, (target, link), with a rename each. All are
/// made first: where one cannot be (a full disk), none changes.
pub fn replace_symlinks(links: &[(&Path, &Path)]) -> Result<()> {
    for (target, link) in links {
        let new = sibling(link, ".new");
        remove_if_present(&new).context(new.display())?;
        symlink(target, &new).context(link.display())?;
    }
    for (_, link) in links {
        fs::rename(sibling(link, ".new"), link).context(link.display())?;
    }
    Ok(())
}

pub fn remove_if_present(path: &Path) -> io::Result<()> {
    match fs::remove_file(path) {
        Err(e) if e.kind() != io::ErrorKind::NotFound => Err(e),
        _ => Ok(()),
    }
}

/// Copies what is in `src` into `dst`, over what is there. A link to a file
/// (a dotfile manager's) is copied as that file; what leads nowhere is not,
/// nor what is hidden (the history of a theme that is a git clone).
pub fn copy_tree(src: &Path, dst: &Path) -> Result<()> {
    fs::create_dir_all(dst).context(dst.display())?;
    for entry in fs::read_dir(src).context(src.display())? {
        let entry = entry.context(src.display())?;
        let (from, to) = (entry.path(), dst.join(entry.file_name()));
        if hidden(&from) {
            continue;
        }
        if entry.file_type().is_ok_and(|t| t.is_dir()) {
            copy_tree(&from, &to)?;
        } else if from.is_file() {
            // Not fs::copy, which would keep a file read-only.
            File::open(&from)
                .and_then(|mut file| io::copy(&mut file, &mut File::create(&to)?))
                .context(from.display())?;
        }
    }
    Ok(())
}

pub fn hidden(path: &Path) -> bool {
    let name = path.file_name().unwrap_or_default();
    name.as_encoded_bytes().starts_with(b".")
}

/// The pictures in `dir` by name, none for a folder that is not there. One
/// whose path would break a line of a listing is left out.
pub fn images_in(dir: &Path) -> Vec<PathBuf> {
    let mut images: Vec<PathBuf> = fs::read_dir(dir)
        .into_iter()
        .flatten()
        .filter_map(|e| e.ok().map(|e| e.path()))
        .filter(|p| kind::named(p) && p.is_file() && printable(p))
        .collect();
    images.sort();
    images
}

/// Whether a path can be a field of a tab-separated line, and be shown in a
/// terminal: UTF-8, with no control character.
pub fn printable(path: &Path) -> bool {
    path.to_str()
        .is_some_and(|s| !s.chars().any(char::is_control))
}

/// Holds the lock `name` until dropped: one change at a time.
pub fn lock(runtime: &Path, name: &str) -> Result<File> {
    fs::create_dir_all(runtime).context(runtime.display())?;
    let path = runtime.join(format!("{name}.lock"));
    let file = File::create(&path).context(path.display())?;
    file.lock().context(path.display())?;
    Ok(file)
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

/// A name for what is made of the file <path>, 16 hex digits: another once
/// the file changes (FNV-1a of its path, size and time).
pub fn mark(path: &Path) -> String {
    let (size, time, nsec) =
        fs::metadata(path).map_or((0, 0, 0), |m| (m.size(), m.mtime(), m.mtime_nsec()));
    let hash = path
        .as_os_str()
        .as_encoded_bytes()
        .iter()
        .copied()
        .chain(size.to_le_bytes())
        .chain(time.to_le_bytes())
        .chain(nsec.to_le_bytes())
        .fold(0xcbf2_9ce4_8422_2325_u64, |h, b| {
            (h ^ u64::from(b)).wrapping_mul(0x0100_0000_01b3)
        });
    format!("{hash:016x}")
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
    fn a_file_changed_has_another_mark() {
        let file = std::env::temp_dir().join(format!("nova-theme-mark.{}", process::id()));
        fs::write(&file, b"one").unwrap();
        let before = mark(&file);
        assert_eq!(before.len(), 16);
        assert_eq!(mark(&file), before);
        fs::write(&file, b"another").unwrap();
        assert_ne!(mark(&file), before);
        fs::remove_file(&file).unwrap();
    }
}
