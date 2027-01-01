//! Enough XML for a WebDAV server's answers: elements by their names without
//! a prefix, which nothing asked for shares, their attributes and their text.
//! A document that is not well formed is refused.

#[derive(Debug, Clone, Default)]
pub struct Element {
    /// The name as it is written, and without its prefix.
    written: String,
    pub name: String,
    attributes: Vec<(String, String)>,
    text: String,
    pub children: Vec<Element>,
}

/// The deepest an element is read: dropping and searching one goes a call
/// down for each level.
const DEPTH: usize = 64;

fn local(name: &str) -> &str {
    name.rsplit(':').next().unwrap_or(name)
}

impl Element {
    /// The first child named <name>.
    pub fn find(&self, name: &str) -> Option<&Element> {
        self.children.iter().find(|c| c.name == name)
    }

    pub fn all<'a>(&'a self, name: &'a str) -> impl Iterator<Item = &'a Element> + 'a {
        self.children.iter().filter(move |c| c.name == name)
    }

    /// The text of the child named <name>, trimmed; "" where there is none.
    pub fn text(&self, name: &str) -> &str {
        self.find(name).map_or("", Element::words)
    }

    /// Its own text, trimmed.
    pub fn words(&self) -> &str {
        self.text.trim()
    }

    pub fn attribute(&self, name: &str) -> &str {
        self.attributes
            .iter()
            .find(|(k, _)| k == name)
            .map_or("", |(_, v)| v)
    }
}

/// The document's element; none when it is not well formed.
pub fn parse(bytes: &[u8]) -> Option<Element> {
    // A line ends with one "\n" in XML, whatever the document has.
    let text = String::from_utf8_lossy(bytes)
        .replace("\r\n", "\n")
        .replace('\r', "\n");
    let mut rest = text.trim_start_matches('\u{feff}');
    // The elements open, under one that stands for the document.
    let mut open = vec![Element::default()];
    while let Some(at) = rest.find('<') {
        let (words, tag) = rest.split_at(at);
        open.last_mut()?.text.push_str(&unescape(words)?);
        rest = if let Some(after) = tag.strip_prefix("<!--") {
            after.split_once("-->")?.1
        } else if let Some(after) = tag.strip_prefix("<?") {
            after.split_once("?>")?.1
        } else if let Some(after) = tag.strip_prefix("<![CDATA[") {
            let (data, after) = after.split_once("]]>")?;
            open.last_mut()?.text.push_str(data);
            after
        } else if let Some(after) = tag.strip_prefix("</") {
            let (name, after) = after.split_once('>')?;
            let done = open.pop().filter(|e| e.written == name.trim_end())?;
            open.last_mut()?.children.push(done);
            after
        } else {
            let (element, closed, after) = start(&tag[1..])?;
            if closed {
                open.last_mut()?.children.push(element);
            } else if open.len() > DEPTH {
                return None;
            } else {
                open.push(element);
            }
            after
        };
    }
    let mut document = open.pop().filter(|_| open.is_empty())?;
    let alone = document.children.len() == 1
        && document.text.trim().is_empty()
        && rest.trim().is_empty();
    document.children.pop().filter(|_| alone)
}

/// The element <tag> opens, whether it closes it too, and what follows.
fn start(tag: &str) -> Option<(Element, bool, &str)> {
    let end = tag.find(|c: char| c.is_whitespace() || c == '/' || c == '>')?;
    let (name, rest) = tag.split_at(end);
    if name.is_empty() || name.starts_with('!') {
        return None;
    }
    let mut element = Element {
        written: name.to_string(),
        name: local(name).to_string(),
        ..Element::default()
    };
    let mut rest = rest.trim_start();
    loop {
        if let Some(after) = rest.strip_prefix("/>") {
            return Some((element, true, after));
        }
        if let Some(after) = rest.strip_prefix('>') {
            return Some((element, false, after));
        }
        let (name, after) = rest.split_once('=')?;
        let after = after.trim_start();
        let quote = after.chars().next().filter(|c| matches!(c, '"' | '\''))?;
        let (value, after) = after[1..].split_once(quote)?;
        if name.contains(['<', '>']) {
            return None;
        }
        element
            .attributes
            .push((local(name.trim()).to_string(), unescape(value)?));
        rest = after.trim_start();
    }
}

/// XML's five entities and character references decoded; none for an entity
/// it does not know, or a lone '&'.
fn unescape(raw: &str) -> Option<String> {
    let mut parts = raw.split('&');
    let mut out = parts.next()?.to_string();
    for part in parts {
        let (entity, after) = part.split_once(';')?;
        out.push(match entity {
            "lt" => '<',
            "gt" => '>',
            "amp" => '&',
            "apos" => '\'',
            "quot" => '"',
            _ => {
                let number = entity.strip_prefix('#')?;
                char::from_u32(match number.strip_prefix('x') {
                    Some(hex) => u32::from_str_radix(hex, 16).ok()?,
                    None => number.parse().ok()?,
                })?
            }
        });
        out.push_str(after);
    }
    Some(out)
}

/// <text> for an element's content.
pub fn escape(text: &str) -> String {
    text.replace('&', "&amp;")
        .replace('<', "&lt;")
        .replace('>', "&gt;")
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_servers_answer() {
        let root = parse(
            br#"<?xml version="1.0" encoding="utf-8"?>
<!-- a comment -->
<d:multistatus xmlns:d="DAV:" xmlns="urn:ietf:params:xml:ns:caldav">
  <d:response><d:href> /a%20b/ </d:href>
    <d:prop><calendar-data><![CDATA[BEGIN:VCALENDAR
]]>&amp;x</calendar-data><d:resourcetype><d:collection/><calendar /></d:resourcetype>
    <comp name="VEVENT"/><comp name='V>TODO'/></d:prop>
  </d:response>
  <d:sync-token>tok&#x41;</d:sync-token>
</d:multistatus>"#,
        )
        .unwrap();
        assert_eq!(root.text("sync-token"), "tokA");
        let response = root.find("response").unwrap();
        assert_eq!(response.text("href"), "/a%20b/");
        let prop = response.find("prop").unwrap();
        assert_eq!(prop.text("calendar-data"), "BEGIN:VCALENDAR\n&x");
        assert!(prop
            .find("resourcetype")
            .unwrap()
            .find("calendar")
            .is_some());
        let comps: Vec<&str> = prop.all("comp").map(|c| c.attribute("name")).collect();
        assert_eq!(comps, ["VEVENT", "V>TODO"]);
    }

    #[test]
    fn what_is_not_well_formed_is_refused() {
        for bad in [
            "<a><b></a>",
            "<a>&nbsp;</a>",
            "<a>1 & 2</a>",
            "<a/><b/>",
            "not xml",
            "",
            "<a>",
            "</a>",
            "<a b/>",
            "<!DOCTYPE a><a/>",
        ] {
            assert!(parse(bad.as_bytes()).is_none(), "{bad}");
        }
        assert!(parse(&b"<a>".repeat(1 << 20)).is_none());
        assert!(parse(b"<a/>  ").is_some());
    }
}
