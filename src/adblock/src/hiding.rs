//! Where the stylesheet stays off: the sites a list says not to hide
//! anything on, or not what the stylesheet hides, as Chrome's match
//! patterns for the content script's exclude_matches.
//!
//! The stylesheet (extension/hide.css) is injected on every page, and the
//! lists know pages where hiding breaks something. Three kinds of their
//! lines say so, and each of those sites gets `*://*.<site>/*`:
//!
//! - `@@||site^$generichide` (or `$elemhide`, `$ghide`, `$ehide`): no
//!   generic hiding there, which is all the stylesheet does;
//! - `@@||site^$document`: nothing of the blocker's there at all;
//! - `site,site#@#selector`, where the selector is one the stylesheet has
//!   (`#@#[id^="div-gpt-ad"]`), or a narrower form of one
//!   (`#@#ins.adsbygoogle[data-ad-slot]`, `#@##taboola-below-article-1`):
//!   that site shows that box on purpose.
//!
//! An exception for a path is taken for its whole site, the safe side: the
//! stylesheet is off on more pages, never on more. What a match pattern
//! cannot say (`example.*`, `://10.0.0.`, a host with a wildcard) becomes
//! globs, for exclude_globs; what neither can (a pattern of a few letters)
//! is left out and counted.

use std::collections::BTreeSet;

use crate::filter::plain_domain;

#[derive(Debug, Default, PartialEq)]
pub struct Exclusions {
    /// The match patterns, sorted: exclude_matches.
    pub patterns: BTreeSet<String>,
    /// What a match pattern cannot say, as globs: exclude_globs.
    pub globs: BTreeSet<String>,
}

impl Exclusions {
    /// `{"matches": [...], "globs": [...]}`.
    pub fn to_json(&self) -> String {
        let list = |set: &BTreeSet<String>| {
            let quoted: Vec<String> = set.iter().map(|p| format!("{p:?}")).collect();
            format!("[{}]", quoted.join(","))
        };
        format!(
            "{{\"matches\":{},\"globs\":{}}}\n",
            list(&self.patterns),
            list(&self.globs)
        )
    }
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
fn concerns(selector: &str, ours: &str) -> bool {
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

/// Whether a host names some site: two labels or more, one of them before
/// the last with a letter or digit (`music.amazon.`, `www.google.*`,
/// `shop.*`, `10.0.0.`), never a top-level domain alone (`com`, `*.com`) or
/// nothing (`https://`), which would take in every page under it, or all.
fn names_a_site(host: &str) -> bool {
    let labels: Vec<&str> = host.split('.').collect();
    labels.len() >= 2
        && labels[..labels.len() - 1]
            .iter()
            .any(|label| label.bytes().any(|b| b.is_ascii_alphanumeric()))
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
    // The host: after `||`, or after a scheme's `://`.
    let host = if anchored {
        Some(rest)
    } else {
        rest.split_once("://").map(|(_, after)| after)
    }
    .map(|after| {
        after
            .split(['/', '^', '?', '|', ':'])
            .next()
            .unwrap_or_default()
    });
    let literal = rest.chars().filter(|c| c.is_ascii_alphanumeric()).count();
    let names = match host {
        Some(host) => names_a_site(host),
        None => rest.contains('.'),
    };
    if literal < 4 || !names {
        return None;
    }
    let mut glob: String = rest
        .chars()
        .map(|c| if matches!(c, '^' | '?') { '*' } else { c })
        .collect();
    glob.push('*');
    while glob.contains("**") {
        glob = glob.replace("**", "*");
    }
    let glob = glob.to_ascii_lowercase();
    Some(if anchored {
        vec![format!("{start}{glob}"), format!("{start}*.{glob}")]
    } else {
        vec![format!("{start}{glob}")]
    })
}

/// The exclusions the lists ask for, for a stylesheet of <ours>. An error
/// when a list stops hiding one of ours everywhere, so that it comes out of
/// the stylesheet rather than stay on against the list; and for an
/// exception too broad to take (all of .com, every https page), which would
/// turn the stylesheet off far beyond any one site.
pub fn exclusions(lists: &[&str], ours: &[String]) -> Result<Exclusions, String> {
    let mut found = Exclusions::default();
    // A site by its match pattern, or else by the globs of its pattern.
    let add = |pattern: &str, line: &str, found: &mut Exclusions| {
        match exception_site(pattern) {
            Some(site) if names_a_site(&site) || site == "localhost" => {
                found.patterns.insert(format!("*://*.{site}/*"));
                return Ok(());
            }
            Some(_) => {}
            None => {
                if let Some(globs) = exception_globs(pattern) {
                    found.globs.extend(globs);
                    return Ok(());
                }
            }
        }
        Err(format!(
            "{line}: an exception for no one site; taken, it would turn the stylesheet \
             off on every page of a domain, or on all of them"
        ))
    };
    for line in lists.iter().flat_map(|list| list.lines()).map(str::trim) {
        if let Some((sites, selector)) = line.split_once("#@#") {
            let selector = selector.trim();
            if !ours.iter().any(|o| concerns(selector, o)) {
                continue;
            }
            let sites: Vec<&str> = sites
                .split(',')
                .filter(|s| !s.is_empty() && !s.starts_with('~'))
                .collect();
            if sites.is_empty() {
                return Err(format!(
                    "the lists no longer hide {selector} anywhere: take it out of the stylesheet"
                ));
            }
            for site in sites {
                add(&format!("||{site}^"), line, &mut found)?;
            }
            continue;
        }
        let Some(filter) = line.strip_prefix("@@") else {
            continue;
        };
        let (pattern, Some(options)) = filter
            .rsplit_once('$')
            .map_or((filter, None), |(p, o)| (p, Some(o)))
        else {
            continue;
        };
        let options: Vec<&str> = options.split(',').collect();
        let off = options.iter().any(|o| {
            matches!(
                o.to_ascii_lowercase().as_str(),
                "generichide" | "ghide" | "elemhide" | "ehide" | "document" | "doc"
            )
        });
        if !off {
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
        if !named.is_empty() {
            for site in named {
                add(&format!("||{site}^"), line, &mut found)?;
            }
        } else {
            add(pattern, line, &mut found)?;
        }
    }
    Ok(found)
}

#[cfg(test)]
mod tests {
    use super::*;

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
        for line in [
            "@@||com^$generichide",
            "@@||*.com^$generichide",
            "@@|https://$generichide",
            "@@|http://*.it/$generichide",
            "@@*$generichide",
            "@@$generichide",
            "@@|ab$generichide",
            "@@$generichide,domain=it",
            "com#@#ins.adsbygoogle",
        ] {
            let error = exclusions(&[line], &ours()).unwrap_err();
            assert!(error.starts_with(line), "{line}: {error}");
        }
        // localhost is one site, and an address's start some.
        let found = exclusions(
            &["@@://localhost/$generichide\n@@://10.0.0.$generichide"],
            &ours(),
        )
        .unwrap();
        assert_eq!(found.patterns.len(), 1);
        assert_eq!(found.globs.len(), 1);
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
    fn the_patterns_are_a_json_array() {
        let found = exclusions(
            &["@@||a.example^$generichide\n@@||shopping.*^$generichide"],
            &ours(),
        )
        .unwrap();
        assert_eq!(
            found.to_json(),
            "{\"matches\":[\"*://*.a.example/*\"],\"globs\":[\"*://*.shopping.*\",\"*://shopping.*\"]}\n"
        );
        assert_eq!(
            Exclusions::default().to_json(),
            "{\"matches\":[],\"globs\":[]}\n"
        );
    }
}
