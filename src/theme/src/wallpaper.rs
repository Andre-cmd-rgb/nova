//! Nova's wallpapers, drawn for a palette. The design is Nova's own: a row of
//! upright capsules of thick glass, the row's colors going from one end to
//! the other, in three layouts (`Design`): five wide ones, each a step
//! higher to the right, lit from the upper right, a theme's own; seven
//! narrower ones in a gentle wave, lit from the upper left; and five apart,
//! seen from one end, the nearest the largest, lit from above.
//!
//! On a dark ground each capsule is lit from inside at its top: a small pale
//! crown, then its color, vivid, down to a little below its middle, and under
//! that dark, clear glass, near black, that lets what is behind it show
//! through and is lit only by its rim and by a few soft, colored caustics
//! along its inner foot. Its rim is a crisp line in its own hue, white-hot
//! where it faces the light outside, and on that side the slab's thickness
//! shows as a lit side wall. A faint, tight halo leaves the glass. Where two
//! overlap, the one in front has its rim and glow over the one behind. On a
//! light theme the ground shows through the tinted glass instead, its rims
//! kept, and each casts a soft shadow away from the light, with no glow.
//!
//! The row is sized and placed in the installed picture (3840x2400) so that
//! a screen from 4:3 to 21:9 that shows it scaled to fill the screen, as the
//! shell does, shows it whole and clear of the bar. A picture drawn for a
//! screen (`Frame`) frames the row as that screen shows the installed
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
//! none). Glass lit from inside is vivid: a palette of light, clear colors
//! (Catppuccin, Tokyo Night) glows as colorful as the screen allows, and a
//! muted one (Nord, Gruvbox, Everforest's sand) is lifted toward its own
//! accents, its hues kept, so that it neither washes out nor turns muddy,
//! and held, once drawn, to a little under twice its own colors' chroma for
//! their lightness (`Look::cap`). On a light ground the glass is a gel the
//! ground's light pales, and keeps its full color. Nova's themes are drawn
//! this way when the nova-wallpapers package is built (theme/wallpapers/
//! render), into /usr/share/nova/wallpapers/: the stepped row as
//! <theme>.jpg, the others as <theme>+wave.jpg and <theme>+depth.jpg
//! (`Design::name`); `nova-theme sharpen` draws the one in use again at the
//! screens' size where they need more pixels than that, or another shape
//! (sharp.rs).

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
pub const VERSION: u32 = 3;

/// The size the package draws: the ThinkPad P1's panel.
pub const SHIPPED: Size = (3840, 2400);

/// A picture's or a screen's size in pixels, width by height.
pub type Size = (u32, u32);

/// Which of Nova's three wallpapers a picture is: its row's layout and light
/// (wallpaper/row.rs).
#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum Design {
    /// Five, each a step higher to the right, lit from the upper right: a
    /// theme's own, `<theme>.jpg`.
    Stepped,
    /// Seven in a gentle wave, lit from the upper left: `<theme>+wave.jpg`.
    Wave,
    /// Five apart, seen from one end, lit from above: `<theme>+depth.jpg`.
    Depth,
}

/// What joins a theme's name and a design's word in a wallpaper's name: no
/// theme's name has it (`theme::slug`), so a theme named with a - or a .
/// is never taken for another's design.
pub const MARK: char = '+';

impl Design {
    pub const ALL: [Design; 3] = [Design::Stepped, Design::Wave, Design::Depth];

    /// Its word, as `nova-theme wallpaper --design` takes it and its
    /// picture's name has it after the `MARK` (the stepped one's none).
    pub fn word(self) -> &'static str {
        match self {
            Design::Stepped => "stepped",
            Design::Wave => "wave",
            Design::Depth => "depth",
        }
    }

    pub fn from_word(word: &str) -> Option<Design> {
        Design::ALL.into_iter().find(|d| d.word() == word)
    }

    /// Its picture's name for `theme`, without .jpg: the theme's own name
    /// for the stepped row, else `<theme>+<word>`.
    pub fn name(self, theme: &str) -> String {
        match self {
            Design::Stepped => theme.to_owned(),
            other => format!("{theme}{MARK}{}", other.word()),
        }
    }
}

/// The theme and the design a wallpaper's name (`Design::name`) says; None
/// for a name no design gives (an empty theme, an unknown word, or the
/// stepped row's word, whose name is the theme's alone).
pub fn named(name: &str) -> Option<(&str, Design)> {
    let (theme, design) = match name.split_once(MARK) {
        None => (name, Design::Stepped),
        Some((theme, word)) => (
            theme,
            Design::from_word(word).filter(|d| *d != Design::Stepped)?,
        ),
    };
    (!theme.is_empty()).then_some((theme, design))
}

/// What a picture shows of the design: its size, and the height in pixels of
/// the whole design (the installed picture's 2400 rows) at the scale it is
/// drawn at, which sets how large the row is.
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
    /// way has the row as large and in the same place, only sharper. On a
    /// screen wider than `WIDEST`, or too narrow for the widest row, the row
    /// is drawn smaller, whole.
    pub fn screen(size: Size) -> Frame {
        Frame {
            size,
            full: full(size).round() as u32,
        }
    }

    /// For screens that show the same picture, each scaled to fill it and
    /// cropped to its shape: drawn at the scale the largest of them needs,
    /// and as large as each needs at it, so that every screen shows the row as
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

    /// Whether `screen` shows the installed picture as a copy drawn for it
    /// alone would be: scaled to fill it and cropped, the row as large and
    /// where `screen` frames it (within a pixel of the design's height: the
    /// screen is neither wider than `WIDEST` nor narrower than the widest
    /// row), and scaled down or not at all, so that every pixel of the
    /// screen has one of the picture's or more. The shell scales it down
    /// smoothly, as sharp as a copy drawn at the screen's size.
    pub fn shows_installed(screen: Size) -> bool {
        let filled = filled(screen);
        filled <= f64::from(SHIPPED.1) && filled - full(screen) < 1.0
    }

    /// This frame, or where it has more than `most` pixels, the same view
    /// of the design drawn smaller, with as many as fit: every screen shows
    /// the row as large and where it was, scaled up a little.
    pub fn within(self, most: u64) -> Frame {
        let (width, height) = self.size;
        let pixels = u64::from(width) * u64::from(height);
        if pixels <= most {
            return self;
        }
        let k = (most as f64 / pixels as f64).sqrt();
        let less = |n: u32| ((f64::from(n) * k).floor() as u32).max(1);
        Frame {
            size: (less(width), less(height)),
            full: ((f64::from(self.full) * k).round() as u32).max(1),
        }
    }
}

/// The design's height in pixels on a screen `size` that shows the installed
/// picture scaled to fill it, as the shell does: as wide as the screen, or
/// as tall.
fn filled((width, height): Size) -> f64 {
    let aspect = f64::from(SHIPPED.0) / f64::from(SHIPPED.1);
    (f64::from(width) / aspect).max(f64::from(height))
}

/// The design's height in pixels for a screen `size` shows alone: the
/// installed picture's scaled to fill it (`filled`), less on a screen wider
/// than `WIDEST` and on one narrower than the widest row with its margin.
fn full((width, height): Size) -> f64 {
    let (w, h) = (f64::from(width), f64::from(height));
    let aspect = f64::from(SHIPPED.0) / f64::from(SHIPPED.1);
    let widest = h * f64::from(WIDEST) / aspect;
    let narrowest = w * f64::from(MOST_OF_WIDTH) / f64::from(widest_row());
    filled((width, height)).min(widest).min(narrowest)
}

/// What a palette's wallpaper is made of.
#[derive(Clone, Debug)]
pub struct Look {
    pub light: bool,
    ground: Oklch,
    row: Vec<Oklch>,
    /// How vivid the row is (`boost`): below `MOST_BOOST` a muted
    /// palette's, whose glass is lifted toward its colors and held to them
    /// (`cap`); none on a light ground.
    boost: f64,
    /// How colorful, for its lightness, a muted palette's own colors are:
    /// chroma over lightness, in OKLCH, as shown; its glass is held to
    /// `row::HELD` times it once drawn (`held`). No limit on a light ground,
    /// nor for a vivid palette.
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
        // pales it: it keeps its full color, as Nova's light palettes are
        // drawn. Glass lit from inside glows, and a muted palette's is held
        // to its own colors.
        let boost = if light {
            f64::INFINITY
        } else {
            boost(vividness(&row))
        };
        // Drawn, glass turns deeper toward its foot and at its rims, and two
        // colors seen one through the other multiply: each makes it more
        // colorful, for its lightness, than its tint. A muted palette's is
        // held to its own colors once drawn, the most colorful of them, as
        // far as `row::HELD` lets it go past them.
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

/// How vivid a palette is, as how much more colorful than its own colors,
/// for their lightness, its glass may be: a vivid palette's as colorful as
/// the screen allows, a muted one's (1) held to its own (`Look::cap`). Lit
/// from inside, every glass glows bright, and a muted palette's brown made
/// bright and as colorful as the screen allows would glow neon orange.
fn boost(vividness: f64) -> f64 {
    const MUTED: f64 = 0.7;
    const VIVID: f64 = 0.9;
    let x = ((vividness - MUTED) / (VIVID - MUTED)).clamp(0.0, 1.0);
    1.0 + (MOST_BOOST - 1.0) * x * x * (3.0 - 2.0 * x)
}

/// A vivid palette's boost: its glass as colorful as the screen allows.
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

// ---- the designs ------------------------------------------------------------
//
// In units of the design's height (the installed picture's), from its middle,
// x to the right and y down.

/// A point, in heights from the picture's middle.
type Point = (f32, f32);

/// The widest screen that shows the installed picture with the row whole, as
/// wide as 21:9 screens are (3440x1440 is 2.39:1, 2560x1080 2.37:1). Scaled
/// to fill it, the picture shows the middle 1.6/2.4 of its height, 2/3.
const WIDEST: f32 = 2.4;
/// The row takes at most this much of a narrow screen's width: on a 4:3
/// screen the installed picture shows it as it is.
const MOST_OF_WIDTH: f32 = 0.92;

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

/// The widest design's row, in heights, from the middle out on its wider
/// side and as much on the other: what a screen must show of the width.
fn widest_row() -> f32 {
    Design::ALL
        .iter()
        .map(|&design| row::width(design))
        .fold(0.0, f32::max)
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

/// The picture `frame` shows of `design`, as 8-bit RGB rows from the top
/// left.
pub fn render(look: &Look, frame: Frame, design: Design) -> Vec<u8> {
    row::render(look, frame, design)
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
/// made new in the open folder (never through a link planted there; one
/// left by an earlier process of this number goes first), and then renamed
/// in that folder over <name>, which replaces a link there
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
    // palette, whose glass is lifted and held to its own colors, as NIGHT's
    // and DAY's is not.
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

    #[test]
    fn a_wallpapers_name_says_its_theme_and_its_design() {
        assert_eq!(Design::Stepped.name("nord"), "nord");
        assert_eq!(
            Design::Wave.name("catppuccin-latte"),
            "catppuccin-latte+wave"
        );
        assert_eq!(Design::Depth.name("rose-pine"), "rose-pine+depth");
        for design in Design::ALL {
            for theme in ["nord", "catppuccin-latte", "a.b_c-d"] {
                assert_eq!(named(&design.name(theme)), Some((theme, design)));
            }
            assert_eq!(Design::from_word(design.word()), Some(design));
        }
        // A name with the mark is a design's, or none (no theme's name has
        // it: theme.rs's tests).
        for none in ["nord+stepped", "nord+waves", "+wave", "", "nord+wave+depth"] {
            assert_eq!(named(none), None, "{none}");
        }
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
    fn every_theme_lays_its_colors_along_each_row() {
        let all = palettes();
        assert_eq!(all.len(), 12, "Nova's twelve palettes");
        let size = (480, 300);
        for design in Design::ALL {
            let layout = row::layout(design);
            for (name, palette) in &all {
                let look = Look::from_palette(palette).unwrap();
                let pixels = render(&look, Frame::screen(size), design);
                let ground = color_at(&pixels, size, (-0.72, -0.45));
                if look.light {
                    assert!(ground.l > 0.85, "{name}: ground {ground:?}");
                } else {
                    assert!(ground.l < 0.16, "{name}: ground {ground:?}");
                }
                let grey = look.row.iter().all(|c| c.c < GREY);
                let mut hues = Vec::new();
                for (i, c) in row::caps(&layout).iter().enumerate() {
                    // Down the middle, a little off it away from the side
                    // wall: the crown, the band and the clear glass under
                    // it, above the caustics.
                    let x = c.x - 0.3 * c.radius * layout.wall.0.signum();
                    let at = |v: f32| color_at(&pixels, size, (x, c.y0 + v * c.tall));
                    let (top, band, under) = (at(0.1), at(0.4), at(0.7));
                    let at = format!("{design:?}, {name}, capsule {i}: {top:?} {band:?} {under:?}");
                    assert!(top.l > band.l && band.l > under.l, "{at}");
                    if look.light {
                        // Glass the ground shows through: never an opaque fill.
                        assert!(band.l > 0.4 && under.l > 0.3, "{at}");
                    } else {
                        // Pale at the top, near black and clear under the
                        // band.
                        assert!(top.l > 0.7 && under.l < 0.3, "{at}");
                    }
                    if grey {
                        // White's is clear, smoked glass, with no color of
                        // its own.
                        for c in [top, band, under] {
                            assert!(c.c < 0.03, "{at}");
                        }
                        continue;
                    }
                    // Vivid in the band, the row's color at its place.
                    let row = look.along(f64::from(c.t + layout.hue_span * (0.4 - 0.5)));
                    assert!(band.c > 0.07, "{at}: the row's {row:?}");
                    assert!(
                        hue_turn(row.h, band.h).abs() < 45.0,
                        "{at}: the row's {row:?}"
                    );
                    hues.push(band.h);
                }
                // The row's colors left to right, not the other way: each
                // end's capsule nearer its own end's color than the other's.
                let (first, last) = (look.along(0.0).h, look.along(1.0).h);
                if let (Some(&left), Some(&right)) = (hues.first(), hues.last()) {
                    if hue_turn(first, last).abs() > 60.0 {
                        assert!(
                            hue_turn(first, left).abs() < hue_turn(last, left).abs()
                                && hue_turn(last, right).abs() < hue_turn(first, right).abs(),
                            "{design:?}, {name}: {hues:?}"
                        );
                    }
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
    fn a_muted_palettes_glass_is_lifted_in_its_own_hues_and_a_vivid_ones_vivid() {
        let all = palettes();
        let look = |name: &str| {
            let (_, palette) = all.iter().find(|(n, _)| n == name).unwrap();
            Look::from_palette(palette).unwrap()
        };
        // Dark shades and greyish colors: the glass is more colorful, for
        // its lightness, than they are, so that it neither washes out nor
        // turns muddy, and keeps their hues.
        for muted in ["everforest", "gruvbox", "kanagawa", "miasma", "nord"] {
            let muted = look(muted);
            assert_eq!(muted.boost, 1.0, "{muted:?}");
            for i in 0..=8 {
                let t = f64::from(i) / 8.0;
                let (own, glass) = (muted.along(t), seen(row::vivid(&muted, t)));
                assert!(
                    glass.c / glass.l > own.c / own.l,
                    "{muted:?} at {t}: {glass:?} from {own:?}"
                );
                assert!(
                    hue_turn(own.h, glass.h).abs() < 12.0,
                    "{muted:?} at {t}: {glass:?} from {own:?}"
                );
            }
        }
        // A light ground's glass, a gel its light pales, keeps its color.
        assert!(look("rose-pine").boost.is_infinite());
        // Light, clear colors glow as colorful as the screen allows.
        for vivid in ["catppuccin", "tokyo-night", "adaptive"] {
            let vivid = look(vivid);
            assert!(vivid.boost > 2.0, "{vivid:?}");
            let glass = seen(row::vivid(&vivid, 0.5));
            assert!(glass.c > 0.15, "{vivid:?}: {glass:?}");
        }
    }

    #[test]
    fn a_muted_palettes_glass_is_held_once_drawn() {
        let all = palettes();
        let look = |name: &str| {
            let (_, palette) = all.iter().find(|(n, _)| n == name).unwrap();
            Look::from_palette(palette).unwrap()
        };
        // Where its glass turns deeper, at its rims and where two colors
        // overlap, each more colorful than its tint before the hold, but no
        // more than `row::HELD` times its own colors (Miasma's sand over its
        // moss would be chartreuse).
        for name in ["everforest", "gruvbox", "kanagawa", "miasma", "nord"] {
            let muted = look(name);
            assert!(muted.cap.is_finite(), "{name}");
            let cap = f64::from(muted.cap * row::HELD);
            for design in Design::ALL {
                let worst = render(&muted, Frame::screen((320, 200)), design)
                    .chunks(3)
                    .map(|p| Oklch::from_rgb(Rgb(p[0], p[1], p[2])))
                    // The ground and the light round the glass: the
                    // palette's own dark, a little colored; and the near
                    // black of the clear glass, where one step of the 8-bit
                    // dither is that much chroma (#010109).
                    .filter(|c| c.c > 0.03 && c.l > 0.12)
                    .map(|c| c.c - cap * c.l)
                    .fold(f64::MIN, f64::max);
                // (Within what 8-bit rounding and the dither do.)
                assert!(
                    worst < 0.012,
                    "{name}, {design:?}: {worst:.3} more colorful than it may be"
                );
            }
        }
        for name in ["catppuccin", "tokyo-night", "rose-pine"] {
            assert!(look(name).cap.is_infinite(), "{name}");
        }
    }

    /// The row's box on a screen `frame` frames: its left, top, right and
    /// bottom, in pixels.
    fn row_box(frame: Frame, design: Design) -> [f32; 4] {
        let (w, h, unit) = (frame.size.0 as f32, frame.size.1 as f32, frame.full as f32);
        let [left, top, right, bottom] = row::bounds(&row::layout(design));
        [
            w / 2.0 + left * unit,
            h / 2.0 + top * unit,
            w / 2.0 + right * unit,
            h / 2.0 + bottom * unit,
        ]
    }

    #[test]
    fn each_row_is_whole_under_the_bar_on_any_screen() {
        // 16:10, 16:9, 21:9 and wider, 4:3, and turned on its side.
        for design in Design::ALL {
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
                let [left, top, right, bottom] = row_box(frame, design);
                let unit = frame.full as f32;
                let (w, h) = (size.0 as f32, size.1 as f32);
                // The bar's 26 pixels at a scale of 1, then a margin.
                let at = format!("{design:?} on {size:?}");
                assert!(top >= 26.0 + 0.012 * unit, "{at}: top {top}");
                assert!(bottom <= h - 0.012 * unit, "{at}: bottom {bottom}");
                assert!(
                    left >= 0.035 * w && right <= 0.965 * w,
                    "{at}: {left}..{right}"
                );
            }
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
        let ground = linear(look.ground);
        let most = (srgb(ground[0].max(ground[1]).max(ground[2])) * 255.0) as u8;
        for design in Design::ALL {
            let pixels = render(&look, Frame::screen((w, h)), design);
            for y in (1..h - 1).step_by(8) {
                for x in [0, w - 1] {
                    let i = ((y * w + x) * 3) as usize;
                    assert!(
                        pixels[i..i + 3].iter().all(|&c| c <= most + 12),
                        "{design:?} ({x},{y}) {:?}",
                        &pixels[i..i + 3]
                    );
                }
            }
        }
    }

    #[test]
    fn screens_side_by_side_each_see_the_row_as_alone() {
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
    fn a_copy_shows_the_row_as_the_installed_picture_does() {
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
        for design in Design::ALL {
            for colors in [NIGHT, DAY] {
                let look = look(colors);
                let installed = render(&look, Frame::screen((960, 600)), design);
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
                    let copy = render(&look, frame, design);
                    let (dx, dy) = ((480 - w as usize) / 2, (300 - h as usize) / 2);
                    // Compared in blocks of 4 by 4, which even out the dither
                    // and the anti-aliasing of the two sizes' edges.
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
                    // The rims, white-hot where they face the light, go
                    // through the tone curve (`shoulder`) brighter where they
                    // are narrower, so the two sizes differ by up to 20 at a
                    // rim; a frame a pixel off, or a third of a percent too
                    // large (301 for 300), puts a block 50 off or more.
                    assert!(worst < 25.0, "{design:?} {w}x{h}: a block off by {worst}");
                }
            }
        }
    }

    /// The small pictures kept in tests/golden, named with `VERSION`.
    fn golden(design: Design, kind: &str, (width, height): (u32, u32)) -> std::path::PathBuf {
        Path::new(env!("CARGO_MANIFEST_DIR"))
            .join("tests/golden")
            .join(format!(
                "wallpaper-v{VERSION}-{}-{kind}-{width}x{height}.ppm",
                design.word()
            ))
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

    /// A small picture of each design and kind against the one kept for this
    /// VERSION, all but equal. A change meant to change the picture raises
    /// VERSION (the copies drawn at a screen's size are drawn again for it),
    /// and `NOVA_BLESS=1 cargo test` then keeps the new ones. Blessing never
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
        for design in Design::ALL {
            for (kind, colors) in [("dark", NIGHT), ("light", DAY), ("nord", NORD)] {
                let mut drawn = format!("P6\n{} {}\n255\n", size.0, size.1).into_bytes();
                drawn.extend(render(&look(colors), Frame::screen(size), design));
                let file = golden(design, kind, size);
                let kept = fs::read(&file);
                if let Ok(kept) = &kept {
                    assert_eq!(kept.len(), drawn.len(), "{design:?} {kind}");
                    let (mean, far) = apart(kept, &drawn);
                    assert!(
                        mean < 0.02 && far == 0,
                        "{design:?} {kind}: the picture has changed (mean difference {mean:.3}, \
                         {far} values off by more than 1); if that is meant, raise VERSION, then \
                         NOVA_BLESS=1 cargo test"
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
        }
        // Only this VERSION's are kept; blessing removes those before it.
        let dir = golden(Design::Stepped, "dark", size)
            .parent()
            .unwrap()
            .to_path_buf();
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
        let pictures: Vec<Vec<u8>> = Design::ALL
            .iter()
            .map(|&design| render(&night, frame, design))
            .collect();
        for (design, picture) in Design::ALL.iter().zip(&pictures) {
            assert_eq!(picture.len(), 160 * 100 * 3);
            assert!(*picture == render(&night, frame, *design), "{design:?}");
        }
        // Each design is a picture of its own.
        assert!(
            pictures[0] != pictures[1] && pictures[1] != pictures[2] && pictures[0] != pictures[2]
        );
        assert_eq!(night.fingerprint(), look(NIGHT).fingerprint());
        // Other colors draw another, under another name.
        let other = look(&NIGHT.replace("#cba6f7", "#a6e3a1"));
        assert!(pictures[0] != render(&other, frame, Design::Stepped));
        assert_ne!(night.fingerprint(), other.fingerprint());
    }
}
