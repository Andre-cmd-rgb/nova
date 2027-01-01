//! The lock screen's backdrop: the background as the lock and the login screen
//! show it, small and already blurred, so that it is there in their first
//! frame and no graphics card holds a photo for as long as they are up. The
//! screen scales it up smoothly; at this blur nothing finer than a few of its
//! pixels is left to lose.
//!
//! The blur is Qt's MultiEffect at its strongest, as parts of the picture's
//! width: a flat disc, softened by a Gaussian. The file is a PPM, which Qt
//! reads with no plugin; `# ground #rrggbb` at its head is its mean colour, which
//! the screen has between the login screen and the desktop.

use std::fs;
use std::path::Path;
use std::process::{Command, Stdio};

use crate::error::Result;
use crate::fsutil::{self, remove_if_present, write_atomic};
use crate::image::Pixels;
use crate::palette::Rgb;
use crate::paths::Paths;
use crate::thumbnails;

/// The disc's radius and the Gaussian's sigma, as parts of the width a 16:10
/// screen shows of the picture.
const DISC: f32 = 184.0 / 3840.0;
const SOFTEN: f32 = 40.0 / 3840.0;

/// MultiEffect's contrast of -0.08: each value moved toward the middle.
const CONTRAST: f32 = 0.92;

/// What its mean colour is found by (data/hypr/login.lua, src/login/nova-greeter-list).
const GROUND: &str = "# ground ";

/// Makes `current/backdrop.ppm` of the background in use, unless it is that
/// one's already, and has the login screen take it. One that cannot be made
/// is removed: the lock then draws the background itself.
pub fn renew(paths: &Paths) -> Result<()> {
    let _one = fsutil::lock(&paths.runtime, "backdrop")?;
    let file = paths.current().join("backdrop.ppm");
    let made = match fs::canonicalize(paths.background()) {
        Ok(picture) => {
            let header = format!("P6\n# {}\n", fsutil::mark(&picture));
            let whole = format!("{header}{GROUND}");
            if fs::read(&file).is_ok_and(|ppm| ppm.starts_with(whole.as_bytes())) {
                return Ok(());
            }
            thumbnails::sample(paths, &picture)
                .and_then(|pixels| save(&file, &header, &blur(&pixels)))
        }
        Err(e) => Err(e.into()),
    };
    if made.is_err() {
        let _ = remove_if_present(&file);
    }
    let _ = Command::new("nova-theme-apply")
        .arg("greeter")
        .stdin(Stdio::null())
        .stderr(Stdio::null())
        .status();
    made
}

/// `pixels` as a PPM that begins with `header`.
pub fn save(file: &Path, header: &str, pixels: &Pixels) -> Result<()> {
    let (width, height, ground) = (pixels.width, pixels.height, mean(pixels));
    let mut ppm = format!("{header}{GROUND}{ground}\n{width} {height}\n255\n").into_bytes();
    ppm.extend(pixels.rgb.iter().flat_map(|p| [p.0, p.1, p.2]));
    write_atomic(file, ppm)
}

fn mean(pixels: &Pixels) -> Rgb {
    let count = pixels.rgb.len().max(1) as u64;
    let of = |channel: fn(&Rgb) -> u8| {
        let sum: u64 = pixels.rgb.iter().map(|p| u64::from(channel(p))).sum();
        (sum / count) as u8
    };
    Rgb(of(|p| p.0), of(|p| p.1), of(|p| p.2))
}

/// `pixels` blurred and its contrast taken down as the lock shows them.
pub fn blur(pixels: &Pixels) -> Pixels {
    let (width, height) = (pixels.width, pixels.height);
    let shown = (width as f32).min(height as f32 * 1.6);
    let radius = DISC * shown;
    let sigma = SOFTEN * shown;
    let mut planes: [Vec<f32>; 3] = [
        pixels.rgb.iter().map(|p| f32::from(p.0)).collect(),
        pixels.rgb.iter().map(|p| f32::from(p.1)).collect(),
        pixels.rgb.iter().map(|p| f32::from(p.2)).collect(),
    ];
    for plane in &mut planes {
        *plane = disc(plane, width, height, radius);
        gaussian(plane, width, height, sigma);
    }
    let level = |v: f32| ((v - 127.5) * CONTRAST + 127.5).round().clamp(0.0, 255.0) as u8;
    let rgb = (0..width * height)
        .map(|i| {
            Rgb(
                level(planes[0][i]),
                level(planes[1][i]),
                level(planes[2][i]),
            )
        })
        .collect();
    Pixels { width, height, rgb }
}

/// The mean of a disc of `radius` around each pixel, the picture's edge
/// pixels standing in for what lies past it. Each row of the disc is a run of
/// a row, summed from that row's running sums; its ends count by how far the
/// circle crosses them, so a radius between two whole pixels draws a round
/// disc, not a stepped one.
fn disc(plane: &[f32], width: usize, height: usize, radius: f32) -> Vec<f32> {
    let reach = radius.ceil() as usize;
    // Each row's running sums, the row reaching `reach` + 1 past either end.
    let pad = reach + 1;
    let span = width + 2 * pad;
    let mut sums = vec![0f64; height * (span + 1)];
    for y in 0..height {
        let row = &plane[y * width..(y + 1) * width];
        let at = |x: usize| row[x.saturating_sub(pad).min(width - 1)];
        let base = y * (span + 1);
        for x in 0..span {
            sums[base + x + 1] = sums[base + x] + f64::from(at(x));
        }
    }
    // Run lengths and end weights for each row of the disc.
    let rows: Vec<(isize, usize, f64)> = (-(reach as isize)..=reach as isize)
        .filter_map(|dy| {
            let half = (radius * radius - (dy * dy) as f32).max(0.0).sqrt();
            if half <= 0.0 && dy != 0 {
                return None;
            }
            let whole = half.floor();
            Some((dy, whole as usize, f64::from(half - whole)))
        })
        .collect();
    let weight: f64 = rows
        .iter()
        .map(|&(_, w, f)| (2 * w + 1) as f64 + 2.0 * f)
        .sum();
    let mut out = vec![0f32; width * height];
    for y in 0..height {
        for x in 0..width {
            let mut total = 0.0;
            for &(dy, whole, fraction) in &rows {
                let row = (y as isize + dy).clamp(0, height as isize - 1) as usize;
                let base = row * (span + 1);
                let centre = x + pad;
                let run = sums[base + centre + whole + 1] - sums[base + centre - whole];
                let ends = if fraction > 0.0 {
                    (sums[base + centre - whole] - sums[base + centre - whole - 1])
                        + (sums[base + centre + whole + 2] - sums[base + centre + whole + 1])
                } else {
                    0.0
                };
                total += run + fraction * ends;
            }
            out[y * width + x] = (total / weight) as f32;
        }
    }
    out
}

/// A Gaussian of `sigma`, as three box blurs each way (the widths of
/// Kovesi's "Fast almost-Gaussian filtering"), the edge pixels standing in
/// for what lies past the edge.
fn gaussian(plane: &mut [f32], width: usize, height: usize, sigma: f32) {
    if sigma < 0.5 {
        return;
    }
    let n = 3.0f32;
    let ideal = (12.0 * sigma * sigma / n + 1.0).sqrt();
    let mut lower = ideal.floor() as i32;
    if lower % 2 == 0 {
        lower -= 1;
    }
    let lower_f = lower as f32;
    let m = ((12.0 * sigma * sigma - n * lower_f * lower_f - 4.0 * n * lower_f - 3.0 * n)
        / (-4.0 * lower_f - 4.0))
        .round() as i32;
    for pass in 0..3 {
        let size = if pass < m { lower } else { lower + 2 };
        let half = (size.max(1) as usize - 1) / 2;
        box_pass(plane, width, height, half, true);
        box_pass(plane, width, height, half, false);
    }
}

/// One box blur of `half` pixels each side, along the rows or the columns.
fn box_pass(plane: &mut [f32], width: usize, height: usize, half: usize, rows: bool) {
    if half == 0 {
        return;
    }
    let (lines, length, step, stride) = if rows {
        (height, width, 1, width)
    } else {
        (width, height, width, 1)
    };
    let size = (2 * half + 1) as f64;
    let mut line = vec![0f32; length];
    for l in 0..lines {
        let start = l * stride;
        for (i, v) in line.iter_mut().enumerate() {
            *v = plane[start + i * step];
        }
        let at = |i: isize| line[i.clamp(0, length as isize - 1) as usize];
        let mut sum: f64 = (-(half as isize)..=half as isize)
            .map(|i| f64::from(at(i)))
            .sum();
        for i in 0..length {
            plane[start + i * step] = (sum / size) as f32;
            let i = i as isize;
            sum += f64::from(at(i + half as isize + 1)) - f64::from(at(i - half as isize));
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn picture(width: usize, height: usize, at: impl Fn(usize, usize) -> u8) -> Pixels {
        let rgb = (0..width * height)
            .map(|i| {
                let v = at(i % width, i / width);
                Rgb(v, v, v)
            })
            .collect();
        Pixels { width, height, rgb }
    }

    fn grey(p: &Pixels, x: usize, y: usize) -> u8 {
        p.rgb[y * p.width + x].0
    }

    #[test]
    fn a_flat_picture_stays_flat_with_its_contrast_taken_down() {
        let black = blur(&picture(64, 40, |_, _| 0));
        let white = blur(&picture(64, 40, |_, _| 255));
        assert!(black.rgb.iter().all(|p| *p == Rgb(10, 10, 10)));
        assert!(white.rgb.iter().all(|p| *p == Rgb(245, 245, 245)));
    }

    #[test]
    fn an_edge_spreads_as_multieffect_spreads_it() {
        // Black on the left, white on the right.
        let (w, h) = (384, 240);
        let out = blur(&picture(w, h, |x, _| if x < w / 2 { 0 } else { 255 }));
        let level = |x: usize| (f32::from(grey(&out, x, h / 2)) - 10.0) / 235.0;
        // Halfway at the edge, and MultiEffect's spread 40 and 120 of 3840
        // pixels from it, within two levels of 255.
        let px = |screen: f32| (screen / 3840.0 * w as f32).round() as usize;
        assert!((level(w / 2) - 0.5).abs() < 0.03, "{}", level(w / 2));
        for (offset, want) in [(40.0, 0.37), (120.0, 0.13)] {
            let below = level(w / 2 - px(offset));
            let above = level(w / 2 + px(offset));
            assert!(
                (below - want).abs() < 2.0 / 235.0 + 0.02,
                "{offset}: {below} vs {want}"
            );
            assert!(
                (above - (1.0 - want)).abs() < 2.0 / 235.0 + 0.02,
                "{offset}: {above} vs {}",
                1.0 - want
            );
        }
        // Past the disc and its softening, nothing of the other side.
        assert_eq!(grey(&out, w / 2 - px(300.0), h / 2), 10);
        assert_eq!(grey(&out, w / 2 + px(300.0), h / 2), 245);
    }

    #[test]
    fn a_point_spreads_round() {
        // A small bright square's spread reaches as far along the diagonal
        // as along the axes: a disc, not a square.
        let (w, h) = (384, 240);
        let bright = blur(&picture(w, h, |x, y| {
            if (x as isize - w as isize / 2).abs() <= 2 && (y as isize - h as isize / 2).abs() <= 2
            {
                255
            } else {
                0
            }
        }));
        let reach = |dx: f32, dy: f32| {
            (1..100)
                .find(|&r| {
                    let x = (w as f32 / 2.0 + dx * r as f32).round() as usize;
                    let y = (h as f32 / 2.0 + dy * r as f32).round() as usize;
                    x >= w || y >= h || grey(&bright, x, y) <= 10
                })
                .unwrap_or(100) as f32
        };
        let axis = reach(1.0, 0.0);
        let diagonal = reach(
            std::f32::consts::FRAC_1_SQRT_2,
            std::f32::consts::FRAC_1_SQRT_2,
        );
        assert!(
            (diagonal - axis).abs() <= 2.0,
            "axis {axis}, diagonal {diagonal}"
        );
    }

    #[test]
    fn edges_hold_their_colour() {
        // White to the left edge stays white there.
        let out = blur(&picture(96, 60, |x, _| if x < 48 { 255 } else { 0 }));
        assert_eq!(grey(&out, 0, 0), 245);
        assert_eq!(grey(&out, 0, 59), 245);
        assert_eq!(grey(&out, 95, 30), 10);
    }
}
