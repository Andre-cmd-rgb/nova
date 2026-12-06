//! The file the menu draws for each icon name its entries give.
//!
//! Qt reads the icon theme once, when the shell starts, and never sees an
//! icon installed later; the shell draws an app's icon from the file found
//! here instead, found again whenever the apps or the icon themes change.
//! It is every icon theme's, whichever is set, so a change of theme changes
//! nothing here.
//!
//! The folders looked in: `~/.icons`, `~/.local/share/icons` and each XDG
//! data folder's `icons` (each folder once, and only one that is a folder
//! and not a link to one), then `/usr/share/pixmaps`, but not below it. The
//! icons there are an app's, a device's, a category's or a legacy one: a
//! file with `/apps/`, `/devices/`, `/categories/` or `/legacy/` in its
//! path, as some entries name a device or category icon ("printer",
//! "applications-system") and AdwaitaLegacy keeps the old
//! "utilities-terminal" in its `legacy/` folders; and any in
//! `/usr/share/pixmaps`. A name's file is the first SVG found for it, the
//! folders in that order and each folder's entries as the filesystem lists
//! them; for a name with PNGs alone, the biggest, by its folder ("48x48",
//! or Breeze's "48"; none, as in pixmaps, is small), the first of those
//! found. Nothing is followed into a link: an icon that is a link (Flatpak
//! exports its icons as links into its own folders) is given as the link,
//! which the shell's image loader follows, as it did.
//!
//! As the shell's AppLibrary.qml chose them from a `find` of every such file
//! until 12-07: 4,070 lines on the P1, sorted through on the shell's UI
//! thread, for the forty-odd names its entries give.

use std::collections::{HashMap, HashSet};

use crate::walk::{self, Kind};

/// Below here only the folder's own files count, and its folders are not
/// looked in; its files need no app or device folder above them.
pub const PIXMAPS: &[u8] = b"/usr/share/pixmaps";

/// The file for each of `wanted` that has one, in `roots` (the folders
/// above, in order; `pixmaps` the last of them, as [`PIXMAPS`]). A path that
/// is not UTF-8 is passed over, as the shell could not have opened it.
pub fn find(
    roots: &[Vec<u8>],
    pixmaps: &[u8],
    wanted: &HashSet<Vec<u8>>,
) -> HashMap<String, String> {
    let mut picks: HashMap<Vec<u8>, Pick> = HashMap::new();
    let mut budget = walk::ENTRIES;
    let mut below_pixmaps = pixmaps.to_vec();
    below_pixmaps.push(b'/');
    for root in roots {
        // A folder below pixmaps is passed over whole, a root among them.
        if root.starts_with(&below_pixmaps) {
            continue;
        }
        walk::walk(root, &mut budget, &mut |path, at, kind| {
            let in_pixmaps = path.starts_with(&below_pixmaps);
            if kind == Kind::Folder && in_pixmaps {
                return false;
            }
            let name = &path[at..];
            let (stem, svg) = if let Some(stem) = name.strip_suffix(b".svg") {
                (stem, true)
            } else if let Some(stem) = name.strip_suffix(b".png") {
                (stem, false)
            } else {
                return true;
            };
            if stem.is_empty() || !wanted.contains(stem) {
                return true;
            }
            let themed = [&b"/apps/"[..], b"/devices/", b"/categories/", b"/legacy/"]
                .iter()
                .any(|folder| contains(path, folder));
            if (themed || in_pixmaps) && std::str::from_utf8(path).is_ok() {
                picks.entry(stem.to_vec()).or_default().offer(path, svg);
            }
            true
        });
    }
    picks
        .into_iter()
        .filter_map(|(name, pick)| {
            let file = pick.svg.or(pick.png.map(|(_, file)| file))?;
            Some((String::from_utf8(name).ok()?, String::from_utf8(file).ok()?))
        })
        .collect()
}

/// The best file so far for one name.
#[derive(Default)]
struct Pick {
    svg: Option<Vec<u8>>,
    png: Option<(f64, Vec<u8>)>,
}

impl Pick {
    fn offer(&mut self, path: &[u8], svg: bool) {
        if svg {
            if self.svg.is_none() {
                self.svg = Some(path.to_vec());
            }
            return;
        }
        let size = size(path);
        if self.png.as_ref().is_none_or(|(best, _)| size > *best) {
            self.png = Some((size, path.to_vec()));
        }
    }
}

/// A PNG's size, from the first folder in its path that gives one:
/// `/48/`, `/48x48/`, `/48x48@2x/` or `/48@2/`; 0 with none. (The shell's
/// own pattern, `/\/(\d+)(?:x\d+)?(?:@\d+x?)?\//`, read the same way.)
fn size(path: &[u8]) -> f64 {
    let digits = |from: usize| {
        path[from..]
            .iter()
            .take_while(|b| b.is_ascii_digit())
            .count()
    };
    for (slash, _) in path.iter().enumerate().filter(|(_, &b)| b == b'/') {
        let start = slash + 1;
        let count = digits(start);
        if count == 0 {
            continue;
        }
        let mut at = start + count;
        if path.get(at) == Some(&b'x') && digits(at + 1) > 0 {
            at += 1 + digits(at + 1);
        }
        if path.get(at) == Some(&b'@') && digits(at + 1) > 0 {
            at += 1 + digits(at + 1);
            if path.get(at) == Some(&b'x') && path.get(at + 1) == Some(&b'/') {
                at += 1;
            }
        }
        if path.get(at) == Some(&b'/') {
            // Digits alone, which always read as a number.
            return std::str::from_utf8(&path[start..start + count])
                .ok()
                .and_then(|text| text.parse().ok())
                .unwrap_or(0.0);
        }
    }
    0.0
}

fn contains(text: &[u8], part: &[u8]) -> bool {
    text.windows(part.len()).any(|window| window == part)
}

#[cfg(test)]
mod tests {
    use super::size;

    #[test]
    fn a_png_is_as_big_as_its_folder_says() {
        assert_eq!(size(b"/usr/share/icons/hicolor/48x48/apps/a.png"), 48.0);
        assert_eq!(size(b"/usr/share/icons/breeze/apps/64/a.png"), 64.0);
        assert_eq!(size(b"/i/hicolor/32x32@2x/apps/a.png"), 32.0);
        assert_eq!(size(b"/i/hicolor/32@2/apps/a.png"), 32.0);
        assert_eq!(size(b"/usr/share/pixmaps/a.png"), 0.0);
        // A folder that only begins with digits gives none; the next does.
        assert_eq!(size(b"/i/48x/16/a.png"), 16.0);
        assert_eq!(size(b"/i/48x48a/16/a.png"), 16.0);
        assert_eq!(size(b"/i/2x2@3xx/16/a.png"), 16.0);
        assert_eq!(size(b"/home/1000/x/256x256/apps/a.png"), 1000.0);
        assert_eq!(size(b"/i/0128/a.png"), 128.0);
    }
}
