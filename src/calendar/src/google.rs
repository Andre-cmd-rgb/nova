//! Google: OAuth 2.0 for an installed app (RFC 8252), the browser coming
//! back to this computer, with PKCE (RFC 7636); and the token that is the
//! account's password, renewed when it runs out or is refused, kept in the
//! keyring.

use std::io::{Read, Write};
use std::net::TcpListener;
use std::os::unix::process::CommandExt;
use std::process::{Command, Stdio};
use std::time::{Duration, Instant};

use crate::digest::{b64url, random, sha256, unb64url};
use crate::http::Http;
use crate::json::{self, object, parse_object, string, Fields, Json};
use crate::store::{read_file, secret_store};
use crate::{now, settings, url, SyncError};

const SCOPE: &str = "openid email https://www.googleapis.com/auth/calendar";
/// How long the browser has to come back.
const SIGN_IN: Duration = Duration::from_secs(300);

/// The OAuth client Google sign-in uses: the user's own, else Nova's.
pub fn client() -> Result<Json, SyncError> {
    let s = settings();
    [
        s.config.join("calendar-google.json"),
        s.nova_path.join("calendar/google.json"),
    ]
    .iter()
    .filter_map(|path| parse_object(&read_file(path).ok()??))
    .find(|c| c.is("client_id"))
    .ok_or_else(|| SyncError::signin("Google sign-in is not set up on this computer."))
}

/// Google's tokens for <fields>, which say why it should give them: an
/// access token, when it runs out, and maybe a refresh token and who signed
/// in. Or its word for why not.
fn ask_token(client: &Json, fields: &[(&str, &str)]) -> Result<Result<Json, String>, SyncError> {
    let mut fields = fields.to_vec();
    fields.push(("client_id", client.text("client_id")));
    if client.is("client_secret") {
        fields.push(("client_secret", client.text("client_secret")));
    }
    let address = &settings().google_token;
    let resp = Http::new(None, address).request(
        "POST",
        address,
        Some(&url::encode(&fields)),
        &[("Content-Type", "application/x-www-form-urlencoded")],
    )?;
    let mut answer = parse_object(&resp.text()).unwrap_or(object([]));
    if resp.status != 200 || !answer.is("access_token") {
        return Ok(Err(answer.text("error").to_string()));
    }
    let lasts = answer.get("expires_in").and_then(Json::as_f64);
    answer.set("expires", Json::Number(now() + lasts.unwrap_or(3600.0)));
    Ok(Ok(answer))
}

pub struct GoogleAuth {
    /// The keyring's key for the tokens; none while signing in.
    key: Option<String>,
    pub tokens: Json,
    client: Json,
}

impl GoogleAuth {
    pub fn new(key: Option<String>, tokens: Json, client: Json) -> GoogleAuth {
        GoogleAuth {
            key,
            tokens,
            client,
        }
    }

    pub fn header(&mut self) -> Result<String, SyncError> {
        let expires = self.tokens.get("expires").and_then(Json::as_f64);
        if !self.tokens.is("access_token") || expires.unwrap_or(0.0) < now() + 60.0 {
            self.refresh()?;
        }
        Ok(format!("Bearer {}", self.tokens.text("access_token")))
    }

    pub fn refresh(&mut self) -> Result<(), SyncError> {
        let fields = [
            ("grant_type", "refresh_token"),
            ("refresh_token", self.tokens.text("refresh_token")),
        ];
        let mut answer = match ask_token(&self.client, &fields)? {
            Ok(answer) => answer,
            Err(why) => {
                return Err(match why.as_str() {
                    "invalid_grant" | "unauthorized_client" | "invalid_client" => {
                        SyncError::signin("Google asks to sign in again.")
                    }
                    _ => SyncError::error("Google did not answer as it should. Try again later."),
                })
            }
        };
        for key in ["access_token", "expires"] {
            self.tokens
                .set(key, answer.remove(key).unwrap_or(Json::Null));
        }
        match &self.key {
            Some(key) => secret_store(key, "Calendar: Google", &json::write(&self.tokens)),
            None => Ok(()),
        }
    }
}

extern "C" {
    fn setsid() -> i32;
}

/// Opens <address> in the browser, which outlives this program.
fn browse(address: &str) -> std::io::Result<()> {
    let mut command = Command::new("xdg-open");
    command
        .arg(address)
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null());
    // SAFETY: setsid is async-signal-safe, the one call between fork and exec.
    unsafe {
        command.pre_exec(|| {
            setsid();
            Ok(())
        });
    }
    command.spawn().map(drop)
}

/// Waits for the browser to come back with <state>, and gives its code.
fn come_back(server: &TcpListener, state: &str) -> Result<String, SyncError> {
    let deadline = Instant::now() + SIGN_IN;
    let _ = server.set_nonblocking(true);
    loop {
        if Instant::now() >= deadline {
            return Err(SyncError::error("Google sign-in took too long. Try again."));
        }
        let Ok((mut conn, _)) = server.accept() else {
            std::thread::sleep(Duration::from_millis(50));
            continue;
        };
        let _ = conn.set_nonblocking(false);
        // A browser may keep a spare connection, and say nothing on it.
        let _ = conn.set_read_timeout(Some(Duration::from_secs(1)));
        let mut buffer = [0u8; 8192];
        let n = conn.read(&mut buffer).unwrap_or(0);
        // "GET /?code=…&state=… HTTP/1.1"
        let request = String::from_utf8_lossy(&buffer[..n]).into_owned();
        let target = request.split(' ').nth(1).unwrap_or("");
        let fields = url::decode(target.split_once('?').map_or("", |(_, query)| query));
        let field = |name: &str| {
            fields
                .iter()
                .find(|(k, _)| k == name)
                .map_or("", |(_, v)| v.as_str())
        };
        let (status, words) = if field("state") != state {
            ("404 Not Found", "")
        } else if field("code").is_empty() {
            (
                "200 OK",
                "Google sign-in was canceled. You can close this tab.",
            )
        } else {
            (
                "200 OK",
                "Signed in. You can close this tab and go back to the Calendar.",
            )
        };
        let page = format!(
            "<!doctype html><meta charset=utf-8><title>Calendar</title><body style='font:16px sans-serif;margin:4em;text-align:center'>{words}</body>"
        );
        let _ = write!(
            conn,
            "HTTP/1.1 {status}\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{page}",
            page.len()
        );
        match (words, field("code")) {
            ("", _) => {}
            (_, "") => return Err(SyncError::signin("Google sign-in was canceled.")),
            (_, code) => return Ok(code.to_string()),
        }
    }
}

/// Signs in in the browser: the tokens, and the account's address.
pub fn sign_in(client: &Json) -> Result<(Json, String), SyncError> {
    let verifier = b64url(&random(48));
    let state = b64url(&random(24));
    let no_browser = |_| SyncError::error("No browser opens. Set one in Settings → Default apps.");
    let server = TcpListener::bind("127.0.0.1:0").map_err(no_browser)?;
    let port = server.local_addr().map_err(no_browser)?.port();
    let redirect = format!("http://127.0.0.1:{port}");
    let asked = url::encode(&[
        ("client_id", client.text("client_id")),
        ("redirect_uri", &redirect),
        ("response_type", "code"),
        ("scope", SCOPE),
        ("code_challenge", &b64url(&sha256(verifier.as_bytes()))),
        ("code_challenge_method", "S256"),
        ("state", &state),
        ("access_type", "offline"),
        ("prompt", "consent"),
    ]);
    browse(&format!("{}?{asked}", settings().google_auth)).map_err(no_browser)?;
    let code = come_back(&server, &state)?;
    let fields = [
        ("grant_type", "authorization_code"),
        ("code", code.as_str()),
        ("code_verifier", verifier.as_str()),
        ("redirect_uri", redirect.as_str()),
    ];
    let answer = ask_token(client, &fields)?
        .ok()
        .filter(|a| a.is("refresh_token"))
        .ok_or_else(|| SyncError::signin("Google did not let the Calendar in. Try again."))?;
    // Who signed in, as the middle of the id_token says.
    let email = answer
        .text("id_token")
        .split('.')
        .nth(1)
        .and_then(unb64url)
        .and_then(|claims| parse_object(&String::from_utf8_lossy(&claims)))
        .map_or(String::new(), |claims| claims.text("email").to_string());
    let tokens = object([
        ("refresh_token", string(answer.text("refresh_token"))),
        ("access_token", string(answer.text("access_token"))),
        (
            "expires",
            answer.get("expires").cloned().unwrap_or(Json::Null),
        ),
    ]);
    Ok((tokens, email))
}
