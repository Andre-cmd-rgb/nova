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
//! With --exclusions, it also writes where the extension's stylesheet stays
//! off: the sites the lists say not to hide such boxes on (hiding.rs).

mod filter;
mod hiding;
mod ruleset;

use std::path::Path;
use std::process::ExitCode;

use ruleset::Ruleset;

const USAGE: &str = "\
Usage: nova-adblock-rules [--exclusions <stylesheet> <out file>] <out dir> <name>=<list file>...

Writes <out dir>/<name>.json, Chrome's rules made from each filter list, and
says how many rules each gave and how many filters it left out, and why.
With --exclusions, writes <out file> too: where the lists say not to hide what
<stylesheet> hides, a JSON object: matches, the sites' match patterns, and
globs, for what a match pattern cannot name.
";

/// Chrome's guaranteed rule count for an extension's enabled static
/// rulesets, and its most rulesets enabled at once.
const MAX_RULES: usize = 30_000;
const MAX_RULESETS: usize = 50;

fn run(args: &[String]) -> Result<(), String> {
    let (exclusions, args) = match args {
        [flag, css, file, rest @ ..] if flag == "--exclusions" => (Some((css, file)), rest),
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
    std::fs::create_dir_all(out).map_err(|e| format!("{out}: {e}"))?;
    for (name, set) in made {
        let path = Path::new(out).join(format!("{name}.json"));
        std::fs::write(&path, set.to_json()).map_err(|e| format!("{}: {e}", path.display()))?;
    }
    eprintln!("{total} rules in all, of the {MAX_RULES} Chrome is sure to enable");
    if let Some((css, file)) = exclusions {
        let ours =
            hiding::selectors(&std::fs::read_to_string(css).map_err(|e| format!("{css}: {e}"))?);
        if ours.is_empty() {
            return Err(format!("{css}: no selectors"));
        }
        let lists: Vec<&str> = texts.iter().map(String::as_str).collect();
        let found = hiding::exclusions(&lists, &ours)?;
        std::fs::write(file, found.to_json()).map_err(|e| format!("{file}: {e}"))?;
        eprintln!(
            "the stylesheet stays off on {} sites and {} globs; {} exceptions name no site",
            found.patterns.len(),
            found.globs.len(),
            found.left_out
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
