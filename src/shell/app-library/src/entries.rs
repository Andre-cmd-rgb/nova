//! The desktop entries the menu leaves out, and those that ask to run on the
//! discrete GPU, from one read of them.
//!
//! An entry is left out when it is marked `Hidden` or `NoDisplay`, when its
//! `OnlyShowIn` names none of this session's desktops or its `NotShowIn`
//! one of them, and when it is a helper's (below). It asks for the discrete
//! GPU with `PrefersNonDefaultGPU=true`, or KDE's older
//! `X-KDE-RunOnDiscreteGpu=true`. Only the `[Desktop Entry]` section counts.
//!
//! An entry's ID is its file's path under its applications folder, with `/`
//! as `-`. The first folder to have an ID wins, whatever the later ones
//! say: the user's `~/.local/share`, then `$XDG_DATA_DIRS` in order, then
//! the Nix profile; in a folder, its files in byte order. The files are
//! files or links to files, which is how Flatpak exports its entries.
//!
//! A helper is an entry of a package that came in only because another app
//! needs it: pacman installed it as a dependency, and not one of Nova's own.
//! A library's own viewer or test program is one, a tool nobody installed
//! and nobody means to open. An app installed by name, from the App Center
//! or with pacman -S, is shown; so are Flatpaks and the user's own entries,
//! which no package owns. The entries of the packages Nova depends on are
//! Nova's choice, made in launcher.hides. When pacman's database has no
//! nova (as while pacman updates the nova package, whose folder is gone
//! until its files are in), no helper is hidden: else Files and Nova's
//! other apps, all dependencies, would leave the menu.
//!
//! What this reads, as `services/hidden-entries.sh` did until 12-07, which
//! its awk and nova-pacman-local read the same way.

use std::collections::HashSet;
use std::ffi::OsStr;
use std::fs;
use std::os::unix::ffi::OsStrExt;

use crate::pacman;
use crate::walk::{self, Kind};

/// The longest desktop entry on the P1 is 17 kB, one with every language's
/// name and keywords; past this much a file is read no further.
const ENTRY_BYTES: usize = 1 << 20;

/// Entries past this many (a folder someone filled on purpose) are not read.
const ENTRIES: usize = 1 << 16;

/// One desktop entry: its file's path, as found, and its ID.
pub struct Desktop {
    pub path: Vec<u8>,
    pub id: Vec<u8>,
}

/// What the menu leaves out, and what asks for the discrete GPU, by ID.
#[derive(Default, Debug, PartialEq)]
pub struct Lists {
    pub hidden: Vec<Vec<u8>>,
    pub discrete: Vec<Vec<u8>>,
}

/// Where the entries and pacman's database are.
pub struct Places {
    /// The applications folders, first first.
    pub folders: Vec<Vec<u8>>,
    /// pacman's `local` folder (pacman::local_db).
    pub pacman: Vec<u8>,
}

/// The two lists, for the desktops of this session (`desktops`, as
/// XDG_CURRENT_DESKTOP gives them, colon-separated).
pub fn lists(places: &Places, desktops: &[u8]) -> Lists {
    let desktops: Vec<&[u8]> = desktops
        .split(|&b| b == b':')
        .filter(|name| !name.is_empty())
        .collect();
    let entries = collect(&places.folders);
    let mut lists = Lists::default();
    let mut hidden = vec![false; entries.len()];
    for (at, entry) in entries.iter().enumerate() {
        let Some(text) = walk::read(&entry.path, ENTRY_BYTES) else {
            continue;
        };
        let read = Keys::read(&text);
        if read.hides(&desktops) {
            hidden[at] = true;
            lists.hidden.push(entry.id.clone());
        }
        if read.discrete {
            lists.discrete.push(entry.id.clone());
        }
    }
    let paths: Vec<Vec<u8>> = entries.iter().map(|entry| entry.path.clone()).collect();
    let mut helpers: Vec<usize> = helpers(&places.pacman, &paths)
        .into_iter()
        .filter(|&at| !hidden[at])
        .collect();
    helpers.sort_unstable();
    lists
        .hidden
        .extend(helpers.into_iter().map(|at| entries[at].id.clone()));
    lists
}

/// The entries of `folders`: each folder's `.desktop` files and links to
/// files, at any depth, in byte order, each ID from the first folder that
/// has it.
pub fn collect(folders: &[Vec<u8>]) -> Vec<Desktop> {
    let mut seen: HashSet<Vec<u8>> = HashSet::new();
    let mut entries = Vec::new();
    let mut budget = walk::ENTRIES;
    for folder in folders {
        if !fs::metadata(OsStr::from_bytes(folder)).is_ok_and(|meta| meta.is_dir()) {
            continue;
        }
        let mut found: Vec<Vec<u8>> = Vec::new();
        walk::walk(folder, &mut budget, &mut |path, at, kind| {
            let entry = path[at..].ends_with(b".desktop")
                && (kind == Kind::File || (kind == Kind::Link && walk::is_file(path)));
            if entry && found.len() < ENTRIES {
                found.push(path.to_vec());
            }
            true
        });
        found.sort_unstable();
        for path in found {
            let below = &path[folder.len() + 1..];
            let id: Vec<u8> = below[..below.len() - b".desktop".len()]
                .iter()
                .map(|&b| if b == b'/' { b'-' } else { b })
                .collect();
            if seen.insert(id.clone()) {
                entries.push(Desktop { path, id });
            }
        }
    }
    entries
}

/// The keys of an entry's `[Desktop Entry]` section that say where it is
/// shown, each as it was last given, but Hidden and NoDisplay and the GPU's,
/// which once true stay so.
#[derive(Default)]
struct Keys {
    hidden: bool,
    only: Vec<u8>,
    not: Vec<u8>,
    discrete: bool,
}

impl Keys {
    /// A line a line, `\r` before its end off and NUL bytes dropped; a line
    /// in brackets begins a section; `key=value` with nothing trimmed
    /// around either, as hidden-entries.sh's awk read it.
    fn read(text: &[u8]) -> Keys {
        let mut keys = Keys::default();
        let mut inside = false;
        let text = text.strip_suffix(b"\n").unwrap_or(text);
        for line in text.split(|&b| b == b'\n') {
            let owned;
            let mut line = line;
            if line.contains(&0) {
                owned = line
                    .iter()
                    .copied()
                    .filter(|&b| b != 0)
                    .collect::<Vec<u8>>();
                line = &owned;
            }
            let line = line.strip_suffix(b"\r").unwrap_or(line);
            if line.len() >= 2 && line[0] == b'[' && line[line.len() - 1] == b']' {
                inside = line == b"[Desktop Entry]";
                continue;
            }
            let Some(eq) = line.iter().position(|&b| b == b'=') else {
                continue;
            };
            if !inside {
                continue;
            }
            let (key, value) = (&line[..eq], &line[eq + 1..]);
            match key {
                b"Hidden" | b"NoDisplay" => keys.hidden |= value == b"true",
                b"OnlyShowIn" => keys.only = value.to_vec(),
                b"NotShowIn" => keys.not = value.to_vec(),
                b"PrefersNonDefaultGPU" | b"X-KDE-RunOnDiscreteGpu" => {
                    keys.discrete |= value == b"true"
                }
                _ => {}
            }
        }
        keys
    }

    fn hides(&self, desktops: &[&[u8]]) -> bool {
        self.hidden
            || (!self.only.is_empty() && !names_one(&self.only, desktops))
            || (!self.not.is_empty() && names_one(&self.not, desktops))
    }
}

/// Whether the `;`-separated `list` names one of `desktops`.
fn names_one(list: &[u8], desktops: &[&[u8]]) -> bool {
    list.split(|&b| b == b';')
        .any(|name| desktops.contains(&name))
}

/// Which of `paths` a helper's package installed: one pacman installed as a
/// dependency, and not one of nova's. None while nova is not in the
/// database, or depends on nothing. The database's files are read, not
/// pacman asked, and only the lists of files of the packages that could be
/// a helper's.
fn helpers(db: &[u8], paths: &[Vec<u8>]) -> HashSet<usize> {
    if paths.is_empty() {
        return HashSet::new();
    }
    let mut candidates = pacman::dependencies(db);
    if candidates.is_empty() {
        return HashSet::new();
    }
    let nova = pacman::depends(db, b"nova");
    if nova.is_empty() {
        return HashSet::new();
    }
    candidates.retain(|package| !nova.contains(package));
    pacman::owned(db, &candidates, paths)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn hides(text: &str, desktops: &[&str]) -> bool {
        let desktops: Vec<&[u8]> = desktops.iter().map(|name| name.as_bytes()).collect();
        Keys::read(text.as_bytes()).hides(&desktops)
    }

    #[test]
    fn only_the_desktop_entry_section_counts() {
        assert!(hides("[Desktop Entry]\nNoDisplay=true\n", &["Hyprland"]));
        assert!(!hides(
            "[Desktop Entry]\nName=A\n[Desktop Action x]\nNoDisplay=true\n",
            &["Hyprland"]
        ));
        assert!(!hides(
            "NoDisplay=true\n[Desktop Entry]\nName=A\n",
            &["Hyprland"]
        ));
        // A second [Desktop Entry] counts again, as it did.
        assert!(hides(
            "[Desktop Entry]\n[X]\n[Desktop Entry]\nHidden=true",
            &["Hyprland"]
        ));
    }

    #[test]
    fn values_are_taken_as_written() {
        assert!(hides("[Desktop Entry]\r\nNoDisplay=true\r\n", &[]));
        assert!(!hides("[Desktop Entry]\nNoDisplay=true \n", &[]));
        assert!(!hides("[Desktop Entry]\nNoDisplay = true\n", &[]));
        assert!(!hides("[Desktop Entry]\nNoDisplay=True\n", &[]));
        assert!(hides("[Desktop Entry]\nNoDis\0play=true\n", &[]));
        // Once true, a later false does not show it.
        assert!(hides(
            "[Desktop Entry]\nNoDisplay=true\nNoDisplay=false\n",
            &[]
        ));
    }

    #[test]
    fn only_show_in_and_not_show_in_the_last_given() {
        assert!(!hides(
            "[Desktop Entry]\nOnlyShowIn=GNOME;Hyprland;\n",
            &["Hyprland"]
        ));
        assert!(hides(
            "[Desktop Entry]\nOnlyShowIn=GNOME;KDE;\n",
            &["Hyprland"]
        ));
        assert!(hides("[Desktop Entry]\nOnlyShowIn=GNOME;\n", &[]));
        assert!(hides(
            "[Desktop Entry]\nNotShowIn=Hyprland\n",
            &["sway", "Hyprland"]
        ));
        assert!(!hides(
            "[Desktop Entry]\nOnlyShowIn=KDE;\nOnlyShowIn=\n",
            &["Hyprland"]
        ));
        // A list of no names names none.
        assert!(hides("[Desktop Entry]\nOnlyShowIn=;\n", &["Hyprland"]));
    }

    #[test]
    fn the_discrete_gpu_by_either_key() {
        assert!(Keys::read(b"[Desktop Entry]\nPrefersNonDefaultGPU=true").discrete);
        assert!(Keys::read(b"[Desktop Entry]\nX-KDE-RunOnDiscreteGpu=true").discrete);
        assert!(!Keys::read(b"[Desktop Entry]\nPrefersNonDefaultGPU=false").discrete);
        assert!(!Keys::read(b"[Desktop Action big]\nPrefersNonDefaultGPU=true").discrete);
    }
}
