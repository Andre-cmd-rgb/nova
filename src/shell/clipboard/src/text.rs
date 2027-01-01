//! The bytes of a text copied as text, and text as JSON.

use std::fmt::Write;

/// UTF-16 where it is that, else UTF-8, what is wrong in it replaced.
pub fn decoded(bytes: &[u8]) -> String {
    utf16(bytes).unwrap_or_else(|| String::from_utf8_lossy(bytes).into_owned())
}

/// UTF-16, as some X11 apps copy: by its byte order mark or, without one, by
/// the NULs in three of four of its first bytes or its second, as Latin
/// letters have them.
fn utf16(bytes: &[u8]) -> Option<String> {
    let (rest, big) = match bytes {
        [0xFF, 0xFE, rest @ ..] => (rest, false),
        [0xFE, 0xFF, rest @ ..] => (rest, true),
        _ => {
            let nuls = |from: usize| {
                let nuls = bytes
                    .iter()
                    .skip(from)
                    .step_by(2)
                    .filter(|&&byte| byte == 0);
                nuls.count() * 4 >= bytes.len() / 2 * 3
            };
            match (nuls(0), nuls(1)) {
                (true, false) => (bytes, true),
                (false, true) => (bytes, false),
                _ => return None,
            }
        }
    };
    let (units, []) = rest.as_chunks::<2>() else {
        return None;
    };
    let order = if big {
        u16::from_be_bytes
    } else {
        u16::from_le_bytes
    };
    char::decode_utf16(units.iter().map(|&unit| order(unit)))
        .collect::<Result<_, _>>()
        .ok()
}

/// <text> as a JSON string.
pub fn quoted(text: &str) -> String {
    let mut out = String::with_capacity(text.len() + 2);
    out.push('"');
    for c in text.chars() {
        match c {
            '"' | '\\' => out.extend(['\\', c]),
            c if c.is_control() => {
                let _ = write!(out, "\\u{:04x}", c as u32);
            }
            c => out.push(c),
        }
    }
    out.push('"');
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn utf8_is_read_as_it_is_and_what_is_wrong_in_it_replaced() {
        assert_eq!(decoded("caffè 🐧\n".as_bytes()), "caffè 🐧\n");
        assert_eq!(decoded(b"a\x80b"), "a\u{FFFD}b");
        assert_eq!(decoded(b"ab\0d"), "ab\0d");
        assert_eq!(decoded(b""), "");
        assert_eq!(decoded(b"a"), "a");
    }

    #[test]
    fn utf16_is_read_by_its_mark_or_its_nuls() {
        assert_eq!(decoded(b"\xff\xfeh\0i\0"), "hi");
        assert_eq!(decoded(b"\xfe\xff\0h\0i"), "hi");
        assert_eq!(decoded(b"\xff\xfe\x3d\xd8\x00\xde"), "\u{1F600}");
        assert_eq!(decoded(b"h\0e\0l\0l\0o\0"), "hello");
        assert_eq!(decoded(b"\0h\0e\0l\0l\0o"), "hello");
    }

    #[test]
    fn what_is_no_whole_utf16_is_utf8() {
        // A byte left over, and a half of a pair alone.
        assert_eq!(decoded(b"\xff\xfeh\0i"), "\u{FFFD}\u{FFFD}h\0i");
        assert_eq!(decoded(b"\xff\xfe\x00\xd8"), "\u{FFFD}\u{FFFD}\0\u{FFFD}");
    }

    #[test]
    fn json_escapes_what_it_must() {
        assert_eq!(quoted("\"\\/\n\u{1b}é"), "\"\\\"\\\\/\\u000a\\u001bé\"");
    }
}
