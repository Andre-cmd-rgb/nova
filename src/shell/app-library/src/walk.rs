//! Folders and files read as a stranger's. Any app can write to the folders
//! read here, so a walk follows no link (a link to `/` is a link, not the
//! whole disk) and stops at a depth and a number of entries no real folder
//! comes near; and a file is read only if it is a regular one, opened so that
//! a FIFO or a device in its place cannot hold the scan up, and only so far.

use std::fs::{self, OpenOptions};
use std::io::Read;
use std::os::unix::fs::OpenOptionsExt;

/// Folders below the one a walk starts in: icon themes are three deep.
const DEPTH: usize = 16;
/// Entries one walk looks at; a full /usr/share/icons holds 50,000.
const ENTRIES: usize = 1 << 20;

const O_NOCTTY: i32 = 0o400;
const O_NONBLOCK: i32 = 0o4000;

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum Kind {
    Folder,
    File,
    Link,
}

/// A folder's entries by name, each as the folder lists it, never what a link
/// points at. A name that is not UTF-8 is passed over: the shell could not
/// open it.
pub fn list(folder: &str) -> Vec<(String, Kind)> {
    let Ok(listing) = fs::read_dir(folder) else {
        return Vec::new();
    };
    let mut entries: Vec<(String, Kind)> = listing
        .take(ENTRIES)
        .map_while(Result::ok)
        .filter_map(|entry| {
            let kind = entry.file_type().ok()?;
            let kind = if kind.is_dir() {
                Kind::Folder
            } else if kind.is_symlink() {
                Kind::Link
            } else if kind.is_file() {
                Kind::File
            } else {
                return None;
            };
            Some((entry.file_name().into_string().ok()?, kind))
        })
        .collect();
    entries.sort_unstable_by(|a, b| a.0.cmp(&b.0));
    entries
}

/// The paths of the folders right in `folder`.
pub fn folders_in(folder: &str) -> Vec<String> {
    list(folder)
        .into_iter()
        .filter(|(_, kind)| *kind == Kind::Folder)
        .map(|(name, _)| format!("{folder}/{name}"))
        .collect()
}

/// Every file and link below `folder`, by name, a folder's own before those
/// in its folders: `visit` gets the path and where the name begins in it.
/// `into` says by its name whether to go into a folder.
pub fn walk(folder: &str, into: &dyn Fn(&str) -> bool, visit: &mut dyn FnMut(&str, usize, Kind)) {
    let mut left = ENTRIES;
    descend(folder, 0, &mut left, into, visit);
}

fn descend(
    folder: &str,
    depth: usize,
    left: &mut usize,
    into: &dyn Fn(&str) -> bool,
    visit: &mut dyn FnMut(&str, usize, Kind),
) {
    let entries = list(folder);
    *left = left.saturating_sub(entries.len());
    if *left == 0 {
        return;
    }
    for (name, kind) in entries.iter().filter(|(_, kind)| *kind != Kind::Folder) {
        visit(&format!("{folder}/{name}"), folder.len() + 1, *kind);
    }
    for (name, _) in entries.iter().filter(|(_, kind)| *kind == Kind::Folder) {
        if depth < DEPTH && into(name) {
            descend(&format!("{folder}/{name}"), depth + 1, left, into, visit);
        }
    }
}

/// The first `most` bytes of the regular file at `path`, a link followed, as
/// text: a byte that is not UTF-8 spoils only the character it is in.
pub fn read(path: &str, most: u64) -> Option<String> {
    let file = OpenOptions::new()
        .read(true)
        .custom_flags(O_NONBLOCK | O_NOCTTY)
        .open(path)
        .ok()?;
    if !file.metadata().ok()?.is_file() {
        return None;
    }
    let mut bytes = Vec::new();
    file.take(most).read_to_end(&mut bytes).ok()?;
    Some(String::from_utf8_lossy(&bytes).into_owned())
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::testing::Scratch;
    use std::os::unix::fs::symlink;

    fn walked(folder: &str) -> Vec<String> {
        let mut seen = Vec::new();
        walk(folder, &|name| name != "skipped", &mut |path, at, kind| {
            assert!(path[..at].ends_with('/'));
            seen.push(format!("{} {kind:?}", &path[folder.len() + 1..]));
        });
        seen
    }

    #[test]
    fn no_link_is_followed_and_a_folder_is_gone_into_only_if_wanted() {
        let scratch = Scratch::new("links");
        scratch.write("tree/sub/a", "");
        scratch.write("tree/skipped/b", "");
        symlink("/", scratch.path("tree/root")).unwrap();
        symlink(scratch.path("tree"), scratch.path("tree/loop")).unwrap();
        assert_eq!(
            walked(&scratch.path("tree")),
            ["loop Link", "root Link", "sub/a File"]
        );
    }

    #[test]
    fn a_walk_stops_at_its_depth() {
        let scratch = Scratch::new("deep");
        scratch.write(&format!("{}a", "d/".repeat(DEPTH + 1)), "");
        assert!(walked(&scratch.path("d")).len() == 1);
        scratch.write(&format!("{}b", "e/".repeat(DEPTH + 2)), "");
        assert!(walked(&scratch.path("e")).is_empty());
    }

    #[test]
    fn only_a_regular_file_is_read_and_only_so_far() {
        let scratch = Scratch::new("read");
        let file = scratch.write("file", "0123456789");
        symlink(&file, scratch.path("link")).unwrap();
        let fifo = scratch.path("fifo");
        assert!(std::process::Command::new("mkfifo")
            .arg(&fifo)
            .status()
            .is_ok_and(|status| status.success()));
        assert_eq!(read(&file, 4).as_deref(), Some("0123"));
        assert_eq!(
            read(&scratch.path("link"), 100).as_deref(),
            Some("0123456789")
        );
        // A FIFO with no writer is opened without waiting, and refused.
        assert_eq!(read(&fifo, 100), None);
        assert_eq!(read("/dev/zero", 100), None);
        assert_eq!(read(&scratch.path(""), 100), None);
    }
}
