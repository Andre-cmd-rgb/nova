//! Element hiding: the lists' `##` rules made into stylesheets, and the
//! entries that put them on pages (the extension's hiding.json, in the form
//! of a manifest's content_scripts), with no script in the page.
//!
//! - A generic rule (`##.ad-banner`) hides on every page. Its selectors go
//!   into the generic sheet, which is off where the lists turn generic
//!   hiding off (`@@||site^$generichide`, `$elemhide`, `$document`).
//! - A site's exception (`site#@#.ad-banner`) takes one selector off one
//!   site. The selectors some site excepts are few (about 300 of 14,000),
//!   and go into a few small sheets of their own, each off on the sites
//!   that except one of its selectors: a site loses the other selectors of
//!   that small sheet, never the generic sheet. A site with a sheet of its
//!   own (below) gets those others back in it.
//! - A site's rule (`site.com,other.it##.box`) hides on those sites only,
//!   with a sheet and an entry for the site. Each entry costs every one of
//!   Chrome's page processes some 5.6 KB and Chrome's start some time (10,000
//!   sites: 60 MB a process, and a start of over 40 seconds), so only the
//!   MAX_SITES sites with the most rules get one; the build counts the
//!   rest as left out.
//! - `#?#` rules are taken when their only extended syntax is
//!   `:-abp-has()`, which is CSS's own `:has()`.
//!
//! Every selector is read as Chrome would (selector.rs) before it goes into
//! a sheet, and a rule of a sheet holds at most RULE_SELECTORS of them, so
//! that one Chrome refused anyway would drop few others.

use std::collections::{BTreeMap, BTreeSet};
use std::fmt::Write as _;
use std::path::Path;

use crate::exempt::{self, Places};
use crate::filter::plain_domain;
use crate::selector::{self, Reject};

/// The sites with a sheet of their own, the ones with the most rules.
pub const MAX_SITES: usize = 150;
/// The small sheets of the selectors some site excepts.
pub const EXCEPTED_SHEETS: usize = 4;
/// Selectors in one rule of a sheet.
pub const RULE_SELECTORS: usize = 50;
/// Entries in hiding.json at most. Chrome reads them all at each start
/// before it loads a page: 1,000 took 0.8 seconds, 3,000 four, and 10,000
/// loaded no page in two minutes, by about the square of their number.
/// The one limit: the extension's build takes what this writes.
pub const MAX_ENTRIES: usize = 1000;
const _: () = assert!(1 + EXCEPTED_SHEETS + MAX_SITES <= MAX_ENTRIES);

/// Why a hiding rule, or one of its selectors, was left out.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash, PartialOrd, Ord)]
pub enum LeftOut {
    /// Extended syntax, which needs a script in the page.
    Procedural,
    /// A selector Chrome would not read.
    Invalid,
    /// A script (`##+js()`, `#$#`, `#%#`) or an HTML filter (`##^`).
    Script,
    /// For sites a match pattern cannot name (`example.*`), and no other.
    AnyDomain,
    /// A site's selectors, for a site past the MAX_SITES with the most.
    PastMaxSites,
    /// A generic selector that would hide a whole page, or any element
    /// (`body`, `*`, `:not(.a)`; selector::page_wide).
    PageWide,
}

/// One sheet: `hiding/<name>.css`.
#[derive(Debug, PartialEq)]
pub struct Sheet {
    pub name: String,
    pub selectors: Vec<String>,
}

/// One entry of hiding.json: a sheet, where it goes and where not.
#[derive(Debug, PartialEq)]
pub struct Entry {
    pub sheet: String,
    pub matches: Vec<String>,
    pub exclude_matches: Vec<String>,
    pub exclude_globs: Vec<String>,
}

#[derive(Debug, Default)]
pub struct Plan {
    pub sheets: Vec<Sheet>,
    pub entries: Vec<Entry>,
    /// Generic selectors, in the generic sheet and the excepted ones.
    pub generic: usize,
    /// Sites the lists' site rules name, and those with a sheet.
    pub sites_named: usize,
    pub sites_with_sheet: usize,
    /// Rules or selectors left out, by why.
    pub left_out: BTreeMap<LeftOut, usize>,
}

/// The line's hiding marker, where it starts, and its length; None for a
/// network filter.
fn marker(line: &str) -> Option<(usize, &'static str)> {
    const MARKERS: [&str; 10] = [
        "#@$?#", "#@?#", "#@$#", "#@%#", "#$?#", "#@#", "#?#", "#$#", "#%#", "##",
    ];
    line.match_indices('#').find_map(|(at, _)| {
        MARKERS
            .iter()
            .find(|m| line[at..].starts_with(*m))
            .map(|m| (at, *m))
    })
}

fn count(plan: &mut Plan, why: LeftOut) {
    *plan.left_out.entry(why).or_default() += 1;
}

/// A generic selector: where it stays off.
struct Generic {
    except: Places,
}

/// A site's selector: where on the site it stays off.
type SiteSheet = BTreeMap<String, Places>;
/// A site's selectors with where each stays off, in order.
type SiteRules = Vec<(String, Places)>;

/// The hiding the lists ask for, and <ours>, the stylesheet's own
/// selectors (extension/hide.css), on every page as generic ones. An error
/// when an exception names no one site (exempt.rs), when a list stops
/// hiding one of ours everywhere, so that it comes out of the stylesheet
/// rather than stay on against the list, and for a selector of ours Chrome
/// would not read.
pub fn plan(lists: &[&str], ours: &[String]) -> Result<Plan, String> {
    let mut plan = Plan::default();
    let off = exempt::off(lists)?;
    let mut hides: Vec<(Vec<String>, Vec<String>, String)> = Vec::new();
    let mut excepted: BTreeMap<String, Places> = BTreeMap::new();
    let mut everywhere: BTreeSet<String> = BTreeSet::new();

    for line in lists.iter().flat_map(|list| list.lines()).map(str::trim) {
        if line.starts_with('!') || line.starts_with('[') {
            continue;
        }
        let Some((at, mark)) = marker(line) else {
            continue;
        };
        let (sites, mut text) = (&line[..at], line[at + mark.len()..].trim().to_string());
        let sites: Vec<String> = sites
            .split(',')
            .map(|s| s.trim().to_ascii_lowercase())
            .filter(|s| !s.is_empty())
            .collect();
        match mark {
            "##" | "#?#" => {
                if text.starts_with("+js(") || text.starts_with('^') {
                    count(&mut plan, LeftOut::Script);
                    continue;
                }
                if mark == "#?#" {
                    text = text.replace(":-abp-has(", ":has(");
                }
                let (neg, pos): (Vec<String>, Vec<String>) =
                    sites.into_iter().partition(|s| s.starts_with('~'));
                let neg = neg.into_iter().map(|s| s[1..].to_string()).collect();
                hides.push((pos, neg, text));
            }
            "#@#" | "#@?#" => {
                if mark == "#@?#" {
                    text = text.replace(":-abp-has(", ":has(");
                }
                let named = !sites.is_empty();
                let sites: Vec<&String> = sites.iter().filter(|s| !s.starts_with('~')).collect();
                if named && sites.is_empty() {
                    return Err(format!(
                        "{line}: an exception for no one site; taken, it would turn hiding \
                         off on every page but a few"
                    ));
                }
                if sites.is_empty() {
                    if ours.iter().any(|o| exempt::concerns(&text, o)) {
                        return Err(format!(
                            "the lists no longer hide {text} anywhere: take it out of the stylesheet"
                        ));
                    }
                    everywhere.insert(text);
                    continue;
                }
                let places = excepted.entry(text).or_default();
                for site in sites {
                    places.extend(&exempt::excepting_site(site, line)?);
                }
            }
            _ => {
                // Scripts and their exceptions.
                if !mark.contains('@') {
                    count(&mut plan, LeftOut::Script);
                }
            }
        }
    }

    // The generic selectors, and where each stays off: the list's
    // exceptions of its rule, or of any rule of ours it concerns.
    let mut generic: BTreeMap<String, Generic> = BTreeMap::new();
    let mut add_generic = |selector: String, except: Places| {
        generic
            .entry(selector)
            .and_modify(|g| {
                // Two rules hide it: it stays off only where both do.
                g.except.sites.retain(|s| except.sites.contains(s));
                g.except.globs.retain(|s| except.globs.contains(s));
            })
            .or_insert(Generic { except });
    };
    for o in ours {
        selector::check(o)
            .map_err(|why| format!("{o}: a selector of ours Chrome would not read ({why:?})"))?;
        let mut except = Places::default();
        for (text, places) in &excepted {
            if exempt::concerns(text, o) {
                except.extend(places);
            }
        }
        add_generic(o.clone(), except);
    }
    let mut site_rules: BTreeMap<String, SiteSheet> = BTreeMap::new();
    for (pos, neg, text) in &hides {
        if everywhere.contains(text) {
            continue;
        }
        let mut selectors = Vec::new();
        for part in selector::split(text) {
            match part {
                Ok(s) => selectors.push(s),
                Err(Reject::Procedural) => count(&mut plan, LeftOut::Procedural),
                Err(Reject::Invalid) => count(&mut plan, LeftOut::Invalid),
            }
        }
        if selectors.is_empty() {
            continue;
        }
        let mut except = excepted.get(text).cloned().unwrap_or_default();
        let line = format!("{}##{text}", neg.join(","));
        for site in neg {
            except.extend(&exempt::site(site, &line)?);
        }
        if pos.is_empty() {
            for s in selectors {
                if selector::page_wide(&s) {
                    count(&mut plan, LeftOut::PageWide);
                } else {
                    add_generic(s, except.clone());
                }
            }
            continue;
        }
        let mut taken = false;
        for site in pos {
            if !plain_domain(site) {
                continue;
            }
            taken = true;
            let sheet = site_rules.entry(site.clone()).or_default();
            for s in &selectors {
                if except.cover(site) {
                    continue;
                }
                // Where the rule stays off under the site: its ~sub.site, and
                // the subdomains that except it.
                let mut under = Places::default();
                under.sites.extend(
                    except
                        .sites
                        .iter()
                        .filter(|e| exempt::within(e, site))
                        .cloned(),
                );
                under.globs.extend(
                    except
                        .globs
                        .iter()
                        .filter(|g| {
                            let one = Places {
                                globs: [g.to_string()].into(),
                                ..Places::default()
                            };
                            one.touch(site)
                        })
                        .cloned(),
                );
                // Two rules hide it: it stays off only where both say.
                sheet
                    .entry(s.clone())
                    .and_modify(|places| {
                        places.sites.retain(|p| under.sites.contains(p));
                        places.globs.retain(|p| under.globs.contains(p));
                    })
                    .or_insert(under);
            }
        }
        if !taken {
            count(&mut plan, LeftOut::AnyDomain);
        }
    }
    plan.sites_named = site_rules.len();
    plan.generic = generic.len();

    // A site's rules: off where its own hiding is, and none the generic
    // sheets already apply there.
    let generic_on = |selector: &str, site: &str| {
        generic
            .get(selector)
            .is_some_and(|g| !g.except.touch(site) && !off.generic.touch(site))
    };
    let mut sites: Vec<(String, SiteSheet)> = Vec::new();
    for (site, sheet) in site_rules {
        if off.specific.cover(&site) {
            continue;
        }
        let mut under = Places::default();
        under.sites.extend(
            off.specific
                .sites
                .iter()
                .filter(|s| exempt::within(s, &site))
                .cloned(),
        );
        let sheet: SiteSheet = sheet
            .into_iter()
            .filter(|(s, _)| !generic_on(s, &site))
            .map(|(s, mut places)| {
                places.extend(&under);
                (s, places)
            })
            .collect();
        if !sheet.is_empty() {
            sites.push((site, sheet));
        }
    }
    // The sites with the most rules, then by name.
    sites.sort_by(|(a, x), (b, y)| y.len().cmp(&x.len()).then(a.cmp(b)));
    for (_, sheet) in sites.iter().skip(MAX_SITES) {
        *plan.left_out.entry(LeftOut::PastMaxSites).or_default() += sheet.len();
    }
    sites.truncate(MAX_SITES);
    plan.sites_with_sheet = sites.len();

    // The generic sheet, and the excepted ones.
    let (free, mut chunked): (Vec<_>, Vec<_>) =
        generic.into_iter().partition(|(_, g)| g.except.is_empty());
    let chunks = chunk(&mut chunked);
    let generic_excludes = |extra: &Places| {
        let mut all = off.generic.clone();
        all.extend(extra);
        (all.patterns(), all.globs.into_iter().collect::<Vec<_>>())
    };
    let everywhere_matches = vec!["http://*/*".to_string(), "https://*/*".to_string()];
    if !free.is_empty() {
        let (exclude_matches, exclude_globs) = generic_excludes(&Places::default());
        plan.sheets.push(Sheet {
            name: "generic".into(),
            selectors: free.into_iter().map(|(s, _)| s).collect(),
        });
        plan.entries.push(Entry {
            sheet: "generic".into(),
            matches: everywhere_matches.clone(),
            exclude_matches,
            exclude_globs,
        });
    }
    for (n, chunk) in chunks.iter().enumerate() {
        let name = format!("generic-{}", n + 1);
        let mut places = Places::default();
        for (_, g) in chunk {
            places.extend(&g.except);
        }
        let (exclude_matches, exclude_globs) = generic_excludes(&places);
        plan.sheets.push(Sheet {
            name: name.clone(),
            selectors: chunk.iter().map(|(s, _)| s.clone()).collect(),
        });
        plan.entries.push(Entry {
            sheet: name,
            matches: everywhere_matches.clone(),
            exclude_matches,
            exclude_globs,
        });
    }

    // Each site's sheet, with the excepted sheets' selectors it is kept
    // from by another's exception, and entries for the sites whose sheets
    // are alike.
    let mut alike: BTreeMap<Vec<(String, Places)>, Vec<String>> = BTreeMap::new();
    for (site, mut sheet) in sites {
        if !off.generic.touch(&site) {
            for chunk in &chunks {
                if !chunk.iter().any(|(_, g)| g.except.cover(&site)) {
                    continue;
                }
                for (s, g) in chunk {
                    if !g.except.touch(&site) {
                        sheet.entry(s.clone()).or_default();
                    }
                }
            }
        }
        alike
            .entry(sheet.into_iter().collect())
            .or_default()
            .push(site);
    }
    let mut site_entries: Vec<(Vec<String>, SiteRules)> = alike
        .into_iter()
        .map(|(sheet, sites)| (sites, sheet))
        .collect();
    site_entries.sort();
    for (sites, sheet) in site_entries {
        // One entry for each set of places a selector stays off on.
        let mut by_off: BTreeMap<Places, Vec<String>> = BTreeMap::new();
        for (s, places) in sheet {
            by_off.entry(places).or_default().push(s);
        }
        for (n, (places, selectors)) in by_off.into_iter().enumerate() {
            let name = match n {
                0 => format!("sites/{}", sites[0]),
                n => format!("sites/{}-{n}", sites[0]),
            };
            plan.sheets.push(Sheet {
                name: name.clone(),
                selectors,
            });
            plan.entries.push(Entry {
                sheet: name,
                matches: sites.iter().map(|s| format!("*://*.{s}/*")).collect(),
                exclude_matches: places.patterns(),
                exclude_globs: places.globs.into_iter().collect(),
            });
        }
    }
    // A site's selectors off on other places each take an entry of their
    // own, so the sites' count alone does not bound the entries.
    if plan.entries.len() > MAX_ENTRIES {
        return Err(format!(
            "{} hiding entries, more than the {MAX_ENTRIES} Chrome can start with in a second: lower MAX_SITES in src/hiding.rs",
            plan.entries.len()
        ));
    }
    Ok(plan)
}

/// The excepted selectors in EXCEPTED_SHEETS sheets, so that a site loses
/// as few others as can be: those that the same sites except together,
/// the most excepted first, each into the sheet it adds the fewest losses
/// to (a loss: a selector of the sheet that a site it is off on does not
/// except).
fn chunk(selectors: &mut [(String, Generic)]) -> Vec<Vec<(String, Generic)>> {
    let mut groups: BTreeMap<&Places, Vec<usize>> = BTreeMap::new();
    for (i, (_, g)) in selectors.iter().enumerate() {
        groups.entry(&g.except).or_default().push(i);
    }
    let size = |p: &Places| p.sites.len() + p.globs.len();
    let mut groups: Vec<(&Places, Vec<usize>)> = groups.into_iter().collect();
    groups.sort_by(|(a, x), (b, y)| {
        size(b)
            .cmp(&size(a))
            .then(y.len().cmp(&x.len()))
            .then(a.cmp(b))
    });
    let mut sheets: Vec<(Places, Vec<usize>)> =
        vec![(Places::default(), Vec::new()); EXCEPTED_SHEETS];
    for (places, members) in groups {
        let added = |(sheet_places, sheet): &(Places, Vec<usize>)| {
            let new = places.sites.difference(&sheet_places.sites).count()
                + places.globs.difference(&sheet_places.globs).count();
            let old = sheet_places.sites.difference(&places.sites).count()
                + sheet_places.globs.difference(&places.globs).count();
            new * sheet.len() + old * members.len()
        };
        let best = (0..sheets.len())
            .min_by_key(|&i| (added(&sheets[i]), i))
            .unwrap_or(0);
        sheets[best].0.extend(places);
        sheets[best].1.extend(members);
    }
    let mut taken: Vec<Option<(String, Generic)>> = selectors
        .iter_mut()
        .map(|(s, g)| {
            Some((
                std::mem::take(s),
                Generic {
                    except: std::mem::take(&mut g.except),
                },
            ))
        })
        .collect();
    sheets
        .into_iter()
        .filter(|(_, members)| !members.is_empty())
        .map(|(_, mut members)| {
            members.sort();
            members
                .into_iter()
                .filter_map(|i| taken[i].take())
                .collect()
        })
        .collect()
}

impl Plan {
    /// A sheet as Chrome reads it: rules of RULE_SELECTORS selectors at
    /// most, each hiding what it names.
    pub fn css(sheet: &Sheet) -> String {
        let mut out = String::new();
        for rule in sheet.selectors.chunks(RULE_SELECTORS) {
            out.push_str(&rule.join(","));
            out.push_str("{display:none!important}\n");
        }
        out
    }

    /// hiding.json: the entries in a manifest's content_scripts form.
    pub fn json(&self) -> String {
        let list = |items: &[String]| {
            let quoted: Vec<String> = items.iter().map(|p| json_string(p)).collect();
            format!("[{}]", quoted.join(","))
        };
        let mut out = String::from("[\n");
        for (n, e) in self.entries.iter().enumerate() {
            if n > 0 {
                out.push_str(",\n");
            }
            let _ = write!(
                out,
                "{{\"css\":[{}],\"matches\":{},\"exclude_matches\":{},\"exclude_globs\":{},\
                 \"all_frames\":true,\"match_origin_as_fallback\":true,\"run_at\":\"document_start\"}}",
                json_string(&format!("hiding/{}.css", e.sheet)),
                list(&e.matches),
                list(&e.exclude_matches),
                list(&e.exclude_globs)
            );
        }
        out.push_str("\n]\n");
        out
    }

    /// hiding.json and hiding/<sheet>.css into <dir>; the bytes written.
    pub fn write(&self, dir: &Path) -> Result<usize, String> {
        std::fs::create_dir_all(dir).map_err(|e| format!("{}: {e}", dir.display()))?;
        let mut bytes = 0;
        for sheet in &self.sheets {
            let path = dir.join("hiding").join(format!("{}.css", sheet.name));
            if let Some(parent) = path.parent() {
                std::fs::create_dir_all(parent)
                    .map_err(|e| format!("{}: {e}", parent.display()))?;
            }
            let css = Plan::css(sheet);
            bytes += css.len();
            std::fs::write(&path, css).map_err(|e| format!("{}: {e}", path.display()))?;
        }
        let path = dir.join("hiding.json");
        let json = self.json();
        bytes += json.len();
        std::fs::write(&path, json).map_err(|e| format!("{}: {e}", path.display()))?;
        Ok(bytes)
    }
}

fn json_string(text: &str) -> String {
    let mut out = String::from("\"");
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
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    fn plan_of(list: &str) -> Plan {
        plan(&[list], &[]).unwrap_or_else(|e| panic!("{e}"))
    }

    fn sheet<'a>(plan: &'a Plan, name: &str) -> &'a [String] {
        &plan
            .sheets
            .iter()
            .find(|s| s.name == name)
            .unwrap_or_else(|| panic!("no sheet {name}: {:?}", plan.sheets))
            .selectors
    }

    fn entry<'a>(plan: &'a Plan, name: &str) -> &'a Entry {
        plan.entries
            .iter()
            .find(|e| e.sheet == name)
            .unwrap_or_else(|| panic!("no entry {name}: {:?}", plan.entries))
    }

    #[test]
    fn a_generic_rule_hides_on_every_page_but_where_generic_hiding_is_off() {
        let plan = plan_of(
            "##.ad-banner\n##.sponsored-box, #top-ad\n@@||news.example^$generichide\n@@||all.example^$elemhide\n",
        );
        assert_eq!(
            sheet(&plan, "generic"),
            ["#top-ad", ".ad-banner", ".sponsored-box"]
        );
        let e = entry(&plan, "generic");
        assert_eq!(e.matches, ["http://*/*", "https://*/*"]);
        assert_eq!(
            e.exclude_matches,
            ["*://*.all.example/*", "*://*.news.example/*"]
        );
        assert_eq!(plan.entries.len(), 1);
    }

    #[test]
    fn a_site_rule_hides_on_its_sites_only_and_not_where_a_list_says() {
        let plan = plan_of(
            "shop.example,news.example##.promo\n\
             news.example,~m.news.example##.side\n\
             forum.example##.side-ad\n\
             alike.example##.side-ad\n\
             news.example#@#.gone\n\
             news.example##.gone\n\
             blog.example,~m.blog.example##.top\n\
             blog.example##.top\n",
        );
        assert!(!plan.sheets.iter().any(|s| s.name == "generic"));
        assert_eq!(sheet(&plan, "sites/shop.example"), [".promo"]);
        assert_eq!(
            entry(&plan, "sites/shop.example").matches,
            ["*://*.shop.example/*"]
        );
        // What a ~ site keeps: an entry of its own, off there.
        let e = entry(&plan, "sites/news.example");
        assert_eq!(e.matches, ["*://*.news.example/*"]);
        assert!(e.exclude_matches.is_empty());
        assert_eq!(sheet(&plan, "sites/news.example"), [".promo"]);
        let e = entry(&plan, "sites/news.example-1");
        assert_eq!(e.exclude_matches, ["*://*.m.news.example/*"]);
        assert_eq!(sheet(&plan, "sites/news.example-1"), [".side"]);
        // Sites with the same rules: one entry.
        assert_eq!(
            entry(&plan, "sites/alike.example").matches,
            ["*://*.alike.example/*", "*://*.forum.example/*"]
        );
        // Another rule hides it on m.blog.example too.
        assert!(entry(&plan, "sites/blog.example")
            .exclude_matches
            .is_empty());
        // The excepted rule is in no sheet.
        assert!(!plan
            .sheets
            .iter()
            .any(|s| s.selectors.contains(&".gone".to_string())));
        assert_eq!(plan.sites_named, 5);
        assert_eq!(plan.entries.len(), 5);
    }

    #[test]
    fn a_sites_exception_takes_a_generic_selector_off_there_only() {
        let plan = plan_of(
            "##.ad-banner\n##.ad-box\n##.ad-side\nnews.example#@#.ad-box\nnews.example##.own-ad\n",
        );
        assert_eq!(sheet(&plan, "generic"), [".ad-banner", ".ad-side"]);
        assert!(entry(&plan, "generic").exclude_matches.is_empty());
        let excepted = plan
            .entries
            .iter()
            .find(|e| e.sheet.starts_with("generic-"))
            .unwrap();
        assert_eq!(excepted.exclude_matches, ["*://*.news.example/*"]);
        assert_eq!(sheet(&plan, &excepted.sheet), [".ad-box"]);
    }

    #[test]
    fn a_site_with_a_sheet_gets_back_what_anothers_exception_takes() {
        // .a and .b share an excepted sheet: off on news.example for .a,
        // news.example keeps .b in its own sheet.
        let mut list = String::from(
            "##.a\n##.b\nnews.example,other.example#@#.a\nother.example#@#.b\nnews.example##.own\n",
        );
        for n in 0..EXCEPTED_SHEETS * 2 {
            list.push_str(&format!("##.x{n}\nsite{n}.example#@#.x{n}\n"));
        }
        let plan = plan_of(&list);
        let own = sheet(&plan, "sites/news.example");
        assert!(own.contains(&".own".to_string()), "{own:?}");
        let with_a = plan
            .sheets
            .iter()
            .find(|s| s.selectors.contains(&".a".to_string()))
            .unwrap();
        for s in &with_a.selectors {
            if s != ".a" && !own.contains(s) {
                panic!("news.example loses {s}: {own:?}");
            }
        }
        assert!(!own.contains(&".a".to_string()));
    }

    #[test]
    fn an_exception_with_no_site_takes_a_selector_off_everywhere() {
        let plan = plan_of("##.ad-banner\n##.wide\nshop.example##.wide\n#@#.wide\n");
        assert_eq!(sheet(&plan, "generic"), [".ad-banner"]);
        assert_eq!(plan.entries.len(), 1);
    }

    #[test]
    fn has_is_taken_and_other_extended_syntax_left_out() {
        let plan = plan_of(
            "news.example#?#.post:-abp-has(.sponsored)\n\
             news.example#?#.post:-abp-contains(Ad)\n\
             ##.card:has-text(Sponsored)\n\
             news.example##+js(set-constant, x, 1)\n\
             news.example#$#abort-on-property-read x\n\
             shop.*##.promo\n",
        );
        assert_eq!(
            sheet(&plan, "sites/news.example"),
            [".post:has(.sponsored)"]
        );
        assert_eq!(plan.left_out[&LeftOut::Procedural], 2);
        assert_eq!(plan.left_out[&LeftOut::Script], 2);
        assert_eq!(plan.left_out[&LeftOut::AnyDomain], 1);
    }

    #[test]
    fn a_generic_selector_that_would_hide_every_page_is_left_out() {
        let plan = plan_of(
            "##body\n##HTML\n##:root\n##*\n##:not(.a)\n##*:has(~ *)\n##.ok, html > body\n\
             ##div > :has(.a)\n##b\\ody\n##\\62 ody\n##.page :not(.keep)\n\
             news.example##body\n##div:has(.a)\n##*.ad\n##[id^=\"ad-\"]\n",
        );
        assert_eq!(
            sheet(&plan, "generic"),
            ["*.ad", ".ok", "[id^=\"ad-\"]", "div:has(.a)"]
        );
        assert_eq!(plan.left_out[&LeftOut::PageWide], 11);
        // A site's own rule hides on that site only, and stays.
        assert_eq!(sheet(&plan, "sites/news.example"), ["body"]);
    }

    #[test]
    fn one_selector_chrome_would_not_read_drops_no_other() {
        let plan = plan_of(
            "##.good, a:nth-child(x), .also-good\n##div::-moz-selection\n##.x:fake-class\n",
        );
        assert_eq!(sheet(&plan, "generic"), [".also-good", ".good"]);
        assert_eq!(plan.left_out[&LeftOut::Invalid], 3);
        // A rule of a sheet holds RULE_SELECTORS at most.
        let many: String = (0..RULE_SELECTORS + 1)
            .map(|n| format!("##.ad{n}\n"))
            .collect();
        let css = Plan::css(&plan_of(&many).sheets[0]);
        assert_eq!(css.lines().count(), 2);
        assert!(css.ends_with("{display:none!important}\n"));
    }

    #[test]
    fn only_the_sites_with_the_most_rules_get_a_sheet() {
        let mut list = String::new();
        for n in 0..MAX_SITES + 2 {
            list.push_str(&format!("site{n}.example##.a{n}\n"));
        }
        list.push_str("big.example##.one\nbig.example##.two\n");
        let plan = plan_of(&list);
        assert_eq!(plan.sites_named, MAX_SITES + 3);
        assert_eq!(plan.sites_with_sheet, MAX_SITES);
        assert_eq!(plan.left_out[&LeftOut::PastMaxSites], 3);
        assert!(plan.sheets.iter().any(|s| s.name == "sites/big.example"));
    }

    #[test]
    fn more_entries_than_chrome_starts_with_stop_the_build() {
        let mut list = String::new();
        for n in 0..MAX_ENTRIES {
            list.push_str(&format!("big.example,~s{n}.big.example##.a{n}\n"));
        }
        assert_eq!(plan_of(&list).entries.len(), MAX_ENTRIES);
        list.push_str("big.example,~more.big.example##.more\n");
        let e = plan(&[&list], &[]).expect_err("past MAX_ENTRIES");
        assert!(e.contains("1001 hiding entries"), "{e}");
    }

    #[test]
    fn a_site_rule_the_generic_sheet_already_applies_is_left_to_it() {
        let plan = plan_of("##.ad-banner\nnews.example##.ad-banner\n@@||news.example^$specifichide\nnews.example##.own\n");
        assert_eq!(plan.entries.len(), 1);
        assert_eq!(plan.sites_with_sheet, 0);
    }

    #[test]
    fn ours_go_into_the_generic_sheet_and_must_be_css() {
        let plan = plan(&["##.ad-banner\n"], &["amp-embed".to_string()]).unwrap();
        assert_eq!(sheet(&plan, "generic"), [".ad-banner", "amp-embed"]);
        assert!(super::plan(&[""], &[".bad[".to_string()]).is_err());
    }

    #[test]
    fn hiding_json_is_content_scripts() {
        let plan = plan_of(
            "##.ad\n@@||a.example^$generichide\n@@||shopping.*^$generichide\nb.example##.box\n",
        );
        assert_eq!(
            plan.json(),
            "[\n\
             {\"css\":[\"hiding/generic.css\"],\"matches\":[\"http://*/*\",\"https://*/*\"],\
             \"exclude_matches\":[\"*://*.a.example/*\"],\"exclude_globs\":[\"*://*.shopping.*\",\"*://shopping.*\"],\
             \"all_frames\":true,\"match_origin_as_fallback\":true,\"run_at\":\"document_start\"},\n\
             {\"css\":[\"hiding/sites/b.example.css\"],\"matches\":[\"*://*.b.example/*\"],\
             \"exclude_matches\":[],\"exclude_globs\":[],\
             \"all_frames\":true,\"match_origin_as_fallback\":true,\"run_at\":\"document_start\"}\n\
             ]\n"
        );
    }
}
