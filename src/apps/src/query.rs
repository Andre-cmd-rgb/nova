//! `nova apps search` and `nova apps list`, read from the catalog's list
//! (list.json), which has every field they use, in the catalog's own order.
//!
//! Both answer as their jq versions did, line for line: the search scores
//! and orders as the App Center's StoreModel.js does, with jq's ASCII-only
//! lower case, and the list is sorted as `LC_ALL=C sort -f` sorted it and
//! laid out as awk's printf did. tests/unit/apps/catalog-commands.bats runs
//! the jq versions and these on the same catalog and computer.

use nova_sd::json::Json;

use crate::installed::Installed;

/// An app as search and the list read it from list.json.
pub struct Brief {
    pub id: String,
    pub name: String,
    pub summary: String,
    pub keywords: String,
    pub sources: Vec<BriefSource>,
    pub rank: u64,
}

pub struct BriefSource {
    pub kind: String,
    pub package: Option<String>,
    pub app: Option<String>,
}

fn text(value: Option<&Json>) -> Option<String> {
    value.and_then(Json::as_str).map(str::to_string)
}

/// The apps of list.json, or None when it is not one.
pub fn read_list(json: &str) -> Option<Vec<Brief>> {
    let list = nova_sd::json::parse(json)?;
    let apps = list.get("apps")?.as_array()?;
    apps.iter()
        .map(|a| {
            let sources = a
                .get("sources")
                .and_then(Json::as_array)
                .unwrap_or(&[])
                .iter()
                .map(|s| BriefSource {
                    kind: text(s.get("kind")).unwrap_or_default(),
                    package: text(s.get("package")),
                    app: text(s.get("app")),
                })
                .collect();
            Some(Brief {
                id: text(a.get("id"))?,
                name: text(a.get("name"))?,
                summary: text(a.get("summary")).unwrap_or_default(),
                keywords: text(a.get("keywords")).unwrap_or_default(),
                sources,
                rank: a.get("rank").and_then(Json::as_f64).unwrap_or(0.0).max(0.0) as u64,
            })
        })
        .collect()
}

/// What the store calls each place an app comes from.
fn source_name(kind: &str) -> &'static str {
    match kind {
        "nova" => "Nova",
        "arch" => "Arch Linux",
        "flathub" => "Flathub",
        _ => "",
    }
}

// ---- search -----------------------------------------------------------------

/// The words searched for: the arguments as one line, in lower case (ASCII
/// alone, as jq's ascii_downcase), split at each space.
pub fn words(args: &[String]) -> Vec<String> {
    args.join(" ")
        .to_ascii_lowercase()
        .split(' ')
        .filter(|w| !w.is_empty())
        .map(str::to_string)
        .collect()
}

/// How well an app matches one word: its name, its start, the start of a
/// word of it, a keyword, its summary, its ID; 0 for not at all.
fn word_score(name: &str, keywords: &str, summary: &str, id: &str, word: &str) -> u64 {
    if name == word {
        100
    } else if name.starts_with(word) {
        80
    } else if name.split(' ').any(|w| w.starts_with(word)) {
        60
    } else if keywords.split(' ').any(|w| w.starts_with(word)) {
        40
    } else if summary.contains(word) {
        20
    } else if id.contains(word) {
        10
    } else {
        0
    }
}

/// Every word matched, and how well, with a quarter of the app's rank; 0 for
/// an app that misses a word.
pub fn order(app: &Brief, words: &[String]) -> u64 {
    let name = app.name.to_ascii_lowercase();
    let keywords = app.keywords.to_ascii_lowercase();
    let summary = app.summary.to_ascii_lowercase();
    let id = app.id.to_ascii_lowercase();
    let mut total = 0;
    for word in words {
        match word_score(&name, &keywords, &summary, &id, word) {
            0 => return 0,
            s => total += s,
        }
    }
    if total == 0 {
        0
    } else {
        total + app.rank / 4
    }
}

fn installed(app: &Brief, have: &Installed) -> bool {
    app.sources.iter().any(|s| {
        if s.kind == "flathub" {
            s.app.as_deref().is_some_and(|a| have.has_flatpak(a))
        } else {
            have.has_package(s.package.as_deref().unwrap_or(""))
        }
    })
}

/// The best twenty matches, in order: by how well they match, then by name
/// in lower case; apps that match as well and have one name keep the
/// catalog's order.
pub fn search<'a>(apps: &'a [Brief], words: &[String]) -> Vec<&'a Brief> {
    let mut found: Vec<(u64, String, &Brief)> = apps
        .iter()
        .filter_map(|a| match order(a, words) {
            0 => None,
            o => Some((o, a.name.to_ascii_lowercase(), a)),
        })
        .collect();
    found.sort_by(|a, b| {
        b.0.cmp(&a.0)
            .then_with(|| a.1.as_bytes().cmp(b.1.as_bytes()))
    });
    found.into_iter().take(20).map(|(_, _, a)| a).collect()
}

/// The search's lines: name, ID, where it comes from and whether it is
/// installed; its summary below.
pub fn search_lines(found: &[&Brief], have: &Installed) -> String {
    let mut out = String::new();
    for app in found {
        let from: Vec<&str> = app.sources.iter().map(|s| source_name(&s.kind)).collect();
        out.push_str(&format!(
            "{}  {}  ({}){}\n",
            app.name,
            app.id,
            from.join(", "),
            if installed(app, have) {
                "  installed"
            } else {
                ""
            }
        ));
        if !app.summary.is_empty() {
            out.push_str(&format!("    {}\n", app.summary));
        }
    }
    out
}

// ---- the list ---------------------------------------------------------------

/// Where an installed app came from, by its first source that is installed:
/// "Flathub", or the place and whether it is part of Nova; None for one not
/// installed.
fn installed_from(app: &Brief, have: &Installed) -> Option<String> {
    app.sources.iter().find_map(|s| {
        if s.kind == "flathub" {
            let a = s.app.as_deref()?;
            have.has_flatpak(a).then(|| "Flathub".to_string())
        } else {
            let package = s.package.as_deref().unwrap_or("");
            have.has_package(package).then(|| {
                let own = s.package.is_some() && have.nova.iter().any(|n| n == package);
                format!(
                    "{}{}",
                    source_name(&s.kind),
                    if own { ", part of Nova" } else { "" }
                )
            })
        }
    })
}

/// A line's place in `LC_ALL=C sort -f`: its bytes with a to z as A to Z,
/// then, between lines that are then the same, the bytes as they are.
fn sort_key(line: &str) -> Vec<u8> {
    line.bytes().map(|b| b.to_ascii_uppercase()).collect()
}

/// <s> padded with spaces to <width>, counted as awk's printf counts:
/// characters in a UTF-8 locale, bytes in any other.
fn pad(s: &str, width: usize, by_chars: bool) -> String {
    let len = if by_chars { s.chars().count() } else { s.len() };
    format!("{s}{}", " ".repeat(width.saturating_sub(len)))
}

/// The installed apps, a line each: name, where from, ID, sorted by name.
pub fn list_lines(apps: &[Brief], have: &Installed, by_chars: bool) -> String {
    let mut rows: Vec<(Vec<u8>, String, [String; 3])> = apps
        .iter()
        .filter_map(|app| {
            let from = installed_from(app, have)?;
            let line = format!("{}\t{}\t{}", app.name, from, app.id);
            Some((
                sort_key(&line),
                line,
                [app.name.clone(), from, app.id.clone()],
            ))
        })
        .collect();
    rows.sort_by(|a, b| {
        a.0.cmp(&b.0)
            .then_with(|| a.1.as_bytes().cmp(b.1.as_bytes()))
    });
    let mut out = String::new();
    for (_, _, [name, from, id]) in rows {
        out.push_str(&format!(
            "{} {} {}\n",
            pad(&name, 36, by_chars),
            pad(&from, 24, by_chars),
            id
        ));
    }
    out
}

/// Whether this process's locale counts characters of more than one byte, as
/// awk, run in it, would find: glibc's own answer for LC_CTYPE.
pub fn multibyte_locale() -> bool {
    use std::os::raw::{c_char, c_int};
    extern "C" {
        fn setlocale(category: c_int, locale: *const c_char) -> *mut c_char;
        fn __ctype_get_mb_cur_max() -> usize;
    }
    const LC_CTYPE: c_int = 0;
    // SAFETY: "" is a valid C string; this runs before any other thread
    // reads the locale.
    unsafe {
        setlocale(LC_CTYPE, c"".as_ptr());
        __ctype_get_mb_cur_max() > 1
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::installed::{parse_flatpaks, Installed};

    fn app(id: &str, name: &str, kinds: &[(&str, &str)], rank: u64) -> Brief {
        Brief {
            id: id.into(),
            name: name.into(),
            summary: String::new(),
            keywords: String::new(),
            sources: kinds
                .iter()
                .map(|(k, p)| BriefSource {
                    kind: k.to_string(),
                    package: (*k != "flathub").then(|| p.to_string()),
                    app: (*k == "flathub").then(|| p.to_string()),
                })
                .collect(),
            rank,
        }
    }

    #[test]
    fn every_word_must_match_and_a_name_counts_most() {
        let paint = app("org.a.Paint", "Paint", &[], 0);
        let mut pinta = app("com.b.Pinta", "Pinta", &[], 40);
        pinta.keywords = "paint draw".into();
        let w = words(&["PAINT".into()]);
        assert_eq!(order(&paint, &w), 100);
        assert_eq!(order(&pinta, &w), 40 + 10);
        assert_eq!(order(&paint, &words(&["paint draw".into()])), 0);
        assert_eq!(
            order(&pinta, &words(&["paint".into(), " draw ".into()])),
            80 + 10
        );
    }

    #[test]
    fn jq_s_lower_case_is_ascii_alone() {
        let a = app("x", "Émile", &[], 0);
        assert_eq!(order(&a, &words(&["émile".into()])), 0);
        assert_eq!(order(&a, &words(&["Émile".into()])), 100);
    }

    #[test]
    fn ordered_by_score_then_name_then_the_catalog() {
        let apps = vec![
            app("1", "b tool", &[], 0),
            app("2", "A tool", &[], 0),
            app("3", "tool", &[], 0),
            app("4", "a tool", &[], 0),
        ];
        let found: Vec<&str> = search(&apps, &words(&["tool".into()]))
            .iter()
            .map(|a| a.id.as_str())
            .collect();
        assert_eq!(found, vec!["3", "2", "4", "1"]);
    }

    #[test]
    fn the_list_sorted_as_sort_f_and_laid_out_as_awk() {
        let have = Installed {
            flatpak: parse_flatpaks("org.b\tuser\t1\n"),
            pacman: vec![("a".into(), "1".into()), ("c".into(), "1".into())],
            nova: vec!["c".into()],
            ..Default::default()
        };
        let apps = vec![
            app("org.b", "beta", &[("flathub", "org.b")], 0),
            app("a.desktop", "Alpha", &[("arch", "a")], 0),
            app("c", "Éclair", &[("nova", "c")], 0),
            app("d", "Delta", &[("arch", "d")], 0),
        ];
        let out = list_lines(&apps, &have, true);
        assert_eq!(
            out,
            format!(
                "{:<36} {:<24} a.desktop\n{:<36} {:<24} org.b\n{:<36} {:<24} c\n",
                "Alpha", "Arch Linux", "beta", "Flathub", "Éclair", "Nova, part of Nova"
            )
        );
        // In bytes, É is two.
        assert!(list_lines(&apps, &have, false).contains(&format!("Éclair{} Nova", " ".repeat(29))));
    }
}
