//! nova-app-library: what the shell's menu needs of the installed apps,
//! read in one run for AppLibrary.qml (src/shell/services), its one caller.
//!
//!     nova-app-library [<desktops>] <icon names
//!
//! - the desktop entries the menu leaves out, and those that ask to run on
//!   the discrete GPU (entries.rs), for `<desktops>`, a colon-separated list
//!   as XDG_CURRENT_DESKTOP gives it;
//! - for each icon name the shell's entries give, the file to draw
//!   (icons.rs).
//!
//! The icon names come on stdin, each ended by a NUL, an empty one ending
//! them (or the input's end): the shell keeps stdin open. The answer is one
//! line of JSON:
//!
//!     {"hidden":["<id>",…],"discrete":["<id>",…],"icons":{"<name>":"<file>",…}}
//!
//! It stands in for a bash script that ran find, sort, awk, grep and a
//! dozen subshells over the entries and pacman's database, and a find of
//! every app, device and legacy icon on disk whose lines the shell sorted
//! through on its UI thread (docs/performance.md, "The menu's apps").
//!
//! The folders it reads are anyone's to fill (`~/.local/share`, Flatpak's
//! exports), so it reads them as a stranger's: walk.rs. What a name holds
//! (a newline, a quote) is only ever the text of a JSON string.
//!
//! HOME and XDG_DATA_DIRS say where the entries and icons are, and
//! NOVA_PACMAN_DB (a test's) or NOVA_PACMAN_CONF where pacman's database is.

mod entries;
mod icons;
mod json;
mod pacman;
mod walk;

use std::collections::{HashMap, HashSet};
use std::env;
use std::ffi::OsString;
use std::fs;
use std::io::{self, BufRead, Read, Write};
use std::os::unix::ffi::{OsStrExt, OsStringExt};
use std::process::ExitCode;

/// The names the shell may hand over: more than any computer's entries,
/// and stdin read no further than their room.
const NAMES: usize = 1 << 16;
const NAMES_BYTES: u64 = 4 << 20;
/// A file's name is 255 bytes at most, with its ".svg".
const NAME_BYTES: usize = 251;

fn main() -> ExitCode {
    let args: Vec<OsString> = env::args_os().skip(1).collect();
    if args.iter().any(|arg| arg == "-h" || arg == "--help") {
        println!("Usage: nova-app-library [<desktops>] <names\n\nThe menu's apps for the shell, as JSON. The icon names come on stdin, each\nended by a NUL; an empty name ends them.");
        return ExitCode::SUCCESS;
    }
    if args.len() > 1 {
        eprintln!("Usage: nova-app-library [<desktops>] <names");
        return ExitCode::from(2);
    }
    let desktops = args
        .first()
        .map(|arg| arg.as_bytes().to_vec())
        .unwrap_or_default();
    let wanted = names(io::stdin().lock().take(NAMES_BYTES));

    let home = var("HOME");
    let shares = data_dirs(&var("XDG_DATA_DIRS"));
    let mut folders = vec![[&home[..], b"/.local/share/applications"].concat()];
    folders.extend(
        shares
            .iter()
            .map(|share| [&share[..], b"/applications"].concat()),
    );
    folders.push([&home[..], b"/.nix-profile/share/applications"].concat());
    let db = env::var_os("NOVA_PACMAN_DB").map(OsString::into_vec);
    let conf = env::var_os("NOVA_PACMAN_CONF")
        .map_or_else(|| b"/etc/pacman.conf".to_vec(), OsString::into_vec);
    let places = entries::Places {
        folders,
        pacman: pacman::local_db(db.as_deref(), &conf),
    };

    let mut roots = vec![
        [&home[..], b"/.icons"].concat(),
        [&home[..], b"/.local/share/icons"].concat(),
    ];
    roots.extend(
        shares
            .iter()
            .map(|share| [share.strip_suffix(b"/").unwrap_or(share), b"/icons"].concat()),
    );
    roots.push(icons::PIXMAPS.to_vec());
    let mut seen = HashSet::new();
    roots.retain(|root| {
        fs::metadata(std::ffi::OsStr::from_bytes(root)).is_ok_and(|meta| meta.is_dir())
            && seen.insert(root.clone())
    });

    // The icon folders and pacman's database are apart, and each takes
    // about as long: one on each of two threads.
    let (lists, files) = std::thread::scope(|scope| {
        let icons = scope.spawn(|| icons::find(&roots, icons::PIXMAPS, &wanted));
        let lists = entries::lists(&places, &desktops);
        (lists, icons.join().unwrap_or_default())
    });

    let answer = answer(&lists, &files);
    let mut out = io::stdout().lock();
    match out.write_all(answer.as_bytes()).and_then(|()| out.flush()) {
        Ok(()) => ExitCode::SUCCESS,
        Err(_) => ExitCode::FAILURE,
    }
}

fn var(name: &str) -> Vec<u8> {
    env::var_os(name)
        .map(OsString::into_vec)
        .unwrap_or_default()
}

/// XDG_DATA_DIRS, or its default, split as bash's `IFS=: read -ra` split
/// it for the scripts this stands in for: its first line, at each colon,
/// an empty last part dropped.
fn data_dirs(value: &[u8]) -> Vec<Vec<u8>> {
    let value: &[u8] = if value.is_empty() {
        b"/usr/local/share:/usr/share"
    } else {
        value
    };
    let line = value.split(|&b| b == b'\n').next().unwrap_or_default();
    let mut parts: Vec<Vec<u8>> = line.split(|&b| b == b':').map(<[u8]>::to_vec).collect();
    if parts.last().is_some_and(Vec::is_empty) {
        parts.pop();
    }
    parts
}

/// The icon names on stdin: each ended by a NUL, an empty one the last.
/// A name no file could have (too long, or with a / in it) is left out.
fn names(input: impl BufRead) -> HashSet<Vec<u8>> {
    let mut wanted = HashSet::new();
    let mut input = input;
    let mut name = Vec::new();
    while wanted.len() < NAMES {
        name.clear();
        match input.read_until(0, &mut name) {
            Ok(0) | Err(_) => break,
            Ok(_) => {}
        }
        if name.last() == Some(&0) {
            name.pop();
        }
        if name.is_empty() {
            break;
        }
        if name.len() <= NAME_BYTES && !name.contains(&b'/') {
            wanted.insert(name.clone());
        }
    }
    wanted
}

fn answer(lists: &entries::Lists, files: &HashMap<String, String>) -> String {
    let mut out = String::from("{\"hidden\":");
    list(&mut out, &lists.hidden);
    out.push_str(",\"discrete\":");
    list(&mut out, &lists.discrete);
    out.push_str(",\"icons\":{");
    let mut names: Vec<&String> = files.keys().collect();
    names.sort();
    for (at, name) in names.into_iter().enumerate() {
        if at > 0 {
            out.push(',');
        }
        json::quote(&mut out, name);
        out.push(':');
        json::quote(&mut out, &files[name]);
    }
    out.push_str("}}\n");
    out
}

/// IDs as JSON strings; one that is not UTF-8 as the shell would have read
/// it from a line, each bad byte a replacement character.
fn list(out: &mut String, ids: &[Vec<u8>]) {
    out.push('[');
    for (at, id) in ids.iter().enumerate() {
        if at > 0 {
            out.push(',');
        }
        json::quote(out, &String::from_utf8_lossy(id));
    }
    out.push(']');
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn data_dirs_split_as_bash_split_them() {
        let split = |value: &str| {
            data_dirs(value.as_bytes())
                .into_iter()
                .map(|part| String::from_utf8(part).unwrap())
                .collect::<Vec<_>>()
        };
        assert_eq!(split(""), ["/usr/local/share", "/usr/share"]);
        assert_eq!(split("a::b"), ["a", "", "b"]);
        assert_eq!(split("a:"), ["a"]);
        assert_eq!(split("a::"), ["a", ""]);
        assert_eq!(split(":"), [""]);
        assert_eq!(split("a\nb:c"), ["a"]);
    }

    #[test]
    fn names_end_at_an_empty_one_and_stdin_need_not_close() {
        let read = |input: &[u8]| {
            let mut found: Vec<String> = names(input)
                .into_iter()
                .map(|name| String::from_utf8(name).unwrap())
                .collect();
            found.sort();
            found
        };
        assert_eq!(read(b"b\0a\0\0c\0"), ["a", "b"]);
        assert_eq!(read(b"a\0b"), ["a", "b"]);
        assert_eq!(read(b"a\0x/y\0"), ["a"]);
        assert!(read(&[b'n'; 300]).is_empty());
        // A newline in a name is part of it, nothing more.
        assert_eq!(read(b"a\nb\0"), ["a\nb"]);
    }
}
