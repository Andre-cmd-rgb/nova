//! WebDAV and CalDAV: what the server lists (RFC 4918), where an account's
//! calendars are (RFC 5397, RFC 4791, RFC 6764), and the calendars.

use crate::http::{same_server, Http, Response};
use crate::json::{object, string, Json};
use crate::xml::{self, Element};
use crate::{url, Kind, SyncError};

/// The namespaces' prefixes, as every request here has them.
pub const NS: &str = r#"xmlns:d="DAV:" xmlns:c="urn:ietf:params:xml:ns:caldav" xmlns:cs="http://calendarserver.org/ns/" xmlns:a="http://apple.com/ns/ical/""#;

/// An answer that is not what was asked for, in words.
pub fn check(resp: &Response) -> Result<(), SyncError> {
    Err(match resp.status {
        0..=299 => return Ok(()),
        401 | 403 => SyncError::signin("The user name or the password was not accepted."),
        404 => SyncError::error("There is no calendar at that address. Check it."),
        s @ 500.. => SyncError::error(format!(
            "The server failed to answer ({s}). Try again later."
        )),
        s => SyncError::error(format!("The server refused the request ({s}).")),
    })
}

/// One thing a server lists: its address, its own status where it has one,
/// and the properties it gave.
pub struct Found {
    pub href: String,
    pub status: String,
    pub props: Element,
}

/// A 207's responses; one about another server is left out.
pub fn multistatus(resp: &Response) -> Result<(Vec<Found>, Element), SyncError> {
    let root = xml::parse(&resp.body)
        .filter(|root| root.name == "multistatus")
        .ok_or_else(|| SyncError::error("The server's answer could not be read."))?;
    let mut out = Vec::new();
    for r in root.all("response") {
        let href = url::join(&resp.url, r.text("href"));
        if r.text("href").is_empty() || !same_server(&resp.url, &href)? {
            continue;
        }
        let mut props = Element::default();
        for stat in r.all("propstat") {
            if stat.text("status").contains(" 200") {
                props.children.extend(
                    stat.find("prop")
                        .into_iter()
                        .flat_map(|p| p.children.clone()),
                );
            }
        }
        out.push(Found {
            href,
            status: r.text("status").to_string(),
            props,
        });
    }
    Ok((out, root))
}

/// The properties <props> of what is at <address>, and with a <depth> of 1
/// of what is in it.
pub fn propfind(
    http: &mut Http,
    address: &str,
    props: &str,
    depth: &str,
) -> Result<Vec<Found>, SyncError> {
    let body = format!("<d:propfind {NS}><d:prop>{props}</d:prop></d:propfind>");
    let resp = http.xml("PROPFIND", address, &body, depth)?;
    if resp.status != 207 {
        check(&resp)?;
        return Err(SyncError::error(
            "That address has no CalDAV calendars. Check it.",
        ));
    }
    Ok(multistatus(&resp)?.0)
}

/// An address as a key: its path, unquoted.
pub fn href_key(href: &str) -> String {
    url::unquote(&url::parse(href).map(|u| u.path).unwrap_or_default())
}

/// The first <n> characters.
pub fn chars(text: &str, n: usize) -> String {
    text.chars().take(n).collect()
}

/// A calendar the server lists, as the calendar list keeps it, with its
/// server's colour; none for what is not a calendar of events or tasks.
fn calendar_info(found: &Found) -> Option<Json> {
    let props = &found.props;
    props.find("resourcetype")?.find("calendar")?;
    let takes = |kind: &str| {
        props
            .find("supported-calendar-component-set")
            .is_none_or(|set| {
                set.all("comp")
                    .any(|c| c.attribute("name").eq_ignore_ascii_case(kind))
            })
    };
    let (events, tasks) = (takes("VEVENT"), takes("VTODO"));
    if !events && !tasks {
        return None;
    }
    let writable = props
        .find("current-user-privilege-set")
        .is_none_or(|privileges| {
            privileges
                .all("privilege")
                .flat_map(|p| &p.children)
                .any(|p| ["write", "write-content", "all", "bind"].contains(&p.name.as_str()))
        });
    let path = href_key(&found.href);
    let name = [
        props.text("displayname"),
        path.trim_end_matches('/').rsplit('/').next().unwrap_or(""),
        "Calendar",
    ]
    .into_iter()
    .find(|n| !n.is_empty())?;
    let order = props.text("calendar-order").parse().unwrap_or(0.0);
    Some(object([
        (
            "href",
            string(found.href.trim_end_matches('/').to_string() + "/"),
        ),
        ("name", string(chars(name, 80))),
        ("serverColor", string(props.text("calendar-color"))),
        ("events", Json::Bool(events)),
        ("tasks", Json::Bool(tasks)),
        ("readOnly", Json::Bool(!writable)),
        (
            "order",
            Json::Number(if f64::is_finite(order) { order } else { 0.0 }),
        ),
    ]))
}

/// Where the account at <address> has its calendars, who it is to the
/// server, and the calendars. A server's address alone is looked up at
/// /.well-known/caldav first.
pub fn discover(http: &mut Http, address: &str) -> Result<(String, String, Vec<Json>), SyncError> {
    let at = url::parse(address).ok_or_else(SyncError::not_an_address)?;
    let starts = if at.path == "/" {
        vec![at.root() + "/.well-known/caldav", at.root() + "/"]
    } else {
        vec![address.to_string()]
    };
    let (mut principal, mut home) = (String::new(), String::new());
    let mut refused = SyncError::error("No calendars were found at that address. Check it.");
    let link = |f: &Found, name: &str| match f.props.find(name).map_or("", |p| p.text("href")) {
        "" => String::new(),
        href => url::join(&f.href, href),
    };
    for start in &starts {
        let asked = "<d:current-user-principal/><c:calendar-home-set/><d:resourcetype/>";
        let found = match propfind(http, start, asked, "0") {
            Ok(found) => found,
            Err(e) if e.kind != Kind::Error => return Err(e),
            Err(e) => {
                refused = e;
                continue;
            }
        };
        if let Some(f) = found.first() {
            principal = link(f, "current-user-principal");
            home = link(f, "calendar-home-set");
            let calendar = f
                .props
                .find("resourcetype")
                .and_then(|t| t.find("calendar"));
            if principal.is_empty() && home.is_empty() && calendar.is_some() {
                // An address of one calendar: its folder is the home.
                home = url::join(&f.href, "..");
            }
        }
        if !principal.is_empty() || !home.is_empty() {
            break;
        }
    }
    if home.is_empty() && !principal.is_empty() {
        let found = propfind(http, &principal, "<c:calendar-home-set/>", "0")?;
        home = found
            .first()
            .map(|f| link(f, "calendar-home-set"))
            .unwrap_or_default();
    }
    if home.is_empty() {
        return Err(refused);
    }
    let calendars = list_calendars(http, &home)?;
    Ok((home, principal, calendars))
}

/// The calendars in <home>, in the account's order.
pub fn list_calendars(http: &mut Http, home: &str) -> Result<Vec<Json>, SyncError> {
    let asked = "<d:resourcetype/><d:displayname/><a:calendar-color/><a:calendar-order/>\
        <c:supported-calendar-component-set/><d:current-user-privilege-set/>";
    let mut out: Vec<Json> = propfind(http, home, asked, "1")?
        .iter()
        .filter_map(calendar_info)
        .collect();
    let order = |c: &Json| c.get("order").and_then(Json::as_f64).unwrap_or(0.0);
    out.sort_by(|a, b| order(a).total_cmp(&order(b)));
    Ok(out)
}

/// The theme's colours a calendar can have, by the names colors.toml gives
/// them.
pub const PALETTE: [&str; 8] = [
    "accent", "red", "orange", "yellow", "green", "cyan", "blue", "magenta",
];
const HUES: [(&str, f64); 7] = [
    ("red", 0.0),
    ("orange", 30.0),
    ("yellow", 55.0),
    ("green", 120.0),
    ("cyan", 180.0),
    ("blue", 220.0),
    ("magenta", 290.0),
];
/// A calendar with no colour of its own takes the first not yet taken;
/// blue last, being the accent of many themes.
const NEW_COLORS: [&str; 7] = [
    "red", "green", "orange", "magenta", "cyan", "yellow", "blue",
];

/// The palette's colour nearest a server's (#RRGGBB[AA]); for a grey, or
/// none, the first not yet <used>.
pub fn nearest_color(text: &str, used: &[String]) -> &'static str {
    let channel = |i: usize| {
        let hex = text.trim().trim_start_matches('#').get(i..i + 2)?;
        u8::from_str_radix(hex, 16).ok().map(|n| n as f64 / 255.0)
    };
    if let (Some(r), Some(g), Some(b)) = (channel(0), channel(2), channel(4)) {
        let (hi, lo) = (r.max(g).max(b), r.min(g).min(b));
        if hi - lo > 0.12 {
            let hue = 60.0
                * if hi == r {
                    ((g - b) / (hi - lo)).rem_euclid(6.0)
                } else if hi == g {
                    (b - r) / (hi - lo) + 2.0
                } else {
                    (r - g) / (hi - lo) + 4.0
                };
            let distance = |h: f64| (h - hue).abs().min(360.0 - (h - hue).abs());
            let nearest = HUES
                .iter()
                .min_by(|a, b| distance(a.1).total_cmp(&distance(b.1)));
            return nearest.expect("there are hues").0;
        }
    }
    NEW_COLORS
        .into_iter()
        .find(|name| !used.iter().any(|u| u == name))
        .unwrap_or(NEW_COLORS[used.len() % NEW_COLORS.len()])
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn colours() {
        assert_eq!(nearest_color("#FF2968FF", &[]), "red");
        assert_eq!(nearest_color("#1BADF8", &[]), "blue");
        assert_eq!(nearest_color("#63DA38", &[]), "green");
        assert_eq!(nearest_color("#cccccc", &["red".into()]), "green");
        assert_eq!(nearest_color("", &[]), "red");
        assert_eq!(nearest_color("", &NEW_COLORS.map(String::from)), "red");
    }
}
