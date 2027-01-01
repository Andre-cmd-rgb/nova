//! The template language.
//!
//! A template is any file named `<name>.tpl`, in /usr/share/nova/templates or
//! ~/.config/nova/templates; it is rendered to `<name>` in the theme's folder.
//! What stands in double braces is replaced, the rest stays as it is.
//!
//! ```text
//! {{ accent }}                      a palette color, #rrggbb
//! {{ mix accent background 30% }}   accent, 30% of the way to background
//! {{ legible accent background 4.5 }}
//!                                   accent, or the nearest color to it that
//!                                   reads at 4.5:1 on background (WCAG)
//! {{ on accent }}                   the color of text on accent, 4.5:1
//! {{ alpha accent 80% }}            accent, 80% opaque: #rrggbbaa
//! {{ if_dark accent background }}   the first in a dark theme, the second in
//!                                   a light one: colors, or any two words
//! {{ mode }}                        dark or light
//! ```
//!
//! A color is a palette key, `#rrggbb`, or a function in parentheses:
//! `{{ alpha (on accent) 70% }}`. An amount is `30%` or `0.3`.
//!
//! The palette's keys, all there in every theme, derived where its colors.toml
//! leaves them out:
//!
//! ```text
//! background  dark_background  darker_background  lighter_background
//! foreground  light_foreground  dark_foreground  bright_foreground  muted
//! accent  selection  selection_background  selection_foreground  cursor
//! red  orange  yellow  green  cyan  blue  magenta  purple  brown
//! bright_red  bright_yellow  bright_green  bright_cyan  bright_blue
//! bright_magenta  bright_purple
//! color0 to color15                 the terminal's sixteen: text in any of
//!                                   1 to 15 reads on background
//! ```
//!
//! The end of a key's or a function's name says how the color is written:
//!
//! ```text
//! {{ accent }}        #7aa2f7       {{ alpha accent 80% }}        #7aa2f7cc
//! {{ accent_strip }}  7aa2f7        {{ alpha_strip accent 80% }}  7aa2f7cc
//! {{ accent_rgb }}    122,162,247   {{ alpha_rgb accent 80% }}    122,162,247,0.8
//! {{ accent_argb }}   #ff7aa2f7     {{ alpha_argb accent 80% }}   #cc7aa2f7 (Qt)
//! ```
//!
//! For borders, which may be a gradient (`"#cba6ff #12bff4 45deg"`), by the key
//! or else by the fallback:
//!
//! ```text
//! {{ hypr_gradient hyprland_active_border accent }}    for Hyprland's Lua
//! {{ shell_gradient hyprland_active_border accent }}   "c1 c2 45deg"
//! ```
//!
//! What does not resolve is left as written. A palette's value is never more
//! than its key may hold (palette::valid_value), so a downloaded theme puts
//! nothing but colors into a config file.

use crate::color::{contrast, legible};
use crate::palette::{self, parse_amount, Palette, Rgb};

pub fn render(text: &str, palette: &Palette) -> String {
    let mut out = String::with_capacity(text.len());
    let mut rest = text;
    while let Some(mut start) = rest.find("{{") {
        // In "{{{ key }}" the token starts at the last brace.
        while rest[start + 2..].starts_with('{') {
            start += 1;
        }
        let Some(len) = rest[start + 2..].find("}}") else {
            break;
        };
        let end = start + 2 + len + 2;
        out.push_str(&rest[..start]);
        let token = &rest[start..end];
        match expand(&token[2..token.len() - 2], palette) {
            Some(value) => out.push_str(&value),
            None => out.push_str(token),
        }
        rest = &rest[end..];
    }
    out.push_str(rest);
    out
}

/// A color on its way through functions, with its opacity where one is set.
#[derive(Clone, Copy)]
struct Color {
    rgb: Rgb,
    alpha: Option<f64>,
}

/// How a color is written: the end of the key's or function's name.
#[derive(Clone, Copy)]
enum Form {
    Hex,
    Strip,
    Decimal,
    Argb,
}

impl Form {
    /// The name without its ending, and the form it asks for.
    fn of(name: &str) -> (&str, Form) {
        for (end, form) in [
            ("_strip", Form::Strip),
            ("_argb", Form::Argb),
            ("_rgb", Form::Decimal),
        ] {
            if let Some(base) = name.strip_suffix(end) {
                return (base, form);
            }
        }
        (name, Form::Hex)
    }

    fn write(self, color: Color) -> String {
        let hex = color.rgb.to_string();
        let byte = |alpha: f64| format!("{:02x}", (alpha * 255.0).round() as u8);
        match (self, color.alpha) {
            (Form::Argb, alpha) => format!("#{}{}", byte(alpha.unwrap_or(1.0)), &hex[1..]),
            (Form::Hex, None) => hex,
            (Form::Hex, Some(a)) => format!("{hex}{}", byte(a)),
            (Form::Strip, None) => hex[1..].to_owned(),
            (Form::Strip, Some(a)) => format!("{}{}", &hex[1..], byte(a)),
            (Form::Decimal, None) => color.rgb.decimal(),
            // At most three decimals, without the zeros at the end.
            (Form::Decimal, Some(a)) => {
                format!("{},{}", color.rgb.decimal(), (a * 1000.0).round() / 1000.0)
            }
        }
    }
}

fn expand(inner: &str, p: &Palette) -> Option<String> {
    let spaced = inner.replace('(', " ( ").replace(')', " ) ");
    let words: Vec<&str> = spaced.split_whitespace().collect();
    match words[..] {
        [key] if p.get(key).is_some() => return p.get(key).map(str::to_owned),
        [function @ ("hypr_gradient" | "shell_gradient"), key, ref fallback @ ..]
            if fallback.len() <= 1 =>
        {
            return [Some(key), fallback.first().copied()]
                .into_iter()
                .flatten()
                .find_map(|spec| gradient(function, p.get(spec).unwrap_or(spec), p));
        }
        ["if_dark", dark, light] => {
            let word = if is_dark(p) { dark } else { light };
            return Some(expand(word, p).unwrap_or_else(|| word.to_owned()));
        }
        _ => {}
    }
    let (name, form) = Form::of(words.first()?);
    let mut rest = words[1..].iter().copied();
    let color = match rest.len() {
        0 => plain(name, p),
        _ => call(name, &mut rest, p),
    }?;
    rest.next().is_none().then(|| form.write(color))
}

fn is_dark(p: &Palette) -> bool {
    p.get("mode") != Some("light")
}

fn plain(word: &str, p: &Palette) -> Option<Color> {
    let rgb = p.rgb(word).or_else(|| Rgb::parse(word))?;
    Some(Color { rgb, alpha: None })
}

/// The next color of <words>: a key, `#rrggbb`, or a function in parentheses.
fn operand<'a>(words: &mut dyn Iterator<Item = &'a str>, p: &Palette) -> Option<Color> {
    match words.next()? {
        "(" => {
            let name = words.next()?;
            let color = call(name, words, p)?;
            (words.next()? == ")").then_some(color)
        }
        word => plain(word, p),
    }
}

fn call<'a>(name: &str, words: &mut dyn Iterator<Item = &'a str>, p: &Palette) -> Option<Color> {
    let mut next = || operand(words, p);
    let first = next()?;
    let solid = |rgb| Some(Color { rgb, alpha: None });
    match name {
        "on" => solid(text_on(first.rgb, p)),
        "alpha" => Some(Color {
            alpha: Some(parse_amount(words.next()?)?),
            ..first
        }),
        "mix" => {
            let toward = next()?;
            solid(first.rgb.mix(toward.rgb, parse_amount(words.next()?)?))
        }
        "legible" => {
            let on = next()?;
            let ratio = words.next()?.parse::<f64>().ok()?;
            (1.0..=21.0)
                .contains(&ratio)
                .then(|| solid(legible(first.rgb, on.rgb, ratio)))?
        }
        "if_dark" => {
            let light = next()?;
            Some(if is_dark(p) { first } else { light })
        }
        _ => None,
    }
}

/// The color of text on <surface>: the theme's own background or text color,
/// whichever stands out more, moved on toward white or black if neither reads.
fn text_on(surface: Rgb, p: &Palette) -> Rgb {
    let own = [p.rgb("background"), p.rgb("foreground")];
    let best = own
        .into_iter()
        .flatten()
        .max_by(|a, b| contrast(*a, surface).total_cmp(&contrast(*b, surface)))
        .unwrap_or(Rgb(255, 255, 255));
    legible(best, surface, 4.5)
}

/// Renders a gradient spec ("c1 c2 45deg", colors as keys or written out);
/// None when it names no color. A key that names no color (a gradient, the
/// wallpaper's list) is passed over, as is a word that is none.
fn gradient(function: &str, spec: &str, p: &Palette) -> Option<String> {
    let mut colors = Vec::new();
    let mut angle = None;
    for part in spec.split_whitespace() {
        if let Some(number) = palette::angle(part) {
            angle = Some(number);
            continue;
        }
        let color = match p.get(part) {
            Some(value) => p.rgb(part).map(|_| value),
            None => palette::gradient_color(part).then_some(part),
        };
        colors.extend(color);
    }
    let first = *colors.first()?;

    Some(match function {
        "hypr_gradient" if colors.len() == 1 => format!("\"{first}\""),
        "hypr_gradient" => {
            let list: Vec<String> = colors.iter().map(|c| format!("\"{c}\"")).collect();
            match angle {
                Some(a) => format!("{{ colors = {{ {} }}, angle = {a} }}", list.join(", ")),
                None => format!("{{ colors = {{ {} }} }}", list.join(", ")),
            }
        }
        _ => match angle {
            Some(a) => format!("{} {a}deg", colors.join(" ")),
            None => colors.join(" "),
        },
    })
}

/// The table name of a `[name]` header line (not `[[array]]`), allowing a
/// trailing comment.
fn header(line: &str) -> Option<&str> {
    let rest = line.trim_start().strip_prefix('[')?;
    if rest.starts_with('[') {
        return None;
    }
    let end = rest.find(']')?;
    let after = rest[end + 1..].trim_start();
    (end > 0 && (after.is_empty() || after.starts_with('#'))).then(|| &rest[..end])
}

/// Replaces `[section]` of a TOML document with the body of `replacement`, or
/// appends it when the document has no such section.
pub fn replace_section(toml: &str, section: &str, replacement: &str) -> String {
    let body: Vec<&str> = replacement
        .lines()
        .filter(|l| header(l) != Some(section))
        .collect();
    let body = body.join("\n");
    let block = format!("[{section}]\n{}\n", body.trim_end_matches('\n'));

    let mut out = String::with_capacity(toml.len() + block.len());
    let mut inside = false;
    let mut done = false;
    for line in toml.lines() {
        if let Some(name) = header(line) {
            if inside {
                out.push_str(&block);
                out.push('\n');
                inside = false;
                done = true;
            }
            if name == section {
                inside = true;
                continue;
            }
        }
        if !inside {
            out.push_str(line);
            out.push('\n');
        }
    }
    if !done {
        if !inside && !out.is_empty() {
            out.push('\n');
        }
        out.push_str(&block);
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::fs;
    use std::path::{Path, PathBuf};

    fn palette() -> Palette {
        Palette::from_text(
            "background = \"#ffffff\"\nforeground = \"#000000\"\nhyprland_active_border = \"accent blue 45deg\"\naccent = \"#6e6e6e\"\n",
        )
    }

    #[test]
    fn renders_keys_and_their_variants() {
        let p = palette();
        assert_eq!(
            render(
                "a {{ background }} {{background_strip}} {{ foreground_rgb }} b",
                &p
            ),
            "a #ffffff ffffff 0,0,0 b"
        );
    }

    #[test]
    fn leaves_unknown_tokens_alone() {
        let p = palette();
        assert_eq!(
            render("{{ nope }} {{ mix background nope 3% }} {{ x", &p),
            "{{ nope }} {{ mix background nope 3% }} {{ x"
        );
        assert_eq!(render("{ {{{ background }} }", &p), "{ {#ffffff }");
    }

    #[test]
    fn mixes() {
        let p = palette();
        assert_eq!(render("{{ mix foreground background 43% }}", &p), "#6e6e6e");
        assert_eq!(
            render("{{ mix_strip foreground background 0.43 }}", &p),
            "6e6e6e"
        );
        assert_eq!(
            render("{{ mix_rgb foreground background 43% }}", &p),
            "110,110,110"
        );
        assert_eq!(render("{{ mix foreground #ffffff 50% }}", &p), "#808080");
    }

    #[test]
    fn makes_a_color_legible_on_another() {
        let p = palette();
        // Black reads on white already; the grey accent does not at 7:1.
        assert_eq!(
            render("{{ legible foreground background 4.5 }}", &p),
            "#000000"
        );
        let darker = render("{{ legible accent background 7 }}", &p);
        assert_ne!(darker, "#6e6e6e");
        assert!(crate::color::contrast(Rgb::parse(&darker).unwrap(), Rgb(255, 255, 255)) >= 7.0);
        assert_eq!(render("{{ legible accent #ffffff 4.5 }}", &p), "#6e6e6e");
        // A ratio no contrast has, or a color that is not one, is left as written.
        assert_eq!(
            render(
                "{{ legible accent background 22 }} {{ legible nope background 3 }}",
                &p
            ),
            "{{ legible accent background 22 }} {{ legible nope background 3 }}"
        );
    }

    #[test]
    fn writes_opacity_as_each_app_takes_it() {
        let p = palette();
        for (token, want) in [
            ("alpha accent 80%", "#6e6e6ecc"),
            ("alpha_strip accent 80%", "6e6e6ecc"),
            ("alpha_rgb accent 80%", "110,110,110,0.8"),
            ("alpha_argb accent 0.5", "#806e6e6e"),
            ("accent_argb", "#ff6e6e6e"),
            ("alpha_rgb #000000 100%", "0,0,0,1"),
        ] {
            assert_eq!(render(&format!("{{{{ {token} }}}}"), &p), want, "{token}");
        }
    }

    #[test]
    fn a_function_is_a_color_for_another_in_parentheses() {
        let p = palette();
        assert_eq!(
            render("{{ alpha (mix foreground background 50%) 50% }}", &p),
            "#80808080"
        );
        assert_eq!(
            render("{{ mix_strip (on foreground) (mix #000000 #ffffff 100%) 0% }}", &p),
            "ffffff"
        );
        for broken in [
            "{{ alpha (mix foreground background) 50% }}",
            "{{ alpha (accent) 50% }}",
            "{{ alpha (on accent 50% }}",
            "{{ alpha accent 50% 20% }}",
            "{{ on }}",
            "{{ }}",
        ] {
            assert_eq!(render(broken, &p), broken);
        }
    }

    #[test]
    fn text_on_any_color_reads_and_is_the_themes_own_where_that_does() {
        let p = Palette::from_text("background = \"#1a1b26\"\nforeground = \"#c0caf5\"\n");
        assert_eq!(render("{{ on #7aa2f7 }}", &p), "#1a1b26");
        assert_eq!(render("{{ on #202040 }}", &p), "#c0caf5");
        for surface in ["#777777", "#7f7f7f", "#a04040", "#ff0000", "#00ff00", "#8839ef"] {
            let text = Rgb::parse(&render(&format!("{{{{ on {surface} }}}}"), &p)).unwrap();
            let ratio = contrast(text, Rgb::parse(surface).unwrap());
            assert!(ratio >= 4.5, "{text} on {surface}: {ratio:.2}");
        }
    }

    #[test]
    fn takes_one_of_two_by_the_themes_mode() {
        let light = palette();
        let dark = Palette::from_text("background = \"#000000\"\n");
        for (token, in_dark, in_light) in [
            ("if_dark vs-dark vs", "vs-dark", "vs"),
            ("if_dark background accent_rgb", "#000000", "110,110,110"),
            ("if_dark_strip (mix #000000 #ffffff 50%) #ffffff", "808080", "ffffff"),
        ] {
            let token = format!("{{{{ {token} }}}}");
            assert_eq!(render(&token, &dark), in_dark);
            assert_eq!(render(&token, &light), in_light);
        }
    }

    #[test]
    fn renders_gradients() {
        let p = palette();
        assert_eq!(
            render("{{ hypr_gradient hyprland_active_border accent }}", &p),
            "{ colors = { \"#6e6e6e\", \"#000000\" }, angle = 45 }"
        );
        assert_eq!(
            render("{{ hypr_gradient missing accent }}", &p),
            "\"#6e6e6e\""
        );
        assert_eq!(
            render("{{ shell_gradient hyprland_active_border accent }}", &p),
            "#6e6e6e #000000 45deg"
        );
        // A gradient of no color takes the fallback's; with none, the token
        // is left as written.
        let p = Palette::from_text("accent = \"#6e6e6e\"\nhyprland_active_border = \"wallpaper nope 45deg\"\nwallpaper = \"red blue\"\n");
        assert_eq!(
            render("{{ shell_gradient hyprland_active_border accent }}", &p),
            "#6e6e6e"
        );
        assert_eq!(
            render("{{ hypr_gradient nope }}", &p),
            "{{ hypr_gradient nope }}"
        );
        assert_eq!(
            render("{{ wallpaper_strip }} {{ hyprland_active_border_rgb }}", &p),
            "{{ wallpaper_strip }} {{ hyprland_active_border_rgb }}"
        );
    }

    /// Every token of Nova's templates, with every key of the palette one
    /// that could break out of where it is pasted, gives a color as its sink
    /// takes one (#rrggbb, rrggbb or r,g,b), light or dark, or a gradient of
    /// colors. adwaita-folders.sed made `accent = "x/e #"` a sed command that
    /// runs a shell.
    #[test]
    fn no_template_receives_more_than_a_color() {
        let theme = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../theme");
        let mut templates: Vec<PathBuf> = fs::read_dir(theme.join("templates"))
            .unwrap()
            .map(|e| e.unwrap().path())
            .collect();
        templates.push(theme.join("wordmark/nova.svg.tpl"));
        let tokens: Vec<String> = templates
            .iter()
            .flat_map(|t| {
                let text = fs::read_to_string(t).unwrap();
                text.split("{{")
                    .skip(1)
                    .filter_map(|rest| rest.split_once("}}").map(|(inner, _)| inner.to_owned()))
                    .collect::<Vec<_>>()
            })
            .collect();
        assert!(tokens.len() > 50, "{} tokens", tokens.len());
        // Each key a token names, and each the palette makes of others;
        // and each word of a token as a key itself, `background_strip` too,
        // which a key of that name would shadow.
        let mut keys: Vec<String> = Palette::from_text("")
            .iter()
            .map(|(k, _)| k.to_owned())
            .collect();
        for token in &tokens {
            for word in token.split_whitespace() {
                let word = word.trim_matches(['(', ')']);
                let base = Form::of(word).0;
                for key in [word, base] {
                    if key
                        .bytes()
                        .all(|b| b.is_ascii_lowercase() || b == b'_' || b.is_ascii_digit())
                    {
                        keys.push(key.to_owned());
                    }
                }
            }
        }
        // A color as such, too: one given to `background_strip` is no
        // color without its #.
        let hostile = [
            "#62a0ea",
            "x/e #",
            "#62a0ea/e",
            "#62a0ea #000000",
            "#62a0ea\\",
            "red blue",
            "#12345",
            "rgb(1, 2, 3)",
            "accent/x 45deg",
            "#62a0ea x/e 45deg",
            "45deg",
        ];
        let hex =
            |s: &str| matches!(s.len(), 6 | 8) && s.bytes().all(|b| b.is_ascii_hexdigit());
        let decimal = |s: &str| {
            let parts: Vec<&str> = s.split(',').collect();
            matches!(parts.len(), 3 | 4)
                && parts[..3].iter().all(|p| p.parse::<u8>().is_ok())
                && parts.get(3).is_none_or(|a| a.parse::<f64>().is_ok())
        };
        for value in hostile {
            let text: String = keys
                .iter()
                .map(|k| format!("{k} = \"{value}\"\n"))
                .collect();
            let p = Palette::from_text(&text);
            for token in &tokens {
                let Some(out) = expand(token, &p) else {
                    continue;
                };
                let words: Vec<&str> = token.split_whitespace().collect();
                let ok = match (words[0], Form::of(words[0]).1) {
                    ("mode", _) => out == "light" || out == "dark",
                    // A word written in the template itself.
                    ("if_dark", _) if words[1..].contains(&out.as_str()) => true,
                    ("hypr_gradient", _) => {
                        let inner = out
                            .strip_prefix("{ colors = { ")
                            .and_then(|o| o.split_once(" }"))
                            .map_or(out.as_str(), |(list, _)| list);
                        inner.split(", ").all(|c| {
                            c.strip_prefix('"')
                                .and_then(|c| c.strip_suffix('"'))
                                .is_some_and(palette::gradient_color)
                        })
                    }
                    ("shell_gradient", _) => out
                        .split(' ')
                        .all(|w| palette::gradient_color(w) || palette::angle(w).is_some()),
                    (_, Form::Decimal) => decimal(&out),
                    (_, Form::Strip) => hex(&out),
                    _ => out.strip_prefix('#').is_some_and(hex),
                };
                assert!(ok, "{{{{{token}}}}} gave {out:?} with every key {value:?}");
                assert!(
                    !out.contains(['/', '\\', '\n', '\'']),
                    "{{{{{token}}}}} gave {out:?}"
                );
            }
        }
    }

    #[test]
    fn replaces_a_middle_section() {
        let toml = "[a]\nx = 1\n\n[lock]\ny = 2\n\n[b]\nz = 3\n";
        assert_eq!(
            replace_section(toml, "lock", "[lock]\ny = 9\n"),
            "[a]\nx = 1\n\n[lock]\ny = 9\n\n[b]\nz = 3\n"
        );
    }

    #[test]
    fn replaces_a_last_section_and_appends_a_missing_one() {
        assert_eq!(
            replace_section("[a]\nx = 1\n\n[lock]\ny = 2\n", "lock", "y = 9"),
            "[a]\nx = 1\n\n[lock]\ny = 9\n"
        );
        assert_eq!(
            replace_section("[a]\nx = 1\n", "lock", "y = 9\n\n"),
            "[a]\nx = 1\n\n[lock]\ny = 9\n"
        );
        assert_eq!(
            replace_section("[[a]]\n[lock] # c\n", "lock", "y = 9"),
            "[[a]]\n[lock]\ny = 9\n"
        );
    }
}
