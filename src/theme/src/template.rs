//! Template rendering.
//!
//! ```text
//! {{ key }}  {{ key_strip }}  {{ key_rgb }}     palette value, without #, as r,g,b
//! {{ mix a b 30% }}  (also mix_strip, mix_rgb)  a blended 30% toward b;
//!                                               a and b are keys or #rrggbb
//! {{ legible a b 4.5 }}                         a, or the least change of it
//!                                               that reads at 4.5:1 on b (WCAG)
//! {{ hypr_gradient key fallback }}              Hyprland Lua color or gradient
//! {{ gradient_start key fallback }}             first color of a gradient, #rrggbb
//! {{ shell_gradient key fallback }}             gradient as "c1 c2 45deg"
//! ```
//!
//! A token that does not resolve is left as written. Each value is of the
//! shape its key takes (palette::valid_value), a color `#rrggbb`; a gradient
//! takes only colors, and passes over a word that is none. No palette key
//! ends in `_strip` or `_rgb` (palette::valid_key), so `{{ key_strip }}`
//! and `{{ key_rgb }}` are always made from `key`.

use crate::color::legible;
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

fn expand(inner: &str, p: &Palette) -> Option<String> {
    let words: Vec<&str> = inner.split_whitespace().collect();
    let operand = |word: &str| p.rgb(word).or_else(|| Rgb::parse(word));
    match words[..] {
        [key] => lookup(key, p),
        ["legible", color, on, ratio] => {
            let ratio = ratio
                .parse::<f64>()
                .ok()
                .filter(|r| (1.0..=21.0).contains(r))?;
            Some(legible(operand(color)?, operand(on)?, ratio).to_string())
        }
        [function @ ("mix" | "mix_strip" | "mix_rgb"), a, b, amount] => {
            let color = operand(a)?.mix(operand(b)?, parse_amount(amount)?);
            Some(match function {
                "mix" => color.to_string(),
                "mix_strip" => color.to_string()[1..].to_owned(),
                _ => color.decimal(),
            })
        }
        [function @ ("hypr_gradient" | "gradient_start" | "shell_gradient"), key, ref fallback @ ..]
            if fallback.len() <= 1 =>
        {
            // The key's gradient, else the fallback's: a key, or written out.
            let fallback = fallback.first().copied();
            p.get(key)
                .and_then(|spec| gradient(function, spec, p))
                .or_else(|| fallback.and_then(|f| gradient(function, p.get(f).unwrap_or(f), p)))
        }
        _ => None,
    }
}

fn lookup(key: &str, p: &Palette) -> Option<String> {
    if let Some(value) = p.get(key) {
        return Some(value.to_owned());
    }
    // Of a color only: a gradient or a list of keys stripped of its first
    // # is no color.
    if let Some(base) = key.strip_suffix("_strip") {
        return p.rgb(base).and(p.get(base)).map(|v| v[1..].to_owned());
    }
    key.strip_suffix("_rgb")
        .and_then(|base| p.rgb(base))
        .map(Rgb::decimal)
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
        "gradient_start" => to_hex(first),
        _ => match angle {
            Some(a) => format!("{} {a}deg", colors.join(" ")),
            None => colors.join(" "),
        },
    })
}

/// `#rrggbbaa`, `rgba(rrggbbaa)` and `rgb(r,g,b)` all reduce to `#rrggbb`;
/// anything else is returned as is.
fn to_hex(color: &str) -> String {
    let hex = |s: &str| (s.len() == 6 || s.len() == 8) && s.bytes().all(|b| b.is_ascii_hexdigit());
    if let Some(digits) = color.strip_prefix('#').filter(|d| hex(d)) {
        return format!("#{}", &digits[..6]);
    }

    let lower = color.to_ascii_lowercase();
    let prefix = if lower.starts_with("rgba(") {
        5
    } else if lower.starts_with("rgb(") {
        4
    } else {
        return color.to_owned();
    };
    let Some(inner) = color[prefix..].strip_suffix(')') else {
        return color.to_owned();
    };
    if hex(inner) {
        return format!("#{}", &inner[..6]);
    }

    let parts: Vec<&str> = inner.split(',').collect();
    let channel = |s: &str| {
        (!s.is_empty() && s.bytes().all(|b| b.is_ascii_digit()))
            .then(|| s.parse::<u64>().unwrap_or(u64::MAX).min(255))
    };
    let alpha_ok = parts
        .get(3)
        .is_none_or(|a| !a.is_empty() && a.bytes().all(|b| b.is_ascii_digit() || b == b'.'));
    match (
        parts.len(),
        parts.first().and_then(|s| channel(s)),
        parts.get(1).and_then(|s| channel(s)),
        parts.get(2).and_then(|s| channel(s)),
    ) {
        (3 | 4, Some(r), Some(g), Some(b)) if alpha_ok => format!("#{r:02x}{g:02x}{b:02x}"),
        _ => color.to_owned(),
    }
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
        assert_eq!(
            render("{{ gradient_start hyprland_active_border accent }}", &p),
            "#6e6e6e"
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
                let base = word.trim_end_matches("_strip").trim_end_matches("_rgb");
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
        let hex = |s: &str| s.len() == 6 && s.bytes().all(|b| b.is_ascii_hexdigit());
        let color = |s: &str| s.strip_prefix('#').is_some_and(hex);
        let decimal = |s: &str| {
            let parts: Vec<&str> = s.split(',').collect();
            parts.len() == 3 && parts.iter().all(|p| p.parse::<u8>().is_ok())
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
                let ok = match words[..] {
                    ["mode"] => out == "light" || out == "dark",
                    [key] if key.ends_with("_strip") => hex(&out),
                    [key] if key.ends_with("_rgb") => decimal(&out),
                    ["mix_strip", ..] => hex(&out),
                    ["mix_rgb", ..] => decimal(&out),
                    ["hypr_gradient", ..] => {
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
                    ["shell_gradient", ..] => out
                        .split(' ')
                        .all(|w| palette::gradient_color(w) || palette::angle(w).is_some()),
                    _ => color(&out),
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
    fn reduces_colors_to_hex() {
        assert_eq!(to_hex("#11223344"), "#112233");
        assert_eq!(to_hex("rgba(aabbccdd)"), "#aabbcc");
        assert_eq!(to_hex("RGB(300,0,16)"), "#ff0010");
        assert_eq!(to_hex("rgba(1,2,3,0.5)"), "#010203");
        assert_eq!(to_hex("rgb(1, 2, 3)"), "rgb(1, 2, 3)");
        assert_eq!(to_hex("blue"), "blue");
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
