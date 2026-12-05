//! What a picture is, of those copied into the Wallpapers folder: a file
//! named as a picture of a kind Nova shows, of `MOST` bytes at most, whose
//! first bytes begin as one does. nova-theme holds a picture to it before
//! copying it (picture.rs, background.rs), and nova-sessiond, which builds
//! this same file in (its wallpaper.rs), before asking about an app's on the
//! shell's card, so that no card asks about a file nova-theme would refuse.
//! And what of a name shows as itself, the one rule for the card's words and
//! a copy's name. Only the standard library, so that both build it.

use std::path::Path;

/// The most a picture may be: a 16K PNG is well under it.
pub const MOST: u64 = 256 << 20;

/// What is read to tell what a file is.
pub const HEAD: usize = 4096;

/// The kinds of picture the background and the picker can show, by name (no
/// BMP, which libvips here cannot read): fsutil::is_image's, which lists a
/// folder's pictures.
pub const NAMES: [&str; 6] = ["jpg", "jpeg", "png", "webp", "gif", "svg"];

/// Whether <path> is named as a picture of a kind Nova shows.
pub fn named(path: &Path) -> bool {
    path.extension()
        .and_then(|e| e.to_str())
        .is_some_and(|e| NAMES.contains(&e.to_ascii_lowercase().as_str()))
}

/// The characters shown as nothing, or that change how the text by them is
/// shown, from and to, each pair a range: Unicode's
/// Default_Ignorable_Code_Point (17.0) but for the joiners of Persian words
/// and of emoji (U+200C, U+200D) and the selector of an emoji's picture
/// (U+FE0F), which hide nothing a reader misses; and Unicode's other format
/// characters (General_Category Cf): the Arabic, Syriac and Kaithi signs
/// drawn over the digits after them (U+0600 to U+0605, U+06DD, U+070F,
/// U+0890, U+0891, U+08E2, U+110BD, U+110CD), the marks of an interlinear
/// note (U+FFF9 to U+FFFB), and the Egyptian hieroglyphs' format controls
/// and blanks (U+13430 to U+13455). Among the ignorables are the marks that set the direction of what follows (U+202E shows
/// "invoice\u{202E}fdp.desktop" as "invoicepotksed.pdf"), the spaces of no
/// width (two names the same to the eye), the Hangul fillers, the soft
/// hyphen and the invisible tags. It is the one table of them: for what
/// shows as itself here (the portal's card, a copy's name, nova-sessiond's
/// list of what keeps the screen on), for the names nova-sessiond's file
/// chooser takes, and for the file picker's window, which holds names to the
/// same table (FilePickerModel.js's INVISIBLE); a test of filechooser.rs's
/// checks the two are one.
pub const INVISIBLE: &[(u32, u32)] = &[
    (0x00AD, 0x00AD),
    (0x034F, 0x034F),
    (0x0600, 0x0605),
    (0x061C, 0x061C),
    (0x06DD, 0x06DD),
    (0x070F, 0x070F),
    (0x0890, 0x0891),
    (0x08E2, 0x08E2),
    (0x115F, 0x1160),
    (0x17B4, 0x17B5),
    (0x180B, 0x180F),
    (0x200B, 0x200B),
    (0x200E, 0x200F),
    (0x202A, 0x202E),
    (0x2060, 0x206F),
    (0x3164, 0x3164),
    (0xFE00, 0xFE0E),
    (0xFEFF, 0xFEFF),
    (0xFFA0, 0xFFA0),
    (0xFFF0, 0xFFFB),
    (0x110BD, 0x110BD),
    (0x110CD, 0x110CD),
    (0x13430, 0x13455),
    (0x1BCA0, 0x1BCA3),
    (0x1D173, 0x1D17A),
    (0xE0000, 0xE0FFF),
];

/// Whether <c> is shown as nothing (`INVISIBLE`).
pub fn invisible(c: char) -> bool {
    let c = c as u32;
    INVISIBLE.iter().any(|&(from, to)| (from..=to).contains(&c))
}

/// Whether <c> shows as itself, as Python's str.isprintable() has it, near
/// enough: no control character (a line break, a terminal's escape), no
/// space but the space, nothing shown as nothing nor other format marks
/// (`INVISIBLE`: a mark that turns text around, U+202E showing what follows
/// it backwards, or has no width), nothing private, which shows as a box.
/// as_shown() is how it is used.
pub fn shows_as_itself(c: char) -> bool {
    !(c.is_control()
        || (c.is_whitespace() && c != ' ')
        || invisible(c)
        || matches!(c as u32, 0xE000..=0xF8FF | 0xF0000..=0x10FFFF))
}

/// What a file's first bytes say it is, of the pictures Nova shows.
pub fn kind(head: &[u8]) -> Option<&'static str> {
    if head.starts_with(&[0xff, 0xd8, 0xff]) {
        Some("jpg")
    } else if head.starts_with(b"\x89PNG\r\n\x1a\n") {
        Some("png")
    } else if head.starts_with(b"GIF87a") || head.starts_with(b"GIF89a") {
        Some("gif")
    } else if head.len() >= 12 && head.starts_with(b"RIFF") && &head[8..12] == b"WEBP" {
        Some("webp")
    } else if svg(head) {
        Some("svg")
    } else {
        None
    }
}

/// An SVG: text whose first element is <svg>, after any XML declaration,
/// comments and doctype. A web page with a drawing in it is not one.
fn svg(head: &[u8]) -> bool {
    let Ok(text) = std::str::from_utf8(head).or_else(|e| {
        // A head cut inside a character is still text.
        std::str::from_utf8(&head[..e.valid_up_to()]).map_err(|_| ())
    }) else {
        return false;
    };
    let mut rest = text.trim_start_matches('\u{feff}');
    loop {
        rest = rest.trim_start();
        let end = if rest.starts_with("<?") {
            rest.find("?>").map(|at| at + 2)
        } else if rest.starts_with("<!--") {
            rest.find("-->").map(|at| at + 3)
        } else if rest.starts_with("<!") {
            // A doctype, with its internal subset in [ ] if any.
            let close = rest
                .find('[')
                .filter(|&open| rest.find('>').is_some_and(|gt| open < gt));
            let from = close
                .and_then(|open| rest[open..].find(']').map(|at| open + at))
                .unwrap_or(0);
            rest[from..].find('>').map(|at| from + at + 1)
        } else {
            let Some(tag) = rest.strip_prefix("<svg") else {
                return false;
            };
            return tag.starts_with(|c: char| c.is_whitespace() || matches!(c, '>' | '/' | ':'));
        };
        match end {
            Some(end) => rest = &rest[end..],
            // Cut off before the first element.
            None => return false,
        }
    }
}

/// <c> as the person is shown it: itself if it shows as itself, a plain
/// space for a space of another kind (a no-break space, as in a macOS
/// screenshot's "1.00.00 PM", a tab, a line break), else nothing. The one
/// rule for what an app or a file's name puts in front of the person: the
/// portal's card shows nothing as �, a copy's name leaves it out, and
/// nova-sessiond's list of what keeps the screen on (idle.rs) puts a space.
pub fn as_shown(c: char) -> Option<char> {
    if shows_as_itself(c) {
        Some(c)
    } else if c.is_whitespace() {
        Some(' ')
    } else {
        None
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_picture_is_named_as_one() {
        for name in [
            "/a/b.JPG",
            "sea.jpeg",
            "x.png",
            "x.webp",
            "x.gif",
            "nova.svg",
            ".hidden.png",
        ] {
            assert!(named(Path::new(name)), "{name}");
        }
        for name in ["colors.toml", "jpg", "x.bmp", "x.jpg.txt", "x.tiff", "x."] {
            assert!(!named(Path::new(name)), "{name}");
        }
    }

    #[test]
    fn what_shows_as_itself() {
        for c in ['a', ' ', 'é', '…', '“', '😀', '漢', '\u{fffd}'] {
            assert!(shows_as_itself(c), "{c:?}");
        }
        // Control characters, spaces of other kinds, marks that turn text
        // around or have no width, private and tag characters.
        let not = "\n\t\u{1b}\u{7f}\u{85}\u{a0}\u{2028}\u{3000}\u{ad}\u{61c}\u{200b}\u{200e}\
            \u{200f}\u{202a}\u{202e}\u{2066}\u{2069}\u{feff}\u{e000}\u{f0000}\u{10ffff}\u{e0041}";
        for c in not.chars() {
            assert!(!shows_as_itself(c), "{c:?}");
        }
        // As shown: spaces of other kinds as a space (recheck158: the card
        // showed a no-break one as �, the copy's name a space), the rest not.
        let shown: String = "1.00.00\u{202f}PM\u{a0}a\tb\nc\u{3000}d\u{200b}e\u{202e}f\u{1b}g"
            .chars()
            .map(|c| as_shown(c).unwrap_or('_'))
            .collect();
        assert_eq!(shown, "1.00.00 PM a b c d_e_f_g");
    }

    #[test]
    fn invisible_characters_are_unicodes_ignorables_but_three_and_its_format_marks() {
        for c in [
            '\u{600}',
            '\u{6DD}',
            '\u{FFF9}',
            '\u{FFFB}',
            '\u{110BD}',
            '\u{13430}',
            '\u{13455}',
            '\u{AD}',
            '\u{200B}',
            '\u{202E}',
            '\u{2066}',
            '\u{3164}',
            '\u{FE0E}',
            '\u{FEFF}',
            '\u{E0041}',
            '\u{1D173}',
        ] {
            assert!(invisible(c), "U+{:04X}", c as u32);
        }
        for c in [
            'a',
            ' ',
            '\u{200C}',
            '\u{200D}',
            '\u{FE0F}',
            '\u{1F600}',
            'ی',
        ] {
            assert!(!invisible(c), "U+{:04X}", c as u32);
        }
        // In order, apart, each from no further than to.
        assert!(INVISIBLE.windows(2).all(|w| w[0].1 + 1 < w[1].0));
        assert!(INVISIBLE.iter().all(|(from, to)| from <= to));
    }

    #[test]
    fn a_picture_is_known_by_its_first_bytes() {
        assert_eq!(kind(b"\xff\xd8\xff\xe0\0\x10JFIF"), Some("jpg"));
        assert_eq!(kind(b"\x89PNG\r\n\x1a\n\0\0\0\x0dIHDR"), Some("png"));
        assert_eq!(kind(b"GIF89a\x01\0"), Some("gif"));
        assert_eq!(kind(b"RIFF\x24\0\0\0WEBPVP8 "), Some("webp"));
        let mut bmp = b"BM\0\0\0\0\0\0\0\0\x36\0\0\0".to_vec();
        bmp.extend(40u32.to_le_bytes());
        // No BMP: the libvips its thumbnails and colors are made with
        // cannot read one.
        assert_eq!(kind(&bmp), None);
        assert_eq!(
            kind(b"\xef\xbb\xbf<?xml version=\"1.0\"?>\n<svg xmlns=\"\">"),
            Some("svg")
        );
        assert_eq!(kind(b"  <svg viewBox=\"0 0 1 1\"/>"), Some("svg"));
        assert_eq!(
            kind(b"<?xml version=\"1.0\"?>\n<!-- drawn -->\n<!DOCTYPE svg PUBLIC \"-//W3C//DTD SVG 1.1//EN\" \"x\" [\n<!ENTITY a \"<b>\">\n]>\n<svg>"),
            Some("svg")
        );
        for not in [
            &b"-----BEGIN OPENSSH PRIVATE KEY-----\n"[..], // made up (nova-ci: fake)
            b"a cave, in words",
            b"BM, not a bitmap at all",
            b"<html><body>no svg</body></html>",
            b"<!DOCTYPE html>\n<html><body><svg viewBox=\"0 0 1 1\"/></body></html>",
            b"<svgx/>",
            b"<!-- never closed <svg>",
            b"PATH=/usr/bin\0HOME=/home/ann\0",
            b"",
        ] {
            assert_eq!(kind(not), None, "{}", String::from_utf8_lossy(not));
        }
    }
}
