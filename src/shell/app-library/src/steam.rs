//! Steam's installed games, from the files Steam keeps of them: each library
//! folder has an appmanifest_<id>.acf for a game.

use std::collections::BTreeSet;
use std::path::Path;

use crate::apps::{launch, App};
use crate::walk::{self, Kind};

/// Where a Steam keeps itself in the home folder, and its desktop entry: the
/// system's package, and Flatpak's.
const CLIENTS: [(&str, &str); 2] = [
    (".local/share/Steam", "steam"),
    (
        ".var/app/com.valvesoftware.Steam/.local/share/Steam",
        "com.valvesoftware.Steam",
    ),
];
const FILE_BYTES: u64 = 1 << 20;

/// The steamapps folder of every library, and the entry of the Steam it is
/// of; a Steam's own one whether or not it is there yet.
pub fn libraries(home: &str) -> Vec<(String, &'static str)> {
    let mut libraries: Vec<(String, &str)> = Vec::new();
    for (root, client) in CLIENTS {
        let own = format!("{home}/{root}/steamapps");
        let list = walk::read(&format!("{own}/libraryfolders.vdf"), FILE_BYTES).unwrap_or_default();
        libraries.push((own, client));
        for (depth, key, path) in pairs(&list) {
            let folder = format!("{path}/steamapps");
            if depth == 2
                && key == "path"
                && Path::new(&folder).is_dir()
                && !libraries.iter().any(|(known, _)| *known == folder)
            {
                libraries.push((folder, client));
            }
        }
    }
    libraries
}

/// The games that are installed, each with the address Steam runs it by, of
/// the Steams whose entry is there (`has`).
pub fn games(home: &str, has: &dyn Fn(&str) -> bool) -> Vec<(App, String)> {
    let mut seen = BTreeSet::new();
    let mut games = Vec::new();
    for (folder, client) in libraries(home) {
        if !has(client) {
            continue;
        }
        let root = CLIENTS.iter().find(|(_, entry)| *entry == client);
        let cache = root.map(|(root, _)| format!("{home}/{root}/appcache/librarycache"));
        for (file, _) in walk::list(&folder) {
            if !(file.starts_with("appmanifest_") && file.ends_with(".acf")) {
                continue;
            }
            let text = walk::read(&format!("{folder}/{file}"), FILE_BYTES).unwrap_or_default();
            let get = |wanted: &str| {
                let found = pairs(&text).find(|(depth, key, _)| *depth == 1 && key == wanted);
                found.map(|(.., value)| value).unwrap_or_default()
            };
            let (id, name) = (get("appid"), get("name"));
            let installed = get("StateFlags").parse().unwrap_or(0) & 4 != 0;
            let number = !id.is_empty() && id.bytes().all(|b| b.is_ascii_digit());
            if !installed || !number || is_tool(&name) || !seen.insert(id.clone()) {
                continue;
            }
            let address = format!("steam://rungameid/{id}");
            let app = App {
                icon: cache
                    .as_deref()
                    .and_then(|cache| icon(cache, &id))
                    .unwrap_or_else(|| "steam".into()),
                run: launch(client, &[&address]),
                line: "Steam".into(),
                id: format!("steam:{id}"),
                name,
                ..App::default()
            };
            games.push((app, address));
        }
    }
    games
}

/// What Steam installs for its games, and no one plays.
fn is_tool(name: &str) -> bool {
    name.is_empty()
        || ["Proton ", "Steam Linux Runtime", "Steamworks Common"]
            .iter()
            .any(|start| name.starts_with(start))
}

/// The icon Steam keeps of a game: named by its hash, beside its banners.
fn icon(cache: &str, id: &str) -> Option<String> {
    let folder = format!("{cache}/{id}");
    let hashed = walk::list(&folder).into_iter().find(|(name, kind)| {
        let stem = name.strip_suffix(".jpg").unwrap_or_default();
        *kind == Kind::File && stem.len() == 40 && stem.bytes().all(|b| b.is_ascii_hexdigit())
    });
    let older = format!("{cache}/{id}_icon.jpg");
    match hashed {
        Some((name, _)) => Some(format!("{folder}/{name}")),
        None => Path::new(&older).is_file().then_some(older),
    }
}

/// Each `"key" "value"` line of one of Steam's files, with how many braces it
/// is in.
fn pairs(text: &str) -> impl Iterator<Item = (usize, String, String)> + '_ {
    let mut depth = 0_usize;
    text.lines().filter_map(move |line| match line.trim() {
        "{" => {
            depth += 1;
            None
        }
        "}" => {
            depth = depth.saturating_sub(1);
            None
        }
        line => {
            let (key, rest) = quoted(line)?;
            Some((depth, key, quoted(rest.trim_start())?.0))
        }
    })
}

/// The text in quotes `line` starts with, and the rest of the line.
fn quoted(line: &str) -> Option<(String, &str)> {
    let mut text = String::new();
    let mut chars = line.strip_prefix('"')?.char_indices();
    while let Some((at, c)) = chars.next() {
        match c {
            '"' => return Some((text, &line[at + 2..])),
            '\\' => text.extend(chars.next().map(|(_, c)| c)),
            c => text.push(c),
        }
    }
    None
}
