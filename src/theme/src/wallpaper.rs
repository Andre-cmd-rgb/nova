//! Nova's wallpaper, drawn for a palette. The design is Nova's own: seven
//! capsules of thick glass fan out from a point below the picture, as the
//! rays of a star that flares up, the middle one the tallest and in front.
//! Each is lit from inside, near its top, and the row's colors go from one
//! end of the fan to the other.
//!
//! The light inside a capsule is worked out as light in tinted glass is: it
//! weakens with the distance from its source, and each channel is absorbed
//! as the glass's color says (Beer–Lambert), so the glass is pale near the
//! light, in its full color further on and deep at the far end, the hue
//! coming out of the absorption rather than out of a table. On a light theme
//! the glass is lit from behind instead: the ground shows through it, tinted,
//! and it casts a shadow in its color. The edge is a rounded bevel, thicker
//! on the side seen from the middle of the picture: through it the glass
//! looks deeper (more glass, as through a lens), it catches the light from
//! the top left as a highlight, and its outline is a line of light that is
//! bright where it faces that light and fades elsewhere.
//!
//! The capsule behind another is seen through it blurred, as through frosted
//! glass, its outline and highlight mostly lost there. On a dark ground the
//! light gathers at the far end of each, as in a rod of glass lit from one
//! end, and round it only a faint, pale light leaves the glass.
//!
//! The fan is sized and placed in the installed picture (3840x2400) so that
//! a screen from 4:3 to 21:9 that shows it scaled to fill the screen, as the
//! shell does, shows the fan whole and clear of the bar. A picture drawn for
//! a screen (`Frame`) frames the fan as that screen shows the installed
//! picture, only sharper, and smaller only where the installed picture cuts
//! it off.
//!
//! Sharpness: every outline is a signed distance with its edge covered
//! analytically, lines are widened to the pixel they fall in, colors are
//! worked out in OKLCH and shaded in floating-point linear light, and the
//! 8-bit output is dithered, so the long gradients show no bands.
//!
//! The row's colors are the palette's `wallpaper` entry: palette keys or
//! #rrggbb colors, left to right ("cyan blue accent magenta" when there is
//! none). Glass lit from inside is as vivid as they are: a palette of
//! light, clear colors (Catppuccin, Tokyo Night) glows as colorful as the
//! screen allows, a muted one (Everforest's sand, Miasma's browns) no more
//! colorful, for its lightness, than its own colors, as drawn too: where
//! glass turns deeper or two colors overlap, its chroma is given up to the
//! most colorful of them. On a light ground the glass is a gel the ground's
//! light pales, and keeps its full color. Nova's themes are drawn this way
//! when the nova-wallpapers package is built (theme/wallpapers/render), into
//! /usr/share/nova/wallpapers/<theme>.jpg; `nova-theme sharpen` draws the one
//! in use again at the screen's size (sharp.rs).

use std::ffi::{OsStr, OsString};
use std::fs::File;
use std::io::{self, BufWriter, Read, Write};
use std::path::Path;
use std::process::{self, Command, Stdio};
use std::sync::Mutex;
use std::thread;

use crate::color::{hue_turn, Oklch};
use crate::error::{bail, Context, Error, Result};
use crate::fsutil::fnv1a;
use crate::palette::{Palette, Rgb};

mod row;

/// The row's colors when the palette names none.
pub const DEFAULT_ROW: &str = "cyan blue accent magenta";

/// Counted up whenever the picture changes, so that the copies drawn at a
/// screen's size (sharp.rs) are drawn again. The golden pictures in
/// tests/golden carry it in their names.
pub const VERSION: u32 = 2;

/// The size the package draws: the ThinkPad P1's panel.
pub const SHIPPED: Size = (3840, 2400);

/// A picture's or a screen's size in pixels, width by height.
pub type Size = (u32, u32);

/// What a picture shows of the design: its size, and the height in pixels of
/// the whole design (the installed picture's 2400 rows) at the scale it is
/// drawn at, which sets how large the fan is.
#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub struct Frame {
    pub size: Size,
    pub full: u32,
}

impl Frame {
    /// The installed picture.
    pub const SHIPPED: Frame = Frame {
        size: SHIPPED,
        full: SHIPPED.1,
    };

    /// For one screen: the installed picture as the shell shows it there,
    /// scaled to fill the screen and cropped to it, so that a copy drawn this
    /// way has the fan as large and in the same place, only sharper. On a
    /// screen wider than `WIDEST`, or too narrow for the fan, the fan is
    /// drawn smaller, whole.
    pub fn screen(size: Size) -> Frame {
        Frame {
            size,
            full: full(size).round() as u32,
        }
    }

    /// For screens that show the same picture, each scaled to fill it and
    /// cropped to its shape: drawn at the scale the largest of them needs,
    /// and as large as each needs at it, so that every screen shows the fan as
    /// `screen` frames it for that screen alone, none of them scaled up.
    pub fn screens(screens: &[Size]) -> Option<Frame> {
        let most = screens.iter().map(|&s| full(s)).fold(0.0, f64::max);
        let mut size = (0, 0);
        for &(w, h) in screens {
            let k = most / full((w, h));
            size.0 = size.0.max((f64::from(w) * k).round() as u32);
            size.1 = size.1.max((f64::from(h) * k).round() as u32);
        }
        (most > 0.0).then_some(Frame {
            size,
            full: most.round() as u32,
        })
    }
}

/// The design's height in pixels for a screen `size` shows alone: the
/// installed picture's scaled to fill it (as wide as the screen, or as
/// tall), less on a screen wider than `WIDEST` and on one narrower than the
/// fan with its margin.
fn full((width, height): Size) -> f64 {
    let (w, h) = (f64::from(width), f64::from(height));
    let aspect = f64::from(SHIPPED.0) / f64::from(SHIPPED.1);
    let filled = (w / aspect).max(h);
    let widest = h * f64::from(WIDEST) / aspect;
    let narrowest = w * f64::from(MOST_OF_WIDTH) / f64::from(fan_width());
    filled.min(widest).min(narrowest)
}

/// What a palette's wallpaper is made of.
#[derive(Clone, Debug)]
pub struct Look {
    pub light: bool,
    ground: Oklch,
    row: Vec<Oklch>,
    /// How much more colorful than the row its glass may be (`boost`),
    /// which the row decides; no limit on a light ground.
    boost: f64,
    /// How colorful, for its lightness, its glass may be once drawn: chroma
    /// over lightness, in OKLCH, as shown (`held`). No limit on a light
    /// ground, nor for a vivid palette.
    cap: f32,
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
                background.l.clamp(0.9, 0.97),
                background.c.min(0.018),
                background.h,
            )
        } else {
            Oklch::new(0.13, (background.c * 0.8).min(0.024), background.h)
        };
        // A light ground's glass is a gel its light passes through, which
        // pales it: it keeps the color `tint` gives it, as Nova's light
        // palettes are drawn. Glass lit from inside glows, and is held to
        // the palette's own colors.
        let boost = if light {
            f64::INFINITY
        } else {
            boost(vividness(&row))
        };
        // Drawn, glass turns deeper toward its far end and through its
        // bevel, and two colors seen one through the other multiply: each
        // makes it more colorful, for its lightness, than its tint. A
        // palette held to its own colors is held to them once drawn too, to
        // the most colorful of them.
        let cap = if boost < MOST_BOOST {
            row.iter()
                .filter(|c| c.c >= GREY)
                .map(|c| boost * c.c / c.l.max(0.05))
                .reduce(f64::max)
                .map_or(f32::INFINITY, |cap| cap as f32)
        } else {
            f32::INFINITY
        };
        Ok(Look {
            light,
            ground,
            row,
            boost,
            cap,
        })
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
        let (ha, hb) = match (a.c < GREY, b.c < GREY) {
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

    /// What the picture is drawn from, as a number: the same for the same
    /// colors, another for others. With `VERSION`, a copy's name.
    pub fn fingerprint(&self) -> u64 {
        let mut bytes = vec![u8::from(self.light)];
        for c in std::iter::once(&self.ground).chain(&self.row) {
            for v in [c.l, c.c, c.h] {
                bytes.extend_from_slice(&v.to_bits().to_le_bytes());
            }
        }
        fnv1a(&[&bytes])
    }

    /// The JPEG quality it is saved at: a light ground's long, pale
    /// gradients need a little more than a dark one's to keep the dither
    /// from showing as streaks.
    pub fn jpeg_quality(&self) -> u8 {
        if self.light {
            97
        } else {
            95
        }
    }
}

/// Below this chroma a color is taken for a grey.
const GREY: f64 = 0.03;

// ---- color ------------------------------------------------------------------

type Linear = [f32; 3];

/// OKLCH to linear sRGB, as it is: a channel may lie outside 0 to 1.
fn unclipped(color: Oklch) -> [f64; 3] {
    let (a, b) = (
        color.c * color.h.to_radians().cos(),
        color.c * color.h.to_radians().sin(),
    );
    let l = (color.l + 0.396_337_777_4 * a + 0.215_803_757_3 * b).powi(3);
    let m = (color.l - 0.105_561_345_8 * a - 0.063_854_172_8 * b).powi(3);
    let s = (color.l - 0.089_484_177_5 * a - 1.291_485_548 * b).powi(3);
    [
        4.076_741_662_1 * l - 3.307_711_591_3 * m + 0.230_969_929_2 * s,
        -1.268_438_004_6 * l + 2.609_757_401_1 * m - 0.341_319_396_5 * s,
        -0.004_196_086_3 * l - 0.703_418_614_7 * m + 1.707_614_701 * s,
    ]
}

/// The most of `color`'s chroma the screen shows at its lightness and hue.
fn shown_chroma(color: Oklch) -> f64 {
    let fits = |c: f64| {
        unclipped(Oklch { c, ..color })
            .iter()
            .all(|v| (-1e-4..=1.0001).contains(v))
    };
    if fits(color.c) {
        return color.c;
    }
    let (mut low, mut high) = (0.0, color.c);
    for _ in 0..16 {
        let mid = (low + high) / 2.0;
        if fits(mid) {
            low = mid;
        } else {
            high = mid;
        }
    }
    low
}

/// OKLCH to linear sRGB, the chroma given up as far as the screen needs.
fn linear(color: Oklch) -> Linear {
    let c = shown_chroma(color);
    unclipped(Oklch { c, ..color }).map(|v| v.clamp(0.0, 1.0) as f32)
}

/// How vivid a palette's colors are, about 0.3 for a muted one (Nord,
/// Everforest, Miasma) to 1.2 for Tokyo Night: for each, the share it has
/// of the most chroma the screen shows at its lightness, times how light it
/// is for its hue, against the lightness its hue is most colorful at. A dark
/// shade of a hue (a brown, an olive) and a greyish color are muted; a
/// light, clear tint of one is vivid.
fn vividness(row: &[Oklch]) -> f64 {
    let colored: Vec<f64> = row
        .iter()
        .filter(|c| c.c >= GREY && c.l > 0.0)
        .map(|c| {
            let most = shown_chroma(Oklch::new(c.l, 0.5, c.h)).max(1e-6);
            (c.c / most).min(1.0) * c.l / most_colorful(c.h)
        })
        .collect();
    colored.iter().sum::<f64>() / colored.len().max(1) as f64
}

/// The lightness a hue has the most chroma at on the screen.
fn most_colorful(h: f64) -> f64 {
    (1..100)
        .map(|i| f64::from(i) / 100.0)
        .map(|l| (l, shown_chroma(Oklch::new(l, 0.5, h))))
        .fold(
            (0.5, 0.0),
            |best, (l, c)| if c > best.1 { (l, c) } else { best },
        )
        .0
}

/// How much more colorful than its own colors, for their lightness, a
/// palette's glass may be: a vivid palette's as colorful as `tint` makes it,
/// a muted one's no more than its own colors. Lit from inside, every glass
/// glows bright, and a muted palette's brown made bright and as colorful as
/// the screen allows would glow neon orange.
fn boost(vividness: f64) -> f64 {
    const MUTED: f64 = 0.7;
    const VIVID: f64 = 0.9;
    let x = ((vividness - MUTED) / (VIVID - MUTED)).clamp(0.0, 1.0);
    1.0 + (MOST_BOOST - 1.0) * x * x * (3.0 - 2.0 * x)
}

/// A vivid palette's boost: its glass as colorful as `tint` makes it.
const MOST_BOOST: f64 = 2.3;

/// `color`, linear and as shown (0 to 1), no more colorful for its
/// lightness than `cap` (chroma over lightness, in OKLCH): its chroma given
/// up as far as that takes, its lightness and hue kept.
fn held(color: Linear, cap: f32) -> Linear {
    if !cap.is_finite() {
        return color;
    }
    let [r, g, b] = color;
    let l = (0.412_221_47 * r + 0.536_332_54 * g + 0.051_445_99 * b).cbrt();
    let m = (0.211_903_5 * r + 0.680_699_5 * g + 0.107_396_96 * b).cbrt();
    let s = (0.088_302_46 * r + 0.281_718_84 * g + 0.629_978_7 * b).cbrt();
    let lightness = 0.210_454_26 * l + 0.793_617_8 * m - 0.004_072_047 * s;
    let a = 1.977_998_5 * l - 2.428_592_2 * m + 0.450_593_7 * s;
    let b = 0.025_904_037 * l + 0.782_771_77 * m - 0.808_675_77 * s;
    let chroma = a.hypot(b);
    let most = cap * lightness.max(0.0);
    if chroma <= most {
        return color;
    }
    let (a, b) = (a * most / chroma, b * most / chroma);
    let l = (lightness + 0.396_337_78 * a + 0.215_803_76 * b).powi(3);
    let m = (lightness - 0.105_561_346 * a - 0.063_854_17 * b).powi(3);
    let s = (lightness - 0.089_484_18 * a - 1.291_485_5 * b).powi(3);
    [
        4.076_741_7 * l - 3.307_711_6 * m + 0.230_969_93 * s,
        -1.268_438 * l + 2.609_757_4 * m - 0.341_319_4 * s,
        -0.004_196_086_3 * l - 0.703_418_6 * m + 1.707_614_7 * s,
    ]
    .map(|v| v.clamp(0.0, 1.0))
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

fn times(a: Linear, b: Linear) -> Linear {
    [a[0] * b[0], a[1] * b[1], a[2] * b[2]]
}

fn add(a: Linear, b: Linear) -> Linear {
    [a[0] + b[0], a[1] + b[1], a[2] + b[2]]
}

/// Each channel raised to `power`: light through `power` times as much of a
/// glass whose color is `a`.
fn deeper(a: Linear, power: f32) -> Linear {
    a.map(|c| c.max(1e-4).powf(power))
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

/// How much of a pixel `pixel` wide an edge at signed distance `d` covers:
/// all of it well inside (d < 0), none well outside.
fn cover(d: f32, pixel: f32) -> f32 {
    (0.5 - d / pixel).clamp(0.0, 1.0)
}

/// A line of light `width` wide (a Gaussian's sigma) at distance `d` from
/// it, as a pixel `pixel` wide sees it: a line finer than the pixel is
/// spread over it with the same light in all, so it stays crisp at 5K and is
/// neither lost nor jagged on a smaller screen.
fn line(d: f32, width: f32, pixel: f32) -> f32 {
    let spread = (width * width + pixel * pixel / 6.0).sqrt();
    (width / spread) * (-0.5 * (d / spread) * (d / spread)).exp()
}

// ---- the fan ----------------------------------------------------------------
//
// In units of the design's height (the installed picture's), from its middle,
// x to the right and y down.

/// How many capsules, and the angle between two neighbours' rays, in degrees.
const COUNT: usize = 7;
const SPREAD: f32 = 4.6;
/// The fan's shape: the point the rays leave from, below the picture; from
/// it to the middle of each capsule's lower end; the capsules' radius; and
/// each one's length, end to end, by its place from the middle out, the
/// middle one the tallest, as a flare is. `shape` sizes and places it.
const PIVOT: f32 = 1.42;
const BASE: f32 = 1.18;
const RADIUS: f32 = 0.068;
const LENGTHS: [f32; COUNT / 2 + 1] = [0.62, 0.555, 0.485, 0.415];

/// The widest screen that shows the installed picture with the fan whole, as
/// wide as 21:9 screens are (3440x1440 is 2.39:1, 2560x1080 2.37:1). Scaled
/// to fill it, the picture shows the middle 1.6/2.4 of its height, 2/3.
const WIDEST: f32 = 2.4;
/// The room kept clear in that view, in heights: at the top for the bar
/// (26 pixels of 1440 is 0.012 of the design's 2150) and a margin under it,
/// and at the bottom. The fan fills the rest of its height, so that its
/// middle is a little under the picture's, in the middle of what the bar
/// leaves.
const ROOM_TOP: f32 = 0.07;
const ROOM_BOTTOM: f32 = 0.05;
/// The fan takes at most this much of a narrow screen's width.
const MOST_OF_WIDTH: f32 = 0.86;

/// The rounded edge, as a part of the radius.
const BEVEL: f32 = 0.22;
/// The flat face sits this much further from the middle of the picture than
/// the outline does, for each unit the capsule is away from it: the edge
/// facing the middle is seen more broadly, as a thick glass is from in front
/// of the picture's middle.
const VIEW: f32 = 0.014;
/// How far in, as a part of the bevel's width, the bevel shows the glass
/// from, at its outer edge (a lens's pull).
const REFRACT: f32 = 1.6;

/// The light outside: from the top left, toward the viewer.
const SUN: [f32; 3] = [-0.42, -0.78, 0.46];

/// The light inside a capsule, by distance from its source over its length.
const STEPS: usize = 1024;
const FARTHEST: f32 = 1.6;

/// A point, in heights from the picture's middle.
type Point = (f32, f32);

struct Glass {
    /// The middles of its lower and upper ends, and its radius.
    low: Point,
    high: Point,
    radius: f32,
    /// The flat face inside the bevel: the same capsule, narrower, moved.
    face_low: Point,
    face_high: Point,
    face_radius: f32,
    middle: Point,
    /// Across it, to the right.
    across: Point,
    /// Where its light is, and its length.
    source: Point,
    length: f32,
    /// Its color as the light through it is absorbed: each channel's share,
    /// the strongest 1.
    tint: Linear,
    /// By distance from the source over its length (`STEPS` up to
    /// `FARTHEST`), at its left and right edges: on a dark ground the light
    /// it gives, on a light one the share of the ground's light that passes.
    left: Vec<Linear>,
    right: Vec<Linear>,
    /// On a light ground, the light it gives, the same way.
    glow_left: Vec<Linear>,
    glow_right: Vec<Linear>,
    /// Where it can change a pixel: its box, grown by its glow or shadow.
    reach: [f32; 4],
}

fn lookup(table: &[Linear], x: f32) -> Linear {
    let at = (x / FARTHEST * (STEPS - 1) as f32).clamp(0.0, (STEPS - 1) as f32);
    let i = (at as usize).min(STEPS - 2);
    mix(table[i], table[i + 1], at - i as f32)
}

fn table(f: impl Fn(f32) -> Linear) -> Vec<Linear> {
    (0..STEPS)
        .map(|i| f(i as f32 / (STEPS - 1) as f32 * FARTHEST))
        .collect()
}

/// The glass's color at `t` along the row: the row's color made as vivid as
/// the palette lets it be (a grey kept grey), as the share of each channel
/// the glass lets through, the strongest 1. A grey on a light ground is
/// clear glass with a trace of its own lightness.
fn tint(look: &Look, t: f64) -> Linear {
    let color = look.along(t);
    if color.c < GREY {
        if !look.light {
            return [1.0; 3];
        }
        let own = linear(Oklch::new(color.l.max(0.25), 0.0, color.h))[1];
        return [1.0 - 0.15 * (1.0 - own); 3];
    }
    // A light ground's glass is seen by the light through it, which pales
    // it: a little more of its color keeps it from going white. No more
    // colorful, for its lightness, than the palette lets it be (`boost`):
    // chroma over lightness is the same at any brightness, so the glass
    // keeps it as it glows or as the light through it pales it.
    const LIGHTNESS: f64 = 0.62;
    let least = if look.light { 0.15 } else { 0.12 };
    let allowed = look.boost * LIGHTNESS * color.c / color.l.max(0.05);
    let rgb = linear(Oklch::new(
        LIGHTNESS,
        (color.c * 1.6).clamp(least, 0.25).min(allowed),
        color.h,
    ));
    let most = rgb[0].max(rgb[1]).max(rgb[2]).max(1e-4);
    rgb.map(|c| c / most)
}

/// On a dark ground, the light inside the glass at distance `x` (over its
/// length) from its source: weaker further on, and through more glass, so
/// pale near the source, in its color further on and deep at the far end.
fn emitted(tint: Linear, x: f32) -> Linear {
    const STRENGTH: f32 = 1.05;
    const FALLOFF: f32 = 3.8;
    const CORE: f32 = 0.22;
    const CORE_WIDTH: f32 = 0.1;
    let body = scale(
        deeper(tint, 0.45 + 1.2 * x),
        STRENGTH * (-FALLOFF * x * x).exp(),
    );
    let core = scale(
        deeper(tint, 0.15),
        CORE * (-(x / CORE_WIDTH) * (x / CORE_WIDTH)).exp(),
    );
    add(body, core)
}

/// On a light ground, the share of the ground's light that passes through
/// the glass at distance `x` from its source: a pale tint near the light,
/// more of its color further on, never so much that the glass stops
/// looking like glass.
fn passed(tint: Linear, x: f32) -> Linear {
    const MOST: f32 = 0.6;
    let strength = MOST * (0.35 + 0.65 * x.min(1.2) / 1.2);
    tint.map(|c| 1.0 - strength * (1.0 - c))
}

/// On a light ground, the light the glass gives near its source.
fn lit(tint: Linear, x: f32) -> Linear {
    scale(deeper(tint, 0.35), 0.4 * (-3.0 * x * x).exp())
}

/// Each capsule's lower and upper ends (the middles of its round ends),
/// length and radius, left to right: the fan as designed, sized and moved so
/// that it fills the height a `WIDEST` screen shows of it, less the room
/// kept clear there.
fn shape() -> [(Point, Point, f32, f32); COUNT] {
    let middle = COUNT / 2;
    let spread = SPREAD.to_radians();
    let designed: [(Point, Point, f32); COUNT] = std::array::from_fn(|i| {
        let angle = (i as f32 - middle as f32) * spread;
        let up = (angle.sin(), -angle.cos());
        let length = LENGTHS[i.abs_diff(middle)];
        let at = |r: f32| (up.0 * r, PIVOT + up.1 * r);
        (at(BASE), at(BASE + length - 2.0 * RADIUS), length)
    });
    let top = designed
        .iter()
        .map(|(_, high, _)| high.1 - RADIUS)
        .fold(f32::MAX, f32::min);
    let bottom = designed
        .iter()
        .map(|(low, _, _)| low.1 + RADIUS)
        .fold(f32::MIN, f32::max);
    // Half the height a WIDEST screen shows, in heights.
    let seen = SHIPPED.0 as f32 / SHIPPED.1 as f32 / WIDEST / 2.0;
    let (from, to) = (-seen + ROOM_TOP, seen - ROOM_BOTTOM);
    let k = (to - from) / (bottom - top);
    let place = |p: Point| (p.0 * k, from + (p.1 - top) * k);
    designed.map(|(low, high, length)| (place(low), place(high), length * k, RADIUS * k))
}

fn fan(look: &Look) -> Vec<Glass> {
    let last = (COUNT - 1) as f64;
    shape()
        .into_iter()
        .enumerate()
        .map(|(i, (low, high, length, radius))| {
            let middle = ((low.0 + high.0) / 2.0, (low.1 + high.1) / 2.0);
            let run = ((high.0 - low.0), (high.1 - low.1));
            let norm = (run.0 * run.0 + run.1 * run.1).sqrt().max(1e-6);
            let up = (run.0 / norm, run.1 / norm);
            let across = (-up.1, up.0);
            let bevel = BEVEL * radius;
            let view = (VIEW * middle.0, VIEW * middle.1);
            let face = |p: Point| (p.0 + view.0, p.1 + view.1);
            let source = (high.0 + up.0 * 0.35 * radius, high.1 + up.1 * 0.35 * radius);
            let t = i as f64 / last;
            let side = 0.5 / last;
            let (mid, left, right) = (tint(look, t), tint(look, t - side), tint(look, t + side));
            let (light_left, light_right, glow_left, glow_right) = if look.light {
                (
                    table(|x| passed(left, x)),
                    table(|x| passed(right, x)),
                    table(|x| lit(left, x)),
                    table(|x| lit(right, x)),
                )
            } else {
                (
                    table(|x| emitted(left, x)),
                    table(|x| emitted(right, x)),
                    Vec::new(),
                    Vec::new(),
                )
            };
            let grow = if look.light { SHADOW_REACH } else { GLOW_REACH } + radius;
            let reach = [
                low.0.min(high.0) - grow,
                low.1.min(high.1) - grow,
                low.0.max(high.0) + grow,
                low.1.max(high.1) + grow,
            ];
            Glass {
                low,
                high,
                radius,
                face_low: face(low),
                face_high: face(high),
                face_radius: radius - bevel,
                middle,
                across,
                source,
                length,
                tint: mid,
                left: light_left,
                right: light_right,
                glow_left,
                glow_right,
                reach,
            }
        })
        .collect()
}

/// The order the capsules are drawn in: the outer ones first, the middle
/// one, in front, last.
fn back_to_front() -> Vec<usize> {
    let middle = COUNT / 2;
    let mut order: Vec<usize> = (0..COUNT).collect();
    order.sort_by_key(|&i| std::cmp::Reverse(i.abs_diff(middle)));
    order
}

/// The distance from `p` to the capsule round the segment `a`–`b` of radius
/// `r` (less than none inside), and the way out of it there.
fn capsule(p: Point, a: Point, b: Point, r: f32) -> (f32, f32, f32) {
    let (px, py) = (p.0 - a.0, p.1 - a.1);
    let (bx, by) = (b.0 - a.0, b.1 - a.1);
    let h = ((px * bx + py * by) / (bx * bx + by * by)).clamp(0.0, 1.0);
    let (dx, dy) = (px - bx * h, py - by * h);
    let length = (dx * dx + dy * dy).sqrt();
    if length > 1e-7 {
        (length - r, dx / length, dy / length)
    } else {
        (-r, -1.0, 0.0)
    }
}

// ---- the picture ------------------------------------------------------------

/// How far a capsule's glow reaches past its edge on a dark ground, and its
/// shadow on a light one; where the shadow falls, and how soft it is.
const GLOW_REACH: f32 = 0.3;
const SHADOW_REACH: f32 = 0.12;
const SHADOW: (f32, f32) = (0.011, 0.022);
const SHADOW_SOFT: f32 = 0.022;
/// On a dark ground, the light round a capsule's edge, near and further out:
/// faint, so that the glass does not look lit like a sign.
const HALO: (f32, f32) = (0.02, 0.012);
/// On a dark ground, how much of what is behind a capsule shows through it,
/// and the light gathered at its far end.
const SEEN_DARK: f32 = 0.45;
const FOOT: f32 = 0.12;
/// How far what is seen through a capsule is blurred, in heights.
const SEEN_BLUR: f32 = 0.006;

/// The ground, `out` from the middle (1 at the corners).
fn ground(look: &Look, out: f32) -> Linear {
    let g = look.ground;
    let l = if look.light {
        g.l - 0.03 * f64::from(out * out)
    } else {
        g.l * (1.0 - 0.32 * f64::from(out * out).min(1.0))
    };
    linear(Oklch::new(l, g.c, g.h))
}

const GROUNDS: usize = 1024;

/// The fan's width, in heights.
fn fan_width() -> f32 {
    if let Some(design) = row::design() {
        return row::row_width(&design);
    }
    shape()
        .iter()
        .map(|(low, high, _, radius)| low.0.abs().max(high.0.abs()) + radius)
        .fold(0.0, f32::max)
        * 2.0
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

/// The picture `frame` shows, as 8-bit RGB rows from the top left.
pub fn render(look: &Look, frame: Frame) -> Vec<u8> {
    if let Some(design) = row::design() {
        return row::render(look, frame, &design);
    }
    let (width, height) = frame.size;
    let (w, h, unit) = (width as f32, height as f32, frame.full as f32);
    let glasses = fan(look);
    let order = back_to_front();
    let grounds: Vec<Linear> = (0..GROUNDS)
        .map(|i| ground(look, i as f32 / (GROUNDS - 1) as f32))
        .collect();
    let pixel = 1.0 / unit;
    // The ground darkens toward the installed picture's corners, wherever
    // the picture is cropped.
    let corner = {
        let aspect = SHIPPED.0 as f32 / SHIPPED.1 as f32;
        (aspect * aspect + 1.0).sqrt() / 2.0
    };

    let mut out = vec![0u8; width as usize * height as usize * 3];
    let threads = threads();
    // Many more bands than threads, taken in turn, so that the bands with
    // the fan in them do not all fall to one thread.
    let rows_per = (height as usize).div_ceil(threads * 8).max(1);
    let bands: Vec<(usize, &mut [u8])> = out
        .chunks_mut(rows_per * width as usize * 3)
        .enumerate()
        .collect();
    let next = Mutex::new(bands.into_iter());
    thread::scope(|scope| {
        for _ in 0..threads {
            let (glasses, order, grounds, next) = (&glasses, &order, &grounds, &next);
            // The lock is let go of as soon as a band is taken.
            let take = move || next.lock().map(|mut bands| bands.next()).ok().flatten();
            scope.spawn(move || {
                while let Some((band, chunk)) = take() {
                    for (r, line) in chunk.chunks_mut(width as usize * 3).enumerate() {
                        let y = (band * rows_per + r) as u32;
                        for x in 0..width {
                            let p = (
                                (x as f32 + 0.5 - w / 2.0) / unit,
                                (y as f32 + 0.5 - h / 2.0) / unit,
                            );
                            let out = (p.0 * p.0 + p.1 * p.1).sqrt() / corner;
                            let under =
                                grounds[((out * (GROUNDS - 1) as f32) as usize).min(GROUNDS - 1)];
                            let (color, glassy) = shade(look, glasses, order, under, p, pixel);
                            let mut shown = color.map(shoulder);
                            if glassy {
                                shown = held(shown, look.cap);
                            }
                            for (c, value) in shown.iter().enumerate() {
                                let dither =
                                    noise(x, y, c as u32) + noise(x, y, c as u32 + 3) - 1.0;
                                let v = srgb(*value) * 255.0 + dither;
                                line[x as usize * 3 + c] = v.round().clamp(0.0, 255.0) as u8;
                            }
                        }
                    }
                }
            });
        }
    });
    out
}

/// The color at `p`, over the ground `under`, and whether glass covers it.
fn shade(
    look: &Look,
    glasses: &[Glass],
    order: &[usize],
    under: Linear,
    p: Point,
    pixel: f32,
) -> (Linear, bool) {
    let near = |g: &Glass| {
        p.0 >= g.reach[0] && p.1 >= g.reach[1] && p.0 <= g.reach[2] && p.1 <= g.reach[3]
    };
    let mut color = under;
    // What the glass does to the ground round it: a faint light on a dark
    // one, a shadow in its color on a light one.
    for g in glasses.iter().filter(|g| near(g)) {
        if look.light {
            let at = (p.0 - SHADOW.0 * g.length, p.1 - SHADOW.1 * g.length);
            let (d, _, _) = capsule(at, g.low, g.high, g.radius);
            let soft = SHADOW_SOFT * g.length;
            let shade = 0.5 * smoothstep(soft, -soft, d) + 0.5 * (-d.max(0.0) / soft).exp();
            if shade > 1e-4 {
                let through = scale(deeper(g.tint, 0.6), 0.8);
                color = mix(color, times(color, through), 0.45 * shade.min(1.0));
            }
        } else {
            let (d, _, _) = capsule(p, g.low, g.high, g.radius);
            if d > 0.0 {
                let x = distance(p, g.source) / g.length;
                let light = paler(lookup(&g.left, x.min(1.2)), 0.5);
                let k = HALO.0 * (-d / (0.012 * g.length)).exp()
                    + HALO.1 * (-d / (0.07 * g.length)).exp();
                color = add(color, scale(light, k));
            }
        }
    }
    // The capsules here, back to front, and how much of each the ones in
    // front of it cover.
    let mut here = [(0, (0.0, 0.0, 0.0), 0.0); COUNT];
    let mut count = 0;
    for &i in order {
        let g = &glasses[i];
        if near(g) {
            let found = capsule(p, g.low, g.high, g.radius);
            here[count] = (i, found, cover(found.0, pixel));
            count += 1;
        }
    }
    let mut fronts = [0.0; COUNT];
    let mut clear = 1.0;
    for k in (0..count).rev() {
        fronts[k] = 1.0 - clear;
        clear *= 1.0 - here[k].2;
    }
    for k in 0..count {
        let (i, found, _) = here[k];
        color = glass(look, &glasses[i], color, p, pixel, found, fronts[k]);
    }
    (color, here[..count].iter().any(|h| h.2 > 0.0))
}

fn distance(a: Point, b: Point) -> f32 {
    ((a.0 - b.0) * (a.0 - b.0) + (a.1 - b.1) * (a.1 - b.1)).sqrt()
}

/// `light` with `k` of its color given up for grey.
fn paler(light: Linear, k: f32) -> Linear {
    let grey = 0.2126 * light[0] + 0.7152 * light[1] + 0.0722 * light[2];
    mix(light, [grey; 3], k)
}

/// A capsule over `behind`, at `p`, which is `found` from it (`capsule`), and
/// that much covered by the capsules in front of it.
fn glass(
    look: &Look,
    g: &Glass,
    behind: Linear,
    p: Point,
    pixel: f32,
    (d, nx, ny): (f32, f32, f32),
    front: f32,
) -> Linear {
    // Seen through the glass in front, its edge is blurred, as through
    // frosted glass, and its outline and highlight are mostly lost.
    let covered = if front > 0.0 {
        let soft = SEEN_BLUR + pixel / 2.0;
        let blurred = 1.0 - smoothstep(-soft, soft, d);
        cover(d, pixel) + (blurred - cover(d, pixel)) * front
    } else {
        cover(d, pixel)
    };
    if covered <= 0.0 {
        return behind;
    }
    let seen_sharp = 1.0 - 0.85 * front;
    let (inner, _, _) = capsule(p, g.face_low, g.face_high, g.face_radius);
    // Across the bevel: 0 where the flat face ends, 1 at the outline.
    let t = if inner <= 0.0 {
        0.0
    } else {
        (inner / (inner - d.min(-1e-7))).clamp(0.0, 1.0)
    };
    let rise = (1.0 - t * t).sqrt();
    let across = (((p.0 - g.middle.0) * g.across.0 + (p.1 - g.middle.1) * g.across.1) / g.radius)
        .clamp(-1.0, 1.0);
    let side = across * 0.5 + 0.5;
    // The bevel shows the glass from further in, as a lens does.
    let pull = t * REFRACT * BEVEL * g.radius;
    let seen = (p.0 - nx * pull, p.1 - ny * pull);
    let x = distance(seen, g.source) / g.length;

    // The light from the top left: a highlight where the bevel turns to it.
    let normal = [t * nx, t * ny, rise];
    let half = {
        let s = [SUN[0], SUN[1], SUN[2] + 1.0];
        let n = (s[0] * s[0] + s[1] * s[1] + s[2] * s[2]).sqrt();
        [s[0] / n, s[1] / n, s[2] / n]
    };
    let facing = (normal[0] * half[0] + normal[1] * half[1] + normal[2] * half[2]).max(0.0);
    let highlight = facing.powi(48) * smoothstep(0.05, 0.35, t) * seen_sharp;
    // The outline: bright where it faces the light, fading elsewhere.
    let toward = {
        let n = (SUN[0] * SUN[0] + SUN[1] * SUN[1]).sqrt();
        ((nx * SUN[0] + ny * SUN[1]) / n).max(0.0)
    };
    let rim_width = 0.0045 * g.radius;
    let rim = line(d + 1.2 * rim_width, rim_width, pixel) * seen_sharp;

    let lit_by = mix(lookup(&g.left, x), lookup(&g.right, x), side);
    let pale = mix([1.0; 3], g.tint, 0.25);
    let glass = if look.light {
        // Light through it: more glass toward the edge, the ground's light
        // turned deeper, and a little lost to the edge's turn.
        let through = deeper(lit_by, 1.0 + 1.8 * t);
        let edge = 1.0 - 0.22 * smoothstep(0.45, 1.0, t);
        let glow = mix(lookup(&g.glow_left, x), lookup(&g.glow_right, x), side);
        let mut c = add(scale(times(behind, through), edge), scale(glow, rise));
        c = add(c, scale(pale, 0.55 * highlight));
        c = add(c, scale(pale, 0.9 * rim * (0.15 + 0.85 * toward * toward)));
        scale(c, 1.0 - 0.28 * rim * (1.0 - toward))
    } else {
        // Less glass to glow toward the edge, where it mirrors the dark
        // round it, and the light that comes through it has crossed more
        // of it.
        let body = times(
            scale(lit_by, (0.16 + 0.84 * rise) * (1.0 - 0.1 * across * across)),
            deeper(g.tint, 0.45 * t),
        );
        // What is behind it shows through, less through the bevel, where it
        // crosses more glass at a slant.
        let through = scale(
            times(behind, deeper(g.tint, 0.8)),
            SEEN_DARK * (0.3 + 0.7 * rise),
        );
        let mut c = add(body, through);
        // The light gathers at the far end, as in a rod of glass lit from
        // one end, and lights its round end from inside.
        let foot = distance(seen, g.low) / g.radius;
        let gathered = FOOT * (-(foot * foot) / 1.4).exp();
        c = add(c, scale(deeper(g.tint, 1.3), gathered));
        c = add(c, scale(pale, 0.5 * highlight));
        // The outline catches the light outside where it faces it, and
        // elsewhere only a little of the glass's own, a little more round
        // the far end.
        let own = {
            let most = lit_by[0].max(lit_by[1]).max(lit_by[2]).max(1e-4);
            scale(lit_by, 1.0 / most)
        };
        let end = (-(foot * foot - 1.0).max(0.0) / 1.5).exp();
        add(
            c,
            scale(
                mix(own, pale, toward),
                0.85 * rim * (0.03 + 0.12 * end + 0.97 * toward * toward),
            ),
        )
    };
    mix(behind, glass, covered)
}

/// How a JPEG is saved.
#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum Saving {
    /// As small as it can be, its code tables made for the picture, which
    /// holds the whole picture's coefficients in memory: for the package,
    /// which every computer downloads (14% smaller).
    Smallest,
    /// With the least memory: for a copy drawn in the session. At 3840x2400
    /// vips takes 65 MB this way, and 117 MB for the smallest.
    Leanest,
}

/// A folder a picture is saved in, opened once: what save() does in it is
/// done through it, never through a link planted there (picture::Folder).
/// A trait of the drawing's own, so that the modules the pictures are drawn
/// from (theme/wallpapers/version) name no copy module.
pub trait Folder {
    /// Its path, as it is said.
    fn path(&self) -> &Path;
    /// A new file <name> in it, to write: never one that is there already,
    /// a link included.
    fn create_new(&self, name: &OsStr) -> io::Result<File>;
    /// <from> in it named <to>, over what had that name: a link there is
    /// replaced, never followed.
    fn rename(&self, from: &OsStr, to: &OsStr) -> io::Result<()>;
    /// <name> removed from it, a link as itself.
    fn remove(&self, name: &OsStr) -> io::Result<()>;
}

/// Writes the picture as <name> in <folder>, whole or not at all: a .ppm as
/// it is, a .jpg at `quality` with its colors at full resolution (no chroma
/// subsampling), so that the rims stay crisp and the dither that keeps the
/// gradients free of bands survives; any other kind (.png, .webp) as vips
/// saves it by its extension. A 3840x2400 JPEG is about a tenth of a PNG's
/// size (its dither does not compress) and reads in less than half the time.
///
/// It is written to a hidden file beside it, `.<name>.<process number>.<kind>`,
/// made new in the open folder (never through a link an app with the cache
/// planted there; one left by an earlier process of this number goes first),
/// and then renamed in that folder over <name>, which replaces a link there
/// rather than writing through it. vips reads the pixels from a pipe and
/// writes the picture to that file as its output, so it opens no path; it
/// works in one thread, which takes less memory and no more time, and what
/// it says goes unsaid unless it fails (a module it could not load).
pub fn save(
    folder: &impl Folder,
    name: &OsStr,
    (width, height): Size,
    pixels: Vec<u8>,
    quality: u8,
    saving: Saving,
) -> Result<()> {
    let out = folder.path().join(name);
    let extension = Path::new(name)
        .extension()
        .and_then(|e| e.to_str())
        .unwrap_or_default()
        .to_ascii_lowercase();
    let mut hidden = OsString::from(".");
    hidden.push(name);
    hidden.push(format!(".{}.{extension}", process::id()));
    let _ = folder.remove(&hidden);
    let file = folder
        .create_new(&hidden)
        .context(folder.path().join(&hidden).display())?;
    let header = format!("P6\n{width} {height}\n255\n");
    let written = if extension == "ppm" {
        let mut out = BufWriter::new(file);
        out.write_all(header.as_bytes())
            .and_then(|()| out.write_all(&pixels))
            .and_then(|()| out.flush())
            .context(folder.path().join(&hidden).display())
    } else {
        let mut target = format!(".{extension}");
        if matches!(extension.as_str(), "jpg" | "jpeg") {
            target += &format!("[Q={quality},subsample-mode=off,keep=none");
            if saving == Saving::Smallest {
                target += ",optimize-coding";
            }
            target += "]";
        }
        encode(&out, file, &target, header, pixels)
    };
    let done = written.and_then(|()| folder.rename(&hidden, name).context(out.display()));
    if done.is_err() {
        let _ = folder.remove(&hidden);
    }
    done
}

/// The picture, a PPM's <header> and <pixels>, made a <target> by vips
/// (`vips copy stdin .jpg[…]`) into <file>; <out> is what it is said of.
fn encode(out: &Path, file: File, target: &str, header: String, pixels: Vec<u8>) -> Result<()> {
    let mut vips = Command::new("vips")
        .env("VIPS_CONCURRENCY", "1")
        .args(["copy", "stdin", target])
        .stdin(Stdio::piped())
        .stdout(file)
        .stderr(Stdio::piped())
        .spawn()
        .map_err(|e| Error::new(format!("vips: {e}")))?;
    let (Some(mut input), Some(mut said)) = (vips.stdin.take(), vips.stderr.take()) else {
        let _ = vips.kill();
        let _ = vips.wait();
        bail!("vips: no pipe to it");
    };
    let said = thread::scope(|scope| {
        let reading = scope.spawn(move || {
            let mut text = String::new();
            let _ = said.read_to_string(&mut text);
            text
        });
        // vips stops reading when it fails: what it says says why.
        let _ = input
            .write_all(header.as_bytes())
            .and_then(|()| input.write_all(&pixels));
        drop(input);
        drop(pixels);
        reading.join().unwrap_or_default()
    });
    match vips.wait() {
        Ok(status) if status.success() => Ok(()),
        Ok(_) => {
            let why = said
                .lines()
                .rev()
                .find(|l| !l.trim().is_empty())
                .unwrap_or("");
            bail!("{}: vips could not save it: {why}", out.display())
        }
        Err(e) => bail!("vips: {e}"),
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::fs;

    const NIGHT: &str = "mode = \"dark\"\nbackground = \"#1e1e2e\"\nforeground = \"#cdd6f4\"\n\
        cyan = \"#89dceb\"\nblue = \"#89b4fa\"\naccent = \"#cba6f7\"\nmagenta = \"#f5c2e7\"\n";
    const DAY: &str = "mode = \"light\"\nbackground = \"#eff1f5\"\nforeground = \"#4c4f69\"\n\
        cyan = \"#04a5e5\"\nblue = \"#1e66f5\"\naccent = \"#8839ef\"\nmagenta = \"#ea76cb\"\n";
    // Nord's colors, as theme/palettes/nord had them on 12-05: a muted
    // palette, whose glass is held to its own colors, as NIGHT's and DAY's
    // is not.
    const NORD: &str = "mode = \"dark\"\nbackground = \"#2e3440\"\nforeground = \"#d8dee9\"\n\
        cyan = \"#88c0d0\"\nblue = \"#81a1c1\"\naccent = \"#88c0d0\"\nmagenta = \"#b48ead\"\n\
        wallpaper = \"cyan blue magenta\"\n";

    fn look(colors: &str) -> Look {
        Look::from_palette(&Palette::from_text(colors)).unwrap()
    }

    #[test]
    fn a_wallpaper_line_with_a_word_that_is_no_color_is_an_error() {
        let typo = format!("{NIGHT}wallpaper = \"cyan bleu accent\"\n");
        let said = Look::from_palette(&Palette::from_text(&typo)).unwrap_err();
        assert!(said.message.contains("\"bleu\""), "{said}");
        let fine = format!("{NIGHT}wallpaper = \"cyan #112233 accent\"\n");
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
        let named = look(&format!("{NIGHT}wallpaper = \"blue #ff0000\"\n"));
        assert_eq!(named.row.len(), 2);
        assert_eq!(
            named.row[0],
            Oklch::from_rgb(Rgb::parse("#89b4fa").unwrap())
        );
        let plain = look(NIGHT);
        assert_eq!(plain.row.len(), 4);
        assert_eq!(
            plain.row[3],
            Oklch::from_rgb(Rgb::parse("#f5c2e7").unwrap())
        );
        // The same color twice in a row is one stop.
        let nord = look("cyan = \"#88c0d0\"\naccent = \"#88c0d0\"\nblue = \"#81a1c1\"\nwallpaper = \"cyan accent blue\"\n");
        assert_eq!(nord.row.len(), 2);
    }

    /// Nova's palettes, by name.
    fn palettes() -> Vec<(String, Palette)> {
        let dir = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../theme/palettes");
        let mut all: Vec<(String, Palette)> = fs::read_dir(dir)
            .unwrap()
            .map(|entry| entry.unwrap().path())
            .filter(|theme| theme.join("colors.toml").is_file())
            .map(|theme| {
                let name = theme.file_name().unwrap().to_string_lossy().into_owned();
                (name, Palette::load(&theme.join("colors.toml")).unwrap())
            })
            .collect();
        all.sort_by(|a, b| a.0.cmp(&b.0));
        all
    }

    /// The color at `p` (in heights from the middle) of a picture `width` by
    /// `height`, over the 3 by 3 pixels round it, which evens out the dither.
    fn color_at(pixels: &[u8], (width, height): (u32, u32), p: Point) -> Oklch {
        let x = (p.0 * height as f32 + width as f32 / 2.0) as u32;
        let y = (p.1 * height as f32 + height as f32 / 2.0) as u32;
        let mut sum = [0u32; 3];
        for dy in 0..3 {
            for dx in 0..3 {
                let i = ((y + dy - 1) * width + x + dx - 1) as usize * 3;
                for c in 0..3 {
                    sum[c] += u32::from(pixels[i + c]);
                }
            }
        }
        let byte = |c: u32| (c as f32 / 9.0).round() as u8;
        Oklch::from_rgb(Rgb(byte(sum[0]), byte(sum[1]), byte(sum[2])))
    }

    #[test]
    fn every_theme_lays_its_colors_along_the_fan() {
        let all = palettes();
        assert_eq!(all.len(), 12, "Nova's twelve palettes");
        let size = (480, 300);
        for (name, palette) in all {
            let look = Look::from_palette(&palette).unwrap();
            let pixels = render(&look, Frame::screen(size));
            let ground = color_at(&pixels, size, (-0.72, -0.45));
            if look.light {
                assert!(ground.l > 0.85, "{name}: ground {ground:?}");
            } else {
                assert!(ground.l < 0.16, "{name}: ground {ground:?}");
            }
            let grey = look.row.iter().all(|c| c.c < GREY);
            let mut hues = Vec::new();
            for (i, g) in fan(&look).iter().enumerate() {
                let toward = |p: Point, k: f32| {
                    (
                        p.0 + (g.high.0 - g.low.0) * k,
                        p.1 + (g.high.1 - g.low.1) * k,
                    )
                };
                let top = color_at(&pixels, size, toward(g.high, 0.12));
                let middle = color_at(&pixels, size, g.middle);
                let bottom = color_at(&pixels, size, g.low);
                let at = format!("{name}, capsule {i}: {top:?} {middle:?} {bottom:?}");
                // Pale near the light inside, deeper further from it.
                assert!(top.l > middle.l && middle.l > bottom.l, "{at}");
                if look.light {
                    // Glass the ground shows through: never an opaque fill.
                    assert!(middle.l > 0.6 && bottom.l > 0.45, "{at}");
                } else {
                    assert!(top.l > 0.7 && bottom.l < middle.l - 0.12, "{at}");
                }
                if grey {
                    // White's is clear, smoked glass, with no color of its own.
                    for c in [top, middle, bottom] {
                        assert!(c.c < 0.03, "{at}");
                    }
                    continue;
                }
                // In its color in the middle, the row's color at its place,
                // and colorful: a muted palette's about as colorful as its
                // own colors, for the lightness (Nord's are 0.06 at 0.75).
                let row = look.along(i as f64 / (COUNT - 1) as f64);
                let colorful: f64 = if look.light { 0.045 } else { 0.06 };
                assert!(
                    middle.c > colorful.min(0.75 * row.c / row.l * middle.l),
                    "{at}: the row's {row:?}"
                );
                assert!(
                    hue_turn(row.h, middle.h).abs() < 45.0,
                    "{at}: the row's {row:?}"
                );
                hues.push(middle.h);
            }
            // The hue goes one way along the fan, as the row does.
            if hues.len() > 1 {
                let whole: f64 = look
                    .row
                    .windows(2)
                    .map(|pair| hue_turn(pair[0].h, pair[1].h))
                    .sum();
                for pair in hues.windows(2) {
                    let step = hue_turn(pair[0], pair[1]);
                    assert!(step * whole.signum() > -10.0, "{name}: {hues:?}");
                }
            }
        }
    }

    /// A glass's tint as a color: as bright as it goes.
    fn seen(tint: Linear) -> Oklch {
        let byte = |c: f32| (srgb(c) * 255.0).round() as u8;
        Oklch::from_rgb(Rgb(byte(tint[0]), byte(tint[1]), byte(tint[2])))
    }

    #[test]
    fn a_muted_palette_glows_muted_and_a_vivid_one_vivid() {
        let all = palettes();
        let look = |name: &str| {
            let (_, palette) = all.iter().find(|(n, _)| n == name).unwrap();
            Look::from_palette(palette).unwrap()
        };
        // Dark shades and greyish colors: the glass is no more colorful,
        // for its lightness, than they are.
        for muted in ["everforest", "gruvbox", "kanagawa", "miasma", "nord"] {
            let muted = look(muted);
            assert_eq!(muted.boost, 1.0, "{muted:?}");
            for i in 0..COUNT {
                let t = i as f64 / (COUNT - 1) as f64;
                let (own, glass) = (muted.along(t), seen(tint(&muted, t)));
                assert!(
                    // (Within what 8-bit rounding does to a pale color.)
                    glass.c / glass.l < own.c / own.l * 1.03 + 0.005,
                    "{muted:?} at {t}: {glass:?} from {own:?}"
                );
            }
        }
        // A light ground's glass, a gel its light pales, keeps its color.
        assert!(look("rose-pine").boost.is_infinite());
        // Everforest's sand, #dbbc7f, glows sand, not lemon.
        let sand = seen(tint(&look("everforest"), 0.0));
        assert!(sand.c < 0.11, "{sand:?}");
        // Light, clear colors keep the glow the screen's colors allow.
        for vivid in ["catppuccin", "tokyo-night", "adaptive"] {
            let vivid = look(vivid);
            assert!(vivid.boost > 2.0, "{vivid:?}");
            let glass = seen(tint(&vivid, 0.5));
            assert!(glass.c > 0.15, "{vivid:?}: {glass:?}");
        }
    }

    #[test]
    fn a_muted_palettes_glass_is_no_more_colorful_once_drawn() {
        let all = palettes();
        let look = |name: &str| {
            let (_, palette) = all.iter().find(|(n, _)| n == name).unwrap();
            Look::from_palette(palette).unwrap()
        };
        // Where glass of two colors overlaps, its far ends and its bevel:
        // each turned more colorful than its tint before the cap (Miasma's
        // sand over its moss was chartreuse).
        for name in ["everforest", "gruvbox", "kanagawa", "miasma", "nord"] {
            let muted = look(name);
            assert!(muted.cap.is_finite(), "{name}");
            let cap = f64::from(muted.cap);
            let worst = render(&muted, Frame::screen((320, 200)))
                .chunks(3)
                .map(|p| Oklch::from_rgb(Rgb(p[0], p[1], p[2])))
                // The ground and the light round the glass: the palette's
                // own dark, a little colored.
                .filter(|c| c.c > 0.03)
                .map(|c| c.c - cap * c.l)
                .fold(f64::MIN, f64::max);
            // (Within what 8-bit rounding and the dither do.)
            assert!(
                worst < 0.012,
                "{name}: {worst:.3} more colorful than its colors"
            );
        }
        for name in ["catppuccin", "tokyo-night", "rose-pine"] {
            assert!(look(name).cap.is_infinite(), "{name}");
        }
    }

    /// The fan's box on a screen `frame` frames: its left, top, right and
    /// bottom, in pixels.
    fn fan_box(frame: Frame) -> [f32; 4] {
        let (w, h, unit) = (frame.size.0 as f32, frame.size.1 as f32, frame.full as f32);
        let mut found = [f32::MAX, f32::MAX, f32::MIN, f32::MIN];
        for (low, high, _, radius) in shape() {
            for end in [low, high] {
                found[0] = found[0].min(w / 2.0 + (end.0 - radius) * unit);
                found[1] = found[1].min(h / 2.0 + (end.1 - radius) * unit);
                found[2] = found[2].max(w / 2.0 + (end.0 + radius) * unit);
                found[3] = found[3].max(h / 2.0 + (end.1 + radius) * unit);
            }
        }
        found
    }

    #[test]
    fn the_fan_is_whole_under_the_bar_on_any_screen() {
        // 16:10, 16:9, 21:9 and wider, 4:3, and turned on its side.
        for size in [
            (3840, 2400),
            (2560, 1440),
            (1366, 768),
            (3440, 1440),
            (2560, 1080),
            (5120, 1440),
            (1600, 1200),
            (1200, 1920),
        ] {
            let frame = Frame::screen(size);
            let [left, top, right, bottom] = fan_box(frame);
            let unit = frame.full as f32;
            let (w, h) = (size.0 as f32, size.1 as f32);
            // The bar's 26 pixels at a scale of 1, then a margin.
            assert!(top >= 26.0 + 0.04 * unit, "{size:?}: top {top}");
            assert!(bottom <= h - 0.045 * unit, "{size:?}: bottom {bottom}");
            assert!(
                left >= 0.06 * w && right <= 0.94 * w,
                "{size:?}: {left}..{right}"
            );
        }
        // As the installed picture is shown, scaled to fill the screen, from
        // 4:3 to 21:9; smaller on a wider screen and on one turned.
        for (size, full) in [
            ((3840, 2400), 2400),
            ((2560, 1440), 1600),
            ((3440, 1440), 2150),
            ((2560, 1080), 1600),
            ((1600, 1200), 1200),
            ((5120, 1440), 2160),
        ] {
            assert_eq!(Frame::screen(size).full, full, "{size:?}");
        }
        assert!(Frame::screen((1200, 1920)).full < 1920);
        assert_eq!(Frame::screen(SHIPPED), Frame::SHIPPED);
        // Nothing is cut off at the sides of a portrait screen: its edges
        // stay ground.
        let look = look(NIGHT);
        let (w, h) = (150, 240);
        let pixels = render(&look, Frame::screen((w, h)));
        let ground = linear(look.ground);
        let most = (srgb(ground[0].max(ground[1]).max(ground[2])) * 255.0) as u8;
        for y in (1..h - 1).step_by(8) {
            for x in [0, w - 1] {
                let i = ((y * w + x) * 3) as usize;
                assert!(
                    pixels[i..i + 3].iter().all(|&c| c <= most + 12),
                    "({x},{y}) {:?}",
                    &pixels[i..i + 3]
                );
            }
        }
    }

    #[test]
    fn screens_side_by_side_each_see_the_fan_as_alone() {
        // One screen: its own size, framed for it.
        assert_eq!(
            Frame::screens(&[(2560, 1440)]),
            Some(Frame::screen((2560, 1440)))
        );
        // A P1 and an ultrawide: each crops the installed picture as it is.
        assert_eq!(
            Frame::screens(&[(3840, 2400), (3440, 1440)]),
            Some(Frame::SHIPPED)
        );
        // A 16:10 laptop and an ultrawide: drawn at the scale the ultrawide
        // needs, as tall as the laptop's view of it.
        assert_eq!(
            Frame::screens(&[(2560, 1600), (3440, 1440)]),
            Some(Frame {
                size: (3440, 2150),
                full: 2150
            })
        );
        // A screen wider than 21:9, framed smaller, and a 16:10 one.
        assert_eq!(
            Frame::screens(&[(5120, 1440), (2560, 1600)]),
            Some(Frame {
                size: (5120, 2160),
                full: 2160
            })
        );
        assert_eq!(Frame::screens(&[]), None);
    }

    #[test]
    fn a_copy_shows_the_fan_as_the_installed_picture_does() {
        // In light, 0 to 255: what a pixel gives, so that four averaged are
        // the light of the one pixel that covers them.
        let light = |v: u8| {
            let v = f32::from(v) / 255.0;
            255.0
                * if v <= 0.040_45 {
                    v / 12.92
                } else {
                    ((v + 0.055) / 1.055).powf(2.4)
                }
        };
        // The installed picture's shape at 960x600, shown on a screen 300
        // pixels tall or 480 wide: scaled by half to fill it (each four of
        // its pixels averaged), and cropped to the screen's middle.
        for colors in [NIGHT, DAY] {
            let look = look(colors);
            let installed = render(&look, Frame::screen((960, 600)));
            let half = |x: usize, y: usize, c: usize| {
                let at = |x: usize, y: usize| light(installed[(y * 960 + x) * 3 + c]);
                (at(2 * x, 2 * y)
                    + at(2 * x + 1, 2 * y)
                    + at(2 * x, 2 * y + 1)
                    + at(2 * x + 1, 2 * y + 1))
                    / 4.0
            };
            // 16:10, 16:9, 2.4:1, 4:3 and 1.47:1.
            for (w, h) in [(480, 300), (480, 270), (480, 200), (400, 300), (440, 300)] {
                let frame = Frame::screen((w, h));
                assert_eq!(frame.full, 300, "{w}x{h}");
                let copy = render(&look, frame);
                let (dx, dy) = ((480 - w as usize) / 2, (300 - h as usize) / 2);
                // Compared in blocks of 4 by 4, which even out the dither and
                // the anti-aliasing of the two sizes' edges.
                let mut worst: f32 = 0.0;
                for by in 0..h as usize / 4 {
                    for bx in 0..w as usize / 4 {
                        for c in 0..3 {
                            let (mut a, mut b) = (0.0, 0.0);
                            for y in by * 4..by * 4 + 4 {
                                for x in bx * 4..bx * 4 + 4 {
                                    a += light(copy[(y * w as usize + x) * 3 + c]);
                                    b += half(x + dx, y + dy, c);
                                }
                            }
                            worst = worst.max((a - b).abs() / 16.0);
                        }
                    }
                }
                // The two sizes' highlights and edges, drawn each at its own
                // pixels, differ by up to 10; a frame a third of a percent
                // off (a pixel's shift in 300) puts a block 15 off, 1% off
                // 40 or more.
                assert!(worst < 12.0, "{w}x{h}: a block off by {worst}");
            }
        }
    }

    /// The small pictures kept in tests/golden, named with `VERSION`.
    fn golden(kind: &str, (width, height): (u32, u32)) -> std::path::PathBuf {
        Path::new(env!("CARGO_MANIFEST_DIR"))
            .join("tests/golden")
            .join(format!("wallpaper-v{VERSION}-{kind}-{width}x{height}.ppm"))
    }

    /// How far two pictures are apart: their mean difference, and how many
    /// values are off by more than 1 (a last digit of the maths library's
    /// can turn a value's rounding, no more).
    fn apart(a: &[u8], b: &[u8]) -> (f64, usize) {
        let differences: Vec<u8> = a.iter().zip(b).map(|(a, b)| a.abs_diff(*b)).collect();
        let mean =
            differences.iter().map(|&d| f64::from(d)).sum::<f64>() / differences.len() as f64;
        (mean, differences.iter().filter(|&&d| d > 1).count())
    }

    /// A small picture of each kind against the one kept for this VERSION,
    /// all but equal. A change meant to change the picture raises VERSION
    /// (the copies drawn at a screen's size are drawn again for it), and
    /// `NOVA_BLESS=1 cargo test` then keeps the new ones. Blessing never
    /// writes over a golden of the same VERSION that differs: a picture
    /// changed without raising VERSION fails either way.
    #[test]
    fn a_small_picture_looks_as_it_did() {
        let size = (128, 80);
        let bless = std::env::var_os("NOVA_BLESS").is_some();
        // A muted palette's too (recheck134's nit 8), drawn held to its
        // own colors, which a vivid one's never is.
        let muted = look(NORD);
        assert!(muted.boost == 1.0 && muted.cap.is_finite(), "{muted:?}");
        assert!(look(NIGHT).cap.is_infinite() && look(DAY).cap.is_infinite());
        for (kind, colors) in [("dark", NIGHT), ("light", DAY), ("nord", NORD)] {
            let mut drawn = format!("P6\n{} {}\n255\n", size.0, size.1).into_bytes();
            drawn.extend(render(&look(colors), Frame::screen(size)));
            let file = golden(kind, size);
            let kept = fs::read(&file);
            if let Ok(kept) = &kept {
                assert_eq!(kept.len(), drawn.len(), "{kind}");
                let (mean, far) = apart(kept, &drawn);
                assert!(
                    mean < 0.02 && far == 0,
                    "{kind}: the picture has changed (mean difference {mean:.3}, {far} values \
                     off by more than 1); if that is meant, raise VERSION, then NOVA_BLESS=1 \
                     cargo test"
                );
            } else if bless {
                fs::create_dir_all(file.parent().unwrap()).unwrap();
                fs::write(&file, &drawn).unwrap();
            } else {
                panic!(
                    "{}: none kept for VERSION {VERSION} (NOVA_BLESS=1 cargo test keeps one)",
                    file.display()
                );
            }
        }
        // Only this VERSION's are kept; blessing removes those before it.
        let dir = golden("dark", size).parent().unwrap().to_path_buf();
        for entry in fs::read_dir(&dir).unwrap() {
            let name = entry.unwrap().file_name().into_string().unwrap();
            if name.starts_with("wallpaper-")
                && !name.starts_with(&format!("wallpaper-v{VERSION}-"))
            {
                if bless {
                    fs::remove_file(dir.join(&name)).unwrap();
                } else {
                    panic!("tests/golden/{name}: not of VERSION {VERSION} (NOVA_BLESS=1 cargo test removes it)");
                }
            }
        }
    }

    #[test]
    fn the_same_colors_draw_the_same_picture() {
        let night = look(NIGHT);
        let frame = Frame::screen((160, 100));
        let picture = render(&night, frame);
        assert_eq!(picture.len(), 160 * 100 * 3);
        assert!(picture == render(&night, frame));
        assert_eq!(night.fingerprint(), look(NIGHT).fingerprint());
        // Other colors draw another, under another name.
        let other = look(&NIGHT.replace("#cba6f7", "#a6e3a1"));
        assert!(picture != render(&other, frame));
        assert_ne!(night.fingerprint(), other.fingerprint());
    }
}
