//! The file the menu draws for each icon name its apps give.
//!
//! Qt reads the icon theme once, when the shell starts, and never sees an
//! icon installed later, so the shell draws the file found here, found again
//! as the apps change.
//!
//! An app's own icon is in hicolor, and is taken before another theme's
//! picture of it, so that the menu looks the same whatever themes a computer
//! has; then Adwaita's, Breeze's, and any other's. In a theme an SVG goes
//! before a PNG and a big PNG before a small one. Only an app's, a device's, a
//! category's, a preference's or a legacy icon counts: an app called "zoom"
//! must not be drawn as the zoom action.

use std::collections::{BTreeMap, BTreeSet};

use crate::walk::{self, Kind};

const PIXMAPS: &str = "/usr/share/pixmaps";
const THEMES: [&str; 6] = [
    "hicolor",
    "Adwaita",
    "AdwaitaLegacy",
    "breeze",
    "breeze-dark",
    "Papirus",
];
const KINDS: [&str; 5] = ["apps", "devices", "categories", "preferences", "legacy"];
const OTHER_KINDS: [&str; 10] = [
    "actions",
    "animations",
    "cursors",
    "emblems",
    "emotes",
    "mimes",
    "mimetypes",
    "places",
    "status",
    "ui",
];
/// A PNG smaller than this is taken only when there is nothing else.
const SHARP: u32 = 48;

/// The file for each of `wanted` that has one, in the themes of `roots` and
/// then in /usr/share/pixmaps.
pub fn find(roots: &[String], wanted: &BTreeSet<String>) -> BTreeMap<String, String> {
    let mut themes: Vec<(usize, String)> = Vec::new();
    for folder in roots.iter().flat_map(|root| walk::folders_in(root)) {
        let name = folder.rsplit('/').next().unwrap_or_default();
        let place = THEMES.iter().position(|theme| *theme == name);
        themes.push((place.unwrap_or(THEMES.len()), folder));
    }
    // A theme in two roots keeps their order: the sort is stable.
    themes.sort_by_key(|(place, _)| *place);

    let mut best: BTreeMap<String, (Rank, String)> = BTreeMap::new();
    let mut offer = |place: usize, path: &str, at: usize, size: u32| {
        let Some((name, ending)) = path[at..].rsplit_once('.') else {
            return;
        };
        let svg = ending == "svg";
        if !(svg || ending == "png") || !wanted.contains(name) {
            return;
        }
        let blurred = !svg && size < SHARP;
        let rank = (blurred, place, !svg, u32::MAX - size);
        if best.get(name).is_none_or(|(other, _)| rank < *other) {
            best.insert(name.to_owned(), (rank, path.to_owned()));
        }
    };
    for (place, (_, theme)) in themes.iter().enumerate() {
        walk::walk(
            theme,
            &|name| !OTHER_KINDS.contains(&name),
            &mut |path, at, _| {
                let folders = || path[theme.len()..at].split('/');
                if folders().any(|folder| KINDS.contains(&folder)) {
                    offer(place, path, at, folders().find_map(size).unwrap_or(0));
                }
            },
        );
    }
    for (name, kind) in walk::list(PIXMAPS) {
        if kind != Kind::Folder {
            let path = format!("{PIXMAPS}/{name}");
            offer(themes.len(), &path, PIXMAPS.len() + 1, SHARP);
        }
    }
    best.into_iter()
        .map(|(name, (_, file))| (name, file))
        .collect()
}

/// Lower is better: a PNG too small, the theme's place, not an SVG, smaller.
type Rank = (bool, usize, bool, u32);

/// The size a folder's name gives: "48x48", Breeze's "48", or "24x24@2x".
fn size(folder: &str) -> Option<u32> {
    let (size, scale) = folder.split_once('@').unwrap_or((folder, "1"));
    let size: u32 = size.split('x').next()?.parse().ok()?;
    Some(size.min(4096) * scale.trim_end_matches('x').parse::<u32>().ok()?.min(8))
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::testing::Scratch;
    use std::os::unix::fs::symlink;

    #[test]
    fn a_folder_says_how_big_its_icons_are() {
        assert_eq!(size("48x48"), Some(48));
        assert_eq!(size("64"), Some(64));
        assert_eq!(size("32x32@2x"), Some(64));
        assert_eq!(size("32@2"), Some(64));
        assert_eq!(size("scalable"), None);
        assert_eq!(size(""), None);
    }

    #[test]
    fn the_apps_own_icon_then_another_themes_and_no_actions() {
        let scratch = Scratch::new("icons");
        let roots = [scratch.path("home"), scratch.path("usr")];
        for file in [
            // The app's own, sharp enough, before Breeze's picture of it.
            "usr/hicolor/16x16/apps/own.png",
            "home/hicolor/128x128/apps/own.png",
            "usr/breeze/apps/48/own.svg",
            "usr/Aaa/apps/48/own.svg",
            // The app's own is too small to draw well.
            "usr/hicolor/22x22/apps/small.png",
            "usr/breeze/apps/48/small.svg",
            "usr/Aaa/apps/48/small.svg",
            "usr/hicolor/64x64/apps/both.png",
            "usr/hicolor/scalable/apps/both.svg",
            "usr/breeze/devices/64/printer.svg",
            "usr/breeze/actions/22/zoom.svg",
            "usr/hicolor/scalable/apps/unasked.svg",
        ] {
            scratch.write(file, "");
        }
        // Flatpak's icons are links out of the folder, drawn as they are.
        symlink(
            scratch.path("elsewhere"),
            scratch.path("usr/hicolor/scalable/apps/flat.svg"),
        )
        .unwrap();
        let wanted = ["own", "small", "both", "printer", "zoom", "flat", "none"];
        let found = find(
            &roots,
            &wanted.iter().map(|name| (*name).to_owned()).collect(),
        );
        let expected = [
            ("both", "usr/hicolor/scalable/apps/both.svg"),
            ("flat", "usr/hicolor/scalable/apps/flat.svg"),
            ("own", "home/hicolor/128x128/apps/own.png"),
            ("printer", "usr/breeze/devices/64/printer.svg"),
            ("small", "usr/breeze/apps/48/small.svg"),
        ];
        assert_eq!(
            found.into_iter().collect::<Vec<_>>(),
            expected.map(|(name, file)| (name.to_owned(), scratch.path(file)))
        );
    }
}
