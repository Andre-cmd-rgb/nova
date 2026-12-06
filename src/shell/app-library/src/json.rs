//! The answer's JSON: strings quoted so that whatever a file's name holds
//! (a quote, a backslash, a newline, any control character) is the text of
//! one string and nothing more, for the shell's `JSON.parse`.

use std::fmt::Write;

/// `text` as a JSON string, added to `out`.
pub fn quote(out: &mut String, text: &str) {
    out.push('"');
    for c in text.chars() {
        match c {
            '"' => out.push_str("\\\""),
            '\\' => out.push_str("\\\\"),
            '\n' => out.push_str("\\n"),
            '\r' => out.push_str("\\r"),
            '\t' => out.push_str("\\t"),
            // The rest of the control characters, DEL, and the two line
            // separators some JavaScript once took for the end of a line.
            c if (c as u32) < 0x20 || c == '\u{7f}' || c == '\u{2028}' || c == '\u{2029}' => {
                let _ = write!(out, "\\u{:04x}", c as u32);
            }
            c => out.push(c),
        }
    }
    out.push('"');
}

#[cfg(test)]
mod tests {
    use super::quote;

    #[test]
    fn every_control_character_is_escaped() {
        let mut out = String::new();
        quote(&mut out, "a\"b\\c\nd\u{1}e\u{7f}f\u{2028}é");
        assert_eq!(out, r#""a\"b\\c\nd\u0001e\u007ff\u2028é""#);
        assert!(!out[1..out.len() - 1].chars().any(|c| (c as u32) < 0x20));
    }
}
