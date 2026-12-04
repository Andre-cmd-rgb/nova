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
//! cannot say (`example.*`, `://10.0.0.`, a host with a wildcard) is left
//! out and counted.

use std::collections::BTreeSet;

use crate::filter::plain_domain;

#[derive(Debug, Default, PartialEq)]
pub struct Exclusions {
    /// The match patterns, sorted.
    pub patterns: BTreeSet<String>,
    /// Exceptions a match pattern cannot say.
    pub left_out: usize,
}

impl Exclusions {
    pub fn to_json(&self) -> String {
        let quoted: Vec<String> = self.patterns.iter().map(|p| format!("{p:?}")).collect();
        format!("[{}]\n", quoted.join(","))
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

/// Whether hiding <ours> hides what the exception's <selector> names: the
/// same selector, ours narrowed by attributes, or ours with a tag before it;
/// `#name` for ours `[id^="prefix"]` when name starts with the prefix. A
/// selector with more to it (descendants, :not) is another's.
fn concerns(selector: &str, ours: &str) -> bool {
    if selector.contains(|c: char| c.is_whitespace() || matches!(c, '>' | '+' | '~' | ':' | ',')) {
        return false;
    }
    let narrows = |selector: &str| {
        selector == ours
            || selector
                .strip_prefix(ours)
                .is_some_and(|rest| rest.starts_with('['))
    };
    if narrows(selector) {
        return true;
    }
    // A tag before it: div[id^="div-gpt-ad"] is ours [id^="div-gpt-ad"].
    let untagged = selector.trim_start_matches(|c: char| c.is_ascii_alphanumeric() || c == '-');
    if untagged != selector
        && !ours.starts_with(|c: char| c.is_ascii_alphanumeric())
        && narrows(untagged)
    {
        return true;
    }
    // #div-gpt-ad-123 is one of [id^="div-gpt-ad"].
    if let (Some(prefix), Some(id)) = (
        ours.strip_prefix("[id^=\"")
            .and_then(|o| o.strip_suffix("\"]")),
        untagged.strip_prefix('#'),
    ) {
        let id = id.split('[').next().unwrap_or(id);
        return id.starts_with(prefix) && !id.contains(['.', '#']);
    }
    false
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

/// The exclusions the lists ask for, for a stylesheet of <ours>: an error
/// when a list stops hiding one of ours everywhere, so that it comes out of
/// the stylesheet rather than stay on against the list.
pub fn exclusions(lists: &[&str], ours: &[String]) -> Result<Exclusions, String> {
    let mut found = Exclusions::default();
    let add = |site: Option<String>, found: &mut Exclusions| match site {
        Some(site) => {
            found.patterns.insert(format!("*://*.{site}/*"));
        }
        None => found.left_out += 1,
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
                add(exception_site(&format!("||{site}")), &mut found);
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
                add(exception_site(&format!("||{site}")), &mut found);
            }
        } else {
            add(exception_site(pattern), &mut found);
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
        assert_eq!(found.left_out, 0);
    }

    #[test]
    fn what_a_match_pattern_cannot_name_is_left_out_and_counted() {
        let list = "\
@@://10.0.0.$generichide
@@://127.0.0.1$generichide
@@||music.amazon.$generichide
@@||cdn*.example/x?$generichide
shop.*#@#ins.adsbygoogle
";
        let found = exclusions(&[list], &ours()).unwrap();
        assert!(found.patterns.is_empty(), "{:?}", found.patterns);
        assert_eq!(found.left_out, 5);
    }

    #[test]
    fn a_hiding_exception_counts_only_for_what_the_stylesheet_hides() {
        let list = "\
apkmirror.com,cdromance.com#@#ins.adsbygoogle[data-ad-slot]
amazon.com,mit.edu,olx.pl#@#[id^=\"div-gpt-ad\"]
indianexpress.com#@##taboola-below-article-1
news.example#@#div[id^=\"div-gpt-ad\"]
dailysportscar.com#@#.ad-wrap:not(#google_ads_iframe_checktag)
other.example#@#.ad-banner
deep.example#@#.content ins.adsbygoogle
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
                "*://*.olx.pl/*"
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
        let found = exclusions(&["@@||a.example^$generichide"], &ours()).unwrap();
        assert_eq!(found.to_json(), "[\"*://*.a.example/*\"]\n");
        assert_eq!(Exclusions::default().to_json(), "[]\n");
    }
}
