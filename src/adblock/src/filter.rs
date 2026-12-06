//! One line of a filter list (Adblock Plus syntax, as EasyList writes it),
//! read as Chrome's blocking rules (declarativeNetRequest).
//!
//! A filter Chrome's rules cannot say as the list means it is left out, never
//! guessed at: element hiding (hiding.rs makes stylesheets of it), regular
//! expressions Chrome would refuse (regex.rs), popups, whole pages, and
//! options that need a script. A filter that would be broader without what
//! it cannot say is left out too, so a rule never blocks more than its
//! filter.
//!
//! A filter that redirects (`$redirect=noop.js`, `$rewrite=abp-resource:
//! blank-mp4`) sends the request to one of the extension's stand-ins, files
//! that do nothing: an empty script, an empty text, a clear pixel, a blank
//! video. A page waiting for what it asked for gets an answer and goes on;
//! no stand-in runs a script. A name with no stand-in stops the build.

/// What a rule does with a request it matches.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash, PartialOrd, Ord)]
pub enum Action {
    Block,
    /// An exception: the request goes through.
    Allow,
    /// An exception for a page or frame and everything it loads.
    AllowAllRequests,
    /// To a stand-in: its path in the extension.
    Redirect(&'static str),
}

impl Action {
    pub fn name(self) -> &'static str {
        match self {
            Action::Block => "block",
            Action::Allow => "allow",
            Action::AllowAllRequests => "allowAllRequests",
            Action::Redirect(_) => "redirect",
        }
    }
}

/// A rule's condition, in Chrome's terms. Lists are sorted, so two rules that
/// differ only in their order compare equal.
#[derive(Clone, Debug, Default, PartialEq, Eq, Hash, PartialOrd, Ord)]
pub struct Condition {
    pub url_filter: Option<String>,
    pub regex_filter: Option<String>,
    pub case_sensitive: bool,
    pub request_domains: Vec<String>,
    pub initiator_domains: Vec<String>,
    pub excluded_initiator_domains: Vec<String>,
    pub resource_types: Vec<&'static str>,
    pub excluded_resource_types: Vec<&'static str>,
    pub domain_type: Option<&'static str>,
    pub request_methods: Vec<&'static str>,
    pub excluded_request_methods: Vec<&'static str>,
}

#[derive(Clone, Debug, PartialEq, Eq, Hash, PartialOrd, Ord)]
pub struct Rule {
    pub action: Action,
    pub priority: u32,
    pub condition: Condition,
}

/// As in the lists: a redirect wins over a block of the same request, an
/// exception over both, and `$important` over exceptions, its redirect over
/// its block. Chrome takes the rule of the highest priority.
pub const PRIORITY: u32 = 1;
pub const PRIORITY_REDIRECT: u32 = 2;
pub const PRIORITY_EXCEPTION: u32 = 3;
pub const PRIORITY_IMPORTANT: u32 = 4;
pub const PRIORITY_IMPORTANT_REDIRECT: u32 = 5;

/// The stand-ins, under the extension's stand-ins/, for each name the lists
/// redirect to. Scripts that pages call (chartbeat.js, googletagmanager_gtm.js,
/// fingerprint2.js) get the empty one too: a stand-in that does what they
/// do would be a script in the page.
pub fn stand_in(name: &str) -> Option<&'static str> {
    Some(match name.strip_prefix("abp-resource:").unwrap_or(name) {
        "noop.js"
        | "noopjs"
        | "blank-js"
        | "chartbeat.js"
        | "fingerprint2.js"
        | "googletagmanager_gtm.js" => "/stand-ins/noop.js",
        "noop.json" | "noopjson" => "/stand-ins/noop.json",
        "noop.txt" | "nooptext" | "blank-text" => "/stand-ins/noop.txt",
        "1x1.gif" | "1x1-transparent.gif" | "1x1-transparent-gif" => "/stand-ins/1x1.gif",
        "blank-mp4" | "noopmp4-1s" | "noop-1s.mp4" => "/stand-ins/blank.mp4",
        _ => return None,
    })
}

/// Why a filter was left out.
#[derive(Clone, Debug, PartialEq, Eq, Hash, PartialOrd, Ord)]
pub enum Skip {
    /// Element hiding, or an exception from it.
    Cosmetic,
    /// A regular expression Chrome would refuse.
    Regex,
    /// Only popups, which Chrome's rules cannot block.
    Popup,
    /// A whole page: blocked, it would be an error page in its place.
    Document,
    /// An option Chrome's rules have no word for, or that needs a script.
    Option(String),
    /// A pattern Chrome's rules cannot take (not ASCII, a `|` inside).
    Pattern,
    /// A site in `domain=` that is no plain name (`example.*`).
    Domain,
    /// Nothing left to narrow it: it would block everywhere.
    TooBroad,
    /// A redirect to a name with no stand-in: not left out, an error.
    NoStandIn(String),
}

pub enum Parsed {
    /// A comment, a header or an empty line.
    Nothing,
    Rules(Vec<Rule>),
    Skipped(Skip),
    /// A filter that stops the build: it says why.
    Error(String),
}

/// The types a filter can name, the page itself and popups aside.
fn resource_type(name: &str) -> Option<&'static str> {
    Some(match name {
        "script" => "script",
        "image" => "image",
        "stylesheet" | "css" => "stylesheet",
        "object" => "object",
        "xmlhttprequest" | "xhr" => "xmlhttprequest",
        "subdocument" | "frame" => "sub_frame",
        "ping" | "beacon" => "ping",
        "media" => "media",
        "font" => "font",
        "websocket" => "websocket",
        "webtransport" => "webtransport",
        "webbundle" => "webbundle",
        "other" => "other",
        _ => return None,
    })
}

const METHODS: [&str; 8] = [
    "connect", "delete", "get", "head", "options", "patch", "post", "put",
];

/// Is the line element hiding (`##`, `#@#`, `#?#`, `#$#`, `#%#` and their
/// exceptions) rather than a network filter?
fn is_cosmetic(line: &str) -> bool {
    [
        "##", "#@#", "#?#", "#@?#", "#$#", "#@$#", "#$?#", "#@$?#", "#%#", "#@%#",
    ]
    .iter()
    .any(|marker| line.contains(marker))
}

/// A site's name as Chrome's rules take it: lower case ASCII letters,
/// digits, dots, hyphens and underscores, no empty label.
pub fn plain_domain(name: &str) -> bool {
    !name.is_empty()
        && name.len() <= 253
        && name.bytes().all(|b| {
            b.is_ascii_lowercase() || b.is_ascii_digit() || matches!(b, b'.' | b'-' | b'_')
        })
        && name.split('.').all(|label| !label.is_empty())
}

/// `||name^` alone: every request to the site and its subdomains, which is
/// what a rule's requestDomains matches.
fn site_pattern(pattern: &str) -> Option<String> {
    let name = pattern
        .strip_prefix("||")?
        .strip_suffix('^')?
        .to_ascii_lowercase();
    plain_domain(&name).then_some(name)
}

/// A pattern as Chrome's urlFilter takes it: the same syntax (`*`, `^`, `|`
/// and `||` anchors), in printable ASCII, a `|` only at either end.
fn url_filter(pattern: &str) -> Option<String> {
    if pattern.is_empty() || !pattern.bytes().all(|b| (0x21..0x7f).contains(&b)) {
        return None;
    }
    let start = if pattern.starts_with("||") {
        2
    } else if pattern.starts_with('|') {
        1
    } else {
        0
    };
    let body = &pattern[start..];
    let body = body.strip_suffix('|').unwrap_or(body);
    if body.contains('|') || (start == 2 && body.starts_with('*')) || body.is_empty() {
        return None;
    }
    Some(pattern.to_string())
}

/// Splits `pattern$options` at the `$` that starts the options.
fn split_options(text: &str) -> (&str, Option<&str>) {
    match text.rfind('$') {
        Some(at) => (&text[..at], Some(&text[at + 1..])),
        None => (text, None),
    }
}

/// The filter a `$badfilter` line takes back: the same line without that
/// option.
pub fn badfilter_target(line: &str) -> Option<String> {
    let line = line.trim();
    let (pattern, options) = split_options(line);
    let options = options?;
    let mut kept = Vec::new();
    let mut found = false;
    for option in options.split(',') {
        if option == "badfilter" {
            found = true;
        } else {
            kept.push(option);
        }
    }
    if !found {
        return None;
    }
    Some(if kept.is_empty() {
        pattern.to_string()
    } else {
        format!("{pattern}${}", kept.join(","))
    })
}

#[derive(Default)]
struct Options {
    types: Vec<&'static str>,
    not_types: Vec<&'static str>,
    document: bool,
    popup: bool,
    domains: Vec<String>,
    not_domains: Vec<String>,
    domain_type: Option<&'static str>,
    methods: Vec<&'static str>,
    not_methods: Vec<&'static str>,
    case_sensitive: bool,
    important: bool,
    cosmetic: bool,
    redirect: Option<String>,
}

fn parse_options(text: &str) -> Result<Options, Skip> {
    let mut o = Options::default();
    for option in text.split(',') {
        let (name, value) = match option.split_once('=') {
            Some((name, value)) => (name, Some(value)),
            None => (option, None),
        };
        let (negated, name) = match name.strip_prefix('~') {
            Some(name) => (true, name),
            None => (false, name),
        };
        match (name, value) {
            ("third-party" | "3p", None) => {
                o.domain_type = Some(if negated { "firstParty" } else { "thirdParty" })
            }
            ("first-party" | "1p", None) => {
                o.domain_type = Some(if negated { "thirdParty" } else { "firstParty" })
            }
            ("match-case", None) if !negated => o.case_sensitive = true,
            ("important", None) if !negated => o.important = true,
            ("document" | "doc", None) => {
                // ~document narrows nothing: a rule never takes the page
                // itself unless asked to.
                if !negated {
                    o.document = true;
                }
            }
            ("popup", None) => {
                if !negated {
                    o.popup = true;
                }
            }
            (
                "elemhide" | "ehide" | "generichide" | "ghide" | "specifichide" | "shide"
                | "genericblock",
                None,
            ) => o.cosmetic = true,
            ("domain" | "from", Some(list)) if !negated => {
                for site in list.split('|') {
                    let (not, site) = match site.strip_prefix('~') {
                        Some(site) => (true, site),
                        None => (false, site),
                    };
                    let site = site.to_ascii_lowercase();
                    if !plain_domain(&site) {
                        return Err(Skip::Domain);
                    }
                    if not {
                        o.not_domains.push(site);
                    } else {
                        o.domains.push(site);
                    }
                }
            }
            ("redirect", Some(name)) if !negated => o.redirect = Some(name.to_string()),
            ("rewrite", Some(name)) if !negated && name.starts_with("abp-resource:") => {
                o.redirect = Some(name.to_string())
            }
            ("method", Some(list)) if !negated => {
                for method in list.split('|') {
                    let (not, method) = match method.strip_prefix('~') {
                        Some(method) => (true, method),
                        None => (false, method),
                    };
                    let Some(&method) = METHODS.iter().find(|&&m| m == method.to_ascii_lowercase())
                    else {
                        return Err(Skip::Option(format!("method={method}")));
                    };
                    if not {
                        o.not_methods.push(method);
                    } else {
                        o.methods.push(method);
                    }
                }
            }
            (name, None) => match resource_type(name) {
                Some(kind) if negated => o.not_types.push(kind),
                Some(kind) => o.types.push(kind),
                None => return Err(Skip::Option(name.to_string())),
            },
            (name, Some(_)) => return Err(Skip::Option(name.to_string())),
        }
    }
    Ok(o)
}

fn sorted<T: Ord>(mut list: Vec<T>) -> Vec<T> {
    list.sort();
    list.dedup();
    list
}

/// Reads one line of a filter list.
pub fn parse(line: &str) -> Parsed {
    let line = line.trim();
    if line.is_empty() || line.starts_with('!') || line.starts_with('[') {
        return Parsed::Nothing;
    }
    if is_cosmetic(line) {
        return Parsed::Skipped(Skip::Cosmetic);
    }
    match rules(line) {
        Ok(rules) => Parsed::Rules(rules),
        Err(Skip::NoStandIn(name)) => {
            Parsed::Error(format!("{line}: no stand-in for {name} in the extension"))
        }
        Err(skip) => Parsed::Skipped(skip),
    }
}

fn rules(line: &str) -> Result<Vec<Rule>, Skip> {
    let (exception, text) = match line.strip_prefix("@@") {
        Some(text) => (true, text),
        None => (false, line),
    };
    // A pattern between slashes is a regular expression, its options after
    // them (`/^https?:\/\/ads\./$script`), or none (`/ads[0-9]$/`).
    let (pattern, options) = split_options(text);
    let regex = |p: &str| p.len() > 2 && p.starts_with('/') && p.ends_with('/');
    let (pattern, options, expression) = if regex(pattern) {
        (pattern, options, Some(&pattern[1..pattern.len() - 1]))
    } else if regex(text) {
        (text, None, Some(&text[1..text.len() - 1]))
    } else {
        (pattern, options, None)
    };
    let o = match options {
        Some(options) => parse_options(options)?,
        None => Options::default(),
    };
    if o.cosmetic {
        return Err(Skip::Cosmetic);
    }
    let redirect = match &o.redirect {
        Some(_) if exception => return Err(Skip::Option("redirect".into())),
        Some(name) => Some(stand_in(name).ok_or_else(|| Skip::NoStandIn(name.clone()))?),
        None => None,
    };

    let mut condition = Condition {
        case_sensitive: o.case_sensitive,
        initiator_domains: sorted(o.domains),
        excluded_initiator_domains: sorted(o.not_domains),
        domain_type: o.domain_type,
        request_methods: sorted(o.methods),
        excluded_request_methods: sorted(o.not_methods),
        ..Condition::default()
    };
    // `*` or nothing: any address, narrowed by the options alone.
    let any_url = pattern.is_empty() || pattern.chars().all(|c| c == '*');
    if let Some(expression) = expression {
        crate::regex::check(expression).map_err(|_| Skip::Regex)?;
        condition.regex_filter = Some(expression.to_string());
    } else if !any_url {
        match site_pattern(pattern).filter(|_| !o.case_sensitive) {
            Some(site) => condition.request_domains = vec![site],
            None => condition.url_filter = Some(url_filter(pattern).ok_or(Skip::Pattern)?),
        }
    }
    if condition.url_filter.is_none() && condition.regex_filter.is_none() {
        condition.case_sensitive = false;
    }

    let priority = match (exception, o.important, redirect.is_some()) {
        (true, _, _) => PRIORITY_EXCEPTION,
        (false, true, true) => PRIORITY_IMPORTANT_REDIRECT,
        (false, true, false) => PRIORITY_IMPORTANT,
        (false, false, true) => PRIORITY_REDIRECT,
        (false, false, false) => PRIORITY,
    };
    let block = redirect.map_or(Action::Block, Action::Redirect);
    let types = sorted(
        o.types
            .iter()
            .copied()
            .filter(|t| !o.not_types.contains(t))
            .collect::<Vec<_>>(),
    );
    let not_types = sorted(o.not_types);
    // Named types it has left once the page and popups are taken out.
    let named = !o.types.is_empty() || o.document || o.popup;
    let mut out = Vec::new();

    if exception && o.document {
        out.push(Rule {
            action: Action::AllowAllRequests,
            priority,
            condition: Condition {
                resource_types: vec!["main_frame", "sub_frame"],
                ..condition.clone()
            },
        });
    }
    if named {
        if !types.is_empty() {
            out.push(Rule {
                action: if exception { Action::Allow } else { block },
                priority,
                condition: Condition {
                    resource_types: types,
                    ..condition.clone()
                },
            });
        }
    } else {
        // Every type but those named with ~, and never the page itself.
        let mut excluded = not_types;
        if !excluded.is_empty() {
            excluded.push("main_frame");
        }
        out.push(Rule {
            action: if exception { Action::Allow } else { block },
            priority,
            condition: Condition {
                excluded_resource_types: sorted(excluded),
                ..condition.clone()
            },
        });
    }

    if out.is_empty() {
        return Err(if o.document {
            Skip::Document
        } else if o.popup {
            Skip::Popup
        } else {
            Skip::TooBroad
        });
    }
    let narrowed = condition.url_filter.is_some()
        || condition.regex_filter.is_some()
        || !condition.request_domains.is_empty()
        || !condition.initiator_domains.is_empty();
    if !exception && !narrowed {
        return Err(Skip::TooBroad);
    }
    Ok(out)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn one(line: &str) -> Rule {
        match parse(line) {
            Parsed::Rules(mut rules) if rules.len() == 1 => rules.remove(0),
            Parsed::Rules(rules) => panic!("{line}: {} rules", rules.len()),
            Parsed::Skipped(skip) => panic!("{line}: left out, {skip:?}"),
            Parsed::Nothing => panic!("{line}: nothing"),
            Parsed::Error(error) => panic!("{error}"),
        }
    }

    /// Chrome's resource types, in the order its documentation lists them.
    const RESOURCE_TYPES: [&str; 15] = [
        "main_frame",
        "sub_frame",
        "stylesheet",
        "script",
        "image",
        "font",
        "object",
        "xmlhttprequest",
        "ping",
        "csp_report",
        "media",
        "websocket",
        "webtransport",
        "webbundle",
        "other",
    ];

    #[test]
    fn every_type_a_filter_names_is_one_of_chromes() {
        for name in [
            "script",
            "image",
            "stylesheet",
            "css",
            "object",
            "xmlhttprequest",
            "xhr",
            "subdocument",
            "frame",
            "ping",
            "beacon",
            "media",
            "font",
            "websocket",
            "webtransport",
            "webbundle",
            "other",
        ] {
            assert!(
                RESOURCE_TYPES.contains(&resource_type(name).unwrap()),
                "{name}"
            );
        }
    }

    fn skipped(line: &str) -> Skip {
        match parse(line) {
            Parsed::Skipped(skip) => skip,
            _ => panic!("{line}: not left out"),
        }
    }

    #[test]
    fn a_site_is_a_request_domain() {
        let rule = one("||ads.example.com^");
        assert_eq!(rule.action, Action::Block);
        assert_eq!(rule.priority, PRIORITY);
        assert_eq!(rule.condition.request_domains, ["ads.example.com"]);
        assert_eq!(rule.condition.url_filter, None);
        assert!(
            rule.condition.resource_types.is_empty()
                && rule.condition.excluded_resource_types.is_empty()
        );
    }

    #[test]
    fn a_pattern_is_a_url_filter_as_written() {
        for pattern in [
            "||example.com/ads/",
            "/banner/*/img^",
            "|https://x.com/ad.js|",
            "&ad_type=",
            "-ad-300x250.",
        ] {
            assert_eq!(one(pattern).condition.url_filter.as_deref(), Some(pattern));
        }
    }

    #[test]
    fn options_narrow_the_rule() {
        let rule = one("||track.example^$script,image,third-party,domain=a.com|~b.a.com");
        assert_eq!(rule.condition.request_domains, ["track.example"]);
        assert_eq!(rule.condition.resource_types, ["image", "script"]);
        assert_eq!(rule.condition.domain_type, Some("thirdParty"));
        assert_eq!(rule.condition.initiator_domains, ["a.com"]);
        assert_eq!(rule.condition.excluded_initiator_domains, ["b.a.com"]);
        assert_eq!(
            one("/ad.js$~third-party").condition.domain_type,
            Some("firstParty")
        );
        assert_eq!(
            one("/ad.js$xhr").condition.resource_types,
            ["xmlhttprequest"]
        );
        assert_eq!(
            one("/ad.js$subdocument").condition.resource_types,
            ["sub_frame"]
        );
    }

    #[test]
    fn types_taken_out_leave_the_page_out_too() {
        let rule = one("/ads/banner.$~image,~script");
        assert!(rule.condition.resource_types.is_empty());
        assert_eq!(
            rule.condition.excluded_resource_types,
            ["image", "main_frame", "script"]
        );
        let rule = one("/ads/banner.$script,~script,image");
        assert_eq!(rule.condition.resource_types, ["image"]);
    }

    #[test]
    fn exceptions_allow_and_important_blocks_win_over_them() {
        let allow = one("@@||example.com/ads.js$script");
        assert_eq!(allow.action, Action::Allow);
        let block = one("||example.com/ads.js$script");
        assert!(allow.priority > block.priority);
        let important = one("||ads.example^$important");
        assert_eq!(important.action, Action::Block);
        assert!(important.priority > allow.priority);
    }

    #[test]
    fn a_redirect_sends_the_request_to_a_stand_in() {
        let rule = one("||static.chartbeat.com/js/chartbeat.js$redirect=chartbeat.js,script");
        assert_eq!(rule.action, Action::Redirect("/stand-ins/noop.js"));
        assert_eq!(rule.condition.resource_types, ["script"]);
        for (line, path) in [
            ("||x.example^$redirect=noopjs,script", "/stand-ins/noop.js"),
            (
                "||x.example^$redirect=noopjson,xmlhttprequest",
                "/stand-ins/noop.json",
            ),
            (
                "||x.example^$image,redirect=nooptext",
                "/stand-ins/noop.txt",
            ),
            (
                "||x.example^$redirect=noop.txt,xmlhttprequest",
                "/stand-ins/noop.txt",
            ),
            (
                "||x.example/t.gif?$image,redirect=1x1.gif",
                "/stand-ins/1x1.gif",
            ),
            (
                "||x.example^$rewrite=abp-resource:blank-js",
                "/stand-ins/noop.js",
            ),
            (
                "||x.example/*.mp4$rewrite=abp-resource:blank-mp4,domain=a.example",
                "/stand-ins/blank.mp4",
            ),
        ] {
            assert_eq!(one(line).action, Action::Redirect(path), "{line}");
        }
        // It wins over a block of the same request, an exception over it,
        // and $important over an exception.
        let block = one("||chartbeat.com^$third-party");
        let allow = one("@@||static.chartbeat.com^");
        let important = one("||x.example^$important,redirect=noop.js,script");
        assert!(block.priority < rule.priority && rule.priority < allow.priority);
        assert!(allow.priority < important.priority);
        assert!(one("||x.example^$important,script").priority < important.priority);
        // An exception's redirect, or one only where another filter blocks,
        // is left out; a name with no stand-in stops the build.
        assert_eq!(
            skipped("@@||x.example^$redirect=noop.js"),
            Skip::Option("redirect".into())
        );
        assert_eq!(
            skipped("||x.example^$redirect-rule=noop.js"),
            Skip::Option("redirect-rule".into())
        );
        assert!(matches!(
            parse("||x.example^$redirect=amazon_apstag.js,script"),
            Parsed::Error(e) if e.contains("amazon_apstag.js")
        ));
    }

    #[test]
    fn a_regular_expression_chrome_takes_is_a_regex_filter() {
        let rule = one("/^https?:\\/\\/.*\\.(club|xyz|top|casa)\\//$script,third-party");
        assert_eq!(
            rule.condition.regex_filter.as_deref(),
            Some("^https?:\\/\\/.*\\.(club|xyz|top|casa)\\/")
        );
        assert_eq!(rule.condition.url_filter, None);
        assert_eq!(rule.condition.resource_types, ["script"]);
        assert_eq!(
            one("/ads[0-9]$/").condition.regex_filter.as_deref(),
            Some("ads[0-9]$")
        );
        assert_eq!(one("@@/ads/$script").action, Action::Allow);
        assert!(one("/Ads[0-9]/$match-case").condition.case_sensitive);
    }

    #[test]
    fn a_page_exception_allows_all_it_loads() {
        let rule = one("@@||shop.example^$document");
        assert_eq!(rule.action, Action::AllowAllRequests);
        assert_eq!(rule.condition.resource_types, ["main_frame", "sub_frame"]);
        match parse("@@||shop.example^$document,script") {
            Parsed::Rules(rules) => {
                assert_eq!(rules.len(), 2);
                assert_eq!(rules[1].action, Action::Allow);
                assert_eq!(rules[1].condition.resource_types, ["script"]);
            }
            _ => panic!("left out"),
        }
    }

    #[test]
    fn match_case_keeps_the_pattern() {
        let rule = one("||example.com^$match-case");
        assert_eq!(rule.condition.url_filter.as_deref(), Some("||example.com^"));
        assert!(rule.condition.case_sensitive);
        assert!(!one("/Ads.js").condition.case_sensitive);
    }

    #[test]
    fn methods() {
        let rule = one("||example.com/collect$method=post|get");
        assert_eq!(rule.condition.request_methods, ["get", "post"]);
        assert_eq!(
            skipped("||example.com/x$method=brew"),
            Skip::Option("method=brew".into())
        );
    }

    #[test]
    fn what_chrome_cannot_say_is_left_out() {
        assert_eq!(skipped("example.com##.ad"), Skip::Cosmetic);
        assert_eq!(skipped("example.com#@#.ad"), Skip::Cosmetic);
        assert_eq!(skipped("##.banner-ad"), Skip::Cosmetic);
        assert_eq!(skipped("example.com#?#div:-abp-has(.ad)"), Skip::Cosmetic);
        assert_eq!(skipped("@@||example.com^$generichide"), Skip::Cosmetic);
        assert_eq!(skipped("/\\w{30,}\\.me\\//$script"), Skip::Regex);
        assert_eq!(skipped("/a(?=b)/"), Skip::Regex);
        assert_eq!(skipped("||popup.example^$popup"), Skip::Popup);
        assert_eq!(skipped("||scam.example^$document"), Skip::Document);
        assert_eq!(
            skipped("||x.example^$csp=script-src 'none'"),
            Skip::Option("csp".into())
        );
        assert_eq!(
            skipped("||x.example^$rewrite=/other"),
            Skip::Option("rewrite".into())
        );
        assert_eq!(skipped("||x.example^$domain=example.*"), Skip::Domain);
        assert_eq!(skipped("||exämple.com^"), Skip::Pattern);
        assert_eq!(skipped("||*.example.com/ad"), Skip::Pattern);
        assert_eq!(skipped("/a|b/c"), Skip::Pattern);
        assert_eq!(skipped("$script,third-party"), Skip::TooBroad);
        assert_eq!(skipped("*$image"), Skip::TooBroad);
    }

    #[test]
    fn a_popup_or_page_among_other_types_is_dropped_alone() {
        assert_eq!(
            one("||x.example^$popup,script").condition.resource_types,
            ["script"]
        );
        assert_eq!(
            one("||x.example^$document,image").condition.resource_types,
            ["image"]
        );
    }

    #[test]
    fn options_alone_narrowed_by_site() {
        let rule = one("$script,third-party,domain=example.com");
        assert_eq!(rule.condition.url_filter, None);
        assert!(rule.condition.request_domains.is_empty());
        assert_eq!(rule.condition.initiator_domains, ["example.com"]);
    }

    #[test]
    fn comments_and_headers_are_nothing() {
        for line in ["", "  ", "! Title: EasyList", "[Adblock Plus 2.0]"] {
            assert!(matches!(parse(line), Parsed::Nothing));
        }
    }

    #[test]
    fn badfilter_names_the_filter_it_takes_back() {
        assert_eq!(
            badfilter_target("||x.example^$badfilter").as_deref(),
            Some("||x.example^")
        );
        assert_eq!(
            badfilter_target("||x.example^$script,badfilter").as_deref(),
            Some("||x.example^$script")
        );
        assert_eq!(badfilter_target("||x.example^$script"), None);
    }
}
