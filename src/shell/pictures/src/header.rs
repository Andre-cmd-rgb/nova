//! What a picture is by its first bytes, and how big it says it is, nothing
//! of it decoded: the one reading of a header the shell's copies are kept
//! by.
//!
//! `picture_type` names the pictures that name no other file (a PNG, a JPEG,
//! a GIF, a WebP, a BMP, a TIFF, an XPM): Qt would take any other as what it
//! says it is, an SVG among them, which may name a pipe. `thumb_type` adds
//! an AVIF and a HEIC, which vips draws a thumbnail of. `size` reads a
//! PNG's, a JPEG's, a GIF's, a WebP's, a BMP's or an XPM's width and height
//! from its header, and gives none for one a decoder would read as another
//! size: a GIF whose frame is past its screen (Qt decodes a frame whole), a
//! JPEG marker libjpeg reads otherwise than a walker of segments would.

use std::io::{self, Read, Seek, SeekFrom};

const PNG: &[u8] = b"\x89PNG\r\n\x1a\n";

/// The kind of picture <head> (a file's first 12 bytes, or more) begins as,
/// of those that name no other file.
pub fn picture_type(head: &[u8]) -> Option<&'static str> {
    if head.starts_with(PNG) {
        Some("png")
    } else if head.starts_with(b"\xff\xd8\xff") {
        Some("jpeg")
    } else if head.starts_with(b"GIF87a") || head.starts_with(b"GIF89a") {
        Some("gif")
    } else if head.len() >= 12 && head.starts_with(b"RIFF") && &head[8..12] == b"WEBP" {
        Some("webp")
    } else if head.starts_with(b"BM") {
        Some("bmp")
    } else if head.starts_with(b"II*\0") || head.starts_with(b"MM\0*") {
        Some("tiff")
    } else if head.starts_with(b"/* XPM */") {
        Some("xpm")
    } else {
        None
    }
}

/// What a thumbnail may be drawn from: what picture_type says, or heif, an
/// AVIF or a HEIC (an ISO file whose "ftyp" box says one of their brands:
/// avif, avis, heic, heix, mif1), which vips reads with libheif.
pub fn thumb_type(head: &[u8]) -> Option<&'static str> {
    picture_type(head).or_else(|| {
        let brand = head.get(4..12)?;
        [
            b"ftypavif",
            b"ftypavis",
            b"ftypheic",
            b"ftypheix",
            b"ftypmif1",
        ]
        .iter()
        .any(|b| brand == &b[..])
        .then_some("heif")
    })
}

/// A width and a height, each 2^31 at most; none when either is 0.
fn say(width: u64, height: u64) -> Option<(u64, u64)> {
    (width > 0 && height > 0).then(|| (width.min(1 << 31), height.min(1 << 31)))
}

fn u16_le(b: &[u8]) -> u64 {
    u16::from_le_bytes([b[0], b[1]]) as u64
}

fn u16_be(b: &[u8]) -> u64 {
    u16::from_be_bytes([b[0], b[1]]) as u64
}

fn u32_le(b: &[u8]) -> u64 {
    u32::from_le_bytes([b[0], b[1], b[2], b[3]]) as u64
}

/// Up to <most> bytes more of <file>.
fn read_up_to(file: &mut impl Read, most: u64) -> io::Result<Vec<u8>> {
    let mut bytes = Vec::new();
    file.take(most).read_to_end(&mut bytes)?;
    Ok(bytes)
}

/// The width and height <file>'s header says, read from its start: a PNG's,
/// a JPEG's, a GIF's, a WebP's, a BMP's or an XPM's; none for any other,
/// and for one a decoder would read as another size.
pub fn size(file: &mut (impl Read + Seek)) -> Option<(u64, u64)> {
    let head = read_up_to(file, 32).ok()?;
    if head.starts_with(PNG) && head.get(12..16) == Some(b"IHDR") {
        let b = head.get(16..24)?;
        return say(
            u32::from_be_bytes([b[0], b[1], b[2], b[3]]) as u64,
            u32::from_be_bytes([b[4], b[5], b[6], b[7]]) as u64,
        );
    }
    if head.starts_with(b"GIF87a") || head.starts_with(b"GIF89a") {
        return gif(&head, file);
    }
    if head.starts_with(b"RIFF") && head.get(8..12) == Some(b"WEBP") && head.len() >= 30 {
        return match &head[12..16] {
            b"VP8X" => {
                let w = u32_le(&[head[24], head[25], head[26], 0]);
                let h = u32_le(&[head[27], head[28], head[29], 0]);
                say(1 + w, 1 + h)
            }
            b"VP8L" if head[20] == 0x2F => {
                let bits = u32_le(&head[21..25]);
                say((bits & 0x3FFF) + 1, ((bits >> 14) & 0x3FFF) + 1)
            }
            b"VP8 " => say(
                u16_le(&head[26..28]) & 0x3FFF,
                u16_le(&head[28..30]) & 0x3FFF,
            ),
            _ => None,
        };
    }
    if head.starts_with(b"BM") && head.len() >= 26 {
        if u32_le(&head[14..18]) == 12 {
            return say(u16_le(&head[18..20]), u16_le(&head[20..22]));
        }
        let w = i32::from_le_bytes([head[18], head[19], head[20], head[21]]);
        let h = i32::from_le_bytes([head[22], head[23], head[24], head[25]]);
        return say(w.unsigned_abs() as u64, h.unsigned_abs() as u64);
    }
    if head.starts_with(b"/* XPM */") {
        let mut text = head;
        text.extend(read_up_to(file, 65536).ok()?);
        return xpm(&text);
    }
    if head.starts_with(b"\xff\xd8\xff") {
        return jpeg(file);
    }
    None
}

/// A GIF's logical screen, when every frame is inside it: Qt decodes a
/// frame whole, past the screen too, and shows the screen. <head> is what
/// was read of it; the rest is walked as it is read, a block at a time, so
/// that a GIF of 64 MiB (a thumbnail's most) takes no more memory than one
/// of a few bytes. The file ending anywhere but in a frame's descriptor
/// ends the walk, the screen said.
fn gif(head: &[u8], file: &mut impl Read) -> Option<(u64, u64)> {
    let w = u16_le(head.get(6..8)?);
    let h = u16_le(head.get(8..10)?);
    let table = |flags: u8| {
        if flags & 0x80 != 0 {
            3u64 << ((flags & 7) + 1)
        } else {
            0
        }
    };
    let mut data = io::BufReader::new(head.chain(file));
    // The next byte, none at the end.
    let next = |data: &mut io::BufReader<_>| {
        let mut b = [0u8];
        (data.read(&mut b).ok()? == 1).then_some(b[0])
    };
    // <n> bytes passed over, false when the file ends first.
    let skip = |data: &mut io::BufReader<_>, n: u64| {
        io::copy(&mut data.by_ref().take(n), &mut io::sink()).is_ok_and(|m| m == n)
    };
    if !skip(&mut data, 13 + table(*head.get(10)?)) {
        return say(w, h);
    }
    loop {
        match next(&mut data) {
            None | Some(0x3B) => return say(w, h),
            Some(0x21) => {
                skip(&mut data, 1);
            }
            Some(0x2C) => {
                let mut d = [0u8; 9];
                data.read_exact(&mut d).ok()?;
                let (x, y) = (u16_le(&d[0..2]), u16_le(&d[2..4]));
                let (fw, fh) = (u16_le(&d[4..6]), u16_le(&d[6..8]));
                if x + fw > w || y + fh > h {
                    return None;
                }
                skip(&mut data, 1 + table(d[8]));
            }
            Some(_) => return None,
        }
        // Its data, in blocks, each its length first, 0 the last.
        loop {
            match next(&mut data) {
                None => return say(w, h),
                Some(0) => break,
                Some(n) => {
                    skip(&mut data, n as u64);
                }
            }
        }
    }
}

/// What Python's re takes for \s in bytes: the space, \t, \n, \r, \v and \f.
fn space(b: u8) -> bool {
    matches!(b, b' ' | b'\t' | b'\n' | b'\r' | 0x0B | 0x0C)
}

/// An XPM's size, as Qt reads it: from the first quoted string in the file,
/// wherever it is (a comment, a string before the array). One that does not
/// start with two numbers of 10 digits at most, apart, is of a size unknown.
fn xpm(text: &[u8]) -> Option<(u64, u64)> {
    let digits = |from: usize| {
        text[from..]
            .iter()
            .take_while(|b| b.is_ascii_digit())
            .count()
    };
    let number = |from: usize, n: usize| -> u64 {
        text[from..from + n]
            .iter()
            .fold(0, |sum, b| sum * 10 + (b - b'0') as u64)
    };
    let mut at = text.iter().position(|&b| b == b'"')? + 1;
    while at < text.len() && space(text[at]) {
        at += 1;
    }
    let first = digits(at);
    if first == 0 || first > 10 {
        return None;
    }
    let width = number(at, first);
    at += first;
    let gap = text[at..].iter().take_while(|&&b| space(b)).count();
    if gap == 0 {
        return None;
    }
    at += gap;
    let second = digits(at);
    if second == 0 || second > 10 {
        return None;
    }
    say(width, number(at, second))
}

/// A JPEG's frame, found by walking its segments from the start as libjpeg
/// does. A marker libjpeg reads otherwise ends the walk, the size unknown:
/// FF 00 is to it no marker but a byte it skips, and a segment read here
/// would hide the frame it then decodes.
fn jpeg(file: &mut (impl Read + Seek)) -> Option<(u64, u64)> {
    file.seek(SeekFrom::Start(2)).ok()?;
    let mut file = io::BufReader::new(file);
    let byte = |file: &mut io::BufReader<_>| -> Option<u8> {
        let mut b = [0u8];
        match file.read(&mut b) {
            Ok(1) => Some(b[0]),
            _ => None,
        }
    };
    loop {
        if byte(&mut file) != Some(0xFF) {
            return None;
        }
        let mut marker = byte(&mut file)?;
        while marker == 0xFF {
            marker = byte(&mut file)?;
        }
        if marker == 0x01 || (0xD0..=0xD7).contains(&marker) {
            continue;
        }
        let frame_or_table = (0xC0..=0xCF).contains(&marker) && marker != 0xC8;
        if !(frame_or_table
            || (0xDB..=0xDD).contains(&marker)
            || (0xE0..=0xEF).contains(&marker)
            || marker == 0xFE)
        {
            return None;
        }
        let mut length = [0u8; 2];
        file.read_exact(&mut length).ok()?;
        let length = u16_be(&length);
        if (0xC0..=0xCF).contains(&marker) && ![0xC4, 0xC8, 0xCC].contains(&marker) {
            let mut frame = [0u8; 5];
            file.read_exact(&mut frame).ok()?;
            return say(u16_be(&frame[3..5]), u16_be(&frame[1..3]));
        }
        if length < 2 {
            return None;
        }
        file.seek_relative(length as i64 - 2).ok()?;
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::io::Cursor;

    fn size_of(bytes: &[u8]) -> Option<(u64, u64)> {
        size(&mut Cursor::new(bytes.to_vec()))
    }

    fn png(w: u32, h: u32) -> Vec<u8> {
        let mut b = PNG.to_vec();
        b.extend([0, 0, 0, 13]);
        b.extend(b"IHDR");
        b.extend(w.to_be_bytes());
        b.extend(h.to_be_bytes());
        b.extend([8, 2, 0, 0, 0, 0, 0, 0, 0]);
        b
    }

    #[test]
    fn the_kinds_are_told_by_their_first_bytes() {
        let kinds: Vec<_> = [
            &png(1, 1)[..],
            b"\xff\xd8\xff\xe0",
            b"GIF89a",
            b"RIFF\0\0\0\0WEBP",
            b"BM",
            b"II*\0",
            b"MM\0*",
            b"/* XPM */",
            b"<svg",
            b"RIFF\0\0\0\0WEB",
            b"\0\0\0\x1cftypavif",
        ]
        .iter()
        .map(|h| picture_type(h))
        .collect();
        assert_eq!(
            kinds,
            [
                Some("png"),
                Some("jpeg"),
                Some("gif"),
                Some("webp"),
                Some("bmp"),
                Some("tiff"),
                Some("tiff"),
                Some("xpm"),
                None,
                None,
                None
            ]
        );
        assert_eq!(thumb_type(b"\0\0\0\x1cftypavif"), Some("heif"));
        assert_eq!(thumb_type(b"\0\0\0\x1cftypmif1"), Some("heif"));
        assert_eq!(thumb_type(b"\0\0\0\x1cftypisom"), None);
        assert_eq!(thumb_type(b"<svg"), None);
    }

    #[test]
    fn a_png_says_its_size_and_none_for_nothing() {
        assert_eq!(size_of(&png(600, 400)), Some((600, 400)));
        assert_eq!(size_of(&png(0, 400)), None);
        assert_eq!(size_of(&png(600, 400)[..20]), None);
        assert_eq!(size_of(&png(u32::MAX, 2)), Some((1 << 31, 2)));
    }

    #[test]
    fn a_gif_is_its_screen_only_while_every_frame_is_inside_it() {
        let gif = |fw: u16, fh: u16, x: u16| {
            let mut g = b"GIF89a".to_vec();
            g.extend(16u16.to_le_bytes());
            g.extend(16u16.to_le_bytes());
            g.extend([0x80, 0, 0, 0, 0, 0, 0xff, 0xff, 0xff]);
            g.push(0x2c);
            for v in [x, 0, fw, fh] {
                g.extend(v.to_le_bytes());
            }
            g.extend([0, 0x02, 0x02, 0x4c, 0x01, 0x00, 0x3b]);
            g
        };
        assert_eq!(size_of(&gif(16, 16, 0)), Some((16, 16)));
        assert_eq!(size_of(&gif(20000, 20000, 0)), None);
        assert_eq!(size_of(&gif(16, 16, 1)), None);
    }

    #[test]
    fn a_webp_and_a_bmp_say_their_sizes() {
        let mut vp8x = b"RIFF\0\0\0\0WEBPVP8X".to_vec();
        vp8x.extend([0; 8]);
        vp8x.extend([0x2b, 0x01, 0x00, 0xc7, 0x00, 0x00]);
        assert_eq!(size_of(&vp8x), Some((300, 200)));
        let mut bmp = b"BM".to_vec();
        bmp.extend([0; 12]);
        bmp.extend(40u32.to_le_bytes());
        bmp.extend(800i32.to_le_bytes());
        bmp.extend((-600i32).to_le_bytes());
        assert_eq!(size_of(&bmp), Some((800, 600)));
        let mut core = b"BM".to_vec();
        core.extend([0; 12]);
        core.extend(12u32.to_le_bytes());
        core.extend(70u16.to_le_bytes());
        core.extend(50u16.to_le_bytes());
        core.extend([0; 4]);
        assert_eq!(size_of(&core), Some((70, 50)));
    }

    #[test]
    fn an_xpms_size_is_its_first_quoted_strings() {
        assert_eq!(
            size_of(b"/* XPM */\nstatic char *s = \"4000 4000 1 1\";\nstatic char *x[] = {\n\"1 1 1 1\"};\n"),
            Some((4000, 4000))
        );
        assert_eq!(
            size_of(b"/* XPM */\nstatic char *x[] = { \"1 1 1 1\", \"a c #ff0000\", \"a\" };\n"),
            Some((1, 1))
        );
        assert_eq!(size_of(b"/* XPM */\n\"\x0b12\x0c\t34\""), Some((12, 34)));
        assert_eq!(size_of(b"/* XPM */ \"12345678901 2\""), None);
        assert_eq!(size_of(b"/* XPM */ \"1 12345678901\""), None);
        assert_eq!(size_of(b"/* XPM */ \"12 x\""), None);
        assert_eq!(size_of(b"/* XPM */ \"9999999999 3"), Some((1 << 31, 3)));
    }

    fn segment(marker: u8, data: &[u8]) -> Vec<u8> {
        let mut s = vec![0xFF, marker];
        s.extend(((data.len() + 2) as u16).to_be_bytes());
        s.extend(data);
        s
    }

    fn jpeg_body(w: u16, h: u16) -> Vec<u8> {
        let mut b = segment(0xDB, &[0; 65]);
        let mut frame = vec![8];
        frame.extend(h.to_be_bytes());
        frame.extend(w.to_be_bytes());
        frame.extend([1, 1, 0x11, 0]);
        b.extend(segment(0xC0, &frame));
        b.extend(segment(0xDA, &[1, 1, 0, 0, 0x3f, 0]));
        b.extend([0xFF, 0xD9]);
        b
    }

    #[test]
    fn a_jpegs_frame_is_found_as_libjpeg_finds_it() {
        let mut plain = b"\xff\xd8".to_vec();
        plain.extend(jpeg_body(8, 6));
        assert_eq!(size_of(&plain), Some((8, 6)));
        // FF 00, which libjpeg skips and a walker takes for a segment that
        // hides the frame after it.
        let hidden = jpeg_body(20000, 20000);
        let mut desync = b"\xff\xd8\xff\x00".to_vec();
        desync.extend(((hidden.len() + 2) as u16).to_be_bytes());
        desync.extend(hidden);
        desync.extend(jpeg_body(8, 8));
        assert_eq!(size_of(&desync), None);
        // Fill bytes before a marker, and an APP segment walked past.
        let mut filled = b"\xff\xd8\xff\xff\xff".to_vec();
        filled.extend(&segment(0xE1, b"Exif\0\0")[1..]);
        filled.extend(jpeg_body(40, 30));
        assert_eq!(size_of(&filled), Some((40, 30)));
        assert_eq!(size_of(b"\xff\xd8\xff"), None);
    }
}
