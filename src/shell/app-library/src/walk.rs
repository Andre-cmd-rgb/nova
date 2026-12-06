//! Folders read as `find` reads them, and a file read as a stranger's.
//!
//! The entries and icons come from folders anyone's app can write to: the
//! user's `~/.local/share`, and Flatpak's exports, whose files an app's
//! own package names. So a walk follows no link (a link to `/` is a link,
//! not the whole disk), stops at a depth and a number of entries no real
//! folder of entries or icons comes near, and a file is read only if it is
//! a regular file, opened so that a FIFO or a device in its place cannot
//! hold the scan up, and only so far.

use std::ffi::OsStr;
use std::fs::{self, File, OpenOptions};
use std::io::Read;
use std::os::unix::ffi::OsStrExt;
use std::os::unix::fs::OpenOptionsExt;

/// Folders below the one a walk starts in. Icon themes are three deep
/// (`hicolor/48x48/apps`), entries one or two (`kde4/`).
const DEPTH: usize = 16;

/// Entries a walk looks at, all its folders together. The P1's icon folders
/// hold 44,000 and its entries' folders a hundred; past this the rest of a
/// folder someone filled on purpose is left unread.
pub const ENTRIES: usize = 1 << 20;

const O_NOCTTY: i32 = 0o400;
const O_NONBLOCK: i32 = 0o4000;

/// What an entry is, as the folder lists it, never what a link points at.
#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum Kind {
    Folder,
    File,
    Link,
    Other,
}

/// Each entry below `start`, depth first, a folder's entries in the order the
/// filesystem lists them, as `find` takes them: `visit` gets its path
/// (`start/…/name`), where its name begins in that path, and its kind, and
/// answers for a folder whether to go into it. `start` itself is only gone
/// into if it is a folder and not a link to one, as `find` without `-L`
/// does. `budget` is what is left of [`ENTRIES`], shared by the walks of
/// one scan.
pub fn walk<F>(start: &[u8], budget: &mut usize, visit: &mut F)
where
    F: FnMut(&[u8], usize, Kind) -> bool,
{
    match fs::symlink_metadata(OsStr::from_bytes(start)) {
        Ok(meta) if meta.is_dir() => {}
        _ => return,
    }
    let mut path = start.to_vec();
    descend(&mut path, 0, budget, visit);
}

fn descend<F>(path: &mut Vec<u8>, depth: usize, budget: &mut usize, visit: &mut F)
where
    F: FnMut(&[u8], usize, Kind) -> bool,
{
    if depth >= DEPTH {
        return;
    }
    let Ok(listing) = fs::read_dir(OsStr::from_bytes(path)) else {
        return;
    };
    // The whole folder first, then each entry in turn, as find's fts does:
    // a folder is gone into as it comes, with no folder above held open.
    let mut entries = Vec::new();
    for entry in listing {
        let Ok(entry) = entry else { break };
        if *budget == 0 {
            break;
        }
        *budget -= 1;
        // The kind the listing gives (d_type), or lstat's where it gives
        // none: never the target of a link.
        let kind = match entry.file_type() {
            Ok(kind) if kind.is_dir() => Kind::Folder,
            Ok(kind) if kind.is_symlink() => Kind::Link,
            Ok(kind) if kind.is_file() => Kind::File,
            Ok(_) => Kind::Other,
            Err(_) => continue,
        };
        entries.push((entry.file_name(), kind));
    }
    let back = path.len();
    for (name, kind) in entries {
        path.push(b'/');
        let at = path.len();
        path.extend_from_slice(name.as_bytes());
        if visit(path, at, kind) && kind == Kind::Folder {
            descend(path, depth + 1, budget, visit);
        }
        path.truncate(back);
    }
}

/// Whether `path`, a link followed, is a regular file (`find -xtype f`).
pub fn is_file(path: &[u8]) -> bool {
    fs::metadata(OsStr::from_bytes(path)).is_ok_and(|meta| meta.is_file())
}

/// The first `most` bytes of the regular file at `path`, a link followed.
/// A FIFO, a device or a folder there, by the time it is opened, is none:
/// it is opened without waiting for a writer, and looked at before a byte
/// is read.
pub fn read(path: &[u8], most: usize) -> Option<Vec<u8>> {
    let mut file: File = OpenOptions::new()
        .read(true)
        .custom_flags(O_NONBLOCK | O_NOCTTY)
        .open(OsStr::from_bytes(path))
        .ok()?;
    let meta = file.metadata().ok()?;
    if !meta.is_file() {
        return None;
    }
    // Room for the whole file at once, so that it is read in one call, and
    // one more that finds its end.
    let mut bytes = Vec::with_capacity((meta.len() as usize).min(most) + 1);
    file.by_ref()
        .take(most as u64)
        .read_to_end(&mut bytes)
        .ok()?;
    Some(bytes)
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::os::unix::fs::symlink;
    use std::path::{Path, PathBuf};

    fn scratch(name: &str) -> PathBuf {
        let dir = std::env::temp_dir().join(format!(
            "nova-app-library-walk-{}-{name}",
            std::process::id()
        ));
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(&dir).unwrap();
        dir
    }

    fn listed(start: &Path, budget: &mut usize) -> Vec<String> {
        let mut seen = Vec::new();
        walk(
            start.as_os_str().as_bytes(),
            budget,
            &mut |path, _, kind| {
                let rel =
                    String::from_utf8_lossy(&path[start.as_os_str().len() + 1..]).into_owned();
                seen.push(format!("{rel} {kind:?}"));
                true
            },
        );
        seen.sort();
        seen
    }

    #[test]
    fn no_link_is_followed_and_the_start_must_be_a_folder() {
        let dir = scratch("links");
        fs::create_dir_all(dir.join("tree/sub")).unwrap();
        fs::write(dir.join("tree/sub/a"), "").unwrap();
        symlink("/", dir.join("tree/root")).unwrap();
        symlink(dir.join("tree"), dir.join("tree/loop")).unwrap();
        symlink(dir.join("tree"), dir.join("linked")).unwrap();
        let mut budget = ENTRIES;
        assert_eq!(
            listed(&dir.join("tree"), &mut budget),
            ["loop Link", "root Link", "sub Folder", "sub/a File"]
        );
        assert!(listed(&dir.join("linked"), &mut budget).is_empty());
        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn a_walk_stops_at_its_depth_and_its_budget() {
        let dir = scratch("deep");
        let mut deep = dir.join("tree");
        for _ in 0..DEPTH + 4 {
            deep = deep.join("d");
        }
        fs::create_dir_all(&deep).unwrap();
        let mut budget = ENTRIES;
        assert_eq!(listed(&dir.join("tree"), &mut budget).len(), DEPTH);
        let mut budget = 3;
        assert_eq!(listed(&dir.join("tree"), &mut budget).len(), 3);
        assert_eq!(budget, 0);
        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn only_a_regular_file_is_read_and_only_so_far() {
        let dir = scratch("read");
        fs::write(dir.join("file"), "0123456789").unwrap();
        symlink(dir.join("file"), dir.join("link")).unwrap();
        // A FIFO with no writer: opened without waiting, and refused.
        let fifo = dir.join("fifo");
        let made = std::process::Command::new("/usr/bin/mkfifo")
            .arg(&fifo)
            .status();
        assert!(
            made.is_ok_and(|status| status.success()),
            "mkfifo makes a FIFO"
        );
        let at = |p: &Path| p.as_os_str().as_bytes().to_vec();
        assert_eq!(
            read(&at(&dir.join("file")), 4).as_deref(),
            Some(&b"0123"[..])
        );
        assert_eq!(
            read(&at(&dir.join("link")), 100).as_deref(),
            Some(&b"0123456789"[..])
        );
        assert_eq!(read(&at(&dir), 100), None);
        assert_eq!(read(b"/dev/zero", 100), None);
        assert_eq!(read(&at(&fifo), 100), None);
        assert!(!is_file(&at(&fifo)));
        assert!(is_file(&at(&dir.join("link"))));
        let _ = fs::remove_dir_all(&dir);
    }
}
