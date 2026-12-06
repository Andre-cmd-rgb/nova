//! nova-adblock-rules: Nova Ad Block's rules, made from filter lists as Nova
//! is built.
//!
//! Each list (Adblock Plus syntax: EasyList, EasyPrivacy) becomes one of
//! Chrome's static rulesets, which Chrome's own engine matches against every
//! request: the extension runs no script for it. Chrome enables an
//! extension's rulesets only while they hold 30,000 rules or fewer in all
//! (GUARANTEED_MINIMUM_STATIC_RULES; above it, only while other extensions
//! leave room), so the build fails above that.
//!
//! With --hiding, it also writes the lists' element hiding as stylesheets,
//! and the entries that put them on pages (hiding.rs).

mod exempt;
mod filter;
mod hiding;
mod regex;
mod ruleset;
mod selector;

use std::path::Path;
use std::process::ExitCode;

use ruleset::Ruleset;

const USAGE: &str = "\
Usage: nova-adblock-rules [--hiding <stylesheet> <extension dir>] <out dir> <name>=<list file>...

Writes <out dir>/<name>.json, Chrome's rules made from each filter list, and
says how many rules each gave and how many filters it left out, and why.
With --hiding, writes the lists' element hiding, with <stylesheet>'s own
selectors, into <extension dir>: hiding/*.css, and hiding.json, the entries
that put each on pages, in the form of a manifest's content_scripts.
";

/// Chrome's guaranteed rule count for an extension's enabled static
/// rulesets, and its most rulesets enabled at once.
const MAX_RULES: usize = 30_000;
const MAX_RULESETS: usize = 50;
/// Rules with a regular expression Chrome takes, of all rulesets together
/// (its limit counts them for each, at most).
const MAX_REGEX_RULES: usize = 1000;

fn run(args: &[String]) -> Result<(), String> {
    let (hiding, args) = match args {
        [flag, css, dir, rest @ ..] if flag == "--hiding" => (Some((css, dir)), rest),
        _ => (None, args),
    };
    let [out, lists @ ..] = args else {
        return Err(USAGE.to_string());
    };
    if lists.is_empty() || out.starts_with('-') {
        return Err(USAGE.to_string());
    }
    if lists.len() > MAX_RULESETS {
        return Err(format!(
            "{} lists: Chrome enables {MAX_RULESETS} rulesets at most",
            lists.len()
        ));
    }
    let mut total = 0;
    let mut made = Vec::new();
    let mut texts = Vec::new();
    for list in lists {
        let Some((name, path)) = list.split_once('=') else {
            return Err(USAGE.to_string());
        };
        if name.is_empty()
            || !name
                .bytes()
                .all(|b| b.is_ascii_alphanumeric() || b == b'-' || b == b'_')
        {
            return Err(format!(
                "{name:?}: a ruleset's name is letters, digits, - and _"
            ));
        }
        let text = std::fs::read_to_string(path).map_err(|e| format!("{path}: {e}"))?;
        let set = Ruleset::from_list(&text);
        if let Some(error) = set.errors.first() {
            return Err(format!("{path}: {error}"));
        }
        if set.rules.is_empty() {
            return Err(format!(
                "{path}: no filter became a rule; is it a filter list?"
            ));
        }
        let why: Vec<String> = set
            .skipped
            .iter()
            .map(|(skip, n)| format!("{n} {skip:?}"))
            .collect();
        eprintln!(
            "{name}: {} rules from {} filters; {} left out ({})",
            set.rules.len(),
            set.used,
            set.skipped_total(),
            why.join(", ")
        );
        total += set.rules.len();
        made.push((name, set));
        texts.push(text);
    }
    if total > MAX_RULES {
        return Err(format!(
            "{total} rules in all: Chrome is sure to enable {MAX_RULES} at most"
        ));
    }
    let regex_rules: usize = made
        .iter()
        .map(|(_, set)| {
            set.rules
                .iter()
                .filter(|r| r.condition.regex_filter.is_some())
                .count()
        })
        .sum();
    if regex_rules > MAX_REGEX_RULES {
        return Err(format!(
            "{regex_rules} rules with a regular expression: Chrome takes {MAX_REGEX_RULES} at most"
        ));
    }
    std::fs::create_dir_all(out).map_err(|e| format!("{out}: {e}"))?;
    for (name, set) in made {
        let path = Path::new(out).join(format!("{name}.json"));
        std::fs::write(&path, set.to_json()).map_err(|e| format!("{}: {e}", path.display()))?;
    }
    eprintln!(
        "{total} rules in all, of the {MAX_RULES} Chrome is sure to enable; {regex_rules} with a regular expression"
    );
    if let Some((css, dir)) = hiding {
        let ours =
            exempt::selectors(&std::fs::read_to_string(css).map_err(|e| format!("{css}: {e}"))?);
        let lists: Vec<&str> = texts.iter().map(String::as_str).collect();
        let plan = hiding::plan(&lists, &ours)?;
        let bytes = plan.write(Path::new(dir))?;
        let why: Vec<String> = plan
            .left_out
            .iter()
            .map(|(why, n)| format!("{n} {why:?}"))
            .collect();
        eprintln!(
            "hiding: {} generic selectors; {} of the {} sites the lists name have a sheet of their own; \
             {} sheets, {} entries, {bytes} bytes; left out: {}",
            plan.generic,
            plan.sites_with_sheet,
            plan.sites_named,
            plan.sheets.len(),
            plan.entries.len(),
            why.join(", ")
        );
    }
    Ok(())
}

fn main() -> ExitCode {
    let args: Vec<String> = std::env::args().skip(1).collect();
    if matches!(args.first().map(String::as_str), Some("-h" | "--help")) {
        print!("{USAGE}");
        return ExitCode::SUCCESS;
    }
    match run(&args) {
        Ok(()) => ExitCode::SUCCESS,
        Err(message) if message == USAGE => {
            eprint!("{USAGE}");
            ExitCode::from(2)
        }
        Err(message) => {
            eprintln!("nova-adblock-rules: {}", message.trim_end());
            ExitCode::FAILURE
        }
    }
}
