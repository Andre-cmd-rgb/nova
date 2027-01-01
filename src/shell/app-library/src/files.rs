//! The search of the home folder, for the menu: it starts once something is
//! typed there, reads the names of the visible files and folders into memory,
//! answers each search on stdin with the best few, and ends with the menu, as
//! stdin does. It keeps nothing.
//!
//!     {"query":"<as asked>","files":[{"path":"<path>","folder":false},…]}
//!
//! The first answer waits for the whole folder to be read, but no longer than
//! PATIENCE; one given before that is given again after it.

use std::cmp::Reverse;
use std::collections::{HashSet, VecDeque};
use std::fs;
use std::io::{self, Write};
use std::process::ExitCode;
use std::sync::mpsc;
use std::thread;
use std::time::{Duration, Instant};

use crate::quote;
use crate::walk::{self, Kind};

const PATIENCE: Duration = Duration::from_millis(250);
const DEPTH: usize = 12;
const FILES: usize = 300_000;
/// The files an answer has, and those whose dates are looked at for it.
const BEST: usize = 6;
const DATED: usize = 200;

/// Folders of a program's own, which hold thousands of files no one named.
const SKIPPED: [&str; 7] = [
    "node_modules",
    "__pycache__",
    "target",
    "venv",
    "vendor",
    "site-packages",
    "steamapps",
];

enum Event {
    Found(Vec<File>),
    Read,
    Search(String),
    End,
}

struct File {
    path: String,
    /// Where the name begins in the path.
    name: usize,
    folder: bool,
}

pub fn serve(home: &str) -> ExitCode {
    let (tell, heard) = mpsc::channel();
    let (reader, home) = (tell.clone(), home.to_owned());
    let start = home.len();
    thread::spawn(move || {
        let mounts = fs::read_to_string("/proc/self/mountinfo").unwrap_or_default();
        read_home(&home, &elsewhere(&mounts), &mut |files| {
            reader.send(Event::Found(files)).is_ok()
        });
        let _ = reader.send(Event::Read);
    });
    thread::spawn(move || {
        for line in io::stdin().lines().map_while(Result::ok) {
            if tell.send(Event::Search(line)).is_err() {
                return;
            }
        }
        let _ = tell.send(Event::End);
    });

    let began = Instant::now();
    let (mut files, mut query, mut read, mut due) = (Vec::new(), String::new(), false, false);
    for event in heard {
        match event {
            Event::Found(more) => files.extend(more),
            Event::Read => (read, due) = (true, !query.is_empty()),
            Event::Search(text) => (query, due) = (text, true),
            Event::End => break,
        }
        if due && (read || began.elapsed() > PATIENCE) {
            due = false;
            let answer = answer(&query, &search(&files, &query, start));
            let mut out = io::stdout().lock();
            if out
                .write_all(answer.as_bytes())
                .and_then(|()| out.flush())
                .is_err()
            {
                break;
            }
        }
    }
    ExitCode::SUCCESS
}

/// The visible files and folders of `home`, the nearest first, a few thousand
/// at a time, until `take` says no. No link is followed, and no folder that is
/// a cache (CACHEDIR.TAG) or in `elsewhere`.
fn read_home(home: &str, elsewhere: &HashSet<String>, take: &mut dyn FnMut(Vec<File>) -> bool) {
    let mut left = FILES;
    let mut folders = VecDeque::from([(home.to_owned(), 0)]);
    let mut found = Vec::new();
    while let Some((folder, depth)) = folders.pop_front() {
        let entries = walk::list(&folder);
        if entries.iter().any(|(name, _)| name == "CACHEDIR.TAG") {
            continue;
        }
        for (name, kind) in entries {
            if name.starts_with('.') || kind == Kind::Link {
                continue;
            }
            let path = format!("{folder}/{name}");
            let into = kind == Kind::Folder;
            if into && (SKIPPED.contains(&name.as_str()) || elsewhere.contains(&path)) {
                continue;
            }
            if into && depth < DEPTH {
                folders.push_back((path.clone(), depth + 1));
            }
            found.push(File {
                path,
                name: folder.len() + 1,
                folder: into,
            });
            left -= 1;
            if left == 0 {
                take(found);
                return;
            }
        }
        if found.len() > 4000 && !take(std::mem::take(&mut found)) {
            return;
        }
    }
    take(found);
}

/// The places other computers' files are mounted at, from
/// /proc/self/mountinfo: reading those can take for ever.
fn elsewhere(mounts: &str) -> HashSet<String> {
    const REMOTE: [&str; 8] = [
        "nfs", "cifs", "smb", "fuse.", "9p", "davfs", "autofs", "ceph",
    ];
    mounts
        .lines()
        .filter_map(|line| {
            let (mount, filesystem) = line.split_once(" - ")?;
            let remote = REMOTE.iter().any(|kind| filesystem.starts_with(kind));
            let path = mount.split(' ').nth(4).filter(|_| remote)?;
            Some(path.replace("\\040", " "))
        })
        .collect()
}

/// The best of `files` for `query`: by how the name has its words, then the
/// newest. `start` is where the home folder ends in each path.
fn search<'a>(files: &'a [File], query: &str, start: usize) -> Vec<&'a File> {
    let query = fold(query.trim());
    let words: Vec<&str> = query.split_whitespace().collect();
    if words.is_empty() {
        return Vec::new();
    }
    let mut finds: Vec<(usize, usize, &File)> = files
        .iter()
        .filter_map(|file| {
            let fit = fit(&file.path, file.name, start, &query, &words)?;
            Some((fit, file.path.matches('/').count(), file))
        })
        .collect();
    finds.sort_by_key(|(fit, depth, _)| (*fit, *depth));
    finds.truncate(DATED);
    let changed = |file: &File| fs::symlink_metadata(&file.path).and_then(|meta| meta.modified());
    finds.sort_by_cached_key(|(fit, _, file)| (*fit, Reverse(changed(file).ok())));
    finds
        .into_iter()
        .take(BEST)
        .map(|(.., file)| file)
        .collect()
}

/// How well a file is what was typed, 0 the best: its name is that, begins
/// with it, has each word at the start of one of its own, or has each in it;
/// last, one with some of the words in its name and the rest in its folders'.
fn fit(path: &str, at: usize, start: usize, query: &str, words: &[&str]) -> Option<usize> {
    let name = fold(&path[at..]);
    if !words.iter().any(|word| name.contains(word)) {
        return None;
    }
    let stem = name
        .rsplit_once('.')
        .map_or(name.as_str(), |(stem, _)| stem);
    let begins = |word: &&str| {
        name.match_indices(word).any(|(at, _)| {
            name[..at]
                .chars()
                .next_back()
                .is_none_or(|before| !before.is_alphanumeric())
        })
    };
    if name == query || stem == query {
        Some(0)
    } else if name.starts_with(query) {
        Some(1)
    } else if words.iter().all(begins) {
        Some(2)
    } else if words.iter().all(|word| name.contains(word)) {
        Some(3)
    } else {
        let folders = fold(&path[start..at]);
        let all = words
            .iter()
            .all(|word| name.contains(word) || folders.contains(word));
        all.then_some(4)
    }
}

/// `text` in lower case and without accents: "Perché" is found by "perche".
fn fold(text: &str) -> String {
    text.chars()
        .flat_map(char::to_lowercase)
        // An accent of its own, as macOS writes names.
        .filter(|c| !('\u{300}'..='\u{36f}').contains(c))
        .map(|c| match c {
            'à'..='å' => 'a',
            'ç' => 'c',
            'è'..='ë' => 'e',
            'ì'..='ï' => 'i',
            'ñ' => 'n',
            'ò'..='ö' => 'o',
            'ù'..='ü' => 'u',
            c => c,
        })
        .collect()
}

fn answer(query: &str, files: &[&File]) -> String {
    let mut out = String::from("{\"query\":");
    quote(&mut out, query);
    out.push_str(",\"files\":[");
    for (at, file) in files.iter().enumerate() {
        out.push_str(if at > 0 { ",{\"path\":" } else { "{\"path\":" });
        quote(&mut out, &file.path);
        out.push_str(if file.folder {
            ",\"folder\":true}"
        } else {
            ",\"folder\":false}"
        });
    }
    out.push_str("]}\n");
    out
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::testing::Scratch;
    use std::os::unix::fs::symlink;
    use std::time::SystemTime;

    /// The names found for `query` in the home folder of `scratch`.
    fn found(scratch: &Scratch, query: &str) -> Vec<String> {
        let home = scratch.path("home");
        let mut files = Vec::new();
        let elsewhere = HashSet::from([scratch.path("home/server")]);
        read_home(&home, &elsewhere, &mut |more| {
            files.extend(more);
            true
        });
        search(&files, query, home.len())
            .into_iter()
            .map(|file| file.path[home.len() + 1..].to_owned())
            .collect()
    }

    #[test]
    fn the_closest_name_first_then_the_newest() {
        let scratch = Scratch::new("files");
        scratch.write("home/Documents/Taxes/letter.odt", "");
        let files = [
            "Taxes 2019.pdf",
            "Documents/Taxes",
            "Documents/Taxes 2025.pdf",
            "Documents/taxes.txt",
            "Documents/My taxes.ods",
            "Documents/syntaxes.md",
        ];
        for (day, file) in files.iter().enumerate() {
            if *file != "Documents/Taxes" {
                scratch.write(&format!("home/{file}"), "");
            }
            let file = fs::File::open(scratch.path(&format!("home/{file}"))).unwrap();
            file.set_modified(SystemTime::UNIX_EPOCH + Duration::from_secs(day as u64))
                .unwrap();
        }
        assert_eq!(
            found(&scratch, "taxes"),
            [
                "Documents/taxes.txt",
                "Documents/Taxes",
                "Documents/Taxes 2025.pdf",
                "Taxes 2019.pdf",
                "Documents/My taxes.ods",
                "Documents/syntaxes.md"
            ]
        );
        assert_eq!(
            found(&scratch, "letter taxes"),
            ["Documents/Taxes/letter.odt"]
        );
        assert!(found(&scratch, "document nothing").is_empty());
    }

    #[test]
    fn accents_do_not_matter() {
        let scratch = Scratch::new("accents");
        scratch.write("home/Perché no.txt", "");
        scratch.write("home/cafe\u{301}.txt", "");
        assert_eq!(found(&scratch, "perche"), ["Perché no.txt"]);
        assert_eq!(found(&scratch, "CAFÉ"), ["cafe\u{301}.txt"]);
    }

    #[test]
    fn caches_hidden_folders_links_and_other_computers_are_not_read() {
        let scratch = Scratch::new("skip");
        for file in [
            ".secret/note",
            "code/node_modules/note",
            "server/note",
            "cache/note",
            "cache/CACHEDIR.TAG",
            "real/note",
        ] {
            scratch.write(&format!("home/{file}"), "");
        }
        symlink(scratch.path("home/real"), scratch.path("home/note-link")).unwrap();
        assert_eq!(found(&scratch, "note"), ["real/note"]);
    }

    #[test]
    fn a_network_mount_is_elsewhere_and_a_disk_is_not() {
        let mounts = "36 35 98:0 / /home/a/My\\040Server rw - nfs4 host:/x rw\n37 35 8:1 / /home/a/Disk rw shared:1 - fuseblk /dev/sdb1 rw\n38 35 0:9 / /home/a/Drive rw - fuse.rclone x rw\n";
        assert_eq!(
            elsewhere(mounts),
            HashSet::from(["/home/a/My Server".to_owned(), "/home/a/Drive".to_owned()])
        );
    }
}
