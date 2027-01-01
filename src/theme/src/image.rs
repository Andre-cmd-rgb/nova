//! A picture as a few thousand pixels (thumbnails::sample): what the adaptive
//! theme takes its colors from, the lock's backdrop is a blur of, and a
//! see-through bar is read on. It is a PPM, a short text header and the pixels
//! as they are, which needs no image library.

use std::fs;
use std::path::Path;

use crate::error::{Context, Error, Result};
use crate::palette::Rgb;

pub struct Pixels {
    pub width: usize,
    pub height: usize,
    /// Row after row, from the top left.
    pub rgb: Vec<Rgb>,
}

impl Pixels {
    pub fn read(file: &Path) -> Result<Pixels> {
        parse_ppm(&fs::read(file).context(file.display())?)
            .ok_or_else(|| Error::new(format!("{}: no pixels in it", file.display())))
    }

    /// The pixels behind a bar `thickness` deep along the top of a screen that
    /// the picture fills, centred, what hangs over cut off; both in the
    /// screen's pixels.
    pub fn behind_bar(&self, screen: (u32, u32), thickness: u32) -> Vec<Rgb> {
        let (sw, sh) = (f64::from(screen.0), f64::from(screen.1));
        let (iw, ih) = (self.width as f64, self.height as f64);
        if sw <= 0.0 || sh <= 0.0 {
            return Vec::new();
        }
        // The picture's pixels per screen pixel, and where the screen starts.
        let scale = (iw / sw).min(ih / sh);
        let left = ((iw - sw * scale) / 2.0) as usize;
        let top = ((ih - sh * scale) / 2.0) as usize;
        let across = ((sw * scale).round() as usize).clamp(1, self.width - left);
        let deep = ((f64::from(thickness) * scale).round() as usize).max(2);
        self.rgb
            .chunks(self.width)
            .skip(top)
            .take(deep)
            .flat_map(|row| &row[left..left + across])
            .copied()
            .collect()
    }
}

/// A binary PPM (P6) or PGM (P5), with 8 or 16 bits to a sample.
fn parse_ppm(bytes: &[u8]) -> Option<Pixels> {
    let mut at = 0;
    // A header field: whitespace and # comments, then a word.
    let mut field = || {
        loop {
            while bytes.get(at)?.is_ascii_whitespace() {
                at += 1;
            }
            if bytes[at] != b'#' {
                break;
            }
            while *bytes.get(at)? != b'\n' {
                at += 1;
            }
        }
        let start = at;
        while at < bytes.len() && !bytes[at].is_ascii_whitespace() {
            at += 1;
        }
        std::str::from_utf8(&bytes[start..at]).ok()
    };
    let channels = match field()? {
        "P6" => 3,
        "P5" => 1,
        _ => return None,
    };
    let width: usize = field()?.parse().ok()?;
    let height: usize = field()?.parse().ok()?;
    let max: usize = field()?.parse().ok()?;
    // One whitespace byte ends the header.
    let data = bytes.get(at + 1..)?;
    let wide = match max {
        1..=255 => 1,
        256..=65535 => 2,
        _ => return None,
    };
    let count = width.checked_mul(height)?;
    if count == 0 || data.len() < count.checked_mul(channels * wide)? {
        return None;
    }
    let sample = |i: usize| {
        let value = if wide == 1 {
            usize::from(data[i])
        } else {
            usize::from(data[i * 2]) << 8 | usize::from(data[i * 2 + 1])
        };
        (value.min(max) * 255 / max) as u8
    };
    let rgb = (0..count)
        .map(|p| match channels {
            3 => Rgb(sample(p * 3), sample(p * 3 + 1), sample(p * 3 + 2)),
            _ => Rgb(sample(p), sample(p), sample(p)),
        })
        .collect();
    Some(Pixels { width, height, rgb })
}

#[cfg(test)]
mod tests {
    use super::*;

    fn pixels(width: usize, height: usize, at: impl Fn(usize, usize) -> Rgb) -> Pixels {
        let rgb = (0..width * height)
            .map(|i| at(i % width, i / width))
            .collect();
        Pixels { width, height, rgb }
    }

    #[test]
    fn reads_a_ppm_with_a_comment() {
        let mut bytes = b"P6\n#vips2ppm - a comment\n2 1\n255\n".to_vec();
        bytes.extend([255, 0, 0, 0, 0, 255]);
        let p = parse_ppm(&bytes).unwrap();
        assert_eq!((p.width, p.height), (2, 1));
        assert_eq!(p.rgb, [Rgb(255, 0, 0), Rgb(0, 0, 255)]);
    }

    #[test]
    fn reads_grey_and_sixteen_bits() {
        let p = parse_ppm(b"P5 2 1 255\n\x00\xff").unwrap();
        assert_eq!(p.rgb, [Rgb(0, 0, 0), Rgb(255, 255, 255)]);
        let p = parse_ppm(b"P6 1 1 65535\n\xff\xff\x80\x00\x00\x00").unwrap();
        assert_eq!(p.rgb, [Rgb(255, 127, 0)]);
    }

    #[test]
    fn refuses_what_is_cut_short_or_not_a_ppm() {
        assert!(parse_ppm(b"P6 2 2 255\n\x00\x00\x00").is_none());
        assert!(parse_ppm(b"P3 1 1 255\n0 0 0").is_none());
        assert!(parse_ppm(b"P6 0 1 255\n").is_none());
        assert!(parse_ppm(b"").is_none());
    }

    #[test]
    fn behind_the_bar_is_the_top_of_what_the_screen_shows() {
        // A 16:9 picture on a 4:3 screen loses its sides: the screen shows
        // columns 2 to 13 of 16.
        let wide = pixels(16, 9, |x, y| Rgb(x as u8, y as u8, 0));
        let behind = wide.behind_bar((1200, 900), 100);
        assert_eq!(behind.len(), 2 * 12);
        assert_eq!(behind.first(), Some(&Rgb(2, 0, 0)));
        assert_eq!(behind.last(), Some(&Rgb(13, 1, 0)));
        // A tall one on a wide screen loses its top and foot.
        let tall = pixels(10, 30, |x, y| Rgb(x as u8, y as u8, 0));
        let behind = tall.behind_bar((1000, 1000), 300);
        assert_eq!(behind.first(), Some(&Rgb(0, 10, 0)));
        assert_eq!(behind.last(), Some(&Rgb(9, 12, 0)));
        assert!(tall.behind_bar((0, 0), 10).is_empty());
    }
}
