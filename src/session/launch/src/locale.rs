//! The account's language and formats, its `locale.conf`
//! (`$XDG_CONFIG_HOME/nova/locale.conf`, which Settings → Language & region and
//! `nova locale` write), for the session as it starts and for each app. The
//! file is the account's whole locale: a variable it does not name is unset. A
//! locale glibc has not made would leave an app in C, with a warning: it
//! counts as none, and LANG is then C.UTF-8.
//!
//! `nova-locale` reads the file too: the tests of both read the same one
//! (tests/unit/session/fixtures/locale.conf).

use std::ffi::{c_char, c_int, c_void, CString};
use std::fs::File;
use std::io::Read;
use std::path::{Path, PathBuf};
use std::process::Command;

/// The variables a locale.conf sets.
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
    Some(config.join("nova/locale.conf"))
}

/// The most of a locale.conf that is read: a bigger file is none.
pub const MOST: u64 = 64 * 1024;

/// <file>'s text, where it is a regular file of MOST bytes at most with no
/// NUL in it. It is looked at before it is opened, as opening a FIFO waits for
/// one to write to it.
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

/// The spaces of a line: ASCII's alone, so a no-break space is part of a word.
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
        // The last line for a variable counts.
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

/// What <text> comes to: each locale variable, with its value, or none where
/// it is to be unset.
fn settings(text: &str, made: impl Fn(&str) -> bool) -> Vec<(&'static str, Option<String>)> {
    let set = parse(text);
    VARIABLES
        .iter()
        .map(|&name| {
            let value = set
                .iter()
                .find(|(named, value)| *named == name && (name == "LANGUAGE" || made(value)))
                .map(|(_, value)| value.clone());
            match name {
                "LANG" => (name, value.or(Some("C.UTF-8".into()))),
                _ => (name, value),
            }
        })
        .collect()
}

fn account() -> Option<String> {
    path().and_then(|file| read(&file))
}

/// The account's locale for <start>, where it has a file.
pub fn give(start: &mut Command) {
    if let Some(text) = account() {
        for (name, value) in settings(&text, made) {
            match value {
                Some(value) => start.env(name, value),
                None => start.env_remove(name),
            };
        }
    }
}

/// The same as lines of sh, for the session's environment. A value is of
/// letters, digits and _.@:- alone (parse), and needs no quotes.
pub fn shell() -> String {
    account().map_or_else(String::new, |text| lines(&text, made))
}

fn lines(text: &str, made: impl Fn(&str) -> bool) -> String {
    settings(text, made)
        .into_iter()
        .map(|(name, value)| match value {
            Some(value) => format!("export {name}={value}\n"),
            None => format!("unset {name}\n"),
        })
        .collect()
}

#[cfg(test)]
mod tests {
    use super::*;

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
    fn a_file_is_read_as_nova_locale_reads_it() {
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
        // A NUL in it: none, as for nova-locale.
        let nul = include_bytes!("../../../../tests/unit/session/fixtures/locale-nul.conf");
        std::fs::remove_file(&file).unwrap();
        std::fs::write(&file, nul).unwrap();
        assert_eq!(read(&file), None);
        let without: Vec<u8> = nul.iter().filter(|byte| **byte != 0).copied().collect();
        std::fs::write(&file, without).unwrap();
        assert!(read(&file).is_some());
    }

    #[test]
    fn the_file_is_the_accounts_whole_locale() {
        let lines = lines(
            "LANG=it_IT.UTF-8\nLC_TIME=en_GB.UTF-8\nLANGUAGE=it:en\n",
            |_| true,
        );
        let mut all: Vec<&str> = lines.lines().collect();
        assert_eq!(all.len(), VARIABLES.len());
        all.retain(|line| !line.starts_with("unset "));
        assert_eq!(
            all,
            [
                "export LANG=it_IT.UTF-8",
                "export LANGUAGE=it:en",
                "export LC_TIME=en_GB.UTF-8"
            ]
        );
        assert!(lines.contains("unset LC_NUMERIC\n"));
        // Not LC_ALL, which a locale.conf does not set.
        assert!(!lines.contains("LC_ALL"));
    }

    #[test]
    fn a_locale_not_made_is_none_and_without_a_language_it_is_c_utf8() {
        let lines = lines(
            "LANG=it_IT.UTF-8\nLC_TIME=en_GB.UTF-8\nLC_PAPER=de_DE.UTF-8\nLANGUAGE=it:en\n",
            |name| name == "en_GB.UTF-8",
        );
        for line in [
            "export LANG=C.UTF-8",
            "export LC_TIME=en_GB.UTF-8",
            "unset LC_PAPER",
            "export LANGUAGE=it:en",
        ] {
            assert!(lines.lines().any(|l| l == line), "{line} in {lines}");
        }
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
