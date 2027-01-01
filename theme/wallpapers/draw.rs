//! Nova's wallpapers, drawn in a theme's colours (theme/wallpapers/render
//! builds and runs this; it is no part of an installed Nova).
//!
//!   draw <design> <colors.toml> <width>x<height>  a picture, as a PPM on
//!                                                 standard output
//!   draw grain                                    a PPM from standard input,
//!                                                 with the grain alone
//!
//! A design is a function from a point to a colour. Points are in units of
//! the picture's height, from its middle, x to the right and y down, so that
//! a picture of any size and shape shows the same drawing. Light adds up in
//! linear sRGB; colours are chosen in OKLCH, where one step of lightness
//! looks the same in every hue.
//!
//! The colours are the palette's `wallpaper` line (palette keys or #rrggbb),
//! over its background: `Look::at(t, l)` is the one `t` of the way along that
//! line, at lightness `l`.

use std::collections::HashMap;
use std::f32::consts::{PI, TAU};
use std::io::{self, BufWriter, Read, Write};
use std::process::ExitCode;

/// Linear sRGB, each channel from 0 to 1, more where light adds up.
type Linear = [f32; 3];
type Painter<'a> = Box<dyn Fn(f32, f32) -> Linear + 'a>;
/// A design: its painter, for a look and a pixel's size in heights.
type Design = for<'a> fn(&'a Look, f32) -> Painter<'a>;

const DESIGNS: [(&str, Design); 5] = [
    ("folds", folds),
    ("horizon", horizon),
    ("rings", rings),
    ("reeds", reeds),
    ("ridges", ridges),
];

fn main() -> ExitCode {
    let args: Vec<String> = std::env::args().skip(1).collect();
    let args: Vec<&str> = args.iter().map(String::as_str).collect();
    match run(&args) {
        Ok(()) => ExitCode::SUCCESS,
        Err(why) => {
            eprintln!("draw: {why}");
            ExitCode::FAILURE
        }
    }
}

fn run(args: &[&str]) -> Result<(), String> {
    let (width, height, mut pixels) = match args {
        ["grain"] => read_ppm(io::stdin().lock())?,
        [name, colors, size] => {
            let (_, design) = DESIGNS
                .iter()
                .find(|(known, _)| known == name)
                .ok_or_else(|| format!("no design \"{name}\""))?;
            let text = std::fs::read_to_string(colors).map_err(|e| format!("{colors}: {e}"))?;
            let look = Look::new(&text).map_err(|e| format!("{colors}: {e}"))?;
            let (width, height) = size
                .split_once('x')
                .and_then(|(w, h)| Some((w.parse().ok()?, h.parse().ok()?)))
                .filter(|&(w, h): &(usize, usize)| w > 0 && h > 0)
                .ok_or_else(|| format!("\"{size}\" is no size, such as 3840x2400"))?;
            (width, height, draw(*design, &look, width, height))
        }
        _ => return Err("draw <design> <colors.toml> <width>x<height>, or draw grain".into()),
    };
    if std::env::var_os("DRAW_NO_GRAIN").is_none() {
        grain(&mut pixels, width);
    }
    let mut out = BufWriter::new(io::stdout().lock());
    write!(out, "P6\n{width} {height}\n255\n")
        .and_then(|()| out.write_all(&pixels))
        .and_then(|()| out.flush())
        .map_err(|e| e.to_string())
}

fn read_ppm(mut input: impl Read) -> Result<(usize, usize, Vec<u8>), String> {
    let mut all = Vec::new();
    input.read_to_end(&mut all).map_err(|e| e.to_string())?;
    let mut numbers = Vec::new();
    let mut at = 2;
    while numbers.len() < 3 {
        let end = at
            + 1
            + all
                .get(at + 1..)
                .unwrap_or_default()
                .iter()
                .take_while(|b| !b.is_ascii_whitespace())
                .count();
        let word = all
            .get(at + 1..end)
            .and_then(|w| std::str::from_utf8(w).ok());
        numbers.push(
            word.and_then(|w| w.parse::<usize>().ok())
                .ok_or("no PPM came in")?,
        );
        at = end;
    }
    let pixels = all.split_off(all.len().min(at + 1));
    if !all.starts_with(b"P6") || pixels.len() != numbers[0] * numbers[1] * 3 {
        return Err("no whole PPM came in".into());
    }
    Ok((numbers[0], numbers[1], pixels))
}

fn draw(design: Design, look: &Look, width: usize, height: usize) -> Vec<u8> {
    let unit = height as f32;
    let paint = design(look, 1.0 / unit);
    let quiet = std::env::var_os("DRAW_NO_NOISE").is_some();
    let mut out = Vec::with_capacity(width * height * 3);
    for row in 0..height {
        for column in 0..width {
            let x = (column as f32 + 0.5 - width as f32 / 2.0) / unit;
            let y = (row as f32 + 0.5 - height as f32 / 2.0) / unit;
            let color = paint(x, y).map(shoulder);
            for (channel, value) in color.into_iter().enumerate() {
                // Noise of one step either way, so that a long gradient's
                // steps do not show as bands.
                let (a, b) = if quiet {
                    (0.5, 0.5)
                } else {
                    (hash(column, row, channel), hash(column, row, channel + 3))
                };
                let shown = srgb(value) * 255.0 + a + b - 1.0;
                out.push(shown.round().clamp(0.0, 255.0) as u8);
            }
        }
    }
    out
}

/// What keeps bands out of the JPEG, which drops the noise above: in each of
/// its 8x8 blocks with no detail, the one wave that it keeps at quality 90
/// (two periods each way, one step high), up or down by chance. A whole
/// picture of it takes some 40 KB; the noise, kept, would take 600.
fn grain(pixels: &mut [u8], width: usize) {
    const SIDE: usize = 8;
    const WAVE: [i16; SIDE] = [1, 0, 0, -1, -1, 0, 0, 1];
    const FLAT: u8 = 8;
    let height = pixels.len() / 3 / width;
    for top in (0..height).step_by(SIDE) {
        for left in (0..width).step_by(SIDE) {
            let greens = (top..height.min(top + SIDE))
                .flat_map(|y| (left..width.min(left + SIDE)).map(move |x| (y * width + x) * 3 + 1));
            let (mut low, mut high) = (255, 0);
            for at in greens {
                low = pixels[at].min(low);
                high = pixels[at].max(high);
            }
            if high - low > FLAT {
                continue;
            }
            let sign = if hash(left, top, 9) < 0.5 { 1 } else { -1 };
            for y in top..height.min(top + SIDE) {
                for x in left..width.min(left + SIDE) {
                    let step = sign * WAVE[y - top] * WAVE[x - left];
                    for value in &mut pixels[(y * width + x) * 3..][..3] {
                        *value = (i16::from(*value) + step).clamp(0, 255) as u8;
                    }
                }
            }
        }
    }
}

// ---- colour -----------------------------------------------------------------

/// OKLCH, the hue in radians.
#[derive(Clone, Copy, Debug)]
struct Lch {
    l: f32,
    c: f32,
    h: f32,
}

impl Lch {
    fn from_hex(text: &str) -> Option<Lch> {
        let hex = text.strip_prefix('#').filter(|hex| hex.len() == 6)?;
        let value = u32::from_str_radix(hex, 16).ok()?;
        let [r, g, b] = [16, 8, 0].map(|shift| {
            let c = ((value >> shift) & 255) as f32 / 255.0;
            if c <= 0.040_45 {
                c / 12.92
            } else {
                ((c + 0.055) / 1.055).powf(2.4)
            }
        });
        let l = (0.412_221_47 * r + 0.536_332_54 * g + 0.051_445_99 * b).cbrt();
        let m = (0.211_903_5 * r + 0.680_699_5 * g + 0.107_396_96 * b).cbrt();
        let s = (0.088_302_46 * r + 0.281_718_84 * g + 0.629_978_7 * b).cbrt();
        let a = 1.977_998_5 * l - 2.428_592_2 * m + 0.450_593_7 * s;
        let b = 0.025_904_037 * l + 0.782_771_77 * m - 0.808_675_77 * s;
        Some(Lch {
            l: 0.210_454_26 * l + 0.793_617_8 * m - 0.004_072_047 * s,
            c: a.hypot(b),
            h: b.atan2(a),
        })
    }

    /// In linear sRGB, as it is: a channel may lie outside 0 to 1.
    fn unclipped(self) -> Linear {
        let (a, b) = (self.c * self.h.cos(), self.c * self.h.sin());
        let l = (self.l + 0.396_337_78 * a + 0.215_803_76 * b).powi(3);
        let m = (self.l - 0.105_561_346 * a - 0.063_854_17 * b).powi(3);
        let s = (self.l - 0.089_484_18 * a - 1.291_485_5 * b).powi(3);
        [
            4.076_741_7 * l - 3.307_711_6 * m + 0.230_969_93 * s,
            -1.268_438 * l + 2.609_757_4 * m - 0.341_319_4 * s,
            -0.004_196_086_3 * l - 0.703_418_6 * m + 1.707_614_7 * s,
        ]
    }

    /// As a screen shows it, its chroma given up as far as that takes.
    fn shown(self) -> Linear {
        let fits = |c: f32| {
            let color = Lch { c, ..self }.unclipped();
            color.iter().all(|v| (-1e-4..=1.0001).contains(v))
        };
        let (mut low, mut high) = (0.0, self.c);
        if fits(high) {
            low = high;
        } else {
            for _ in 0..14 {
                let middle = (low + high) / 2.0;
                if fits(middle) {
                    low = middle;
                } else {
                    high = middle;
                }
            }
        }
        Lch { c: low, ..self }
            .unclipped()
            .map(|v| v.clamp(0.0, 1.0))
    }

    /// The same colour at another lightness, its chroma with it.
    fn lit(self, l: f32) -> Lch {
        let share = if l < self.l {
            l / self.l.max(0.01)
        } else {
            (1.0 - l) / (1.0 - self.l).max(0.01)
        };
        Lch {
            l,
            c: self.c * share.clamp(0.0, 1.0).sqrt(),
            h: self.h,
        }
    }
}

/// What a palette's pictures are drawn in.
struct Look {
    light: bool,
    /// `at`, worked out beforehand: LEVELS lightnesses for each of LEVELS
    /// places along the line.
    tones: Vec<Linear>,
    /// `ground`, the same way.
    grounds: Vec<Linear>,
}

const LEVELS: usize = 256;

impl Look {
    fn new(colors: &str) -> Result<Look, String> {
        let palette: HashMap<&str, &str> = colors
            .lines()
            .filter_map(|line| {
                let (key, rest) = line.split_once('=')?;
                let value = rest.trim().strip_prefix('"')?.split('"').next()?;
                Some((key.trim(), value))
            })
            .collect();
        let color = |word: &str| Lch::from_hex(palette.get(word).unwrap_or(&word));
        let line = palette
            .get("wallpaper")
            .unwrap_or(&"cyan blue accent magenta");
        let mut row: Vec<Lch> = Vec::new();
        for word in line.split_whitespace() {
            row.push(color(word).ok_or_else(|| format!("wallpaper: \"{word}\" is no colour"))?);
        }
        let background = color("background").ok_or("no background")?;
        if row.is_empty() {
            return Err("wallpaper: no colour".into());
        }
        let level = |i: usize| i as f32 / (LEVELS - 1) as f32;
        let tones = (0..LEVELS * LEVELS)
            .map(|i| {
                along(&row, level(i / LEVELS))
                    .lit(level(i % LEVELS))
                    .shown()
            })
            .collect();
        let grounds = (0..LEVELS)
            .map(|i| background.lit(level(i)).shown())
            .collect();
        Ok(Look {
            light: palette.get("mode") == Some(&"light"),
            tones,
            grounds,
        })
    }

    /// The colour `t` of the way along the line, at lightness `l`.
    fn at(&self, t: f32, l: f32) -> Linear {
        let (i, t) = place(t);
        let (j, l) = place(l);
        let row = |i: usize| {
            mix(
                self.tones[i * LEVELS + j],
                self.tones[i * LEVELS + j + 1],
                l,
            )
        };
        mix(row(i), row(i + 1), t)
    }

    /// The background's colour at lightness `l`.
    fn ground(&self, l: f32) -> Linear {
        let (j, l) = place(l);
        mix(self.grounds[j], self.grounds[j + 1], l)
    }
}

/// Where `v`, from 0 to 1, is among LEVELS: the level under it, and how far
/// on to the next.
fn place(v: f32) -> (usize, f32) {
    let at = v.clamp(0.0, 1.0) * (LEVELS - 1) as f32;
    let under = (at as usize).min(LEVELS - 2);
    (under, at - under as f32)
}

/// The colour `t` of the way along `row`, by way of the hues between.
fn along(row: &[Lch], t: f32) -> Lch {
    const GREY: f32 = 0.03;
    let at = t * (row.len() - 1) as f32;
    let i = (at as usize).min(row.len().saturating_sub(2));
    let (a, b) = (row[i], row[(i + 1).min(row.len() - 1)]);
    let f = at - i as f32;
    // A grey has no hue of its own: it takes the other's.
    let from = if a.c < GREY { b.h } else { a.h };
    let to = if b.c < GREY { from } else { b.h };
    let turn = (to - from + PI).rem_euclid(TAU) - PI;
    Lch {
        l: a.l + (b.l - a.l) * f,
        c: a.c + (b.c - a.c) * f,
        h: from + turn * f,
    }
}

fn mix(a: Linear, b: Linear, t: f32) -> Linear {
    [0, 1, 2].map(|i| a[i] + (b[i] - a[i]) * t)
}

/// `a` with `k` times `b` added.
fn plus(a: Linear, b: Linear, k: f32) -> Linear {
    [0, 1, 2].map(|i| a[i] + b[i] * k)
}

/// Light past white goes toward it gently, as a glow does.
fn shoulder(c: f32) -> f32 {
    const KNEE: f32 = 0.8;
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

// ---- shapes -----------------------------------------------------------------

/// From 0 to 1, by chance, the same each time.
fn hash(x: usize, y: usize, z: usize) -> f32 {
    let mut h = (x as u32).wrapping_mul(0x8da6_b343)
        ^ (y as u32).wrapping_mul(0xd816_3841)
        ^ (z as u32).wrapping_mul(0xcb1a_b31f);
    for k in [0x2c1b_3c6d, 0x297a_2d39] {
        h = (h ^ (h >> 15)).wrapping_mul(k);
    }
    ((h ^ (h >> 15)) >> 8) as f32 / (1u32 << 24) as f32
}

/// A smooth line through chance heights from 0 to 1, one at each whole x.
fn hills(x: f32, seed: usize) -> f32 {
    let cell = x.floor();
    let t = x - cell;
    let height = |i: f32| hash((i + 4096.0) as usize, seed, 5);
    let (a, b) = (height(cell), height(cell + 1.0));
    a + (b - a) * t * t * (3.0 - 2.0 * t)
}

fn smoothstep(from: f32, to: f32, x: f32) -> f32 {
    let t = ((x - from) / (to - from)).clamp(0.0, 1.0);
    t * t * (3.0 - 2.0 * t)
}

/// How much of a pixel a shape covers whose edge is `d` away, less than none
/// inside it.
fn cover(d: f32, pixel: f32) -> f32 {
    (0.5 - d / pixel).clamp(0.0, 1.0)
}

/// A line of light `width` wide at distance `d` from it: one finer than a
/// pixel is spread over it, as bright in all.
fn line(d: f32, width: f32, pixel: f32) -> f32 {
    let spread = (width * width + pixel * pixel / 6.0).sqrt();
    (width / spread) * (-0.5 * (d / spread).powi(2)).exp()
}

/// Light that falls off from `d` = 0 on, to a third at `reach`.
fn fall(d: f32, reach: f32) -> f32 {
    (-d.max(0.0) / reach).exp()
}

/// The light round a point, `r` away.
fn bell(r: f32, reach: f32) -> f32 {
    (-(r / reach).powi(2)).exp()
}

/// A rim's width.
const RIM: f32 = 0.0008;

// ---- the designs ------------------------------------------------------------

/// Sheets that lie over each other and run together, each with a lit crest
/// and in the shadow of the one in front.
fn folds(look: &Look, pixel: f32) -> Painter<'_> {
    const CRESTS: [f32; 7] = [-0.66, -0.47, -0.28, -0.07, 0.16, 0.43, 0.76];
    let (sin, cos) = 0.42f32.sin_cos();
    Box::new(move |x, y| {
        let (u, v) = (x * cos - y * sin, y * cos + x * sin);
        let middle = 0.11 * (2.4 * u + 0.5).sin() + 0.035 * (5.1 * u - 1.0).sin();
        let width = 0.62 + 0.3 * (1.7 * u - 0.7).sin();
        let crest = |i: usize| {
            let own = 0.035 * (2.2 * u + 1.9 * i as f32).sin();
            CRESTS.get(i).map_or(9.0, |c| middle + width * (c + own))
        };
        let far = x.hypot(y);
        let mut color = if look.light {
            look.ground(0.965 - 0.03 * far)
        } else {
            look.ground(0.17 - 0.06 * far)
        };
        // The shadow of the first sheet on the ground.
        let over = fall(crest(0) - v, 0.1);
        color = color.map(|c| c * (1.0 - if look.light { 0.1 } else { 0.5 } * over));
        for i in 0..CRESTS.len() {
            let depth = v - crest(i);
            let covered = cover(-depth, pixel);
            if covered <= 0.0 {
                break;
            }
            let next = crest(i + 1) - v;
            let across = depth / (depth + next.max(0.0)).max(0.01);
            let t = (i as f32 + 0.6 * across) / CRESTS.len() as f32 + 0.1 * u;
            let sheen = 0.72 + 0.28 * (2.6 * u + 1.3 * i as f32).sin();
            let lit = fall(depth, 0.24 * width) * sheen;
            let shadow = 0.7 * fall(next, 0.04) + 0.3 * fall(next, 0.14);
            let sheet = if look.light {
                look.at(t, (0.82 + 0.14 * lit) * (1.0 - 0.13 * shadow))
            } else {
                look.at(
                    t,
                    (0.27 + 0.5 * lit) * (1.0 - 0.55 * shadow) * (1.0 - 0.3 * far * far),
                )
            };
            color = mix(color, sheet, covered);
            let rim = line(depth - RIM, RIM, pixel) + 0.15 * line(depth - RIM, 6.0 * RIM, pixel);
            color = plus(
                color,
                look.at(t, 0.93),
                rim * if look.light { 0.5 } else { 0.55 * sheen },
            );
        }
        color
    })
}

/// A world's edge, and a star coming up behind it.
fn horizon(look: &Look, pixel: f32) -> Painter<'_> {
    const RADIUS: f32 = 1.75;
    const TOP: f32 = 0.17;
    /// Along the edge, from its top.
    const STAR: f32 = -0.24;
    let middle = (0.14, TOP + RADIUS);
    let star = (
        middle.0 + RADIUS * (STAR / RADIUS).sin(),
        middle.1 - RADIUS * (STAR / RADIUS).cos(),
    );
    Box::new(move |x, y| {
        let (dx, dy) = (x - middle.0, y - middle.1);
        let out = dx.hypot(dy) - RADIUS;
        let along = dx.atan2(-dy) * RADIUS - STAR;
        let (near, wide) = (bell(along, 0.5), bell(along, 1.15));
        let (sx, sy) = (x - star.0, y - star.1);
        let away = sx.hypot(sy);
        let sky = {
            let mut c;
            if look.light {
                c = look.ground(0.955 - 0.02 * x.hypot(y));
                c = mix(c, look.at(0.85, 0.87), 0.8 * fall(out, 0.4) * wide);
                c = mix(
                    c,
                    look.at(0.45, 0.88),
                    0.85 * fall(out, 0.12) * (0.3 * wide + 0.7 * near),
                );
                c = plus(c, [1.0; 3], 0.5 * fall(away, 0.12));
            } else {
                c = look.ground(0.1);
                c = plus(c, look.at(1.0, 0.55), 0.24 * fall(out, 0.34) * wide);
                c = plus(
                    c,
                    look.at(0.6, 0.62),
                    0.42 * fall(out, 0.11) * (0.25 * wide + 0.75 * near),
                );
                c = plus(
                    c,
                    look.at(0.25, 0.75),
                    0.6 * fall(out, 0.032) * (0.2 * wide + 0.8 * near),
                );
                c = plus(
                    c,
                    look.at(0.0, 0.92),
                    1.1 * fall(out, 0.006) * (0.15 * wide + 0.85 * near),
                );
                // A few stars, where the sky is dark.
                let cell = 0.034;
                let (i, j) = ((x / cell + 999.0).floor(), (y / cell + 999.0).floor());
                let chance = |k| hash(i as usize, j as usize, k);
                if chance(11) < 0.3 {
                    let at = |c: f32, n: f32, k| (n - 999.0 + 0.2 + 0.6 * chance(k)) * cell - c;
                    let d = at(x, i, 12).hypot(at(y, j, 13));
                    let size = 0.0004 + 0.0005 * chance(14).powi(3);
                    let dim = 1.0 - smoothstep(0.02, 0.3, fall(out, 0.11) * wide);
                    let bright = (0.1 + 0.9 * chance(15).powi(4)) * dim;
                    c = plus(
                        c,
                        look.at(chance(16), 0.92),
                        bright * 1.6 * line(d, size, pixel),
                    );
                }
            }
            c
        };
        let world = if look.light {
            let deep = smoothstep(0.0, 0.6, -out);
            let c = look.at(0.1 + 0.45 * deep, 0.91 - 0.08 * deep);
            plus(c, [1.0; 3], 0.3 * fall(-out, 0.03) * near)
        } else {
            let mut c = look.ground(0.075);
            c = plus(c, look.at(0.5, 0.55), 0.1 * fall(-out, 0.2) * wide);
            c = plus(c, look.at(0.2, 0.7), 0.3 * fall(-out, 0.03) * near);
            c = plus(c, look.at(0.0, 0.9), 0.5 * fall(-out, 0.005) * near);
            c
        };
        let inside = cover(out, pixel);
        let mut color = mix(sky, world, inside);
        // The star, half behind the edge, and its light over all.
        let shown = 0.35 + 0.65 * smoothstep(-0.004, 0.006, out);
        let halo = 0.5 * fall(away, 0.028) + 0.1 * fall(away, 0.13);
        let core = 2.2 * bell(away, 0.013) * shown + halo * (1.0 - 0.75 * inside);
        // Its streak lies along the edge there.
        let (sin, cos) = (STAR / RADIUS).sin_cos();
        let (a, b) = (sx * cos + sy * sin, sy * cos - sx * sin);
        let streak = 0.5 * fall(a.abs(), 0.16) * (bell(b, 0.0016) + 0.25 * bell(b, 0.006));
        color = plus(color, mix(look.at(0.0, 0.95), [1.0; 3], 0.5), core + streak);
        color
    })
}

/// Discs stacked round one point, each with a sheen of its own, as light on
/// turned metal.
fn rings(look: &Look, pixel: f32) -> Painter<'_> {
    const MIDDLE: (f32, f32) = (0.47, 0.3);
    /// Toward the light.
    const LIGHT: f32 = -2.2;
    let radius = |k: usize| 0.09 + 0.108 * k as f32 + 0.0058 * (k * k) as f32;
    Box::new(move |x, y| {
        let (dx, dy) = (x - MIDDLE.0, y - MIDDLE.1);
        let r = dx.hypot(dy);
        let angle = dy.atan2(dx);
        let disc = |k: usize| {
            let t = 1.0 - k as f32 / 9.5;
            let turned = (angle - LIGHT - 0.42 + 0.23 * k as f32).cos();
            // The one in the middle is domed: a sheen round a point is a star.
            let sheen = if k == 0 {
                0.35 + 0.4 * (dx * LIGHT.cos() + dy * LIGHT.sin()) / radius(0)
            } else {
                (turned * turned).powi(2)
            };
            let far = 1.0 - 0.055 * k as f32;
            let mut shade = 0.0;
            if k > 0 {
                let (ox, oy) = (dx + 0.02 * LIGHT.cos(), dy + 0.02 * LIGHT.sin());
                let d = ox.hypot(oy) - radius(k - 1);
                shade = 0.65 * fall(d, 0.025) + 0.35 * fall(d, 0.09);
            }
            let body = if look.light {
                look.at(t, (0.84 + 0.12 * sheen) * (1.0 - 0.13 * shade))
            } else {
                look.at(t, (0.2 + 0.47 * sheen * far) * (1.0 - 0.6 * shade))
            };
            let facing = (angle - LIGHT).cos().max(0.0).powi(2);
            let edge = line(radius(k) - r - RIM, RIM, pixel);
            let rim = if look.light { 0.5 } else { 0.08 + 0.72 * facing };
            plus(body, look.at(t, 0.94), edge * rim)
        };
        let mut front = 0;
        while r > radius(front) + pixel {
            front += 1;
        }
        mix(
            disc(front + 1),
            disc(front),
            cover(r - radius(front), pixel),
        )
    })
}

/// A lamp of the theme's colours behind reeded glass.
fn reeds(look: &Look, pixel: f32) -> Painter<'_> {
    const REED: f32 = 1.6 / 26.0;
    let behind = move |x: f32, y: f32| {
        let lamp = (x - 0.02).hypot(y - 0.02) - 0.29;
        let t = 0.5 + 1.25 * y + 0.3 * x;
        let other = bell((x + 0.66).hypot(y - 0.34), 0.34);
        let third = bell((x - 0.68).hypot(y + 0.36), 0.3);
        if look.light {
            let mut c = look.ground(0.955);
            c = mix(c, look.at(0.9, 0.86), 0.6 * other);
            c = mix(c, look.at(0.1, 0.86), 0.6 * third);
            c = mix(c, look.at(t, 0.86), 0.6 * fall(lamp, 0.12));
            mix(
                c,
                look.at(t, 0.8 - 0.14 * y),
                smoothstep(0.006, -0.006, lamp),
            )
        } else {
            let mut c = look.ground(0.12);
            c = plus(c, look.at(0.95, 0.5), 0.3 * other);
            c = plus(c, look.at(0.05, 0.5), 0.25 * third);
            c = plus(
                c,
                look.at(t, 0.6),
                0.45 * fall(lamp, 0.07) + 0.16 * fall(lamp, 0.25),
            );
            mix(
                c,
                look.at(t, 0.72 - 0.35 * y),
                smoothstep(0.006, -0.006, lamp),
            )
        }
    };
    let glass = move |x: f32, y: f32| {
        let reed = (x / REED).round();
        let u = (x / REED - reed) * 2.0;
        let bent = u * (0.5 + 0.5 * u * u);
        let mut c = behind(reed * REED - 0.15 * bent, y + 0.012 * bent);
        let groove = smoothstep(0.8, 1.0, u.abs());
        let (dark, glint) = if look.light { (0.14, 0.3) } else { (0.5, 0.025) };
        c = c.map(|v| v * (1.0 - dark * groove) * (1.0 - 0.1 * u));
        // The light of the room on each reed's shoulder.
        let shoulder = bell(u + 0.66, 0.16) * (0.75 - y);
        c = plus(c, c, if look.light { 0.0 } else { 0.9 * shoulder });
        plus(c, look.ground(1.0 - 0.3 * dark), glint * shoulder)
    };
    Box::new(move |x, y| {
        let (a, b, c) = (
            glass(x - pixel / 3.0, y),
            glass(x, y),
            glass(x + pixel / 3.0, y),
        );
        [0, 1, 2].map(|i| (a[i] + b[i] + c[i]) / 3.0)
    })
}

/// Hills behind hills, mist between them, and a low sun.
fn ridges(look: &Look, pixel: f32) -> Painter<'_> {
    const COUNT: usize = 7;
    let crest = |k: usize, x: f32| {
        let near = k as f32 / (COUNT - 1) as f32;
        let x = x * (2.6 - 1.1 * near) + 7.3 * k as f32;
        let mut height = 0.0;
        for (octave, share) in [0.52, 0.26, 0.12, 0.06, 0.03].into_iter().enumerate() {
            height += share * hills(x * f32::powi(2.03, octave as i32), 31 * k + octave);
        }
        0.06 + 0.37 * near.powf(1.15) - (0.13 + 0.05 * near) * height
    };
    const SUN: (f32, f32) = (-0.27, -0.1);
    Box::new(move |x, y| {
        let high = smoothstep(0.12, -0.55, y);
        let away = (x - SUN.0).hypot(y - SUN.1);
        let mut color = if look.light {
            look.at(0.1 + 0.6 * high, 0.87 + 0.06 * high)
        } else {
            look.at(0.1 + 0.85 * high, 0.6 - 0.38 * high)
        };
        let sun = look.at(0.0, if look.light { 0.985 } else { 0.93 });
        color = if look.light {
            mix(color, sun, 0.6 * fall(away - 0.07, 0.09))
        } else {
            let glow = 0.5 * fall(away - 0.07, 0.06) + 0.16 * fall(away - 0.07, 0.26);
            plus(color, look.at(0.05, 0.8), glow)
        };
        color = mix(color, sun, cover(away - 0.07, pixel));
        for k in 0..COUNT {
            let top = crest(k, x);
            let slope = (crest(k, x + pixel) - top) / pixel;
            let depth = (y - top) / (1.0 + slope * slope).sqrt();
            let covered = cover(-depth, pixel);
            if covered <= 0.0 {
                continue;
            }
            let near = k as f32 / (COUNT - 1) as f32;
            let mist = (1.0 - fall(depth, 0.1)) * (1.0 - near);
            let t = 0.18 + 0.74 * near;
            let hill = if look.light {
                let l = 0.85 - 0.17 * near.powf(1.3) + 0.07 * mist;
                mix(look.at(t, l), look.ground(l), 0.3 * near)
            } else {
                look.at(t, 0.5 - 0.37 * near.powf(0.8) + 0.12 * mist)
            };
            let lit = 0.12 * line(depth, 2.0 * RIM, pixel) * bell(x - SUN.0, 0.7) * (1.0 - near);
            color = plus(mix(color, hill, covered), sun, lit);
        }
        color
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    const DARK: &str = "mode = \"dark\"\nbackground = \"#1e1e2e\" # base\ncyan = \"#94e2d5\"\n\
        blue = \"#89b4fa\"\naccent = \"#cba6f7\"\nmagenta = \"#f5c2e7\"\n";

    fn look(colors: &str) -> Look {
        Look::new(colors).unwrap()
    }

    /// A pixel's lightness, from 0 to 1, about as the eye has it.
    fn lightness(pixel: &[u8]) -> f32 {
        (0.3 * f32::from(pixel[0]) + 0.59 * f32::from(pixel[1]) + 0.11 * f32::from(pixel[2]))
            / 255.0
    }

    #[test]
    fn a_dark_theme_gets_dark_pictures_and_a_light_one_light() {
        let light = DARK.replace("dark", "light").replace("#1e1e2e", "#eff1f5");
        for (name, design) in DESIGNS {
            let mean = |colors: &str| {
                let all = draw(design, &look(colors), 192, 120);
                all.chunks(3).map(lightness).sum::<f32>() / (192.0 * 120.0)
            };
            let (night, day) = (mean(DARK), mean(&light));
            assert!(night < 0.5, "{name}: {night}");
            assert!(day > 0.7, "{name}: {day}");
        }
    }

    #[test]
    fn a_picture_shows_the_same_drawing_at_every_size() {
        for (name, design) in DESIGNS {
            let look = look(DARK);
            let (small, large) = (draw(design, &look, 96, 60), draw(design, &look, 768, 480));
            let mut apart = 0.0;
            for (i, pixel) in small.chunks(3).enumerate() {
                let (x, y) = (i % 96 * 8, i / 96 * 8);
                let block =
                    (0..64).map(|k| lightness(&large[((y + k / 8) * 768 + x + k % 8) * 3..]));
                apart += (lightness(pixel) - block.sum::<f32>() / 64.0).abs();
            }
            assert!(apart / 5760.0 < 0.02, "{name}: {}", apart / 5760.0);
        }
    }

    #[test]
    fn a_word_that_is_no_colour_is_an_error() {
        let typo = format!("{DARK}wallpaper = \"cyan bleu\"\n");
        assert!(Look::new(&typo).err().unwrap().contains("\"bleu\""));
        assert!(Look::new("mode = \"dark\"\n").is_err());
        assert!(Look::new(&format!("{DARK}wallpaper = \"#ff0000 blue\"\n")).is_ok());
    }

    #[test]
    fn grain_is_one_step_high_and_leaves_detail_alone() {
        let mut flat = vec![20u8; 16 * 16 * 3];
        grain(&mut flat, 16);
        assert!(flat.iter().all(|v| (19..=21).contains(v)) && flat.iter().any(|v| *v != 20));
        assert_eq!(
            flat.iter().map(|v| u32::from(*v)).sum::<u32>(),
            20 * 16 * 16 * 3
        );
        let mut edge: Vec<u8> = (0..16 * 16 * 3)
            .map(|i| if i / 3 % 8 < 4 { 20 } else { 200 })
            .collect();
        let before = edge.clone();
        grain(&mut edge, 16);
        assert_eq!(edge, before);
    }

    #[test]
    fn a_ppm_is_read_as_it_was_written() {
        let text = [b"P6\n2 1\n255\n".as_slice(), &[1, 2, 3, 10, 32, 6]].concat();
        assert_eq!(
            read_ppm(text.as_slice()).unwrap(),
            (2, 1, vec![1, 2, 3, 10, 32, 6])
        );
        for wrong in [
            b"".as_slice(),
            b"P6\n2 1\n255\n123",
            b"P5\n1 1\n255\n123",
            b"P6\nx",
        ] {
            assert!(read_ppm(wrong).is_err());
        }
    }
}
