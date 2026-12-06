//! A filter list made into one of Chrome's static rulesets: its filters read,
//! the ones it takes back (`$badfilter`) dropped, rules that differ only in
//! the site they block merged into one rule with every site, and the whole
//! written as Chrome reads it.
//!
//! The merge is what fits two lists of over a hundred thousand filters
//! under Chrome's rule count: most filters are a site alone (`||site^`), and
//! a rule's requestDomains takes any number of sites.

use std::collections::{BTreeMap, HashMap, HashSet};
use std::fmt::Write;

use crate::filter::{self, Action, Condition, Parsed, Rule, Skip};

/// What a list gave.
#[derive(Default)]
pub struct Ruleset {
    pub rules: Vec<Rule>,
    /// Filters made into rules.
    pub used: usize,
    /// Filters left out, by why.
    pub skipped: BTreeMap<Skip, usize>,
    /// Filters that stop the build, each with why.
    pub errors: Vec<String>,
}

impl Ruleset {
    pub fn from_list(text: &str) -> Ruleset {
        let taken_back: HashSet<String> =
            text.lines().filter_map(filter::badfilter_target).collect();
        let mut set = Ruleset::default();
        let mut rules = Vec::new();
        for line in text.lines() {
            let line = line.trim();
            if taken_back.contains(line) || filter::badfilter_target(line).is_some() {
                continue;
            }
            match filter::parse(line) {
                Parsed::Nothing => {}
                Parsed::Skipped(skip) => *set.skipped.entry(skip).or_default() += 1,
                Parsed::Error(error) => set.errors.push(error),
                Parsed::Rules(found) => {
                    set.used += 1;
                    rules.extend(found);
                }
            }
        }
        set.rules = merge(rules);
        set
    }

    pub fn skipped_total(&self) -> usize {
        self.skipped.values().sum()
    }

    /// The rules as Chrome's rule_resources file: a JSON array, one rule a
    /// line, numbered from 1.
    pub fn to_json(&self) -> String {
        let mut out = String::from("[\n");
        for (index, rule) in self.rules.iter().enumerate() {
            if index > 0 {
                out.push_str(",\n");
            }
            write_rule(&mut out, index + 1, rule);
        }
        out.push_str("\n]\n");
        out
    }
}

/// Rules that differ only in their sites become one, in the place of the
/// first; the sites are sorted, each once. Rules that are the same twice are
/// kept once.
fn merge(rules: Vec<Rule>) -> Vec<Rule> {
    let mut merged: Vec<Rule> = Vec::new();
    let mut by_shape: HashMap<Rule, usize> = HashMap::new();
    let mut seen: HashSet<Rule> = HashSet::new();
    for rule in rules {
        if rule.condition.request_domains.is_empty() {
            if seen.insert(rule.clone()) {
                merged.push(rule);
            }
            continue;
        }
        let shape = Rule {
            condition: Condition {
                request_domains: Vec::new(),
                ..rule.condition.clone()
            },
            ..rule.clone()
        };
        match by_shape.get(&shape) {
            Some(&at) => merged[at]
                .condition
                .request_domains
                .extend(rule.condition.request_domains),
            None => {
                by_shape.insert(shape, merged.len());
                merged.push(rule);
            }
        }
    }
    for rule in &mut merged {
        let domains = &mut rule.condition.request_domains;
        domains.sort();
        domains.dedup();
    }
    merged
}

fn write_string(out: &mut String, text: &str) {
    out.push('"');
    for c in text.chars() {
        match c {
            '"' => out.push_str("\\\""),
            '\\' => out.push_str("\\\\"),
            c if (c as u32) < 0x20 => {
                let _ = write!(out, "\\u{:04x}", c as u32);
            }
            c => out.push(c),
        }
    }
    out.push('"');
}

fn write_list<S: AsRef<str>>(out: &mut String, key: &str, list: &[S]) {
    if list.is_empty() {
        return;
    }
    let _ = write!(out, ",\"{key}\":[");
    for (index, item) in list.iter().enumerate() {
        if index > 0 {
            out.push(',');
        }
        write_string(out, item.as_ref());
    }
    out.push(']');
}

fn write_rule(out: &mut String, id: usize, rule: &Rule) {
    let c = &rule.condition;
    let _ = write!(
        out,
        "{{\"id\":{id},\"priority\":{},\"action\":{{\"type\":\"{}\"",
        rule.priority,
        rule.action.name()
    );
    if let Action::Redirect(path) = rule.action {
        out.push_str(",\"redirect\":{\"extensionPath\":");
        write_string(out, path);
        out.push('}');
    }
    out.push_str("},\"condition\":{");
    // Every condition has at least one key: a rule that blocks names a
    // pattern, a site or the sites it is on (filter.rs), and an exception
    // its types. The first key opens without a comma.
    let mut body = String::new();
    if let Some(pattern) = &c.url_filter {
        body.push_str(",\"urlFilter\":");
        write_string(&mut body, pattern);
    }
    if let Some(expression) = &c.regex_filter {
        body.push_str(",\"regexFilter\":");
        write_string(&mut body, expression);
    }
    if c.case_sensitive {
        body.push_str(",\"isUrlFilterCaseSensitive\":true");
    }
    write_list(&mut body, "requestDomains", &c.request_domains);
    write_list(&mut body, "initiatorDomains", &c.initiator_domains);
    write_list(
        &mut body,
        "excludedInitiatorDomains",
        &c.excluded_initiator_domains,
    );
    write_list(&mut body, "resourceTypes", &c.resource_types);
    write_list(
        &mut body,
        "excludedResourceTypes",
        &c.excluded_resource_types,
    );
    if let Some(kind) = c.domain_type {
        let _ = write!(body, ",\"domainType\":\"{kind}\"");
    }
    write_list(&mut body, "requestMethods", &c.request_methods);
    write_list(
        &mut body,
        "excludedRequestMethods",
        &c.excluded_request_methods,
    );
    out.push_str(body.strip_prefix(',').unwrap_or(&body));
    out.push_str("}}");
    debug_assert!(
        matches!(rule.action, Action::Allow | Action::AllowAllRequests) || !body.is_empty()
    );
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn sites_that_share_their_options_are_one_rule() {
        let set = Ruleset::from_list(
            "[Adblock Plus 2.0]\n! Title: test\n||b.example^\n||a.example^\n||c.example^$third-party\n||a.example^\n/ads.js\n||d.example^$third-party\n",
        );
        assert_eq!(set.used, 6);
        assert_eq!(set.rules.len(), 3);
        assert_eq!(
            set.rules[0].condition.request_domains,
            ["a.example", "b.example"]
        );
        assert_eq!(
            set.rules[1].condition.request_domains,
            ["c.example", "d.example"]
        );
        assert_eq!(set.rules[1].condition.domain_type, Some("thirdParty"));
        assert_eq!(
            set.rules[2].condition.url_filter.as_deref(),
            Some("/ads.js")
        );
    }

    #[test]
    fn exceptions_merge_apart_from_blocks() {
        let set = Ruleset::from_list("||a.example^\n@@||b.example^\n||c.example^\n");
        assert_eq!(set.rules.len(), 2);
        assert_eq!(
            set.rules[0].condition.request_domains,
            ["a.example", "c.example"]
        );
        assert_eq!(set.rules[1].action, Action::Allow);
    }

    #[test]
    fn a_filter_taken_back_is_left_out() {
        let set = Ruleset::from_list(
            "||a.example^$script\n||b.example^\n||a.example^$script,badfilter\n",
        );
        assert_eq!(set.rules.len(), 1);
        assert_eq!(set.rules[0].condition.request_domains, ["b.example"]);
    }

    #[test]
    fn a_pattern_twice_is_one_rule() {
        let set = Ruleset::from_list("/ads.js\n/ads.js\n");
        assert_eq!(set.rules.len(), 1);
    }

    #[test]
    fn what_was_left_out_is_counted_by_why() {
        let set = Ruleset::from_list("example.com##.ad\n||x.example^$popup\n||y.example^$popup\n");
        assert_eq!(set.skipped_total(), 3);
        assert_eq!(set.skipped[&Skip::Popup], 2);
        assert!(set.rules.is_empty());
    }

    #[test]
    fn json_as_chrome_reads_it() {
        let set = Ruleset::from_list(
            "||a.example^$script,third-party,domain=x.com|~y.x.com\n@@||b.example/\"q\\$document\n/ad.js$match-case,~image\n/^https?:\\/\\/[a-z]{8}\\.com\\//$script\n||c.example^$redirect=noop.js,script\n",
        );
        assert_eq!(
            set.to_json(),
            concat!(
                "[\n",
                r#"{"id":1,"priority":1,"action":{"type":"block"},"condition":{"requestDomains":["a.example"],"initiatorDomains":["x.com"],"excludedInitiatorDomains":["y.x.com"],"resourceTypes":["script"],"domainType":"thirdParty"}},"#,
                "\n",
                r#"{"id":2,"priority":3,"action":{"type":"allowAllRequests"},"condition":{"urlFilter":"||b.example/\"q\\","resourceTypes":["main_frame","sub_frame"]}},"#,
                "\n",
                r#"{"id":3,"priority":1,"action":{"type":"block"},"condition":{"urlFilter":"/ad.js","isUrlFilterCaseSensitive":true,"excludedResourceTypes":["image","main_frame"]}},"#,
                "\n",
                r#"{"id":4,"priority":1,"action":{"type":"block"},"condition":{"regexFilter":"^https?:\\/\\/[a-z]{8}\\.com\\/","resourceTypes":["script"]}},"#,
                "\n",
                r#"{"id":5,"priority":2,"action":{"type":"redirect","redirect":{"extensionPath":"/stand-ins/noop.js"}},"condition":{"requestDomains":["c.example"],"resourceTypes":["script"]}}"#,
                "\n]\n"
            )
        );
    }

    #[test]
    fn a_redirect_to_no_stand_in_is_an_error() {
        let set = Ruleset::from_list("||a.example^\n||b.example^$redirect=nothing.js\n");
        assert_eq!(set.errors.len(), 1);
        assert!(
            set.errors[0].starts_with("||b.example^$redirect=nothing.js:"),
            "{:?}",
            set.errors
        );
    }

    #[test]
    fn an_empty_list_is_an_empty_array() {
        assert_eq!(Ruleset::from_list("! nothing\n").to_json(), "[\n\n]\n");
    }
}
