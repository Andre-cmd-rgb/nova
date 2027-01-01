//! Web addresses: taken apart, joined to a base, quoted and unquoted.

use std::fmt;

/// An http or https address.
#[derive(Debug, Clone, PartialEq)]
pub struct Url {
    pub scheme: String,
    /// The name and the password in front of the host, as written there.
    pub user: Option<(String, String)>,
    /// Lower-cased, an IPv6 one without its brackets.
    pub host: String,
    pub port: u16,
    pub path: String,
    pub query: String,
}

fn default_port(scheme: &str) -> u16 {
    if scheme == "https" {
        443
    } else {
        80
    }
}

/// <text> as an address of the web; none for what is not one.
pub fn parse(text: &str) -> Option<Url> {
    let (scheme, rest) = text.split_once("://")?;
    let scheme = scheme.to_ascii_lowercase();
    if scheme != "http" && scheme != "https" {
        return None;
    }
    let rest = rest.split('#').next()?;
    let (place, path) = rest.split_at(rest.find(['/', '?']).unwrap_or(rest.len()));
    let (path, query) = path.split_once('?').unwrap_or((path, ""));
    let (user, place) = match place.rsplit_once('@') {
        Some((user, place)) => (Some(user.split_once(':').unwrap_or((user, ""))), place),
        None => (None, place),
    };
    let (host, port) = match place.strip_prefix('[') {
        Some(inner) => inner.split_once(']')?,
        None => place.split_at(place.find(':').unwrap_or(place.len())),
    };
    let port = match port.strip_prefix(':') {
        Some("") => default_port(&scheme),
        Some(digits) => digits.parse::<u16>().ok().filter(|p| *p > 0)?,
        None if port.is_empty() => default_port(&scheme),
        None => return None,
    };
    (!host.is_empty()).then(|| Url {
        scheme,
        user: user.map(|(name, password)| (name.into(), password.into())),
        host: host.to_lowercase(),
        port,
        path: if path.is_empty() { "/" } else { path }.into(),
        query: query.into(),
    })
}

impl Url {
    /// The host, and the port where it is not the scheme's own.
    pub fn place(&self) -> String {
        let host = if self.host.contains(':') {
            format!("[{}]", self.host)
        } else {
            self.host.clone()
        };
        if self.port == default_port(&self.scheme) {
            host
        } else {
            format!("{host}:{}", self.port)
        }
    }

    pub fn root(&self) -> String {
        format!("{}://{}", self.scheme, self.place())
    }
}

/// The address whole, but for its user and password.
impl fmt::Display for Url {
    fn fmt(&self, f: &mut fmt::Formatter) -> fmt::Result {
        write!(f, "{}{}", self.root(), self.path)?;
        if self.query.is_empty() {
            Ok(())
        } else {
            write!(f, "?{}", self.query)
        }
    }
}

/// <to> as a link in <base>: an address of its own, a path of the same
/// server, or one beside <base>'s.
pub fn join(base: &str, to: &str) -> String {
    let whole = to
        .split_once("://")
        .is_some_and(|(scheme, _)| scheme.bytes().all(|b| b.is_ascii_alphanumeric()));
    let Some(mut url) = parse(base).filter(|_| !whole) else {
        return to.to_string();
    };
    if let Some(place) = to.strip_prefix("//") {
        return format!("{}://{place}", url.scheme);
    }
    let (path, query) = to.split_once('?').unwrap_or((to, ""));
    url.query = query.to_string();
    if path.starts_with('/') {
        url.path = path.to_string();
        return url.to_string();
    }
    let mut parts: Vec<&str> = url.path.split('/').collect();
    parts.pop();
    for part in path.split('/') {
        match part {
            "." => {}
            ".." => parts.truncate(parts.len().saturating_sub(1).max(1)),
            part => parts.push(part),
        }
    }
    if matches!(path.rsplit('/').next(), Some("." | "..")) {
        parts.push("");
    }
    url.path = parts.join("/");
    url.to_string()
}

/// %XX decoded, the bytes read as UTF-8 (U+FFFD for what is not).
pub fn unquote(text: &str) -> String {
    let bytes = text.as_bytes();
    let mut out = Vec::with_capacity(bytes.len());
    let mut i = 0;
    while i < bytes.len() {
        let escaped = (bytes[i] == b'%')
            .then(|| text.get(i + 1..i + 3))
            .flatten()
            .and_then(|hex| u8::from_str_radix(hex, 16).ok());
        out.push(escaped.unwrap_or(bytes[i]));
        i += if escaped.is_some() { 3 } else { 1 };
    }
    String::from_utf8_lossy(&out).into_owned()
}

/// Every byte but letters, digits, "_.-~" and those in <safe> as %XX.
pub fn quote(text: &str, safe: &str) -> String {
    text.bytes()
        .map(|b| {
            if b.is_ascii_alphanumeric() || b"_.-~".contains(&b) || safe.as_bytes().contains(&b) {
                (b as char).to_string()
            } else {
                format!("%{b:02X}")
            }
        })
        .collect()
}

/// A form's fields, as a query has them.
pub fn encode(fields: &[(&str, &str)]) -> String {
    fields
        .iter()
        .map(|(k, v)| format!("{}={}", quote(k, ""), quote(v, "")))
        .collect::<Vec<_>>()
        .join("&")
}

/// The fields of a query or a form.
pub fn decode(query: &str) -> Vec<(String, String)> {
    query
        .split('&')
        .filter_map(|pair| pair.split_once('='))
        .map(|(k, v)| (unquote(&k.replace('+', " ")), unquote(&v.replace('+', " "))))
        .collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn an_address_taken_apart_and_put_together() {
        let url = parse("HTTPS://bob:p%40@Cal.Example.com:8443/a/b?x=1#f").unwrap();
        assert_eq!(url.user, Some(("bob".into(), "p%40".into())));
        assert_eq!((url.host.as_str(), url.port), ("cal.example.com", 8443));
        assert_eq!(url.to_string(), "https://cal.example.com:8443/a/b?x=1");
        let plain = parse("http://[::1]:80").unwrap();
        assert_eq!((plain.host.as_str(), plain.path.as_str()), ("::1", "/"));
        assert_eq!(plain.to_string(), "http://[::1]/");
        for bad in [
            "ftp://h/",
            "h/x",
            "http://",
            "http://h:x/",
            "http://h:99999/",
            "http://[::1/",
        ] {
            assert_eq!(parse(bad), None, "{bad}");
        }
    }

    #[test]
    fn links() {
        for (to, want) in [
            ("g", "http://a:81/b/c/g"),
            ("./g/", "http://a:81/b/c/g/"),
            ("/g?y=x://z", "http://a:81/g?y=x://z"),
            ("//g/h", "http://g/h"),
            (".", "http://a:81/b/c/"),
            ("..", "http://a:81/b/"),
            ("../../../g", "http://a:81/g"),
            ("https://x/y", "https://x/y"),
        ] {
            assert_eq!(join("http://a:81/b/c/d?q", to), want, "{to}");
        }
    }

    #[test]
    fn quoting() {
        assert_eq!(unquote("a%20b%C3%A9%zz%é"), "a bé%zz%é");
        assert_eq!(unquote("%E2%82"), "\u{FFFD}");
        assert_eq!(quote("x@y/zé", "@"), "x@y%2Fz%C3%A9");
        let fields = [("code", "a/b +&é"), ("empty", "")];
        let read = decode(&encode(&fields));
        assert_eq!(read, fields.map(|(k, v)| (k.to_string(), v.to_string())));
        assert_eq!(decode("a=1+2&flag"), [("a".to_string(), "1 2".to_string())]);
    }
}
