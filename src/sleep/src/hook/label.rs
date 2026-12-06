//! What a device is to a person: a USB device's product, a PCI device's
//! kind, or else the name of the input device it has (a keyboard, a
//! touchpad, the lid's switch); its own name failing those. The words that
//! go into the journal, where a USB device names itself: nothing of it gets
//! there but words.

use std::fs;

use crate::files::{exists, join, last, path, physical, read_all, read_file};

/// <dir>'s label. The device's own folder, as a path through links
/// (/sys/bus/*/devices/, /sys/class/*/), is no folder to look under: the
/// label is of the folder it leads to.
pub fn label(given: &[u8]) -> Vec<u8> {
    let dir = physical(given).unwrap_or_else(|| given.to_vec());
    let name = if exists(&join(&dir, b"product")) {
        read_file(&join(&dir, b"product"))
    } else if exists(&join(&dir, b"class")) && exists(&join(&dir, b"vendor")) {
        let class = read_file(&join(&dir, b"class"));
        let kind: &[u8] = match () {
            _ if class.starts_with(b"0x0c03") => b"USB controller",
            _ if class.starts_with(b"0x0c0a") => b"Thunderbolt controller",
            _ if class.starts_with(b"0x0280") => b"Wi-Fi",
            _ if class.starts_with(b"0x0300") || class.starts_with(b"0x0302") => b"graphics",
            _ if class.starts_with(b"0x0108") => b"SSD",
            _ if class.starts_with(b"0x0403") => b"sound",
            _ if class.starts_with(b"0x0604") => b"PCIe port",
            _ if class.starts_with(b"0x0200") => b"Ethernet",
            _ => b"",
        };
        if kind.is_empty() {
            Vec::new()
        } else {
            [kind, b" ", last(&dir)].concat()
        }
    } else {
        input_name(&dir)
    };
    let name = words(&name);
    if name.is_empty() {
        last(&dir).to_vec()
    } else {
        name
    }
}

/// The name of an input device under <dir>, four folders down at most: a
/// touchpad's (a touchpad has a mouse's input too), or else a keyboard's,
/// before any other; of several, the first in C's order.
fn input_name(dir: &[u8]) -> Vec<u8> {
    let mut text = Vec::new();
    names_under(dir, 0, &mut text);
    let mut lines: Vec<&[u8]> = text.split(|&b| b == b'\n').collect();
    if text.is_empty() || text.ends_with(b"\n") {
        lines.pop();
    }
    lines.sort();
    let has = |line: &[u8], word: &[u8]| {
        line.to_ascii_lowercase()
            .windows(word.len())
            .any(|w| w == word)
    };
    lines
        .iter()
        .find(|l| has(l, b"touchpad"))
        .or_else(|| lines.iter().find(|l| has(l, b"keyboard")))
        .or(lines.first())
        .map_or_else(Vec::new, |l| l.to_vec())
}

/// `find <dir> -maxdepth 4 -path '*/input/input*/name' -exec cat {} +`:
/// each such file's text, one after another; no link is followed.
fn names_under(at: &[u8], depth: usize, text: &mut Vec<u8>) {
    if is_input_name(at) {
        if let Some(read) = read_all(at) {
            text.extend_from_slice(&read);
        }
    }
    if depth == 4 {
        return;
    }
    let Ok(meta) = fs::symlink_metadata(path(at)) else {
        return;
    };
    if !meta.is_dir() {
        return;
    }
    let Ok(entries) = fs::read_dir(path(at)) else {
        return;
    };
    for entry in entries.filter_map(|e| e.ok()) {
        use std::os::unix::ffi::OsStrExt;
        names_under(&join(at, entry.file_name().as_bytes()), depth + 1, text);
    }
}

/// Whether <at> matches find's `-path '*/input/input*/name'`, whose stars
/// match slashes too.
fn is_input_name(at: &[u8]) -> bool {
    at.strip_suffix(b"/name")
        .is_some_and(|before| before.windows(12).any(|w| w == b"/input/input"))
}

/// `${name//[[:cntrl:];|=]/ }` under a UTF-8 language, as systemd-sleep's
/// is: each control character and each of ; | = becomes a space, so that a
/// field's separators stay the hook's own. Bash looks for the next one in
/// what is left of the name at each step: where that is valid UTF-8, as
/// characters (C0, DEL, C1, and the line and paragraph separators, as glibc
/// counts them); where it is not, as bytes (C0 and DEL alone).
pub fn words(name: &[u8]) -> Vec<u8> {
    let mut out = Vec::with_capacity(name.len());
    let mut rest = name;
    loop {
        if let Ok(text) = std::str::from_utf8(rest) {
            for c in text.chars() {
                if c.is_control() || matches!(c, ';' | '|' | '=' | '\u{2028}' | '\u{2029}') {
                    out.push(b' ');
                } else {
                    let mut buf = [0; 4];
                    out.extend_from_slice(c.encode_utf8(&mut buf).as_bytes());
                }
            }
            return out;
        }
        let Some(at) = rest
            .iter()
            .position(|&b| b < 0x20 || matches!(b, 0x7f | b';' | b'|' | b'='))
        else {
            out.extend_from_slice(rest);
            return out;
        };
        out.extend_from_slice(&rest[..at]);
        out.push(b' ');
        rest = &rest[at + 1..];
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn words_keep_the_separators_out() {
        assert_eq!(words(b"USB\x1b[31m Receiver\r\x07"), b"USB [31m Receiver  ");
        assert_eq!(words(b"a;b|c=d"), b"a b c d");
        assert_eq!(
            words("caf\u{e9}\u{85}x".as_bytes()),
            "caf\u{e9} x".as_bytes()
        );
        assert_eq!(words(b"bad\xffbyte"), b"bad\xffbyte");
    }

    #[test]
    fn words_as_bash_matches_them_past_a_byte_that_is_no_utf8() {
        // What bash 5.3 made of each, in en_US.UTF-8.
        let cases: [(&[u8], &[u8]); 7] = [
            (b"\xff\x01\xc2\x85", b"\xff  "),
            (b"\xff a\xc2\x85b", b"\xff a\xc2\x85b"),
            (b"\xff\x9f\x85\x7f;", b"\xff\x9f\x85  "),
            (b"a\xc2\x85\x01\xff", b"a\xc2\x85 \xff"),
            (b"\xc2\x85\xff\x01\xe2\x80\xa8", b"\xc2\x85\xff  "),
            (b"\xe2\x80", b"\xe2\x80"),
            (b"\xe2\x80\x01\xe2\x80\xa9", b"\xe2\x80  "),
        ];
        for (name, bash) in cases {
            assert_eq!(words(name), bash, "{name:?}");
        }
    }

    #[test]
    fn input_names_find_matches() {
        assert!(is_input_name(b"/d/0018:04F3:3197.0008/input/input35/name"));
        assert!(is_input_name(b"/d/input/input3/name"));
        assert!(!is_input_name(b"/d/input/input3/phys"));
        assert!(!is_input_name(b"/d/input3/name"));
    }
}
