//! What a picture is, of those copied into the Wallpapers folder: a file
//! named as a picture of a kind Nova shows, of `MOST` bytes at most, whose
//! first bytes begin as one does. nova-theme holds a picture to it before
//! copying it (picture.rs, background.rs), and nova-sessiond, which builds
//! this same file in (its wallpaper.rs), before asking about an app's on the
//! shell's card, so that no card asks about a file nova-theme would refuse.
//! Only the standard library, so that both build it.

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
            &b"-----BEGIN OPENSSH PRIVATE KEY-----\n"[..],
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
