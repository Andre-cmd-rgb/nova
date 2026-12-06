//! Where hiding stays off: the sites a list's exceptions name, as Chrome's
//! match patterns (`*://*.<site>/*`) and, for what a match pattern cannot
//! name, globs, for a content script's exclude_matches and exclude_globs.
//!
//! Two kinds of a list's lines say where not to hide:
//!
//! - network exceptions: `@@||site^$generichide` (or `$ghide`): no generic
//!   hiding there; `$specifichide`: none of the site's own; `$elemhide`
//!   and `$document`: no hiding at all;
//! - hiding exceptions: `site,site#@#selector`: not that selector there.
//!
//! An exception for a path is taken for its whole site, the safe side:
//! hiding is off on more pages, never on more. What a match pattern cannot
//! say (`example.*`, `://10.0.0.`, a host with a wildcard) becomes globs.
//! An exception for no one site (`||com^`, `||co.uk^`, `|https://`,
//! `*.info^`) stops the build: taken, it would turn hiding off on a whole
//! domain's pages, or on all of them.

use std::collections::BTreeSet;

use crate::filter::plain_domain;

/// Where an exception applies.
#[derive(Clone, Debug, Default, PartialEq, Eq, PartialOrd, Ord)]
pub struct Places {
    /// Sites, each with its subdomains: `*://*.<site>/*`.
    pub sites: BTreeSet<String>,
    /// What a match pattern cannot say, as exclude_globs take them.
    pub globs: BTreeSet<String>,
}

impl Places {
    pub fn is_empty(&self) -> bool {
        self.sites.is_empty() && self.globs.is_empty()
    }

    pub fn extend(&mut self, other: &Places) {
        self.sites.extend(other.sites.iter().cloned());
        self.globs.extend(other.globs.iter().cloned());
    }

    /// The sites as match patterns.
    pub fn patterns(&self) -> Vec<String> {
        self.sites
            .iter()
            .map(|site| format!("*://*.{site}/*"))
            .collect()
    }

    /// Whether these places take in every page of <host>: one of its
    /// sites is it or a domain above it, or a glob matches it (`google.*`
    /// takes www.google.it).
    pub fn cover(&self, host: &str) -> bool {
        self.sites.iter().any(|site| within(host, site))
            || self.globs.iter().any(|glob| {
                glob_matches(glob, &format!("https://{host}/"))
                    && glob_matches(glob, &format!("https://{host}/x?y"))
            })
    }

    /// Whether some of these places lie on <host>'s pages: a site of it or
    /// under it, or a glob that may match one of its pages.
    pub fn touch(&self, host: &str) -> bool {
        self.sites
            .iter()
            .any(|site| within(host, site) || within(site, host))
            || self
                .globs
                .iter()
                .any(|glob| glob_may_match_host(glob, host))
    }
}

/// Whether <host> is <site> or one of its subdomains.
pub fn within(host: &str, site: &str) -> bool {
    host == site
        || host
            .strip_suffix(site)
            .is_some_and(|rest| rest.ends_with('.'))
}

/// A glob as Chrome's exclude_globs read it: `*` any run of characters,
/// `?` any one.
fn glob_matches(glob: &str, text: &str) -> bool {
    let (g, t): (Vec<char>, Vec<char>) = (glob.chars().collect(), text.chars().collect());
    let (mut gi, mut ti, mut star, mut mark) = (0, 0, None, 0);
    while ti < t.len() {
        if gi < g.len() && (g[gi] == '?' || g[gi] == t[ti]) {
            gi += 1;
            ti += 1;
        } else if gi < g.len() && g[gi] == '*' {
            star = Some(gi);
            mark = ti;
            gi += 1;
        } else if let Some(s) = star {
            gi = s + 1;
            mark += 1;
            ti = mark;
        } else {
            return false;
        }
    }
    g[gi..].iter().all(|&c| c == '*')
}

/// Whether a glob may match some page of <host> or of its subdomains: the
/// glob's host part, after its scheme, compared label by label with a `*`
/// for any.
fn glob_may_match_host(glob: &str, host: &str) -> bool {
    let rest = glob.split_once("://").map_or(glob, |(_, rest)| rest);
    let glob_host = rest.split(['/', ':']).next().unwrap_or(rest);
    glob_matches(glob_host, host)
        || glob_matches(glob_host, &format!("x.{host}"))
        || glob_host.contains(['*', '?']) && glob_host.trim_matches('*').is_empty()
}

/// The selectors of a stylesheet: what comes before each `{`, split at
/// commas, comments taken out.
pub fn selectors(css: &str) -> Vec<String> {
    let mut text = String::new();
    let mut rest = css;
    while let Some(start) = rest.find("/*") {
        text.push_str(&rest[..start]);
        rest = rest[start + 2..]
            .split_once("*/")
            .map_or("", |(_, after)| after);
    }
    text.push_str(rest);
    let mut found = Vec::new();
    for block in text.split('}') {
        let Some((head, _)) = block.split_once('{') else {
            continue;
        };
        found.extend(
            head.split(',')
                .map(|s| s.split_whitespace().collect::<Vec<_>>().join(" "))
                .filter(|s| !s.is_empty()),
        );
    }
    found
}

/// A selector's tag, and the rest: `ins.adsbygoogle` is `ins` and
/// `.adsbygoogle`, `[id^="x"]` no tag and itself.
fn tagged(selector: &str) -> (&str, &str) {
    let rest = selector.trim_start_matches(|c: char| c.is_ascii_alphanumeric() || c == '-');
    (&selector[..selector.len() - rest.len()], rest)
}

/// The prefix of an `[id^="prefix"]`.
fn id_prefix(selector: &str) -> Option<&str> {
    selector
        .strip_prefix("[id^=\"")?
        .split_once("\"]")
        .map(|(prefix, _)| prefix)
}

/// Whether the exception's <selector> and <ours> name elements in common, so
/// that hiding ours goes against it: the same selector, either narrowed by
/// attributes (`ins.adsbygoogle[data-ad-slot]`) or by a tag
/// (`div[id^="div-gpt-ad"]`), or the other way round (`.adsbygoogle`); an
/// id prefix inside ours or around it (`#taboola-below-article-1`,
/// `[id^="ezoic-pub-ad-"]`). Different tags name different elements; a
/// selector with more to it (descendants, :not) is another's.
pub fn concerns(selector: &str, ours: &str) -> bool {
    if selector.contains(|c: char| c.is_whitespace() || matches!(c, '>' | '+' | '~' | ':' | ',')) {
        return false;
    }
    let ((their_tag, theirs), (our_tag, mine)) = (tagged(selector), tagged(ours));
    if !their_tag.is_empty() && !our_tag.is_empty() && !their_tag.eq_ignore_ascii_case(our_tag) {
        return false;
    }
    // A tag alone (amp-ad) is that element's, not an attribute's.
    if (theirs.is_empty() || mine.is_empty()) && (their_tag.is_empty() || our_tag.is_empty()) {
        return false;
    }
    let narrows =
        |a: &str, b: &str| a == b || a.strip_prefix(b).is_some_and(|rest| rest.starts_with('['));
    if narrows(theirs, mine) || narrows(mine, theirs) {
        return true;
    }
    let Some(prefix) = id_prefix(mine) else {
        return false;
    };
    if let Some(their_prefix) = id_prefix(theirs) {
        return their_prefix.starts_with(prefix) || prefix.starts_with(their_prefix);
    }
    // #div-gpt-ad-123 is one of [id^="div-gpt-ad"].
    theirs.strip_prefix('#').is_some_and(|id| {
        let id = id.split('[').next().unwrap_or(id);
        id.starts_with(prefix) && !id.contains(['.', '#'])
    })
}

/// The site an `@@` filter's pattern is for: `||site^`, `||site/path`,
/// `||site`, `://localhost/`; None for what a match pattern cannot name.
fn exception_site(pattern: &str) -> Option<String> {
    let rest = pattern
        .strip_prefix("||")
        .or_else(|| pattern.strip_prefix("|http://"))
        .or_else(|| pattern.strip_prefix("|https://"))
        .or_else(|| pattern.strip_prefix("://"))?;
    let end = rest
        .find(['^', '/', ':', '?', '|', '*'])
        .unwrap_or(rest.len());
    let site = rest[..end].to_ascii_lowercase();
    // A name cut short (`10.0.0.`, `music.amazon.`) is the start of many,
    // one with a wildcard (`cdn*.example`) names none, and an address takes
    // no subdomains.
    let address = site
        .split('.')
        .all(|label| label.bytes().all(|b| b.is_ascii_digit()));
    (plain_domain(&site) && !rest[end..].starts_with('*') && !address).then_some(site)
}

/// The second-level labels registries sell names under, in a country's
/// domain (co.uk, com.au, co.jp, com.br, ne.jp, gob.mx), and the first
/// labels many sites share (www.): a host of one of them and a country code,
/// or of one alone before any top-level domain (www.*, co.*), is no site's.
/// A short rule, not the Public Suffix List: a hosting service's domain
/// (github.io, blogspot.com) is a site to it, so easylist's
/// `@@||github.io^$generichide` is taken for all of github.io, as uBlock
/// Origin takes it too.
const SHARED: &[&str] = &[
    "ac", "co", "com", "edu", "gob", "go", "gouv", "gov", "info", "ltd", "m", "mil", "ne", "net",
    "nic", "or", "org", "plc", "web", "www",
];

/// Whether a host names some site. A last label empty or a wildcard
/// (`music.amazon.`, `rt.*`) stands for any top-level domain; a label with a
/// wildcard in it (`*.example.com`, `cdn*.example.com`, `www*.`) names none
/// of its own, nor do those before it. A site has a name of its own before
/// its top-level domain: never a top-level domain alone (`com`, `*.com`), a
/// registry's (`co.uk`, `x*.co.uk`), a label many share (`www.`), or
/// nothing (`https://`); on any top-level domain, a name of two characters
/// or more, a letter among them (`rt.*`, not `a.*`, nor `1.`, an address's
/// first number).
fn names_a_site(host: &str) -> bool {
    let labels: Vec<&str> = host.split('.').collect();
    let Some(first) = labels
        .iter()
        .position(|label| label.bytes().any(|b| b.is_ascii_alphanumeric()))
    else {
        return false;
    };
    let mut named = &labels[first..];
    let any_domain = named
        .last()
        .is_some_and(|last| last.bytes().all(|b| b == b'*'));
    if any_domain {
        named = &named[..named.len() - 1];
    }
    if let Some(wild) = named.iter().rposition(|label| label.contains('*')) {
        named = &named[wild + 1..];
    }
    let shared = |label: &str| SHARED.contains(&label.to_ascii_lowercase().as_str());
    let country = |label: &str| label.len() == 2 && label.bytes().all(|b| b.is_ascii_alphabetic());
    match named {
        [] => false,
        [one] => {
            any_domain
                && !shared(one)
                && one.len() >= 2
                && one.bytes().any(|b| b.is_ascii_alphabetic())
        }
        [sld, tld] => !(shared(sld) && country(tld)),
        _ => true,
    }
}

/// The globs of an `@@` filter's pattern no match pattern can name
/// (`||music.amazon.`, `||www.google.*/search?`, `://192.168.`), as
/// exclude_globs take them, against the whole URL: `*` for the pattern's
/// wildcards, `^` and `?`, which only ever makes them match more. None for a
/// pattern that names no site (`*`, `|https://`, `||com^`).
fn exception_globs(pattern: &str) -> Option<Vec<String>> {
    let (anchored, start, rest) = if let Some(rest) = pattern.strip_prefix("||") {
        (true, "*://", rest)
    } else if let Some(rest) = pattern.strip_prefix('|') {
        (false, "", rest)
    } else {
        (false, "*", pattern)
    };
    let rest = rest.trim_end_matches('|');
    // The host: after `||`, or after a scheme's `://`, or else the pattern's
    // start, which may be the end of a longer name (`a.co` is in
    // nvidia.com): its first label names nothing of its own, as if it
    // had a wildcard before it (`ads.example.com/` names example.com, and
    // `example.com/`, `.online/` or `*.info^` nothing).
    let host = if anchored {
        rest.to_string()
    } else if let Some((_, after)) = rest.split_once("://") {
        after.to_string()
    } else {
        format!("*{rest}")
    };
    let host = host
        .split(['/', '^', '?', '|', ':'])
        .next()
        .unwrap_or_default();
    if !names_a_site(host) {
        return None;
    }
    let glob: String = rest
        .chars()
        .map(|c| if matches!(c, '^' | '?') { '*' } else { c })
        .collect::<String>()
        .to_ascii_lowercase();
    let globs = if anchored {
        vec![format!("{start}{glob}*"), format!("{start}*.{glob}*")]
    } else {
        vec![format!("{start}{glob}*")]
    };
    // One * for many: they match the same.
    Some(
        globs
            .into_iter()
            .map(|mut glob| {
                while glob.contains("**") {
                    glob = glob.replace("**", "*");
                }
                glob
            })
            .collect(),
    )
}

/// The places of an exception for one site of a hiding rule's list
/// (`example.com`, `google.*`), or of a network exception's pattern
/// (`||example.com^`, `://10.0.0.`); an error for a pattern that names no
/// one site.
pub fn place(pattern: &str, line: &str) -> Result<Places, String> {
    let mut found = Places::default();
    match exception_site(pattern) {
        Some(site) if site == "localhost" || names_a_site(&site) => {
            found.sites.insert(site);
            return Ok(found);
        }
        Some(_) => {}
        None => {
            if let Some(globs) = exception_globs(pattern) {
                found.globs.extend(globs);
                return Ok(found);
            }
        }
    }
    Err(format!(
        "{line}: an exception for no one site; taken, it would turn hiding \
         off on every page of a domain, or on all of them"
    ))
}

/// The places of a site in a hiding rule's list: `example.com`,
/// `sub.example.com`, `google.*`.
pub fn site(site: &str, line: &str) -> Result<Places, String> {
    place(&format!("||{site}^"), line)
}

/// The registries of a country's government, army and schools (gov.uk,
/// edu.au, go.jp): their names are public bodies', none for sale.
const PUBLIC: &[&str] = &["ac", "edu", "go", "gob", "gouv", "gov", "mil"];

/// The places of a site in a hiding exception's list, which takes one
/// selector off: a site as for site(), or one of the PUBLIC registries of
/// a country (`gov.uk#@#.ad-section`, all of the UK government's sites).
pub fn excepting_site(name: &str, line: &str) -> Result<Places, String> {
    site(name, line).or_else(|error| match name.split('.').collect::<Vec<_>>()[..] {
        [registry, country]
            if PUBLIC.contains(&registry)
                && country.len() == 2
                && country.bytes().all(|b| b.is_ascii_lowercase()) =>
        {
            Ok(Places {
                sites: [name.to_string()].into(),
                ..Places::default()
            })
        }
        _ => Err(error),
    })
}

/// Where the lists' network exceptions turn hiding off.
#[derive(Debug, Default, PartialEq)]
pub struct Off {
    /// No generic hiding: `$generichide`, `$elemhide`, `$document`.
    pub generic: Places,
    /// None of a site's own: `$specifichide`, `$elemhide`, `$document`.
    pub specific: Places,
}

/// The network exceptions (`@@`) of the lists that turn hiding off, by
/// their pattern or the sites of their `domain=`.
pub fn off(lists: &[&str]) -> Result<Off, String> {
    let mut found = Off::default();
    for line in lists.iter().flat_map(|list| list.lines()).map(str::trim) {
        let Some(filter) = line.strip_prefix("@@") else {
            continue;
        };
        if filter.contains("##") || filter.contains("#@#") {
            continue;
        }
        let (pattern, Some(options)) = filter
            .rsplit_once('$')
            .map_or((filter, None), |(p, o)| (p, Some(o)))
        else {
            continue;
        };
        let options: Vec<String> = options.split(',').map(str::to_ascii_lowercase).collect();
        let has = |names: &[&str]| options.iter().any(|o| names.contains(&o.as_str()));
        let all = has(&["elemhide", "ehide", "document", "doc"]);
        let generic = all || has(&["generichide", "ghide"]);
        let specific = all || has(&["specifichide", "shide"]);
        if !generic && !specific {
            continue;
        }
        // Sites named by domain=, or else the pattern's own.
        let named: Vec<&str> = options
            .iter()
            .filter_map(|o| {
                o.strip_prefix("domain=")
                    .or_else(|| o.strip_prefix("from="))
            })
            .flat_map(|list| list.split('|'))
            .filter(|site| !site.starts_with('~'))
            .collect();
        let mut places = Places::default();
        if !named.is_empty() {
            for name in named {
                places.extend(&site(name, line)?);
            }
        } else {
            places = place(pattern, line)?;
        }
        if generic {
            found.generic.extend(&places);
        }
        if specific {
            found.specific.extend(&places);
        }
    }
    Ok(found)
}

#[cfg(test)]
mod tests {
    use super::*;

    /// Where the hiding of <lists> and <ours> stays off, all entries'
    /// exclusions together.
    #[derive(Debug)]
    struct Found {
        patterns: Vec<String>,
        globs: Vec<String>,
    }

    fn exclusions(lists: &[&str], ours: &[String]) -> Result<Found, String> {
        let plan = crate::hiding::plan(lists, ours)?;
        let mut patterns = BTreeSet::new();
        let mut globs = BTreeSet::new();
        for entry in &plan.entries {
            patterns.extend(entry.exclude_matches.iter().cloned());
            globs.extend(entry.exclude_globs.iter().cloned());
        }
        Ok(Found {
            patterns: patterns.into_iter().collect(),
            globs: globs.into_iter().collect(),
        })
    }

    fn ours() -> Vec<String> {
        selectors(
            "/* a comment, with { and , */\nins.adsbygoogle,\n[id^=\"div-gpt-ad\"],\n[id^=\"taboola-\"],\n.OUTBRAIN {\n  display: none !important;\n}\n",
        )
    }

    #[test]
    fn the_stylesheets_selectors_are_read_without_its_comments() {
        assert_eq!(
            ours(),
            [
                "ins.adsbygoogle",
                "[id^=\"div-gpt-ad\"]",
                "[id^=\"taboola-\"]",
                ".OUTBRAIN"
            ]
        );
    }

    #[test]
    fn a_site_that_takes_generic_hiding_or_everything_off_keeps_its_page() {
        let list = "\
@@||apkmirror.com^$generichide
@@||Example.org^$ghide
@@||bing.com/search?$generichide
@@||whole.example^$document
@@://localhost/$generichide
@@$generichide,domain=a.example|b.example|~c.example
@@||ads.example^$script
";
        let found = exclusions(&[list], &ours()).unwrap();
        assert_eq!(
            found
                .patterns
                .iter()
                .map(String::as_str)
                .collect::<Vec<_>>(),
            [
                "*://*.a.example/*",
                "*://*.apkmirror.com/*",
                "*://*.b.example/*",
                "*://*.bing.com/*",
                "*://*.example.org/*",
                "*://*.localhost/*",
                "*://*.whole.example/*"
            ]
        );
    }

    #[test]
    fn what_a_match_pattern_cannot_name_becomes_globs() {
        let list = "\
@@://10.0.0.$generichide
@@://127.0.0.1$generichide
@@||music.amazon.$generichide
@@||www.google.*/search?$generichide
shop.*#@#ins.adsbygoogle
";
        let found = exclusions(&[list], &ours()).unwrap();
        assert!(found.patterns.is_empty(), "{:?}", found.patterns);
        assert_eq!(
            found.globs.iter().map(String::as_str).collect::<Vec<_>>(),
            [
                "*://*.music.amazon.*",
                "*://*.shop.*",
                "*://*.www.google.*/search*",
                "*://10.0.0.*",
                "*://127.0.0.1*",
                "*://music.amazon.*",
                "*://shop.*",
                "*://www.google.*/search*"
            ]
        );
    }

    #[test]
    fn an_exception_for_no_one_site_stops_the_build() {
        // A top-level domain, a registry's, a label many share, or nothing.
        for line in [
            "@@||com^$generichide",
            "@@|https://$generichide",
            "@@||*.com^$generichide",
            "@@*.com^$generichide",
            "@@*.com$generichide",
            "*.com#@#ins.adsbygoogle",
            "@@$generichide,domain=it",
            "com#@#ins.adsbygoogle",
            "@@*$generichide",
            "@@||*^$generichide",
            "@@^$generichide",
            "@@||co.uk^$generichide",
            "@@||*.co.uk^$generichide",
            "@@$generichide,domain=co.uk",
            "co.uk#@#ins.adsbygoogle",
            "@@*.info^$generichide",
            "@@.online/$generichide",
            "@@.co.uk/$generichide",
            "@@|https://www.$generichide",
            "@@|http://*.it/$generichide",
            "@@://*.com/$generichide",
            "@@|https://*$generichide",
            "@@||*.*^$generichide",
            "@@||xn--p1ai^$generichide",
            "@@/ads/*$generichide",
            "@@$generichide,domain=~example.com",
            "~example.com#@#ins.adsbygoogle",
            "@@$document",
            "@@|http:$generichide",
            "@@||com/$elemhide",
            "@@||COM^$GENERICHIDE",
        ] {
            assert!(exclusions(&[line], &ours()).is_err(), "{line} was taken");
        }
        // A label with a wildcard names none, nor those before it; a short
        // name on any top-level domain, or an address's first number, none;
        // an unanchored start may be the end of any name.
        for line in [
            "@@||*e*.*^$generichide",
            "@@||e*.*^$generichide",
            "@@||www*.$generichide",
            "@@|https://ww*.$generichide",
            "@@|https://*e*.*$generichide",
            "@@||*e*.com^$generichide",
            "@@||*a*.co.uk^$generichide",
            "@@||x*.co.uk^$generichide",
            "@@||co.*.uk^$generichide",
            "@@||example.c*^$generichide",
            "@@||a.*^$generichide",
            "@@||1.^$generichide",
            "@@||10.*^$generichide",
            "@@a.co^$generichide",
            "@@e.com^$generichide",
            "@@e*.com^$generichide",
            "@@example.com/$generichide",
        ] {
            assert!(exclusions(&[line], &ours()).is_err(), "{line} was taken");
        }
        // What stops for that says so, with the line.
        let error = exclusions(&["@@||co.uk^$generichide"], &ours()).unwrap_err();
        assert!(
            error.starts_with("@@||co.uk^$generichide: an exception for no one site"),
            "{error}"
        );
    }

    #[test]
    fn an_exception_for_one_site_is_taken() {
        for line in [
            "@@||example.co.uk^$generichide",
            "@@||sub.example.com^$generichide",
            "@@||example.com/path^$generichide",
            "@@|https://example.com/$generichide",
            "example.com,~sub.example.com#@#ins.adsbygoogle",
            "@@||localhost^$generichide",
            "@@||192.168.0.1^$generichide",
            "@@||example.*^$generichide",
            "@@||t.co^$generichide",
            "@@||x.com^$document",
            "@@$generichide,domain=example.com|~foo.example.com",
            "google.*#@#ins.adsbygoogle",
            "@@://10.0.0.$generichide",
            "@@|http://localhost:8080/$generichide",
            "@@|http://127.0.0.1^$generichide",
            "@@||amazon.*/gp/$generichide",
            "@@||music.amazon.$generichide",
            "@@||www.google.*/search?$generichide",
            "@@||cdn*.example.com^$generichide",
            "@@||rt.*^$generichide",
            "@@||my_site.example.com^$generichide",
            "@@ads.example.com/$generichide",
            // A hosting service's domain is a site to the rule, as easylist
            // means it.
            "@@||github.io^$generichide",
        ] {
            let found = exclusions(&[line], &ours()).unwrap_or_else(|e| panic!("{line}: {e}"));
            assert!(
                !found.patterns.is_empty() || !found.globs.is_empty(),
                "{line}: nothing"
            );
        }
        // A short name on any top-level domain is one, by its glob; an
        // address and localhost too, and a name after an unanchored start.
        let found = exclusions(
            &["@@||rt.*^$generichide\n@@://localhost/$generichide\n@@://10.0.0.$generichide\n@@ads.example.com/$generichide"],
            &ours(),
        )
        .unwrap();
        assert_eq!(
            found.patterns.iter().collect::<Vec<_>>(),
            ["*://*.localhost/*"]
        );
        assert_eq!(
            found.globs.iter().map(String::as_str).collect::<Vec<_>>(),
            [
                "*://*.rt.*",
                "*://10.0.0.*",
                "*://rt.*",
                "*ads.example.com/*"
            ]
        );
    }

    #[test]
    fn a_hiding_exception_counts_for_what_it_shares_with_the_stylesheet() {
        let list = "\
apkmirror.com,cdromance.com#@#ins.adsbygoogle[data-ad-slot]
amazon.com,mit.edu,olx.pl#@#[id^=\"div-gpt-ad\"]
indianexpress.com#@##taboola-below-article-1
news.example#@#div[id^=\"div-gpt-ad\"]
dailysportscar.com#@#.ad-wrap:not(#google_ads_iframe_checktag)
other.example#@#.ad-banner
deep.example#@#.content ins.adsbygoogle
xdpedia.com#@#div[id^=\"div-gpt\"]
wide.example#@#.adsbygoogle
divs.example#@#div.adsbygoogle
data.example#@#[data-ad]
";
        let found = exclusions(&[list], &ours()).unwrap();
        assert_eq!(
            found
                .patterns
                .iter()
                .map(String::as_str)
                .collect::<Vec<_>>(),
            [
                "*://*.amazon.com/*",
                "*://*.apkmirror.com/*",
                "*://*.cdromance.com/*",
                "*://*.indianexpress.com/*",
                "*://*.mit.edu/*",
                "*://*.news.example/*",
                "*://*.olx.pl/*",
                "*://*.wide.example/*",
                "*://*.xdpedia.com/*"
            ]
        );
    }

    #[test]
    fn a_list_that_stops_hiding_one_of_ours_everywhere_stops_the_build() {
        let error = exclusions(&["#@#.OUTBRAIN"], &ours()).unwrap_err();
        assert!(error.contains(".OUTBRAIN"), "{error}");
    }

    #[test]
    fn a_countrys_government_or_schools_are_one_site_to_a_hiding_exception() {
        let found = exclusions(&["gov.uk,edu.au#@#ins.adsbygoogle"], &ours()).unwrap();
        assert_eq!(found.patterns, ["*://*.edu.au/*", "*://*.gov.uk/*"]);
        // Not to a network exception, which takes all hiding off.
        assert!(exclusions(&["@@||gov.uk^$generichide"], &ours()).is_err());
    }
}
