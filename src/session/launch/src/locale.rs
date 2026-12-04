//! The account's language and formats for the app being started: its
//! `locale.conf` (`$XDG_CONFIG_HOME/locale.conf`, which Settings → Language
//! & Region and `nova locale` write), read as each app starts. The session
//! takes the file at login (`/usr/share/uwsm/env.d/10-nova`), and so do the
//! apps it starts then; an app opened after a change has the change, without
//! a new login. The file is the account's whole locale: a variable it names
//! is the app's, one it does not name is not, as 10-nova reads it. A locale
//! glibc has not made would leave the app in C, with a warning: such a
//! variable is none, so LANG's counts for it, and LANG is C.UTF-8. Without a
//! file, the app keeps the session's locale.
//!
//! The file is read as 10-nova and `nova locale` read it: only a regular
//! file of 64 KiB at most (a FIFO would hold every app's start up, and
//! /dev/zero be read until memory ran out), and of its lines only those
//! that set a locale variable, with spaces before them or not, the value up
//! to the first space, a quote off each end.

use std::ffi::{c_char, c_int, c_void, CString};
use std::fs::File;
use std::io::Read;
use std::path::{Path, PathBuf};
use std::process::Command;

/// The variables a locale.conf sets, as Arch's `/etc/profile.d/locale.sh`
/// exports them.
pub const VARIABLES: [&str; 14] = [
    "LANG",
    "LANGUAGE",
    "LC_CTYPE",
    "LC_NUMERIC",
    "LC_TIME",
    "LC_COLLATE",
    "LC_MONETARY",
    "LC_MESSAGES",
    "LC_PAPER",
    "LC_NAME",
    "LC_ADDRESS",
    "LC_TELEPHONE",
    "LC_MEASUREMENT",
    "LC_IDENTIFICATION",
];

/// Where the account's file is: in `$XDG_CONFIG_HOME`, else in
/// `~/.config`.
pub fn path() -> Option<PathBuf> {
    let config = std::env::var_os("XDG_CONFIG_HOME")
        .filter(|dir| !dir.is_empty())
        .map(PathBuf::from)
        .or_else(|| std::env::var_os("HOME").map(|home| PathBuf::from(home).join(".config")))?;
    Some(config.join("locale.conf"))
}

/// The most of a locale.conf that is read: a bigger file is none.
pub const MOST: u64 = 64 * 1024;

/// <file>'s text, where it is a regular file of MOST bytes at most with no
/// NUL in it; None for anything else, as 10-nova and nova locale have it
/// (sh's read would drop a NUL, and join what was on each side). It is
/// looked at before it is opened, as opening a FIFO waits for one to write
/// to it.
pub fn read(file: &Path) -> Option<String> {
    let small = |kind: std::fs::Metadata| kind.is_file() && kind.len() <= MOST;
    if !small(std::fs::metadata(file).ok()?) {
        return None;
    }
    let opened = File::open(file).ok()?;
    if !small(opened.metadata().ok()?) {
        return None;
    }
    let mut bytes = Vec::new();
    opened.take(MOST + 1).read_to_end(&mut bytes).ok()?;
    (bytes.len() as u64 <= MOST && !bytes.contains(&0))
        .then(|| String::from_utf8_lossy(&bytes).into_owned())
}

/// The spaces of a line, as sh and sed read them in C: ASCII's alone, so a
/// no-break space is part of a word, as it is in 10-nova and nova locale.
const SPACES: [char; 5] = [' ', '\t', '\u{b}', '\u{c}', '\r'];

/// What <text>, a locale.conf, sets: each locale variable it names, with a
/// value that is a locale's name (or LANGUAGE's names, with colons), its
/// quotes off. A line of anything else is passed over: the file is read,
/// never run.
pub fn parse(text: &str) -> Vec<(&'static str, String)> {
    let mut set: Vec<(&'static str, String)> = Vec::new();
    for line in text.lines() {
        let Some((key, value)) = line.trim_start_matches(SPACES).split_once('=') else {
            continue;
        };
        let Some(&name) = VARIABLES.iter().find(|name| **name == key) else {
            continue;
        };
        // Up to the first space, as sh reads it: what follows is another
        // word, or a comment.
        let value = value.split(SPACES).next().unwrap_or("");
        let value = value.strip_prefix(['"', '\'']).unwrap_or(value);
        let value = value.strip_suffix(['"', '\'']).unwrap_or(value);
        if value.is_empty()
            || !value
                .chars()
                .all(|c| c.is_ascii_alphanumeric() || "_.@:-".contains(c))
        {
            continue;
        }
        // The last line for a variable is the one that counts, as in sh.
        set.retain(|(was, _)| *was != name);
        set.push((name, value.to_owned()));
    }
    set
}

extern "C" {
    fn newlocale(mask: c_int, locale: *const c_char, base: *mut c_void) -> *mut c_void;
    fn freelocale(locale: *mut c_void);
}

/// glibc's LC_CTYPE_MASK: a locale it has made has all of its parts.
const LC_CTYPE_MASK: c_int = 1;

/// Whether glibc has made <name>, as `locale -a` lists it (C and POSIX
/// always): newlocale finds it as setlocale does in the app.
pub fn made(name: &str) -> bool {
    let Ok(name) = CString::new(name) else {
        return false;
    };
    // SAFETY: a name that ends in NUL, no locale to change; the one made is
    // freed at once.
    unsafe {
        let locale = newlocale(LC_CTYPE_MASK, name.as_ptr(), std::ptr::null_mut());
        if locale.is_null() {
            return false;
        }
        freelocale(locale);
    }
    true
}

/// Gives <start> the locale <text> sets: those variables whose locale is
/// <made> (LANGUAGE's are languages, and pass), and none of the others.
/// LANG is C.UTF-8 where the file names none, as locale.sh has it.
pub fn apply(start: &mut Command, text: &str, made: impl Fn(&str) -> bool) {
    let set: Vec<(&'static str, String)> = parse(text)
        .into_iter()
        .filter(|(name, value)| *name == "LANGUAGE" || made(value))
        .collect();
    for name in VARIABLES {
        match set.iter().find(|(named, _)| *named == name) {
            Some((_, value)) => {
                start.env(name, value);
            }
            None if name == "LANG" => {
                start.env(name, "C.UTF-8");
            }
            None => {
                start.env_remove(name);
            }
        }
    }
}

/// The account's locale for <start>, where it has a file.
pub fn give(start: &mut Command) {
    if let Some(text) = path().and_then(|file| read(&file)) {
        apply(start, &text, made);
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::ffi::OsStr;

    fn envs(start: &Command) -> Vec<(String, Option<String>)> {
        let mut list: Vec<(String, Option<String>)> = start
            .get_envs()
            .map(|(k, v)| {
                (
                    k.to_string_lossy().into_owned(),
                    v.map(|v| v.to_string_lossy().into_owned()),
                )
            })
            .collect();
        list.sort();
        list
    }

    #[test]
    fn a_file_is_read_for_its_locale_variables_alone() {
        let text = "# mine\nLANG=\"it_IT.UTF-8\"\nLC_TIME=en_GB.UTF-8  \nLC_ALL=C\nPATH=/nowhere\n\
                    LC_PAPER=$(touch x)\nLANGUAGE='it:en'\nnot a line\nLC_NUMERIC=\nLC_TIME=de_DE.UTF-8\n";
        assert_eq!(
            parse(text),
            vec![
                ("LANG", "it_IT.UTF-8".to_owned()),
                ("LANGUAGE", "it:en".to_owned()),
                ("LC_TIME", "de_DE.UTF-8".to_owned()),
            ]
        );
        assert_eq!(
            parse("LANG=sr_RS@latin\n"),
            vec![("LANG", "sr_RS@latin".to_owned())]
        );
    }

    #[test]
    fn a_file_is_read_as_10_nova_and_nova_locale_read_it() {
        // The same file each one's tests read, not all of it UTF-8, as read
        // has it.
        let text = include_bytes!("../../../../tests/unit/session/fixtures/locale.conf");
        assert_eq!(
            parse(&String::from_utf8_lossy(text)),
            vec![
                ("LANG", "it_IT.UTF-8".to_owned()),
                ("LC_TIME", "en_GB.UTF-8".to_owned()),
                ("LANGUAGE", "it:en".to_owned()),
            ]
        );
    }

    #[test]
    fn only_a_small_regular_file_is_read() {
        let dir = nova_sd::testing::scratch("locale");
        let file = dir.path().join("locale.conf");
        std::fs::write(&file, "LANG=it_IT.UTF-8\n").unwrap();
        assert_eq!(read(&file).as_deref(), Some("LANG=it_IT.UTF-8\n"));
        // Bigger than MOST: none, not its start.
        std::fs::write(&file, "#".repeat(MOST as usize + 1)).unwrap();
        assert_eq!(read(&file), None);
        // A FIFO no one writes to: opened, it would wait for ever.
        std::fs::remove_file(&file).unwrap();
        let made = Command::new("mkfifo").arg(&file).status().unwrap();
        assert!(made.success());
        assert_eq!(read(&file), None);
        // A device that never ends, and a link to it.
        assert_eq!(read(Path::new("/dev/zero")), None);
        std::fs::remove_file(&file).unwrap();
        std::os::unix::fs::symlink("/dev/zero", &file).unwrap();
        assert_eq!(read(&file), None);
        assert_eq!(read(&dir.path().join("none")), None);
        // A NUL in it: none, as for 10-nova and nova locale.
        let nul = include_bytes!("../../../../tests/unit/session/fixtures/locale-nul.conf");
        std::fs::remove_file(&file).unwrap();
        std::fs::write(&file, nul).unwrap();
        assert_eq!(read(&file), None);
        let without: Vec<u8> = nul.iter().filter(|byte| **byte != 0).copied().collect();
        std::fs::write(&file, without).unwrap();
        assert!(read(&file).is_some());
    }

    fn all_made(_: &str) -> bool {
        true
    }

    #[test]
    fn an_app_gets_the_file_whole() {
        let mut start = Command::new("true");
        apply(
            &mut start,
            "LANG=it_IT.UTF-8\nLC_TIME=en_GB.UTF-8\n",
            all_made,
        );
        let got = envs(&start);
        assert!(got.contains(&("LANG".into(), Some("it_IT.UTF-8".into()))));
        assert!(got.contains(&("LC_TIME".into(), Some("en_GB.UTF-8".into()))));
        // The session's others go: the file is the account's whole locale.
        assert!(got.contains(&("LC_NUMERIC".into(), None)));
        assert!(got.contains(&("LANGUAGE".into(), None)));
        assert_eq!(got.len(), VARIABLES.len());
        // Not LC_ALL, which a locale.conf does not set.
        assert!(!start.get_envs().any(|(k, _)| k == OsStr::new("LC_ALL")));
    }

    #[test]
    fn a_file_without_a_language_gives_c_utf8() {
        let mut start = Command::new("true");
        apply(&mut start, "LC_TIME=en_GB.UTF-8\n", all_made);
        assert!(envs(&start).contains(&("LANG".into(), Some("C.UTF-8".into()))));
    }

    #[test]
    fn a_locale_not_made_is_none() {
        let mut start = Command::new("true");
        let made = |name: &str| name == "en_GB.UTF-8";
        apply(
            &mut start,
            "LANG=it_IT.UTF-8\nLC_TIME=en_GB.UTF-8\nLC_PAPER=de_DE.UTF-8\nLANGUAGE=it:en\n",
            made,
        );
        let got = envs(&start);
        assert!(got.contains(&("LANG".into(), Some("C.UTF-8".into()))));
        assert!(got.contains(&("LC_TIME".into(), Some("en_GB.UTF-8".into()))));
        assert!(got.contains(&("LC_PAPER".into(), None)));
        assert!(got.contains(&("LANGUAGE".into(), Some("it:en".into()))));
    }

    #[test]
    fn glibc_says_which_are_made() {
        // C.UTF-8 is glibc's own, made everywhere; no locale has this name.
        assert!(made("C.UTF-8"));
        assert!(made("C"));
        assert!(!made("xx_XX.UTF-8"));
        assert!(!made("bad\0name"));
    }
}
