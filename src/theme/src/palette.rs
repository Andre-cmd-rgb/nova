//! A theme's colors.toml, plus every shade Nova derives from it.
//!
//! This is the one palette parser: templates, terminal escape sequences, GTK and
//! the greeter all resolve colors here, so they agree on every derived shade.

use std::collections::BTreeMap;
use std::fmt;
use std::fs;
use std::path::Path;

use crate::color::{apart, legible_lightness, Oklch};
use crate::error::{Context, Result};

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

/// The hues of the terminal's colors 1 to 6, in its order.
const HUES: [&str; 6] = ["red", "green", "yellow", "blue", "magenta", "cyan"];

/// WCAG's contrast for text.
const READS: f64 = 4.5;
/// How far apart two colors are, in OKLab, for the terminal's normal and
/// bright sides of a hue to be told apart, and how much lightness parts them.
const APART: f64 = 0.05;
const STEP: f64 = 0.07;

pub struct Palette {
    colors: BTreeMap<String, String>,
}

impl Palette {
    /// The palette in the colors.toml <path>; lines it cannot read are named
    /// and left out.
    pub fn load(path: &Path) -> Result<Palette> {
        let text = fs::read_to_string(path).context(path.display())?;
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

    /// The palette in another accent, moved as a theme's own is until it reads,
    /// and the focused window's border in it, whatever the theme has there.
    pub fn with_accent(mut self, accent: Rgb) -> Palette {
        self.colors.remove("hyprland_active_border");
        self.put("accent", accent);
        Palette::derive(self.colors)
    }

    /// The palette with every key it leaves out worked out from the others.
    /// What is text reads on the background, whatever the theme wrote: the
    /// foregrounds, muted, the accent, and the terminal's colors 1 to 15, each
    /// moved in lightness by the least it takes. The hues by name stay the
    /// theme's.
    fn derive(colors: BTreeMap<String, String>) -> Palette {
        let mut p = Palette { colors };
        let bg = p.rgb("background").unwrap_or(BLACK);
        let light = match p.get("mode") {
            Some("light") => true,
            Some("dark") => false,
            _ => bg.brightness() > 382,
        };
        p.set("mode", if light { "light" } else { "dark" });
        p.put("background", bg);
        let reads = |color: Rgb| legible_lightness(color, bg, READS);
        // Further from the background: brighter in the dark, deeper on paper.
        let stronger = |color: Rgb| {
            let c = Oklch::from_rgb(color);
            let l = if light { c.l - STEP } else { c.l + STEP };
            Oklch::new(l, c.c * 1.05, c.h).to_rgb()
        };

        let fg = reads(p.or("foreground", if light { BLACK } else { WHITE }));
        p.put("foreground", fg);
        let bright = reads(p.or("bright_foreground", fg));
        p.put("bright_foreground", bright);
        let soft = reads(p.or("light_foreground", fg.mix(bg, 0.2)));
        p.put("light_foreground", soft);
        let faint = p.keep("dark_foreground", fg.mix(bg, 0.4));
        let muted = reads(p.or("muted", faint));
        p.put("muted", muted);

        let selection = p.keep("selection", bg.mix(fg, 0.25));
        p.keep("selection_background", selection);
        p.keep("selection_foreground", bright);
        p.keep("cursor", bright);
        p.keep("dark_background", bg.mix(BLACK, 0.25));
        p.keep("darker_background", bg.mix(BLACK, 0.5));
        p.keep("lighter_background", bg.mix(fg, 0.15));

        // The sixteen: the background and its text, the hues, and between the
        // two halves muted, a terminal's quiet text.
        for (i, color) in [(0, bg), (7, soft), (8, muted), (15, bright)] {
            p.put(&format!("color{i}"), color);
        }
        for (i, name) in HUES.iter().enumerate() {
            let named = p.keep(name, fg);
            let normal = reads(named);
            let wanted = p.keep(&format!("bright_{name}"), stronger(named));
            let mut vivid = reads(wanted);
            if apart(vivid, normal) < APART {
                vivid = stronger(normal);
            }
            p.put(&format!("color{}", i + 1), normal);
            p.put(&format!("color{}", i + 9), vivid);
        }
        // Also on a row under the pointer, a shade nearer the text's color.
        let accent = p.or("accent", p.or("blue", fg));
        let row = bg.mix(fg, 0.08);
        p.put("accent", legible_lightness(accent, row, READS));
        let yellow = p.or("yellow", fg);
        let orange = p.keep("orange", yellow);
        p.keep("brown", orange.mix(BLACK, 0.5));
        for (alias, of) in [("purple", "magenta"), ("bright_purple", "bright_magenta")] {
            let color = p.or(of, fg);
            p.put(alias, color);
        }
        p
    }

    /// The color <key> has, or <default>.
    fn or(&self, key: &str, default: Rgb) -> Rgb {
        self.rgb(key).unwrap_or(default)
    }

    /// The color <key> has, or <default>, which it has from now on.
    fn keep(&mut self, key: &str, default: Rgb) -> Rgb {
        let color = self.or(key, default);
        self.put(key, color);
        color
    }

    fn put(&mut self, key: &str, color: Rgb) {
        self.set(key, &color.to_string());
    }

    fn set(&mut self, key: &str, value: &str) {
        self.colors.insert(key.to_owned(), value.to_owned());
    }
}

/// What a palette key holds. Values are pasted into Lua, CSS, JSON, TOML and
/// sed scripts, so each key takes one shape of value, and nothing those could
/// read as more, whoever wrote the palette.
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

/// A key a colors.toml may set. None ends as the forms a template asks a color
/// in do (`{{ background_strip }}`, template::lookup).
fn valid_key(key: &str) -> bool {
    !key.is_empty()
        && !["_strip", "_rgb", "_argb"]
            .iter()
            .any(|form| key.ends_with(form))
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
pub mod tests {
    use super::*;
    use crate::color::{contrast, hue_turn};
    use std::fs;
    use std::io::{self, Write};

    /// What every palette keeps to, the adaptive ones too (adaptive.rs): text
    /// reads on what it is drawn on. Its contrasts are a row of the tests' log,
    /// under what heading() writes there.
    pub fn check(name: &str, p: &Palette) {
        let color = |key: &str| p.rgb(key).unwrap_or_else(|| panic!("{name}: no {key}"));
        let pairs = pairs(p, &color);
        // Past print!, whose words a test that passes keeps to itself.
        write!(io::stdout(), "{name:17}").unwrap();
        for (_, got, _) in &pairs {
            write!(io::stdout(), "{got:13.2}").unwrap();
        }
        writeln!(io::stdout()).unwrap();
        for (what, got, least) in pairs {
            assert!(got >= least, "{name}: {what} is {got:.2}:1");
        }
        for accent in accents() {
            let p = Palette::from_text(&p.to_toml()).with_accent(accent);
            for (what, got, least) in self::pairs(&p, &|key: &str| p.rgb(key).unwrap()) {
                assert!(got >= least, "{name} in {accent}: {what} is {got:.2}:1");
            }
        }

        let sixteen: Vec<Rgb> = (0..16).map(|i| color(&format!("color{i}"))).collect();
        for (i, a) in sixteen.iter().enumerate() {
            for (j, b) in sixteen.iter().enumerate().skip(i + 1) {
                let far = apart(*a, *b);
                assert!(far >= 0.03, "{name}: colors {i} {a} and {j} {b}: {far:.3}");
            }
        }
    }

    /// What somebody may pick as the accent: Settings' own, and the hardest.
    fn accents() -> Vec<Rgb> {
        let settings = include_str!("../../shell/plugins/settings/Swatches.qml");
        let mut all: Vec<Rgb> = settings
            .split("value: \"")
            .filter_map(|rest| Rgb::parse(rest.get(..7)?))
            .collect();
        assert!(all.len() > 7);
        let hard = ["#000000", "#ffffff", "#ffff00", "#0000ff", "#808080"];
        all.extend(hard.iter().filter_map(|color| Rgb::parse(color)));
        all
    }

    pub fn heading() {
        let p = Palette::from_text("");
        write!(io::stdout(), "\n{:17}", "").unwrap();
        for (what, ..) in pairs(&p, &|key: &str| p.rgb(key).unwrap()) {
            write!(io::stdout(), "{what:>13}").unwrap();
        }
        writeln!(io::stdout()).unwrap();
    }

    /// The text on the screen: what it is, its contrast with what it is drawn
    /// on, and the least that may be (WCAG asks for 4.5).
    fn pairs(p: &Palette, color: &dyn Fn(&str) -> Rgb) -> Vec<(&'static str, f64, f64)> {
        let [bg, fg, muted, accent] = ["background", "foreground", "muted", "accent"].map(color);
        // The shell's row under the pointer, and the one chosen (Style.qml).
        let (hover, chosen) = (bg.mix(fg, 0.08), bg.mix(fg, 0.18));
        // A group's tabs: nearly solid, over the wallpaper that is worst.
        let lua = include_str!("../../../theme/templates/hyprland.lua.tpl");
        let lua = crate::template::render(lua, p);
        let after = |words: &str| {
            let digits = &lua[lua.find(words).unwrap() + words.len()..];
            let alpha = u8::from_str_radix(&digits[6..8], 16).unwrap_or(255);
            let color = Rgb::parse(&format!("#{}", &digits[..6])).unwrap();
            (color, f64::from(alpha) / 255.0)
        };
        let tab = |text: &str, fill: &str| {
            let ((text, _), (fill, alpha)) = (after(text), after(fill));
            let on = |wallpaper: Rgb| contrast(text, wallpaper.mix(fill, alpha));
            on(WHITE).min(on(BLACK))
        };
        let tab_text = tab("text_color = \"rgb(", " active = \"rgba(");
        let quiet_tab = tab("text_color_inactive = \"rgb(", " inactive = \"rgba(");
        let terminal = (1..16).map(|i| contrast(color(&format!("color{i}")), bg));
        let raised = color("lighter_background");
        // btop writes its numbers in its meters' colors.
        let btop = include_str!("../../../theme/templates/btop.theme.tpl");
        let btop = crate::template::render(btop, p);
        let meters = btop.lines().filter_map(|line| {
            let (key, value) = line.split_once("]=\"")?;
            let (_, part) = key.rsplit_once('_')?;
            let color = Rgb::parse(value.trim_end_matches('"'))?;
            let meter = matches!(part, "start" | "mid" | "end");
            meter.then(|| contrast(color, bg))
        });
        let selected = color("selection_background");
        let selected = contrast(color("selection_foreground"), selected);
        // A mark in the accent, where it has the least round it, and the text
        // on a button filled with it.
        let mark = contrast(accent, chosen).min(contrast(accent, raised));
        let on = crate::template::render("{{ on accent }}", p);
        let on = contrast(Rgb::parse(&on).unwrap(), accent);
        vec![
            ("text", contrast(fg, bg), 6.5),
            ("text/hover", contrast(fg, hover), 4.5),
            ("text/chosen", contrast(fg, chosen), 4.5),
            ("text/raised", contrast(fg, raised), 4.5),
            ("selected", selected, 4.5),
            ("accent", contrast(accent, bg), 4.5),
            ("accent/hover", contrast(accent, hover), 4.5),
            ("accent mark", mark, 3.0),
            ("on accent", on, 4.5),
            ("quiet", contrast(muted, bg), 4.5),
            // Beside the row's own text, which says what it is.
            ("quiet/hover", contrast(muted, hover), 3.5),
            ("tab", tab_text, 4.5),
            ("quiet tab", quiet_tab, 4.5),
            ("terminal", terminal.fold(21.0, f64::min), 4.5),
            ("btop", meters.fold(21.0, f64::min), 4.5),
        ]
    }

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
    /// `accent = "x/e #"` made icons.sed's `s/#62a0ea/x/e #/gI`,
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

    /// Every palette Nova installs: what is text reads on what it is drawn on,
    /// and no two of the terminal's sixteen look the same.
    #[test]
    fn every_palette_reads_and_has_sixteen_colors_to_tell_apart() {
        let dir = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../theme/palettes");
        let mut names: Vec<_> = fs::read_dir(&dir)
            .unwrap()
            .map(|e| e.unwrap().file_name().into_string().unwrap())
            .collect();
        names.sort();
        assert_eq!(names.len(), 12);
        heading();
        for name in &names {
            let text = fs::read_to_string(dir.join(name).join("colors.toml")).unwrap();
            let (written, skipped) = parse(&text);
            assert!(skipped.is_empty(), "{name}: {skipped:?}");
            check(name, &Palette::from_text(&text));
            // What a theme of Nova's writes as text reads as it is.
            let p = Palette::from_text(&text);
            for key in ["foreground", "light_foreground", "bright_foreground"] {
                if let Some(value) = written.get(key) {
                    assert_eq!(p.get(key), Some(value.as_str()), "{name}: {key}");
                }
            }
        }
    }

    #[test]
    fn a_palette_that_does_not_read_is_mended_and_its_hues_by_name_kept() {
        let text = "background = \"#2e3440\"\nforeground = \"#5a6270\"\nmuted = \"#4c566a\"\n\
            accent = \"#88c0d0\"\nred = \"#803038\"\ngreen = \"#a3be8c\"\nbright_green = \"#a3be8c\"\n\
            yellow = \"#ebcb8b\"\nblue = \"#81a1c1\"\nmagenta = \"#b48ead\"\ncyan = \"#50a0a0\"\n";
        let p = Palette::from_text(text);
        for i in 1..16 {
            let color = p.rgb(&format!("color{i}")).unwrap();
            assert!(contrast(color, p.rgb("background").unwrap()) >= 4.5, "{i}");
        }
        assert_eq!(p.get("red"), Some("#803038"));
        assert_ne!(p.get("color1"), p.get("red"));
        assert_ne!(p.get("color2"), p.get("color10"));
        // The hue is the theme's own: red is not turned to a grey or a pink.
        let (was, now) = (p.rgb("red").unwrap(), p.rgb("color1").unwrap());
        let turned = hue_turn(Oklch::from_rgb(was).h, Oklch::from_rgb(now).h);
        assert!(turned.abs() < 4.0, "{was} to {now}");
    }

    #[test]
    fn another_accent_keeps_its_hue_and_is_the_focused_windows_border() {
        let text = "background = \"#ffffff\"\nforeground = \"#121212\"\nred = \"#c02030\"\n\
            accent = \"#575757\"\nhyprland_active_border = \"#575757 #c02030 45deg\"\n";
        let yellow = Rgb::parse("#c88800").unwrap();
        let p = Palette::from_text(text).with_accent(yellow);
        let accent = p.rgb("accent").unwrap();
        assert_ne!(accent, yellow);
        let turned = hue_turn(Oklch::from_rgb(yellow).h, Oklch::from_rgb(accent).h);
        assert!(turned.abs() < 4.0, "{yellow} to {accent}");
        assert_eq!(p.get("hyprland_active_border"), None);
        // The rest is the theme's.
        let own = Palette::from_text(text);
        for (key, value) in p.iter().filter(|(key, _)| *key != "accent") {
            assert_eq!(own.get(key), Some(value), "{key}");
        }
    }

    /// The theme's folder has the palette with every key resolved; read again,
    /// it is the same palette.
    #[test]
    fn a_resolved_palette_reads_back_as_itself() {
        for text in [
            "background = \"#ffffff\"\n",
            "background = \"#1a1b26\"\nforeground = \"#c0caf5\"\nred = \"#602030\"\nmuted = \"#333333\"\n",
        ] {
            let resolved = Palette::from_text(text).to_toml();
            assert_eq!(Palette::from_text(&resolved).to_toml(), resolved);
        }
    }

    #[test]
    fn keeps_explicit_values_over_derived_ones() {
        let p =
            Palette::from_text("background = \"#ffffff\"\nmuted = \"#123456\"\nmode = \"light\"\n");
        assert_eq!(p.get("muted"), Some("#123456"));
        assert_eq!(p.get("mode"), Some("light"));
    }
}
