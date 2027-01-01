//! iCalendar, as the shell's Ical.js keeps it: components and their lines,
//! unfolded, each kept as it was read.

use std::collections::{BTreeMap, BTreeSet};

use crate::SyncError;

#[derive(Debug, Clone, PartialEq, Default)]
pub struct Component {
    pub name: String,
    pub lines: Vec<String>,
    pub children: Vec<Component>,
}

impl Component {
    pub fn new(name: &str, lines: Vec<String>, children: Vec<Component>) -> Component {
        Component {
            name: name.to_string(),
            lines,
            children,
        }
    }
}

/// An item: an event, a task or a journal, and the times of it moved on
/// their own, under one UID.
pub type Group = Vec<Component>;

pub const ITEMS: [&str; 3] = ["VEVENT", "VTODO", "VJOURNAL"];

pub fn is_item(c: &Component) -> bool {
    ITEMS.contains(&c.name.as_str())
}

pub fn unfold(text: &str) -> String {
    let text = text.replace("\r\n", "\n").replace('\r', "\n");
    let mut out = String::with_capacity(text.len());
    let mut chars = text.chars().peekable();
    while let Some(c) = chars.next() {
        if c == '\n' && matches!(chars.peek(), Some(' ' | '\t')) {
            chars.next();
            continue;
        }
        out.push(c);
    }
    out
}

/// A property's parts: its name upper-cased, its parameters (names
/// upper-cased, values without their quotes), and its value.
pub struct Prop<'a> {
    pub name: String,
    pub params: Vec<(String, String)>,
    pub value: &'a str,
}

impl Prop<'_> {
    pub fn param(&self, name: &str) -> Option<&str> {
        self.params
            .iter()
            .find(|(k, _)| k == name)
            .map(|(_, v)| v.as_str())
    }
}

/// NAME;PARAM=value:value, or none without a colon outside quotes.
pub fn split_line(line: &str) -> Option<Prop<'_>> {
    let (mut quoted, mut from, mut parts) = (false, 0, Vec::new());
    for (i, c) in line.char_indices() {
        if c == '"' {
            quoted = !quoted;
        }
        if quoted || (c != ';' && c != ':') {
            continue;
        }
        parts.push(&line[from..i]);
        from = i + 1;
        if c == ':' {
            let params = parts[1..]
                .iter()
                .filter_map(|p| p.split_once('='))
                .map(|(k, v)| (k.to_uppercase(), v.trim_matches('"').to_string()))
                .collect();
            return Some(Prop {
                name: parts[0].to_uppercase(),
                params,
                value: &line[from..],
            });
        }
    }
    None
}

pub fn prop_name(line: &str) -> String {
    let end = line.find([';', ':']).unwrap_or(line.len());
    line[..end].to_uppercase()
}

/// The deepest a component is read; an event's alarm is three deep. Each
/// level is a call down when one is copied, written or freed, and a feed of a
/// million BEGIN lines would overflow the stack.
pub const DEPTH: usize = 64;

/// The components of <text>, under a root with no name.
pub fn parse(text: &str) -> Result<Component, SyncError> {
    let mut stack = vec![Component::default()];
    for line in unfold(text).split('\n') {
        let Some(p) = split_line(line) else {
            continue;
        };
        if p.name == "BEGIN" {
            // The root is not nested: <stack> holds DEPTH components below it.
            if stack.len() > DEPTH {
                return Err(SyncError::error(format!(
                    "The calendar's items are nested more than {DEPTH} deep, too deep to read."
                )));
            }
            stack.push(Component::new(
                &p.value.trim().to_uppercase(),
                Vec::new(),
                Vec::new(),
            ));
        } else if p.name == "END" {
            if stack.len() > 1 {
                let done = stack.pop().expect("more than the root");
                stack.last_mut().expect("the root").children.push(done);
            }
        } else {
            stack
                .last_mut()
                .expect("the root")
                .lines
                .push(line.to_string());
        }
    }
    // Components never ended are kept.
    while stack.len() > 1 {
        let done = stack.pop().expect("more than the root");
        stack.last_mut().expect("the root").children.push(done);
    }
    Ok(stack.pop().expect("the root"))
}

/// A line folded at 75 octets, the lines after the first at 74 and a space.
pub fn fold(line: &str) -> String {
    let mut out: Vec<String> = Vec::new();
    let mut current = String::new();
    let mut size = 0;
    for ch in line.chars() {
        let n = ch.len_utf8();
        if size + n > if out.is_empty() { 75 } else { 74 } {
            out.push(std::mem::take(&mut current));
            size = 0;
        }
        current.push(ch);
        size += n;
    }
    out.push(current);
    out.join("\r\n ")
}

fn serialize_into(c: &Component, out: &mut Vec<String>) {
    out.push(format!("BEGIN:{}", c.name));
    out.extend(c.lines.iter().map(|l| fold(l)));
    for child in &c.children {
        serialize_into(child, out);
    }
    out.push(format!("END:{}", c.name));
}

pub fn serialize(components: &[Component]) -> String {
    let mut out = Vec::new();
    for c in components {
        serialize_into(c, &mut out);
    }
    if out.is_empty() {
        String::new()
    } else {
        out.join("\r\n") + "\r\n"
    }
}

pub fn get<'a>(c: &'a Component, name: &str) -> Option<Prop<'a>> {
    c.lines
        .iter()
        .find(|line| prop_name(line) == name)
        .and_then(|line| split_line(line))
}

pub fn value<'a>(c: &'a Component, name: &str) -> &'a str {
    get(c, name).map_or("", |p| p.value)
}

/// The first line of <name> replaced, or one added; the others go.
pub fn set_line(c: &mut Component, name: &str, text: &str) {
    let mut at = None;
    let mut kept = Vec::with_capacity(c.lines.len() + 1);
    for line in c.lines.drain(..) {
        if prop_name(&line) == name {
            if at.is_none() {
                at = Some(kept.len());
            }
            continue;
        }
        kept.push(line);
    }
    let line = format!("{name}:{text}");
    match at {
        Some(i) => kept.insert(i, line),
        None => kept.push(line),
    }
    c.lines = kept;
}

pub fn unescape(text: &str) -> String {
    let mut out = String::with_capacity(text.len());
    let mut chars = text.chars().peekable();
    while let Some(c) = chars.next() {
        if c == '\\' {
            match chars.peek() {
                Some('n' | 'N') => {
                    chars.next();
                    out.push('\n');
                    continue;
                }
                Some(&e @ ('\\' | ';' | ',')) => {
                    chars.next();
                    out.push(e);
                    continue;
                }
                _ => {}
            }
        }
        out.push(c);
    }
    out
}

/// The UID of an item, unescaped and trimmed.
pub fn uid(c: &Component) -> String {
    unescape(value(c, "UID")).trim().to_string()
}

/// A VCALENDAR with nothing in it.
pub fn new_calendar() -> Component {
    let lines = ["VERSION:2.0", "PRODID:-//Nova//Calendar//EN"];
    Component::new("VCALENDAR", lines.map(String::from).to_vec(), Vec::new())
}

/// The VCALENDAR of a root, one made and added where it has none.
pub fn calendar_of(root: &mut Component) -> &mut Component {
    let at = match root.children.iter().position(|c| c.name == "VCALENDAR") {
        Some(i) => i,
        None => {
            root.children.push(new_calendar());
            root.children.len() - 1
        }
    };
    &mut root.children[at]
}

/// The items of a calendar by their UID.
pub fn groups(cal: &Component) -> BTreeMap<String, Group> {
    let mut out: BTreeMap<String, Group> = BTreeMap::new();
    for c in cal.children.iter().filter(|c| is_item(c)) {
        let uid = uid(c);
        if !uid.is_empty() {
            out.entry(uid).or_default().push(c.clone());
        }
    }
    out
}

/// The VTIMEZONEs of a calendar by their TZID.
pub fn timezones(cal: &Component) -> BTreeMap<String, Component> {
    cal.children
        .iter()
        .filter(|c| c.name == "VTIMEZONE" && !value(c, "TZID").is_empty())
        .map(|c| (unescape(value(c, "TZID")), c.clone()))
        .collect()
}

/// What a change stamps, which two versions differing only in are the same.
pub const STAMPS: [&str; 3] = ["DTSTAMP", "LAST-MODIFIED", "SEQUENCE"];

/// A component as text to compare, without its stamps.
pub fn canon(c: &Component) -> String {
    let mut parts = vec![format!("BEGIN:{}", c.name)];
    parts.extend(
        c.lines
            .iter()
            .filter(|l| !STAMPS.contains(&prop_name(l).as_str()))
            .cloned(),
    );
    parts.extend(c.children.iter().map(canon));
    parts.push(format!("END:{}", c.name));
    parts.join("\n")
}

/// Whether two versions of an item are the same, but for their stamps; one
/// with nothing in it is an item that is not there.
pub fn same_group(a: &[Component], b: &[Component]) -> bool {
    let canons = |g: &[Component]| g.iter().map(canon).collect::<BTreeSet<_>>();
    canons(a) == canons(b)
}

/// The items in a resource's text; none for one nested too deep.
pub fn parse_group(text: &str) -> Group {
    let mut items = parse(text).map_or(Vec::new(), |root| root.children);
    items.retain(is_item);
    items
}

/// The TZIDs the lines of <components> name, sorted.
pub fn zone_ids(components: &[Component]) -> BTreeSet<String> {
    let mut out = BTreeSet::new();
    fn walk(c: &Component, out: &mut BTreeSet<String>) {
        for line in &c.lines {
            if let Some(p) = split_line(line) {
                if let Some(tz) = p.param("TZID").filter(|t| !t.is_empty()) {
                    out.insert(tz.to_string());
                }
            }
        }
        for child in &c.children {
            walk(child, out);
        }
    }
    for c in components {
        walk(c, &mut out);
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn read_and_written_back() {
        let text = "BEGIN:VCALENDAR\r\nVERSION:2.0\r\nBEGIN:VEVENT\r\nUID:a\\,b\r\nSUMMARY;LANGUAGE=\"x;y:z\":Hi: there\r\nDESCRIPTION:long\r\n  folded\r\nEND:VEVENT\r\nEND:VCALENDAR\r\n";
        let mut root = parse(text).unwrap();
        let cal = calendar_of(&mut root);
        let g = groups(cal);
        assert_eq!(g.len(), 1);
        let ev = &g["a,b"][0];
        let p = get(ev, "SUMMARY").unwrap();
        assert_eq!(p.param("LANGUAGE"), Some("x;y:z"));
        assert_eq!(p.value, "Hi: there");
        assert_eq!(value(ev, "DESCRIPTION"), "long folded");
        let back = serialize(&root.children);
        assert!(back.contains("DESCRIPTION:long folded\r\n"));
    }

    #[test]
    fn a_text_nested_too_deep_is_refused_not_a_stack_overflow() {
        let nested = |depth: usize| {
            let mut text = "BEGIN:VCALENDAR\r\n".repeat(depth);
            text.push_str("UID:deep\r\n");
            text.push_str(&"END:VCALENDAR\r\n".repeat(depth));
            text
        };
        // As deep as is read: copied, written and compared as any other.
        let root = parse(&nested(DEPTH)).unwrap();
        let back = serialize(&root.clone().children);
        assert_eq!(back, nested(DEPTH));
        assert!(zone_ids(&root.children).is_empty());
        // One deeper, and a million deep (unended, as a feed cut off would
        // be), is refused.
        assert!(parse(&nested(DEPTH + 1)).is_err());
        assert!(parse(&"BEGIN:X\n".repeat(1 << 20)).is_err());
        assert!(parse_group(&nested(1 << 20)).is_empty());
        // As many side by side as you like.
        let wide = "BEGIN:VEVENT\r\nUID:a\r\nEND:VEVENT\r\n".repeat(100_000);
        assert_eq!(parse(&wide).unwrap().children.len(), 100_000);
    }

    #[test]
    fn long_lines_fold_at_75_octets() {
        let line = format!("SUMMARY:{}", "é".repeat(60));
        let folded = fold(&line);
        for (i, part) in folded.split("\r\n").enumerate() {
            assert!(part.len() <= 75, "{i}: {}", part.len());
        }
        assert_eq!(unfold(&folded), line);
    }

    #[test]
    fn set_line_keeps_the_place() {
        let mut c = Component::new(
            "VEVENT",
            vec!["A:1".into(), "UID:x".into(), "B:2".into(), "UID:y".into()],
            vec![],
        );
        set_line(&mut c, "UID", "z");
        assert_eq!(c.lines, vec!["A:1", "UID:z", "B:2"]);
        set_line(&mut c, "C", "3");
        assert_eq!(c.lines.last().unwrap(), "C:3");
    }

    #[test]
    fn groups_compare_without_their_stamps() {
        let item = |stamp, title| {
            parse_group(&format!(
                "BEGIN:VEVENT\nUID:1\nDTSTAMP:{stamp}\nSUMMARY:{title}\nEND:VEVENT\n"
            ))
        };
        assert!(same_group(&item(1, "x"), &item(2, "x")));
        assert!(!same_group(&item(1, "x"), &item(1, "y")));
        assert!(!same_group(&item(1, "x"), &[]));
    }
}
