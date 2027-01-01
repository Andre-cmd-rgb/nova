//! Requests to one server, its connection kept open, for the sync's time
//! limit at most. The password goes only to that server, and only over TLS or
//! to this computer: a request to another server is refused, and so is a
//! redirect to one, but for a GET, which goes on without the password.

use std::time::{Duration, Instant};

use crate::curl::{self, Easy};
use crate::google::GoogleAuth;
use crate::url::{self, Url};
use crate::{settings, SyncError};

const MB: usize = 1024 * 1024;
/// A calendar's answer is not near this.
const MAX_BYTES: usize = 64 * MB;

pub enum Auth {
    Basic(String),
    Google(GoogleAuth),
}

impl Auth {
    pub fn basic(user: &str, password: &str) -> Auth {
        let pair = format!("{user}:{password}");
        Auth::Basic(format!(
            "Basic {}",
            nova_sd::base64::encode(pair.as_bytes())
        ))
    }
}

/// Whether <host> is this computer, where plain http keeps the password on
/// it. A name that only starts like an address (127.example.org) is not.
pub fn loopback(host: &str) -> bool {
    host == "localhost"
        || host
            .parse::<std::net::IpAddr>()
            .is_ok_and(|ip| ip.is_loopback())
}

/// iCloud's CalDAV host, or one of the partitions accounts are on
/// (pNN-caldav.icloud.com).
fn icloud(at: &Url) -> bool {
    let partition = at.host.strip_suffix("-caldav.icloud.com");
    let number = partition.and_then(|p| p.strip_prefix('p'));
    at.scheme == "https"
        && at.port == 443
        && (at.host == "caldav.icloud.com"
            || number.is_some_and(|n| !n.is_empty() && n.bytes().all(|b| b.is_ascii_digit())))
}

/// Whether what goes to the server at <a> may go to <b>: the same scheme,
/// host and port; the same host over TLS where <a> is plain http; or two of
/// iCloud's.
pub fn same_server(a: &str, b: &str) -> Result<bool, SyncError> {
    let read = |address| url::parse(address).ok_or_else(SyncError::not_an_address);
    let (a, b) = (read(a)?, read(b)?);
    let safer = a.scheme == "http" && a.port == 80 && b.scheme == "https" && b.port == 443;
    Ok(
        a.host == b.host && (safer || (&a.scheme, a.port) == (&b.scheme, b.port))
            || icloud(&a) && icloud(&b),
    )
}

fn elsewhere(address: &str) -> SyncError {
    let place = url::parse(address).map_or(address.to_string(), |u| u.place());
    SyncError::error(format!(
        "The server sent the Calendar to another server, {place}."
    ))
}

pub struct Response {
    pub status: u16,
    headers: Vec<(String, String)>,
    pub body: Vec<u8>,
    /// Where the answer came from, after any redirect.
    pub url: String,
}

impl Response {
    /// The header <name>, in lower case; "" where there is none.
    pub fn header(&self, name: &str) -> &str {
        self.headers
            .iter()
            .find(|(k, _)| k == name)
            .map_or("", |(_, v)| v)
    }

    pub fn text(&self) -> String {
        String::from_utf8_lossy(&self.body).into_owned()
    }
}

pub struct Http {
    pub auth: Option<Auth>,
    server: String,
    deadline: Instant,
    limit: usize,
    easy: Option<Easy>,
}

impl Http {
    pub fn new(auth: Option<Auth>, server: &str) -> Http {
        Http {
            auth,
            server: server.to_string(),
            deadline: Instant::now() + settings().sync_time,
            limit: MAX_BYTES,
            easy: None,
        }
    }

    /// Answers of no more than <mb> megabytes.
    pub fn at_most(mut self, mb: usize) -> Http {
        self.limit = mb * MB;
        self
    }

    /// A request with XML in it, as PROPFIND and REPORT are.
    pub fn xml(
        &mut self,
        method: &str,
        address: &str,
        body: &str,
        depth: &str,
    ) -> Result<Response, SyncError> {
        let body = format!(r#"<?xml version="1.0" encoding="utf-8"?>{body}"#);
        let kind = "application/xml; charset=utf-8";
        let headers = [("Depth", depth), ("Content-Type", kind)];
        self.request(method, address, Some(&body), &headers)
    }

    pub fn request(
        &mut self,
        method: &str,
        address: &str,
        body: Option<&str>,
        headers: &[(&str, &str)],
    ) -> Result<Response, SyncError> {
        if !same_server(&self.server, address)? {
            return Err(elsewhere(address));
        }
        let (mut method, mut body) = (method, body);
        let mut address = address.to_string();
        let mut renewed = false;
        for _ in 0..8 {
            let at = url::parse(&address).ok_or_else(SyncError::not_an_address)?;
            let own = same_server(&self.server, &address)?;
            let mut lines = vec!["User-Agent: Nova-Calendar/1".to_string()];
            lines.extend(headers.iter().map(|(k, v)| format!("{k}: {v}")));
            if own && (at.scheme == "https" || loopback(&at.host)) {
                match &mut self.auth {
                    Some(Auth::Basic(value)) => lines.push(format!("Authorization: {value}")),
                    Some(Auth::Google(google)) => {
                        lines.push(format!("Authorization: {}", google.header()?))
                    }
                    None => {}
                }
            }
            let answer = self.perform(method, &at.to_string(), &lines, body)?;
            let resp = Response {
                status: answer.status,
                headers: answer.headers,
                body: answer.body,
                url: address.clone(),
            };
            let location = resp.header("location");
            if matches!(resp.status, 301 | 302 | 303 | 307 | 308) && !location.is_empty() {
                address = url::join(&address, location);
                if resp.status == 303 {
                    (method, body) = ("GET", None);
                }
                if body.is_some() && !same_server(&self.server, &address)? {
                    return Err(elsewhere(&address));
                }
                continue;
            }
            if resp.status == 401 && self.auth.is_some() && !own {
                return Err(elsewhere(&address));
            }
            if let (401, false, Some(Auth::Google(google))) = (resp.status, renewed, &mut self.auth)
            {
                google.refresh()?;
                renewed = true;
                continue;
            }
            return Ok(resp);
        }
        Err(SyncError::error(
            "The server never gave an answer. Check the address.",
        ))
    }

    /// One request and its answer. Where the open connection went meanwhile,
    /// it is asked once more on a new one; but for a PUT, which the server
    /// may have taken, and would refuse as one it has already.
    fn perform(
        &mut self,
        method: &str,
        address: &str,
        headers: &[String],
        body: Option<&str>,
    ) -> Result<curl::Answer, SyncError> {
        let unreachable = || SyncError::offline("The server does not answer. Check the network.");
        let too_long = || SyncError::error("The server took too long to answer. Try again later.");
        loop {
            let left = self.deadline.saturating_duration_since(Instant::now());
            if left.is_zero() {
                return Err(too_long());
            }
            let fresh = self.easy.is_none();
            if fresh {
                self.easy = Easy::new();
            }
            let easy = self.easy.as_mut().ok_or_else(unreachable)?;
            let request = curl::Request {
                method,
                url: address,
                headers,
                body: body.map(str::as_bytes),
                timeout: left,
                idle: settings().timeout,
                limit: self.limit,
            };
            let failed = match easy.perform(&request) {
                Ok(answer) => return Ok(answer),
                Err(failed) => failed,
            };
            self.easy = None;
            match failed {
                curl::E_WRITE_ERROR => {
                    return Err(SyncError::error(format!(
                        "It is larger than {} MB, too large to show.",
                        self.limit / MB
                    )))
                }
                curl::E_PEER_FAILED_VERIFICATION => {
                    return Err(SyncError::error("The server's certificate is not trusted."))
                }
                curl::E_OPERATION_TIMEDOUT
                    if Instant::now() + Duration::from_millis(50) >= self.deadline =>
                {
                    return Err(too_long())
                }
                curl::E_GOT_NOTHING | curl::E_SEND_ERROR | curl::E_RECV_ERROR
                    if !fresh && method != "PUT" => {}
                _ => return Err(unreachable()),
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn this_computer_is_localhost_or_a_loopback_address() {
        for host in ["localhost", "127.0.0.1", "127.1.2.3", "::1"] {
            assert!(loopback(host), "{host}");
        }
        for host in ["127.example.org", "127.0.0.1.evil.com", "10.0.0.1", ""] {
            assert!(!loopback(host), "{host}");
        }
    }

    #[test]
    fn servers_that_may_have_the_password() {
        let (home, cloud) = ("https://cal.example.com/", "https://caldav.icloud.com/");
        for (a, b, same) in [
            (home, "https://CAL.example.com:443/x", true),
            ("http://cal.example.com/", "https://cal.example.com/x", true),
            (home, "http://cal.example.com/x", false),
            (home, "https://cal.example.com:8443/x", false),
            (home, "https://evil.example.com/x", false),
            (cloud, "https://p42-caldav.icloud.com/1/calendars/", true),
            (
                "https://p07-caldav.icloud.com/",
                "https://p42-caldav.icloud.com/",
                true,
            ),
            (cloud, "https://p42-caldav.icloud.com.evil/", false),
            (cloud, "https://px-caldav.icloud.com/", false),
            (cloud, "https://evil-caldav.icloud.com/", false),
            (cloud, "https://www.icloud.com/", false),
            (cloud, "http://p42-caldav.icloud.com/", false),
            (cloud, "https://p42-caldav.icloud.com:8443/", false),
        ] {
            assert_eq!(same_server(a, b).unwrap(), same, "{a} {b}");
        }
        assert!(same_server("https://a/", "https://a:x/").is_err());
    }
}
