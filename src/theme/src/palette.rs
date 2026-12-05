//! A theme's colors.toml, plus every shade Nova derives from it.
//!
//! This is the one palette parser: templates, terminal escape sequences, GTK and
//! the greeter all resolve colors here, so they agree on every derived shade.

use std::collections::BTreeMap;
use std::fmt;
use std::io::ErrorKind;
use std::path::Path;

use crate::color::legible_lightness;
use crate::error::{Context, Result};
use crate::fsutil;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Rgb(pub u8, pub u8, pub u8);

impl Rgb {
    /// Parses exactly `#rrggbb`, in either case.
    pub fn parse(s: &str) -> Option<Rgb> {
        let hex = s.strip_prefix('#')?;
        if hex.len() != 6 || !hex.bytes().all(|b| b.is_ascii_hexdigit()) {
            return None;
        }
        let channel = |i: usize| u8::from_str_radix(&hex[i..i + 2], 16).ok();
        Some(Rgb(channel(0)?, channel(2)?, channel(4)?))
    }

    /// Blends `self` toward `other` by `t` (0 keeps self, 1 gives other),
    /// rounding half up.
    pub fn mix(self, other: Rgb, t: f64) -> Rgb {
        let t = t.clamp(0.0, 1.0);
        let blend = |a: u8, b: u8| (f64::from(a) * (1.0 - t) + f64::from(b) * t + 0.5) as u8;
        Rgb(
            blend(self.0, other.0),
            blend(self.1, other.1),
            blend(self.2, other.2),
        )
    }

    /// `r,g,b` in decimal, for `rgba(r,g,b,a)` in templates.
    pub fn decimal(self) -> String {
        format!("{},{},{}", self.0, self.1, self.2)
    }

    fn brightness(self) -> u16 {
        u16::from(self.0) + u16::from(self.1) + u16::from(self.2)
    }
}

impl fmt::Display for Rgb {
    fn fmt(&self, f: &mut fmt::Formatter) -> fmt::Result {
        write!(f, "#{:02x}{:02x}{:02x}", self.0, self.1, self.2)
    }
}

/// A blend amount: a percentage (`30%`) or a fraction (`0.3`). A bare number
/// above 1 is read as a percentage.
pub fn parse_amount(s: &str) -> Option<f64> {
    let t = match s.strip_suffix('%') {
        Some(percent) => percent.parse::<f64>().ok()? / 100.0,
        None => {
            let value = s.parse::<f64>().ok()?;
            if value > 1.0 {
                value / 100.0
            } else {
                value
            }
        }
    };
    t.is_finite().then(|| t.clamp(0.0, 1.0))
}

const WHITE: Rgb = Rgb(0xff, 0xff, 0xff);
const BLACK: Rgb = Rgb(0, 0, 0);

/// Terminal palette order: 0-7 normal, 8-15 bright.
const ANSI: [&str; 16] = [
    "background",
    "red",
    "green",
    "yellow",
    "blue",
    "magenta",
    "cyan",
    "foreground",
    "muted",
    "bright_red",
    "bright_green",
    "bright_yellow",
    "bright_blue",
    "bright_magenta",
    "bright_cyan",
    "bright_foreground",
];

pub struct Palette {
    colors: BTreeMap<String, String>,
}

/// The most a colors.toml may hold: Nova's are some 2 KB.
const MOST: u64 = 64 << 10;

impl Palette {
    /// The palette in the colors.toml <path>, its links followed: a regular
    /// file of 64 KiB at most (fsutil::read_regular), so that a link a
    /// theme's colors.toml is, made to name a pipe as it is read, never
    /// holds `set` (and the theme's lock) or `list --colors` up.
    pub fn load(path: &Path) -> Result<Palette> {
        let text = fsutil::read_regular(path, MOST)
            .and_then(|bytes| {
                String::from_utf8(bytes)
                    .map_err(|_| std::io::Error::new(ErrorKind::InvalidData, "not UTF-8 text"))
            })
            .context(path.display())?;
        let (colors, skipped) = parse(&text);
        for key in skipped {
            eprintln!(
                "nova-theme: {}: skipping unsupported entry '{key}'",
                path.display()
            );
        }
        Ok(Palette::derive(colors))
    }

    pub fn get(&self, key: &str) -> Option<&str> {
        self.colors.get(key).map(String::as_str)
    }

    pub fn rgb(&self, key: &str) -> Option<Rgb> {
        self.get(key).and_then(Rgb::parse)
    }

    /// Every resolved key and value, sorted by key.
    pub fn iter(&self) -> impl Iterator<Item = (&str, &str)> {
        self.colors.iter().map(|(k, v)| (k.as_str(), v.as_str()))
    }

    /// Every key, resolved, as the lines of a colors.toml. Each value is of
    /// its key's shape (valid_value), so none holds a quote.
    pub fn to_toml(&self) -> String {
        self.iter()
            .map(|(k, v)| format!("{k} = \"{v}\"\n"))
            .collect()
    }

    /// A palette from the text of a colors.toml; what it cannot read is left
    /// out without a word.
    pub fn from_text(text: &str) -> Palette {
        Palette::derive(parse(text).0)
    }

    fn derive(colors: BTreeMap<String, String>) -> Palette {
        let mut p = Palette { colors };
        let bg = p.get("background").unwrap_or("#000000").to_owned();
        let fg = p.get("foreground").unwrap_or("#ffffff").to_owned();
        p.set("background", &bg);
        p.set("foreground", &fg);

        p.default("light_foreground", &fg);
        p.default("bright_foreground", &fg);
        p.default("dark_foreground", &mix(&fg, Rgb::parse(&bg), 0.4));
        p.default("muted", &p.value("dark_foreground"));
        let accent = p.get("blue").unwrap_or(&fg).to_owned();
        p.default("accent", &accent);
        p.default("selection", &mix(&bg, Rgb::parse(&fg), 0.25));
        p.default("selection_background", &p.value("selection"));
        p.default("selection_foreground", &p.value("bright_foreground"));
        p.set("cursor", &p.value("bright_foreground"));
        p.default("dark_background", &mix(&bg, Some(BLACK), 0.25));
        p.default("darker_background", &mix(&bg, Some(BLACK), 0.5));
        p.default("lighter_background", &mix(&bg, Rgb::parse(&fg), 0.15));

        for name in ["red", "yellow", "green", "cyan", "blue", "magenta"] {
            p.default(name, &fg);
            p.default(
                &format!("bright_{name}"),
                &mix(&p.value(name), Some(WHITE), 0.2),
            );
        }
        p.default("orange", &p.value("yellow"));
        p.default("brown", &mix(&p.value("orange"), Some(BLACK), 0.5));
        p.set("purple", &p.value("magenta"));
        p.set("bright_purple", &p.value("bright_magenta"));

        for (i, key) in ANSI.iter().enumerate() {
            p.set(&format!("color{i}"), &p.value(key));
        }
        // Color 8 is the terminal's quiet text: the prompt's status and how
        // long a command took, a program's greyed-out words. It is the
        // theme's muted where that reads at 4.5:1 on the background, and
        // else muted moved further from the background on the side it is
        // on, lighter on a dark one and darker on a light one, its hue kept.
        // 4.5:1, WCAG's for text, and not 3:1, because foot draws the
        // background at 85% over the blurred wallpaper: 3:1 on the solid
        // background was about 2.5:1 over a mid-grey one. Most themes' muted
        // is under 4.5:1. The theme's own muted stays as it is for the rest.
        if let (Some(muted), Some(on)) = (p.rgb("muted"), Rgb::parse(&bg)) {
            p.set("color8", &legible_lightness(muted, on, 4.5).to_string());
        }

        if !matches!(p.get("mode"), Some("light" | "dark")) {
            let light = Rgb::parse(&bg).is_some_and(|c| c.brightness() > 382);
            p.set("mode", if light { "light" } else { "dark" });
        }
        p
    }

    fn value(&self, key: &str) -> String {
        self.get(key).unwrap_or_default().to_owned()
    }

    fn set(&mut self, key: &str, value: &str) {
        self.colors.insert(key.to_owned(), value.to_owned());
    }

    fn default(&mut self, key: &str, value: &str) {
        self.colors
            .entry(key.to_owned())
            .or_insert_with(|| value.to_owned());
    }
}

/// `color` blended toward `toward`. Every color of a palette is `#rrggbb`
/// (valid_value); one that is not is left as it is.
fn mix(color: &str, toward: Option<Rgb>, t: f64) -> String {
    match (Rgb::parse(color), toward) {
        (Some(a), Some(b)) => a.mix(b, t).to_string(),
        _ => color.to_owned(),
    }
}

/// What a palette key holds. Values are pasted into Hyprland's Lua config,
/// CSS, JSON, TOML and a sed script (adwaita-folders.sed), so each key takes
/// one shape of value, and nothing a sink could read as more: a color is
/// `#rrggbb` and nothing else, whoever wrote the palette (a theme downloaded,
/// the adaptive theme's colors kept from a photo).
#[derive(Clone, Copy, Debug, PartialEq)]
enum Kind {
    /// `#rrggbb`: every key but the ones below.
    Color,
    /// `light` or `dark`.
    Mode,
    /// One word of letters and digits: `adaptive = "auto"`.
    Word,
    /// Palette keys and `#rrggbb` colors, a space between each: the colors
    /// Nova's wallpaper is drawn in.
    Names,
    /// Hyprland's window border: colors (`#rrggbb`, `#rrggbbaa`, `rgb()`,
    /// `rgba()`), palette keys and an angle (`45deg`), a space between each,
    /// and a color among them.
    Gradient,
}

fn kind(key: &str) -> Kind {
    match key {
        "mode" => Kind::Mode,
        "adaptive" => Kind::Word,
        "wallpaper" => Kind::Names,
        "hyprland_active_border" | "hyprland_inactive_border" => Kind::Gradient,
        _ => Kind::Color,
    }
}

fn valid_value(key: &str, value: &str) -> bool {
    let mut words = value.split(' ').filter(|w| !w.is_empty()).peekable();
    match kind(key) {
        Kind::Color => Rgb::parse(value).is_some(),
        Kind::Mode => matches!(value, "light" | "dark"),
        Kind::Word => !value.is_empty() && value.bytes().all(|b| b.is_ascii_alphanumeric()),
        Kind::Names => {
            words.peek().is_some() && words.all(|w| Rgb::parse(w).is_some() || is_name(w))
        }
        Kind::Gradient => {
            let words: Vec<&str> = words.collect();
            words
                .iter()
                .all(|w| gradient_color(w) || is_name(w) || angle(w).is_some())
                && words.iter().any(|w| angle(w).is_none())
        }
    }
}

/// A palette key as a value names one: `accent`, `bright_red`.
fn is_name(word: &str) -> bool {
    !word.is_empty()
        && word
            .bytes()
            .all(|b| b.is_ascii_lowercase() || b.is_ascii_digit() || b == b'_')
}

/// A color as a gradient may hold one: `#rrggbb`, `#rrggbbaa`,
/// `rgb(rrggbb)`, `rgba(rrggbbaa)`, `rgb(r,g,b)` or `rgba(r,g,b,a)`.
pub fn gradient_color(word: &str) -> bool {
    let hex = |d: &str, n: usize| d.len() == n && d.bytes().all(|b| b.is_ascii_hexdigit());
    if let Some(digits) = word.strip_prefix('#') {
        return hex(digits, 6) || hex(digits, 8);
    }
    let lower = word.to_ascii_lowercase();
    let (inner, channels) = match (lower.strip_prefix("rgba("), lower.strip_prefix("rgb(")) {
        (Some(inner), _) => (inner, 4),
        (_, Some(inner)) => (inner, 3),
        _ => return false,
    };
    let Some(inner) = inner.strip_suffix(')') else {
        return false;
    };
    if hex(inner, 2 * channels) {
        return true;
    }
    let parts: Vec<&str> = inner.split(',').collect();
    let channel = |p: &&str| (1..=3).contains(&p.len()) && p.bytes().all(|b| b.is_ascii_digit());
    parts.len() == channels
        && parts[..3].iter().all(channel)
        && parts.get(3).is_none_or(|a| is_number(a))
}

/// The number of degrees in a gradient's angle: `45deg`, `-12.5deg`.
pub fn angle(word: &str) -> Option<&str> {
    word.strip_suffix("deg").filter(|n| is_number(n))
}

/// `-?digits(.digits)?`
fn is_number(s: &str) -> bool {
    let s = s.strip_prefix('-').unwrap_or(s);
    let (int, frac) = match s.split_once('.') {
        Some((int, frac)) => (int, Some(frac)),
        None => (s, None),
    };
    let digits = |d: &str| !d.is_empty() && d.bytes().all(|b| b.is_ascii_digit());
    digits(int) && frac.is_none_or(digits)
}

/// A key a colors.toml may set. None ends in `_strip` or `_rgb`: a template
/// reads `{{ background_strip }}` as background's color without its `#`, and
/// `{{ background_rgb }}` as its `r,g,b` (template::lookup), and a key of
/// that name would be pasted there instead, a `#rrggbb` where Chrome's
/// color policy, foot and Hyprland take another shape.
fn valid_key(key: &str) -> bool {
    !key.is_empty()
        && !key.ends_with("_strip")
        && !key.ends_with("_rgb")
        && key
            .chars()
            .all(|c| c.is_ascii_alphanumeric() || c == '_' || c == '-')
}

/// Flat `key = "value"` lines. Blank lines, comments and table headers are
/// ignored; invalid entries are returned by key so the caller can warn.
fn parse(text: &str) -> (BTreeMap<String, String>, Vec<String>) {
    let mut colors = BTreeMap::new();
    let mut skipped = Vec::new();
    for line in text.lines() {
        let Some((key, value)) = line.split_once('=') else {
            continue;
        };
        let key = key.trim().trim_matches(|c| c == '"' || c == '\'');
        if key.starts_with('#') {
            continue;
        }
        // Quoted only when the value begins with a quote: a quote in the
        // comment after a bare value belongs to the comment.
        let value = match value.trim_start().strip_prefix(['"', '\'']) {
            Some(rest) => rest[..rest.find(['"', '\'']).unwrap_or(rest.len())].to_owned(),
            None => match value.split_whitespace().next() {
                // TOML wants it quoted, but a bare #rrggbb is a color, not a
                // comment.
                Some(word) if Rgb::parse(word).is_some() => word.to_owned(),
                // Something like a color that is not one (#rgb, #rrggbbaa):
                // dropping it silently would leave the theme half drawn.
                Some(word) if word.len() > 1 && word.starts_with('#') => {
                    skipped.push(key.to_owned());
                    continue;
                }
                _ => value
                    .split('#')
                    .next()
                    .unwrap_or_default()
                    .split_whitespace()
                    .collect(),
            },
        };
        // An empty value is no entry yet, and is left out without a word.
        if !valid_key(key) || !(value.is_empty() || valid_value(key, &value)) {
            skipped.push(key.to_owned());
        } else if !value.is_empty() {
            colors.insert(key.to_owned(), value);
        }
    }
    (colors, skipped)
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::fs;

    #[test]
    fn parses_quoted_bare_and_commented_values() {
        let (c, skipped) = parse(
            "# palette\nbackground = \"#1a1b26\"\n'accent'='#7aa2f7' # blue\nmode = light # set\n[section]\n",
        );
        assert_eq!(c["background"], "#1a1b26");
        assert_eq!(c["accent"], "#7aa2f7");
        assert_eq!(c["mode"], "light");
        assert!(skipped.is_empty());
    }

    #[test]
    fn a_quote_in_the_comment_after_a_bare_value_is_not_the_value() {
        let (c, skipped) =
            parse("mode = light # it's dark here\nbackground = #1a1b26 # \"night\"\n");
        assert_eq!(c["mode"], "light");
        assert_eq!(c["background"], "#1a1b26");
        assert!(skipped.is_empty());
    }

    #[test]
    fn takes_a_bare_hex_color_and_reports_a_broken_one() {
        let (c, skipped) = parse("background = #1a1b26 # night\nfoo = #fff\nbar = # nothing yet\n");
        assert_eq!(c["background"], "#1a1b26");
        assert!(!c.contains_key("foo") && !c.contains_key("bar"));
        assert_eq!(skipped, ["foo"]);
    }

    #[test]
    fn rejects_values_that_could_escape_a_template() {
        let (c, skipped) = parse("red = \"#ff0000\"\nevil = \"x\\\" }\"\nlua = \"a;b\"\n");
        assert_eq!(c.len(), 1);
        assert_eq!(skipped, ["evil", "lua"]);
    }

    /// Each key takes its own shape of value, and a color only `#rrggbb`:
    /// `accent = "x/e #"` made adwaita-folders.sed's `s/#62a0ea/x/e #/gI`,
    /// whose e flag runs a shell.
    #[test]
    fn each_key_takes_only_its_own_shape_of_value() {
        let good = [
            ("accent", "#62A0ea"),
            ("mode", "dark"),
            ("adaptive", "auto"),
            ("wallpaper", "cyan blue #112233 bright_red"),
            ("hyprland_active_border", "#cba6ff #12bff4 45deg"),
            (
                "hyprland_inactive_border",
                "rgba(11223344) accent rgb(1,2,3) -12.5deg",
            ),
            ("hyprland_active_border", "rgba(1,2,3,0.5)"),
        ];
        for (key, value) in good {
            assert!(valid_value(key, value), "{key} = {value:?}");
        }
        let bad = [
            ("accent", "x/e #"),
            ("accent", "#62a0ea/e"),
            ("accent", "#62a0ea #000000"),
            ("accent", "#62a0ea\\"),
            ("accent", "#62a0eaff"),
            ("accent", "rgb(1,2,3)"),
            ("accent", "blue"),
            ("some_new_key", "1 2"),
            ("mode", "auto"),
            ("adaptive", "a/b"),
            ("adaptive", "auto dark"),
            ("wallpaper", "cyan/x"),
            ("wallpaper", "#1234"),
            ("hyprland_active_border", "45deg"),
            ("hyprland_active_border", "x/e #"),
            ("hyprland_active_border", "#62a0ea\t45deg"),
            ("hyprland_active_border", "rgb(1, 2, 3)"),
            ("hyprland_active_border", "rgb(1,2)"),
            ("hyprland_active_border", "Accent"),
        ];
        for (key, value) in bad {
            assert!(!valid_value(key, value), "{key} = {value:?}");
        }
        let (c, skipped) = parse("accent = \"x/e #\"\nmode = \"dark\"\n");
        assert_eq!(skipped, ["accent"]);
        assert_eq!(c.get("mode").map(String::as_str), Some("dark"));
    }

    /// `background_strip` and `background_rgb` are what templates make of
    /// background; a palette that set them had its own pasted there.
    #[test]
    fn no_key_is_named_as_a_template_names_a_shade_of_another() {
        let (c, skipped) = parse(
            "background = \"#101010\"\nbackground_strip = \"#123456\"\naccent_rgb = \"#654321\"\n",
        );
        assert_eq!(skipped, ["background_strip", "accent_rgb"]);
        assert_eq!(c.len(), 1);
    }

    #[test]
    fn mixes_like_the_reference_awk() {
        let white = Rgb::parse("#ffffff").unwrap();
        let black = Rgb::parse("#000000").unwrap();
        assert_eq!(white.mix(black, 0.43).to_string(), "#919191");
        assert_eq!(black.mix(white, 0.5).to_string(), "#808080");
        assert_eq!(Rgb::parse("#FFFFFF"), Some(white));
        assert_eq!(Rgb::parse("#fff"), None);
    }

    #[test]
    fn reads_amounts_as_fraction_or_percent() {
        assert_eq!(parse_amount("30%"), Some(0.3));
        assert_eq!(parse_amount("0.3"), Some(0.3));
        assert_eq!(parse_amount("30"), Some(0.3));
        assert_eq!(parse_amount("150%"), Some(1.0));
        assert_eq!(parse_amount("x"), None);
    }

    #[test]
    fn derives_missing_shades_and_mode() {
        let p = Palette::from_text("background = \"#ffffff\"\nforeground = \"#000000\"\n");
        assert_eq!(p.get("mode"), Some("light"));
        assert_eq!(p.get("accent"), Some("#000000"));
        assert_eq!(p.get("dark_foreground"), Some("#666666"));
        assert_eq!(p.get("color0"), Some("#ffffff"));
        assert_eq!(p.get("color15"), Some("#000000"));
        assert_eq!(p.get("purple"), p.get("magenta"));
    }

    #[test]
    fn color_8_reads_at_4_5_to_1_in_every_theme_nova_ships_its_hue_kept() {
        use crate::color::{contrast, hue_turn, luminance, Oklch};
        let dir = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../theme/palettes");
        // Every theme Nova installs, as many as there are: a theme added
        // later is held to this too.
        let mut themes: Vec<String> = fs::read_dir(&dir)
            .unwrap()
            .map(|e| e.unwrap())
            .filter(|e| e.path().is_dir())
            .map(|e| e.file_name().to_string_lossy().into_owned())
            .collect();
        themes.sort();
        assert!(!themes.is_empty(), "no themes in {}", dir.display());
        for name in &themes {
            let text = fs::read_to_string(dir.join(name).join("colors.toml")).unwrap();
            let p = Palette::from_text(&text);
            let on = p.rgb("color0").unwrap();
            let (muted, eight) = (p.rgb("muted").unwrap(), p.rgb("color8").unwrap());
            let ratio = contrast(eight, on);
            assert!(
                ratio >= 4.5,
                "{name}: color 8 {eight} is {ratio:.2}:1 on {on}"
            );
            if contrast(muted, on) >= 4.5 {
                assert_eq!(
                    eight, muted,
                    "{name}: a muted that reads is color 8 as it is"
                );
            } else {
                assert!(ratio < 4.65, "{name}: {eight} went further than it had to");
                let (was, now) = (Oklch::from_rgb(muted), Oklch::from_rgb(eight));
                assert!(
                    was.c < 0.02 || hue_turn(was.h, now.h).abs() < 3.0,
                    "{name}: {muted} to {eight} turned its hue"
                );
                // Moved away from the background on muted's own side.
                assert_eq!(
                    luminance(eight) > luminance(muted),
                    luminance(muted) >= luminance(on),
                    "{name}: {muted} to {eight} crossed {on}"
                );
                // What the theme wrote as muted is muted still, for all
                // that is not the terminal.
                assert_eq!(
                    p.get("muted"),
                    parse(&text).0.get("muted").map(String::as_str),
                    "{name}: muted itself is kept"
                );
            }
        }
    }

    #[test]
    fn keeps_explicit_values_over_derived_ones() {
        let p =
            Palette::from_text("background = \"#000000\"\nmuted = \"#123456\"\nmode = \"light\"\n");
        assert_eq!(p.get("muted"), Some("#123456"));
        assert_eq!(p.get("mode"), Some("light"));
    }
}
