//! Nova's wallpaper, drawn for a palette: six capsules of glass side by
//! side, each lit from within in the theme's colors, the row's color going
//! from one end to the other.
//!
//! Every capsule is a shape measured by its distance (a signed distance
//! field), so its edge, its rim of light and its glow are drawn at any size
//! without jagged pixels. A capsule is light at the top, its color in the
//! middle and dark at the bottom on a dark theme, the other way round on a
//! light one; its glass has a rim of light toward the light, a second face
//! a little behind the first, and a soft glow around it (a shadow on a light
//! ground). The colors are worked out in OKLCH and mixed in linear light,
//! and the pixels are dithered, so the long gradients show no bands.
//!
//! The row's colors are the palette's `wallpaper` entry: palette keys or
//! #rrggbb colors, left to right ("cyan blue accent magenta" when there is
//! none). Nova's themes are drawn this way when the package is built
//! (theme/install.mk), into /usr/share/nova/wallpapers/<theme>.jpg.

use std::fs;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::thread;

use crate::color::{hue_turn, Oklch};
use crate::error::{bail, Error, Result};
use crate::fsutil::write_atomic;
use crate::palette::{Palette, Rgb};

/// The row's colors when the palette names none.
pub const DEFAULT_ROW: &str = "cyan blue accent magenta";

const PILLS: usize = 6;

/// A capsule's shape, in units of the picture's height, from its middle.
const HALF_WIDTH: f32 = 0.098;
const HALF_HEIGHT: f32 = 0.285;
/// From one capsule's middle to the next: each stands a little in front of
/// the one on its left.
const PITCH: f32 = 0.178;
/// Where the glass's second face is, from the first.
const BACK_FACE: (f32, f32) = (-0.0085, 0.0045);

/// What a palette's wallpaper is made of.
#[derive(Clone, Debug)]
pub struct Look {
    pub light: bool,
    ground: Oklch,
    row: Vec<Oklch>,
}

impl Look {
    /// The look of <palette>'s wallpaper; a word of its `wallpaper` line that
    /// is neither one of its colors nor #rrggbb is an error, not left out.
    pub fn from_palette(palette: &Palette) -> Result<Look> {
        let light = palette.get("mode") == Some("light");
        let color = |word: &str| {
            Rgb::parse(word)
                .or_else(|| palette.rgb(word))
                .map(Oklch::from_rgb)
        };
        let mut row: Vec<Oklch> = Vec::new();
        let written = palette.get("wallpaper");
        for word in written.unwrap_or(DEFAULT_ROW).split_whitespace() {
            match color(word) {
                Some(c) => {
                    if row.last().is_none_or(|last| *last != c) {
                        row.push(c);
                    }
                }
                None if written.is_some() => {
                    return Err(Error::new(format!(
                        "wallpaper: \"{word}\" is not a color of the palette or #rrggbb"
                    )))
                }
                None => {}
            }
        }
        if row.is_empty() {
            row.extend(color("accent"));
        }
        if row.is_empty() {
            row.push(Oklch::new(0.6, 0.1, 280.0));
        }
        let background = color("background").unwrap_or(Oklch::new(0.2, 0.02, 280.0));
        let ground = if light {
            Oklch::new(
                background.l.min(0.955),
                background.c.min(0.02),
                background.h,
            )
        } else {
            Oklch::new(0.115, (background.c * 0.8).min(0.022), background.h)
        };
        Ok(Look { light, ground, row })
    }

    /// The row's color `t` of the way along it, 0 to 1.
    fn along(&self, t: f64) -> Oklch {
        let t = t.clamp(0.0, 1.0);
        if self.row.len() == 1 {
            return self.row[0];
        }
        let at = t * (self.row.len() - 1) as f64;
        let i = (at.floor() as usize).min(self.row.len() - 2);
        let (a, b, f) = (self.row[i], self.row[i + 1], at - i as f64);
        // A grey has no hue of its own: it takes the other's.
        let (ha, hb) = match (a.c < 0.02, b.c < 0.02) {
            (true, false) => (b.h, b.h),
            (false, true) => (a.h, a.h),
            _ => (a.h, b.h),
        };
        Oklch::new(
            a.l + (b.l - a.l) * f,
            a.c + (b.c - a.c) * f,
            ha + hue_turn(ha, hb) * f,
        )
    }
}

// ---- color ------------------------------------------------------------------

type Linear = [f32; 3];

/// OKLCH to linear sRGB, the chroma given up as far as the screen needs.
fn linear(color: Oklch) -> Linear {
    let to = |c: f64| {
        let (a, b) = (
            c * color.h.to_radians().cos(),
            c * color.h.to_radians().sin(),
        );
        let l = (color.l + 0.396_337_777_4 * a + 0.215_803_757_3 * b).powi(3);
        let m = (color.l - 0.105_561_345_8 * a - 0.063_854_172_8 * b).powi(3);
        let s = (color.l - 0.089_484_177_5 * a - 1.291_485_548 * b).powi(3);
        [
            4.076_741_662_1 * l - 3.307_711_591_3 * m + 0.230_969_929_2 * s,
            -1.268_438_004_6 * l + 2.609_757_401_1 * m - 0.341_319_396_5 * s,
            -0.004_196_086_3 * l - 0.703_418_614_7 * m + 1.707_614_701 * s,
        ]
    };
    let fits = |rgb: &[f64; 3]| rgb.iter().all(|c| (-1e-4..=1.0001).contains(c));
    let mut rgb = to(color.c);
    if !fits(&rgb) {
        let (mut low, mut high) = (0.0, color.c);
        for _ in 0..16 {
            let mid = (low + high) / 2.0;
            if fits(&to(mid)) {
                low = mid;
            } else {
                high = mid;
            }
        }
        rgb = to(low);
    }
    rgb.map(|c| c.clamp(0.0, 1.0) as f32)
}

fn mix(a: Linear, b: Linear, t: f32) -> Linear {
    [
        a[0] + (b[0] - a[0]) * t,
        a[1] + (b[1] - a[1]) * t,
        a[2] + (b[2] - a[2]) * t,
    ]
}

fn scale(a: Linear, k: f32) -> Linear {
    a.map(|c| c * k)
}

fn add(a: Linear, b: Linear) -> Linear {
    [a[0] + b[0], a[1] + b[1], a[2] + b[2]]
}

/// Light past white goes toward white gently, as a glow does.
fn shoulder(c: f32) -> f32 {
    const KNEE: f32 = 0.82;
    if c <= KNEE {
        c.max(0.0)
    } else {
        KNEE + (1.0 - KNEE) * (1.0 - (-(c - KNEE) / (1.0 - KNEE)).exp())
    }
}

fn srgb(c: f32) -> f32 {
    if c <= 0.003_130_8 {
        c * 12.92
    } else {
        1.055 * c.powf(1.0 / 2.4) - 0.055
    }
}

fn smoothstep(e0: f32, e1: f32, x: f32) -> f32 {
    let t = ((x - e0) / (e1 - e0)).clamp(0.0, 1.0);
    t * t * (3.0 - 2.0 * t)
}

/// A number from 0 to 1 for each pixel and channel, the same every time.
fn noise(x: u32, y: u32, channel: u32) -> f32 {
    let mut h = x.wrapping_mul(0x8da6_b343)
        ^ y.wrapping_mul(0xd816_3841)
        ^ channel.wrapping_mul(0xcb1a_b31f);
    h ^= h >> 15;
    h = h.wrapping_mul(0x2c1b_3c6d);
    h ^= h >> 12;
    h = h.wrapping_mul(0x297a_2d39);
    h ^= h >> 15;
    (h >> 8) as f32 / (1u32 << 24) as f32
}

// ---- the capsules -----------------------------------------------------------

/// How many steps a capsule's colors are kept in, top to bottom.
const STEPS: usize = 768;
/// The top and bottom of the table, beyond the capsule's own, for the
/// waving line between its colors.
const TABLE_TOP: f32 = -0.25;
const TABLE_BOTTOM: f32 = 1.25;

struct Pill {
    x: f32,
    y: f32,
    half_width: f32,
    half_height: f32,
    /// The glass's colors top to bottom, at its left and at its right edge.
    left: Vec<Linear>,
    right: Vec<Linear>,
    /// Its rim's color top to bottom: pale at the top, the capsule's own
    /// color lower down.
    edge: Vec<Linear>,
    wave: (f32, f32, f32),
}

/// A capsule standing upright: its distance from the edge (less than none
/// inside) and which way the edge faces there.
fn capsule(px: f32, py: f32, x: f32, y: f32, half_width: f32, half_height: f32) -> (f32, f32, f32) {
    let dx = px - x;
    let dy = py - y;
    let straight = half_height - half_width;
    let qy = (dy.abs() - straight).max(0.0);
    let length = (dx * dx + qy * qy).sqrt();
    let distance = length - half_width;
    if length > 1e-6 {
        (distance, dx / length, qy.copysign(dy) / length)
    } else {
        (distance, -1.0, 0.0)
    }
}

/// Lightness, a share of the capsule's chroma, and how far toward its top
/// hue, by the height in it (0 the top, 1 the bottom).
fn profile(light: bool, y: f32) -> (f32, f32, f32) {
    const DARK: [(f32, f32, f32, f32); 8] = [
        (0.00, 0.935, 0.30, 1.0),
        (0.17, 0.865, 0.50, 1.0),
        (0.35, 0.720, 0.85, 0.5),
        (0.50, 0.565, 1.00, 0.0),
        (0.63, 0.380, 0.90, 0.0),
        (0.77, 0.190, 0.55, 0.0),
        (0.91, 0.090, 0.32, 0.0),
        (1.00, 0.065, 0.26, 0.0),
    ];
    const LIGHT: [(f32, f32, f32, f32); 8] = [
        (0.00, 0.990, 0.06, 1.0),
        (0.17, 0.965, 0.16, 1.0),
        (0.35, 0.910, 0.50, 0.6),
        (0.50, 0.850, 0.80, 0.2),
        (0.63, 0.790, 0.95, 0.0),
        (0.77, 0.730, 1.00, 0.0),
        (0.91, 0.680, 1.00, 0.0),
        (1.00, 0.660, 0.98, 0.0),
    ];
    let keys = if light { &LIGHT } else { &DARK };
    let y = y.clamp(0.0, 1.0);
    let i = keys
        .windows(2)
        .position(|w| y <= w[1].0)
        .unwrap_or(keys.len() - 2);
    let (a, b) = (keys[i], keys[i + 1]);
    let t = smoothstep(a.0, b.0, y);
    (
        a.1 + (b.1 - a.1) * t,
        a.2 + (b.2 - a.2) * t,
        a.3 + (b.3 - a.3) * t,
    )
}

/// The chroma of a capsule's middle: vivid whatever the palette's own
/// colors are, unless they are greys.
fn vivid(chroma: f64) -> f64 {
    if chroma < 0.03 {
        chroma
    } else {
        (chroma * 1.6).clamp(0.12, 0.25)
    }
}

/// On a light ground, the lower glass takes on some of its color's own
/// depth: Catppuccin Latte's blue a deeper blue, White's near-black a smoked
/// grey, where the same lightness for every color left them all pale.
fn deepened(look: &Look, l: f64, own: f64, y: f32) -> f64 {
    if !look.light {
        return l;
    }
    let w = 0.55 * f64::from(smoothstep(0.35, 1.0, y));
    l + (own.min(l) - l) * w
}

fn pills(look: &Look, fit: f32) -> Vec<Pill> {
    let last = (PILLS - 1) as f64;
    (0..PILLS)
        .map(|i| {
            let from_middle = i as f32 - last as f32 / 2.0;
            let colors = |shift: f64| -> Vec<Linear> {
                let t = (i as f64 + shift) / last;
                let base = look.along(t);
                let top = look.along(t - 0.9 / last);
                (0..STEPS)
                    .map(|step| {
                        let y = TABLE_TOP
                            + (TABLE_BOTTOM - TABLE_TOP) * step as f32 / (STEPS - 1) as f32;
                        let (l, c, toward_top) = profile(look.light, y);
                        let h = base.h + hue_turn(base.h, top.h) * f64::from(toward_top);
                        let l = deepened(look, f64::from(l), base.l, y);
                        linear(Oklch::new(l, vivid(base.c) * f64::from(c), h))
                    })
                    .collect()
            };
            let middle = look.along(i as f64 / last);
            let top = look.along((i as f64 - 0.9) / last);
            let edge = (0..STEPS)
                .map(|step| {
                    let y = (TABLE_TOP
                        + (TABLE_BOTTOM - TABLE_TOP) * step as f32 / (STEPS - 1) as f32)
                        .clamp(0.0, 1.0);
                    let y = f64::from(y);
                    let h = middle.h + hue_turn(middle.h, top.h) * (1.0 - y).powi(2);
                    let (l, c) = if look.light {
                        (
                            deepened(look, 0.97 - 0.25 * y, middle.l, y as f32),
                            0.15 + 0.85 * y,
                        )
                    } else {
                        (0.93 - 0.22 * y, 0.25 + 0.75 * y)
                    };
                    linear(Oklch::new(l, vivid(middle.c) * c, h))
                })
                .collect();
            let seed = i as f32 * 1.618;
            Pill {
                x: from_middle * PITCH * fit,
                y: -0.004 * from_middle * fit,
                half_width: HALF_WIDTH * fit,
                half_height: HALF_HEIGHT * (1.0 + 0.012 * from_middle) * fit,
                left: colors(-0.35),
                right: colors(0.35),
                edge,
                wave: (
                    0.045 + 0.02 * (seed * 2.3).sin(),
                    0.05 * (seed * 1.7 + 0.4).sin(),
                    seed,
                ),
            }
        })
        .collect()
}

impl Pill {
    /// The glass's color at a height (0 its top, 1 its bottom), across it
    /// (-1 its left edge, 1 its right).
    fn body(&self, across: f32, down: f32) -> Linear {
        let (amplitude, tilt, phase) = self.wave;
        let bell = 1.0 - (2.0 * down - 1.0).powi(2);
        let down = down
            + amplitude
                * (std::f32::consts::TAU * (0.33 * across + 0.21 * down) + phase).sin()
                * bell
            + tilt * across;
        mix(
            lookup(&self.left, down),
            lookup(&self.right, down),
            (across * 0.5 + 0.5).clamp(0.0, 1.0),
        )
    }

    /// The rim's color at a height.
    fn rim(&self, down: f32) -> Linear {
        lookup(&self.edge, down)
    }
}

fn lookup(table: &[Linear], down: f32) -> Linear {
    let at = ((down - TABLE_TOP) / (TABLE_BOTTOM - TABLE_TOP) * (STEPS - 1) as f32)
        .clamp(0.0, (STEPS - 1) as f32);
    let i = (at as usize).min(STEPS - 2);
    mix(table[i], table[i + 1], at - i as f32)
}

// ---- the picture --------------------------------------------------------------

/// The ground under the capsules, from the middle out.
fn ground(look: &Look, distance: f32) -> Linear {
    let g = look.ground;
    let r = distance.min(1.5);
    let l = if look.light {
        g.l - 0.035 * f64::from(r * r)
    } else {
        g.l * (1.0 - 0.38 * f64::from(r * r).min(1.0))
    };
    linear(Oklch::new(l, g.c, g.h))
}

/// How many threads draw: as many jobs as the build was given (cargo's
/// CARGO_BUILD_JOBS, or make's -j in MAKEFLAGS, which a package build
/// sets), else one a CPU, 16 at most.
fn threads() -> usize {
    let given = std::env::var("CARGO_BUILD_JOBS")
        .ok()
        .and_then(|n| n.trim().parse().ok())
        .or_else(|| make_jobs(&std::env::var("MAKEFLAGS").unwrap_or_default()));
    given.filter(|n| *n > 0).unwrap_or_else(|| {
        thread::available_parallelism()
            .map_or(4, |n| n.get())
            .min(16)
    })
}

/// The jobs make's flags give: -j4, -j 4 or --jobs=4.
fn make_jobs(flags: &str) -> Option<usize> {
    let mut words = flags.split_whitespace();
    while let Some(word) = words.next() {
        let count = match word {
            "-j" | "--jobs" => words.next(),
            _ => word
                .strip_prefix("--jobs=")
                .or_else(|| word.strip_prefix("-j"))
                .filter(|n| !n.is_empty()),
        };
        if let Some(n) = count.and_then(|n| n.parse().ok()) {
            return Some(n);
        }
    }
    None
}

/// The picture, `width` by `height`, as 8-bit RGB rows from the top left.
pub fn render(look: &Look, width: u32, height: u32) -> Vec<u8> {
    let (w, h) = (width as f32, height as f32);
    // The row is drawn in units of the height; on a narrow screen it shrinks
    // to fit across it.
    let row = PITCH * (PILLS - 1) as f32 + 2.0 * HALF_WIDTH;
    let fit = (0.86 * w / h / row).min(1.0);
    let pills = pills(look, fit);
    let grounds: Vec<Linear> = (0..256)
        .map(|i| ground(look, i as f32 / 255.0 * 1.5))
        .collect();
    let pixel = 1.0 / h;

    let mut out = vec![0u8; width as usize * height as usize * 3];
    let rows_per = (height as usize).div_ceil(threads());
    thread::scope(|scope| {
        for (band, chunk) in out.chunks_mut(rows_per * width as usize * 3).enumerate() {
            let (pills, grounds, look) = (&pills, &grounds, look);
            scope.spawn(move || {
                for (r, line) in chunk.chunks_mut(width as usize * 3).enumerate() {
                    let y = (band * rows_per + r) as u32;
                    for x in 0..width {
                        let color = shade(
                            look,
                            pills,
                            grounds,
                            (x as f32 + 0.5 - w / 2.0) / h,
                            (y as f32 + 0.5 - h / 2.0) / h,
                            pixel,
                            w / h,
                        );
                        for (c, value) in color.iter().enumerate() {
                            let dither = noise(x, y, c as u32) + noise(x, y, c as u32 + 3) - 1.0;
                            let v = srgb(shoulder(*value)) * 255.0 + dither;
                            line[x as usize * 3 + c] = v.round().clamp(0.0, 255.0) as u8;
                        }
                    }
                }
            });
        }
    });
    out
}

fn shade(
    look: &Look,
    pills: &[Pill],
    grounds: &[Linear],
    u: f32,
    v: f32,
    pixel: f32,
    aspect: f32,
) -> Linear {
    // Out from the middle, as a share of the way to a corner.
    let r = (u * u / (aspect * aspect / 4.0) + v * v * 4.0).sqrt() / 2f32.sqrt();
    let mut color = grounds[((r / 1.5 * 255.0) as usize).min(255)];

    // On a light ground, the shadows first, under every capsule.
    if look.light {
        for p in pills {
            let (d, _, _) = capsule(u, v, p.x + 0.012, p.y + 0.03, p.half_width, p.half_height);
            if d < 0.3 {
                let shadow = 0.16 * (-(d.max(0.0)) / 0.045).exp() + 0.08 * smoothstep(0.0, -0.2, d);
                color = scale(color, 1.0 - shadow.min(0.3));
            }
        }
    }

    for p in pills {
        let (d, nx, ny) = capsule(u, v, p.x, p.y, p.half_width, p.half_height);
        if d > 0.45 {
            continue;
        }
        let down = (v - (p.y - p.half_height)) / (2.0 * p.half_height);
        let rim_color = p.rim(down);
        // Toward the light (the left, a little from above) and the bottom,
        // where the glass catches the most.
        let lit = |nx: f32, ny: f32| {
            0.30 + 0.70 * (-0.92 * nx - 0.38 * ny).max(0.0)
                + 0.60 * (0.25 * nx + 0.97 * ny).max(0.0)
        };

        // The light the glass gives the ground around it.
        if d > -pixel {
            let out = d.max(0.0);
            let tint = p.rim(down.clamp(0.08, 0.92));
            if look.light {
                // On a light ground, light through colored glass: the
                // ground tinted, rather than lit, below and around it.
                let k = 0.45 * (-out / 0.03).exp() * smoothstep(-0.1, 0.3, v - p.y);
                let most = tint[0].max(tint[1]).max(tint[2]).max(1e-4);
                let through = [
                    color[0] * tint[0] / most,
                    color[1] * tint[1] / most,
                    color[2] * tint[2] / most,
                ];
                color = mix(color, through, k);
            } else {
                let k = 0.22 * (-out / 0.005).exp()
                    + 0.05 * (-out / 0.022).exp()
                    + 0.0035 * (-out / 0.08).exp();
                color = add(color, scale(tint, k));
            }
        }

        // The glass's second face, a little behind, drawn as a fainter rim:
        // beside the first, and through it.
        let (back, bx, by) = capsule(
            u,
            v,
            p.x + BACK_FACE.0,
            p.y + BACK_FACE.1,
            p.half_width,
            p.half_height,
        );
        let in_front = (0.5 - d / pixel).clamp(0.0, 1.0);
        let in_back = (0.5 - back / pixel).clamp(0.0, 1.0);
        let side = in_back * (1.0 - in_front);
        if side > 0.0 {
            // Between the two faces: the glass seen edge on.
            let k = if look.light { 0.22 } else { 0.05 };
            color = mix(
                color,
                add(scale(color, 0.85), scale(rim_color, k * lit(bx, by))),
                side,
            );
        }

        if in_front > 0.0 {
            let across = ((u - p.x) / p.half_width).clamp(-1.0, 1.0);
            let mut glass = p.body(across, down);
            // Light from the left: the left of the glass brighter, its right
            // in a little shade.
            let shading = 1.0 + 0.10 * -across - 0.16 * smoothstep(0.25, 1.0, across);
            glass = scale(glass, shading);
            // The glass gathers light toward its edge.
            let fresnel = (-(-d).max(0.0) / 0.014).exp();
            let gather = if look.light {
                0.30
            } else {
                0.24 - 0.12 * down.clamp(0.0, 1.0)
            };
            glass = add(glass, scale(rim_color, gather * fresnel * lit(nx, ny)));
            // A glint down the left of the glass, near its top.
            let glint = (-((across + 0.66) / 0.10).powi(2)).exp() * smoothstep(0.75, 0.15, down);
            glass = add(
                glass,
                scale(
                    [1.0, 1.0, 1.0],
                    if look.light { 0.10 } else { 0.06 } * glint,
                ),
            );
            let opacity = if look.light { 0.82 } else { 0.9 };
            color = mix(color, glass, in_front * opacity);
        }

        // The second face's rim, fainter than the first's.
        let back_line = (-(back / 0.0011).powi(2)).exp();
        let k = if look.light { 0.35 } else { 0.30 };
        color = add(color, scale(rim_color, k * back_line * lit(bx, by)));

        // The rim, bright where it faces the light.
        let sharp = (-(d / 0.00105).powi(2)).exp();
        let soft = (-(d / 0.0042).powi(2)).exp();
        let rim = if look.light {
            0.75 * sharp + 0.18 * soft
        } else {
            0.85 * sharp + 0.18 * soft
        };
        color = add(color, scale(rim_color, rim * lit(nx, ny)));
        if look.light {
            // A fine dark line where it faces away, so that white glass
            // stands out from a white ground.
            let away = (0.62 * nx + 0.79 * ny).max(0.0);
            color = scale(color, 1.0 - 0.10 * sharp * away);
        }
    }
    color
}

/// The picture as a binary PPM (P6), which vips and Qt read.
pub fn ppm(width: u32, height: u32, pixels: &[u8]) -> Vec<u8> {
    let mut out = format!("P6\n{width} {height}\n255\n").into_bytes();
    out.extend_from_slice(pixels);
    out
}

/// Writes the picture to `out`: a .ppm as it is, any other kind (.png,
/// .jpg, .webp) saved by vips from a PPM beside it, by its extension.
pub fn save(out: &Path, width: u32, height: u32, pixels: &[u8]) -> Result<()> {
    let ppm_bytes = ppm(width, height, pixels);
    let is_ppm = out
        .extension()
        .is_some_and(|e| e.eq_ignore_ascii_case("ppm"));
    if is_ppm {
        return write_atomic(out, ppm_bytes);
    }
    let mut raw = out.as_os_str().to_owned();
    raw.push(format!(".{}.ppm", std::process::id()));
    let raw = PathBuf::from(raw);
    write_atomic(&raw, ppm_bytes)?;
    let saved = Command::new("vips")
        .arg("copy")
        .arg(&raw)
        .arg(out)
        .stdin(Stdio::null())
        .status();
    let _ = fs::remove_file(&raw);
    match saved {
        Ok(status) if status.success() => Ok(()),
        Ok(_) => bail!("{}: vips could not save it", out.display()),
        Err(e) => bail!("vips: {e}"),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn look(text: &str) -> Look {
        Look::from_palette(&Palette::from_text(text)).unwrap()
    }

    fn at(pixels: &[u8], width: u32, x: u32, y: u32) -> [u8; 3] {
        let i = (y * width + x) as usize * 3;
        [pixels[i], pixels[i + 1], pixels[i + 2]]
    }

    const CATPPUCCIN: &str =
        "mode = \"dark\"\nbackground = \"#1e1e2e\"\nforeground = \"#cdd6f4\"\n\
        accent = \"#cba6f7\"\nblue = \"#89b4fa\"\nmagenta = \"#f5c2e7\"\ncyan = \"#94e2d5\"\n";

    #[test]
    fn a_wallpaper_line_with_a_word_that_is_no_color_is_an_error() {
        let typo = format!("{CATPPUCCIN}wallpaper = \"cyan bleu accent\"\n");
        let said = Look::from_palette(&Palette::from_text(&typo)).unwrap_err();
        assert!(said.message.contains("\"bleu\""), "{said}");
        let fine = format!("{CATPPUCCIN}wallpaper = \"cyan #112233 accent\"\n");
        assert!(Look::from_palette(&Palette::from_text(&fine)).is_ok());
        // Without a line, the colors the palette lacks are left out.
        assert!(Look::from_palette(&Palette::from_text("background = \"#000000\"\n")).is_ok());
    }

    #[test]
    fn draws_with_the_jobs_the_build_gave() {
        assert_eq!(make_jobs(" -j4 --jobserver-auth=fifo:/tmp/x"), Some(4));
        assert_eq!(make_jobs("s -j 2"), Some(2));
        assert_eq!(make_jobs("--jobs=3"), Some(3));
        assert_eq!(make_jobs("-j --load-average=2"), None);
        assert_eq!(make_jobs(""), None);
    }

    #[test]
    fn the_row_is_the_palettes_wallpaper_colors_or_its_cyan_to_magenta() {
        let named = look(&format!("{CATPPUCCIN}wallpaper = \"blue #ff0000\"\n"));
        assert_eq!(named.row.len(), 2);
        assert_eq!(
            named.row[0],
            Oklch::from_rgb(Rgb::parse("#89b4fa").unwrap())
        );
        let plain = look(CATPPUCCIN);
        assert_eq!(plain.row.len(), 4);
        assert_eq!(
            plain.row[3],
            Oklch::from_rgb(Rgb::parse("#f5c2e7").unwrap())
        );
        // The same color twice in a row is one stop.
        let nord = look("cyan = \"#88c0d0\"\naccent = \"#88c0d0\"\nblue = \"#81a1c1\"\nwallpaper = \"cyan accent blue\"\n");
        assert_eq!(nord.row.len(), 2);
    }

    #[test]
    fn the_same_palette_draws_the_same_picture() {
        let a = render(&look(CATPPUCCIN), 64, 40);
        let b = render(&look(CATPPUCCIN), 64, 40);
        assert_eq!(a, b);
        assert_eq!(a.len(), 64 * 40 * 3);
    }

    #[test]
    fn a_dark_theme_has_a_dark_ground_and_bright_glass() {
        let (w, h) = (320, 200);
        let pixels = render(&look(CATPPUCCIN), w, h);
        let corner = at(&pixels, w, 2, 2);
        assert!(corner.iter().all(|&c| c < 24), "corner {corner:?}");
        // The top of the third capsule is pale, its bottom dark.
        let x = w / 2 - (PITCH * 0.5 * h as f32) as u32;
        let top = at(&pixels, w, x, h / 2 - (0.24 * h as f32) as u32);
        let bottom = at(&pixels, w, x, h / 2 + (0.24 * h as f32) as u32);
        assert!(top.iter().all(|&c| c > 180), "top {top:?}");
        assert!(bottom.iter().all(|&c| c < 60), "bottom {bottom:?}");
    }

    #[test]
    fn a_light_theme_keeps_its_light_ground() {
        let (w, h) = (320, 200);
        let pixels = render(
            &look("mode = \"light\"\nbackground = \"#eff1f5\"\nforeground = \"#4c4f69\"\nblue = \"#1e66f5\"\n"),
            w,
            h,
        );
        let corner = at(&pixels, w, 4, 4);
        assert!(corner.iter().all(|&c| c > 200), "corner {corner:?}");
    }

    #[test]
    fn the_long_gradients_are_dithered() {
        // Down the middle of a capsule, neighbouring pixels of one row
        // differ a little: noise that hides the steps between shades.
        let (w, h) = (400, 250);
        let pixels = render(&look(CATPPUCCIN), w, h);
        let y = h / 2;
        let distinct: std::collections::BTreeSet<[u8; 3]> = (w / 2 - 6..w / 2 + 6)
            .map(|x| at(&pixels, w, x, y))
            .collect();
        assert!(distinct.len() > 3, "{distinct:?}");
    }

    #[test]
    fn a_narrow_screen_fits_the_row_across() {
        let (w, h) = (120, 200);
        let pixels = render(&look(CATPPUCCIN), w, h);
        // The edges stay ground: nothing is cut off at the sides.
        for y in (0..h).step_by(10) {
            for x in [0, w - 1] {
                let p = at(&pixels, w, x, y);
                assert!(p.iter().all(|&c| c < 60), "({x},{y}) {p:?}");
            }
        }
    }
}
