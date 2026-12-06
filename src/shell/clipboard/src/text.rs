//! A text copied, as bytes, to the line of JSON the history adds: the same
//! line, byte for byte, as the Perl capture.sh ran before (Encode 3.24 and
//! JSON::PP 4.16, Perl 5.44), which tests/unit/shell/clipboard-text.bats
//! checks against that Perl on a corpus of copies.
//!
//! The bytes are UTF-8, unless they start with a UTF-16 byte order mark, or
//! look like UTF-16 without one: an even length, with a NUL in one byte of
//! three in four 16-bit units or more and in the other byte of fewer than
//! one in four. That is a guess, as bytes kept apart by NULs look the same,
//! so the guess is dropped when it decodes to control characters. UTF-16
//! that does not decode whole (a surrogate alone, a byte left over, a
//! noncharacter) is read as UTF-8 instead. UTF-8 that is not well formed is
//! read as Perl's strict UTF-8 reads it: each bad sequence, and each
//! surrogate, noncharacter or code point past U+10FFFF, is one U+FFFD.

/// The most a text copied may be, in bytes: one over it is no entry. It
/// stays on the clipboard, but would be held in the shell's memory and
/// written out whole at every copy.
pub const LIMIT: usize = 1 << 20;

/// The line the history adds for the text <bytes>, its newline at the end;
/// None for no text, and for one over LIMIT.
pub fn entry(bytes: &[u8]) -> Option<Vec<u8>> {
    if bytes.is_empty() || bytes.len() > LIMIT {
        return None;
    }
    let text = decoded(bytes);
    let mut line = Vec::with_capacity(text.len() + 32);
    line.extend_from_slice(b"{\"type\":\"text\",\"text\":\"");
    json_escaped(&text, &mut line);
    line.extend_from_slice(b"\"}\n");
    Some(line)
}

#[derive(Clone, Copy)]
enum Utf16 {
    /// A byte order mark says which: Encode's "UTF-16".
    Marked,
    Big,
    Little,
}

/// <bytes> as text.
pub fn decoded(bytes: &[u8]) -> String {
    let (utf16, guess) = if bytes.starts_with(&[0xFF, 0xFE]) || bytes.starts_with(&[0xFE, 0xFF]) {
        (Some(Utf16::Marked), false)
    } else {
        (guessed(bytes), true)
    };
    utf16
        .and_then(|order| utf16_whole(bytes, order))
        .filter(|text| !(guess && text.chars().any(control)))
        .unwrap_or_else(|| utf8_lossy(bytes))
}

/// The order of UTF-16 without a mark, as its NULs say: little endian when
/// the second byte of three in four units or more is a NUL and the first of
/// fewer than one in four, big endian the other way round. With fewer NULs
/// than three in four units in all, neither byte can be filled with them,
/// and the bytes are not taken apart for nothing.
fn guessed(bytes: &[u8]) -> Option<Utf16> {
    if !bytes.len().is_multiple_of(2) || !bytes.contains(&0) {
        return None;
    }
    let units = bytes.len() / 2;
    if nuls(bytes.iter()) * 4 < units * 3 {
        return None;
    }
    let first = nuls(bytes.iter().step_by(2)) * 4;
    let second = nuls(bytes.iter().skip(1).step_by(2)) * 4;
    if second >= units * 3 && first < units {
        Some(Utf16::Little)
    } else if first >= units * 3 && second < units {
        Some(Utf16::Big)
    } else {
        None
    }
}

fn nuls<'a>(bytes: impl Iterator<Item = &'a u8>) -> usize {
    bytes.filter(|&&byte| byte == 0).count()
}

/// What decodes UTF-16 as a guess and is still taken for something else:
/// U+0000 to U+0008, U+000E to U+001A and U+001C to U+001F. Tab, the line
/// breaks and Escape are text.
fn control(c: char) -> bool {
    matches!(c, '\u{0}'..='\u{8}' | '\u{E}'..='\u{1A}' | '\u{1C}'..='\u{1F}')
}

/// <bytes> as UTF-16 in <order>, the mark itself left out; None unless all
/// of it decodes: every unit a character or half of a surrogate pair, none
/// a noncharacter (U+FDD0 to U+FDEF, and the last two of each plane), and
/// no byte left over. Encode's decode with FB_CROAK.
fn utf16_whole(bytes: &[u8], order: Utf16) -> Option<String> {
    let (rest, big) = match order {
        Utf16::Marked => (&bytes[2..], bytes[0] == 0xFE),
        Utf16::Big => (bytes, true),
        Utf16::Little => (bytes, false),
    };
    let (pairs, []) = rest.as_chunks::<2>() else {
        return None;
    };
    let mut units = pairs.iter().map(|&pair| {
        u32::from(if big {
            u16::from_be_bytes(pair)
        } else {
            u16::from_le_bytes(pair)
        })
    });
    let mut text = String::with_capacity(rest.len() / 2);
    while let Some(unit) = units.next() {
        let code = match unit {
            0xD800..=0xDBFF => match units.next() {
                Some(low @ 0xDC00..=0xDFFF) => 0x10000 + ((unit - 0xD800) << 10) + (low - 0xDC00),
                _ => return None,
            },
            0xDC00..=0xDFFF => return None,
            _ => unit,
        };
        if noncharacter(code) {
            return None;
        }
        text.push(char::from_u32(code)?);
    }
    Some(text)
}

fn noncharacter(code: u32) -> bool {
    code & 0xFFFE == 0xFFFE || (0xFDD0..=0xFDEF).contains(&code)
}

/// <bytes> as Encode's strict "UTF-8" reads them with no check asked for:
/// the well-formed characters as they are, but for noncharacters; each of
/// those, and each sequence that is not well formed, one U+FFFD.
pub fn utf8_lossy(bytes: &[u8]) -> String {
    let mut text = String::with_capacity(bytes.len());
    let mut rest = bytes;
    while !rest.is_empty() {
        let good = match std::str::from_utf8(rest) {
            Ok(all) => all,
            Err(error) => {
                // Checked by from_utf8 as far as it says.
                std::str::from_utf8(&rest[..error.valid_up_to()]).unwrap_or_default()
            }
        };
        let mut from = 0;
        for (at, c) in good.char_indices() {
            if noncharacter(u32::from(c)) {
                text.push_str(&good[from..at]);
                text.push('\u{FFFD}');
                from = at + c.len_utf8();
            }
        }
        text.push_str(&good[from..]);
        rest = &rest[good.len()..];
        if !rest.is_empty() {
            text.push('\u{FFFD}');
            rest = &rest[perl_skip(rest)..];
        }
    }
    text
}

/// How many bytes Perl takes for the bad sequence <bad> starts with
/// (utf8n_to_uvchr with UTF8_ALLOW_ANY): a stray continuation byte alone;
/// else the start byte with the continuation bytes after it, as many as
/// the start byte says there are at most, or as there are before one that
/// is not, or before the end. Perl's start bytes go past UTF-8's own: 0xF8
/// to 0xFB start 5 bytes, 0xFC and 0xFD 6, 0xFE 7 and 0xFF 13.
fn perl_skip(bad: &[u8]) -> usize {
    let length = match bad[0] {
        0xC0..=0xDF => 2,
        0xE0..=0xEF => 3,
        0xF0..=0xF7 => 4,
        0xF8..=0xFB => 5,
        0xFC..=0xFD => 6,
        0xFE => 7,
        0xFF => 13,
        _ => return 1,
    };
    1 + bad[1..]
        .iter()
        .take(length - 1)
        .take_while(|&&byte| byte & 0xC0 == 0x80)
        .count()
}

/// <text> as JSON::PP writes it in a string, into <out>: a quote, a
/// backslash and the control characters escaped (\n, \r, \t, \f and \b by
/// those names, the others as \u00xx in lower case), the rest as UTF-8,
/// Delete, / and U+2028 too.
fn json_escaped(text: &str, out: &mut Vec<u8>) {
    const HEX: &[u8; 16] = b"0123456789abcdef";
    for &byte in text.as_bytes() {
        match byte {
            b'"' => out.extend_from_slice(b"\\\""),
            b'\\' => out.extend_from_slice(b"\\\\"),
            b'\n' => out.extend_from_slice(b"\\n"),
            b'\r' => out.extend_from_slice(b"\\r"),
            b'\t' => out.extend_from_slice(b"\\t"),
            0x0C => out.extend_from_slice(b"\\f"),
            0x08 => out.extend_from_slice(b"\\b"),
            0x00..=0x1F => out.extend_from_slice(&[
                b'\\',
                b'u',
                b'0',
                b'0',
                HEX[usize::from(byte >> 4)],
                HEX[usize::from(byte & 15)],
            ]),
            _ => out.push(byte),
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn line(bytes: &[u8]) -> String {
        String::from_utf8(entry(bytes).expect("an entry")).expect("UTF-8")
    }

    fn text_of(bytes: &[u8]) -> String {
        decoded(bytes)
    }

    #[test]
    fn plain_text_is_an_entry_with_its_newline() {
        assert_eq!(
            line(b"hello\n"),
            "{\"type\":\"text\",\"text\":\"hello\\n\"}\n"
        );
    }

    #[test]
    fn nothing_and_too_much_are_no_entry() {
        assert_eq!(entry(b""), None);
        assert!(entry(&vec![b'a'; LIMIT]).is_some());
        assert_eq!(entry(&vec![b'a'; LIMIT + 1]), None);
    }

    // The answers below are Perl's, from the capture.sh it replaces.
    #[test]
    fn json_escapes_as_json_pp_does() {
        assert_eq!(
            line(b"\"\\/\x08\x0c\n\r\t\x00\x01\x0b\x1b\x1f\x7f \xe2\x80\xa8"),
            "{\"type\":\"text\",\"text\":\"\\\"\\\\/\\b\\f\\n\\r\\t\\u0000\\u0001\\u000b\\u001b\\u001f\u{7f} \u{2028}\"}\n"
        );
    }

    #[test]
    fn bad_utf8_is_read_as_perl_reads_it() {
        // A stray continuation byte, and a start byte cut short: one each.
        assert_eq!(text_of(b"a\x80b\xe2\x82c"), "a\u{FFFD}b\u{FFFD}c");
        // An overlong, a surrogate and a code point past U+10FFFF: one
        // each, however long.
        assert_eq!(
            text_of(b"\xc0\xaf\xe0\x80\xaf\xed\xa0\x80\xf4\x90\x80\x80"),
            "\u{FFFD}\u{FFFD}\u{FFFD}\u{FFFD}"
        );
        // Perl's own longer sequences: 0xF8 starts five bytes, 0xFF 13.
        assert_eq!(text_of(b"\xf8\x88\x80\x80\x80x"), "\u{FFFD}x");
        assert_eq!(
            text_of(b"\xff\x80\x80\x80\x80\x80\x80\x80\x80\x80\x80\x80\x80\x80"),
            "\u{FFFD}\u{FFFD}"
        );
        // Noncharacters too, which UTF-8 itself allows.
        assert_eq!(
            text_of(b"\xef\xbf\xbe\xef\xb7\x90\xf0\x9f\xbf\xbf\xef\xbb\xbf"),
            "\u{FFFD}\u{FFFD}\u{FFFD}\u{FEFF}"
        );
        // A start byte with no continuation, and one at the very end.
        assert_eq!(text_of(b"\xc3x\xf0"), "\u{FFFD}x\u{FFFD}");
    }

    #[test]
    fn utf16_with_a_mark_is_read_by_it() {
        assert_eq!(text_of(b"\xff\xfeh\0i\0"), "hi");
        assert_eq!(text_of(b"\xfe\xff\0h\0i"), "hi");
        assert_eq!(text_of(b"\xff\xfe"), "");
        // A pair, and a mark again inside the text, which stays.
        assert_eq!(
            text_of(b"\xff\xfe\x3d\xd8\x00\xde\xff\xfe"),
            "\u{1F600}\u{FEFF}"
        );
        // Control characters are kept when a mark says it is UTF-16.
        assert_eq!(text_of(b"\xff\xfe\x01\0"), "\u{1}");
    }

    #[test]
    fn utf16_that_does_not_decode_whole_is_utf8() {
        // A byte left over, a low surrogate alone, a high one at the end,
        // a noncharacter.
        assert_eq!(text_of(b"\xff\xfeh\0i"), "\u{FFFD}\u{FFFD}h\0i");
        assert_eq!(text_of(b"\xff\xfe\x00\xdc"), "\u{FFFD}\u{FFFD}\0\u{FFFD}");
        assert_eq!(text_of(b"\xff\xfe\x00\xd8"), "\u{FFFD}\u{FFFD}\0\u{FFFD}");
        assert_eq!(
            text_of(b"\xfe\xff\xff\xfe"),
            "\u{FFFD}\u{FFFD}\u{FFFD}\u{FFFD}"
        );
    }

    #[test]
    fn utf16_without_a_mark_is_guessed_by_its_nuls() {
        assert_eq!(text_of(b"h\0e\0l\0l\0o\0"), "hello");
        assert_eq!(text_of(b"\0h\0e\0l\0l\0o"), "hello");
        // Non-ASCII in the other byte, fewer than one in four.
        assert_eq!(text_of(b"a\0b\0c\0d\0\xe9\0"), "abcd\u{e9}");
    }

    #[test]
    fn a_guess_that_gives_control_characters_is_dropped() {
        // As UTF-16 these are U+0001 and U+0002: kept as UTF-8, NULs and
        // all.
        assert_eq!(text_of(b"\x01\0\x02\0"), "\u{1}\0\u{2}\0");
        // Tab, the line breaks and Escape are no such characters.
        assert_eq!(text_of(b"\t\0\n\0\x1b\0"), "\t\n\u{1b}");
    }

    #[test]
    fn few_nuls_are_no_utf16() {
        assert_eq!(text_of(b"ab\0d"), "ab\0d");
        // Half the units' first bytes NUL, half their second: neither.
        assert_eq!(
            text_of(b"\0a\0b\0c\0dc\0d\0e\0f\0"),
            "\0a\0b\0c\0dc\0d\0e\0f\0"
        );
    }
}
