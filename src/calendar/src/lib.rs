//! nova-calendar-sync: the Calendar's two-way sync with iCloud, Google and
//! any CalDAV server, and its read-only subscriptions to an iCal link.
//!
//!   nova-calendar-sync [sync] [<id>]   every account and subscription, or one
//!   nova-calendar-sync add             an account, from a line of JSON on
//!       stdin: {"type": "icloud" | "caldav", "url", "user", "password"}, or
//!       {"type": "google"}, which signs in in the browser; prints the account
//!       and the calendars it found, as JSON
//!   nova-calendar-sync subscribe       {"url"}, on stdin; prints the calendar
//!   nova-calendar-sync remove <id>     an account or a subscription
//!   nova-calendar-sync set <id> shown=true|false color=<name> name=<text>
//!   nova-calendar-sync google          exits 0 when Google sign-in is set up
//!   nova-calendar-sync zones <name>... prints a calendar of those time zones,
//!       for the shell to read the events whose file does not define theirs
//!
//! Where things are:
//!   ~/.config/nova/calendars.json      the accounts and calendars, written
//!       here only, and read by the shell
//!   ~/.local/share/nova/calendar/<id>.ics    a calendar's events and tasks,
//!       read and written by the shell too
//!   ~/.local/state/nova/calendar-sync/       what the server last had of each
//!       item, and status.json, how each account's last sync went
//!   the login keyring                  passwords, Google's tokens, and the
//!       addresses of subscriptions, which can be secrets themselves
//!
//! An item changed here and on the server is merged, property by property;
//! where both changed the same one, the server's version stays the item and
//! this computer's is kept beside it as a copy. Deleted on one side and
//! changed on the other, the change wins. Every write says which version it
//! replaces, so none is written over unseen; an edit made offline waits in
//! the file. What looks broken, a file mostly emptied or a server's listing
//! with nothing in it, deletes nothing.

pub mod curl;
pub mod dav;
pub mod digest;
pub mod google;
pub mod http;
pub mod ical;
pub mod json;
pub mod store;
pub mod sync;
pub mod url;
pub mod xml;
pub mod zone;

use std::io::{BufRead, Write};
use std::path::PathBuf;
use std::process::ExitCode;
use std::sync::OnceLock;
use std::time::{Duration, SystemTime, UNIX_EPOCH};

use dav::{discover, href_key, list_calendars, nearest_color, PALETTE};
use google::GoogleAuth;
use http::{loopback, Auth, Http};
use ical::{calendar_of, is_item, timezones, unescape, value, zone_ids, Component};
use json::{object, parse_object, string, Fields, Json};
use store::{
    config_path, edit_config, load_config, load_state, save_state, save_status, secret_clear,
    secret_lookup, secret_store, state_path, Lock,
};
use sync::CalendarSync;

/// How a sync went wrong: the server out of reach (offline), the password or
/// the token refused (signin), or anything else.
#[derive(Debug, Clone, Copy, PartialEq)]
pub enum Kind {
    Offline,
    Signin,
    Error,
}

/// What went wrong, in words for the Calendar to show, and how many changes
/// made here are not sent.
#[derive(Debug, Clone)]
pub struct SyncError {
    pub kind: Kind,
    pub words: String,
    pub pending: usize,
}

impl SyncError {
    fn new(kind: Kind, words: impl Into<String>) -> SyncError {
        SyncError {
            kind,
            words: words.into(),
            pending: 0,
        }
    }

    pub fn error(words: impl Into<String>) -> SyncError {
        SyncError::new(Kind::Error, words)
    }

    pub fn signin(words: impl Into<String>) -> SyncError {
        SyncError::new(Kind::Signin, words)
    }

    pub fn offline(words: impl Into<String>) -> SyncError {
        SyncError::new(Kind::Offline, words)
    }

    pub fn not_an_address() -> SyncError {
        SyncError::error("That is not a web address. It starts with https://.")
    }
}

pub struct Settings {
    pub config: PathBuf,
    pub data: PathBuf,
    pub state: PathBuf,
    pub nova_path: PathBuf,
    pub icloud: String,
    pub google_auth: String,
    pub google_token: String,
    pub google_caldav: String,
    /// The longest a request may go with no byte moving.
    pub timeout: Duration,
    /// The longest an account's sync goes on, however slowly its server
    /// answers.
    pub sync_time: Duration,
}

/// Where things are; the servers and the times are other ones in the tests.
pub fn settings() -> &'static Settings {
    static SETTINGS: OnceLock<Settings> = OnceLock::new();
    SETTINGS.get_or_init(|| {
        let env = |name: &str| std::env::var(name).ok().filter(|v| !v.is_empty());
        let home = PathBuf::from(env("HOME").unwrap_or("/".into()));
        let folder = |name: &str, usual: &str| {
            env(name)
                .filter(|v| v.starts_with('/'))
                .map_or(home.join(usual), PathBuf::from)
        };
        let server = |name: &str, usual: &str| env(name).unwrap_or(usual.into());
        let seconds = |name: &str, usual: u64| {
            Duration::from_secs(env(name).and_then(|v| v.parse().ok()).unwrap_or(usual))
        };
        Settings {
            config: folder("XDG_CONFIG_HOME", ".config").join("nova"),
            data: folder("XDG_DATA_HOME", ".local/share").join("nova/calendar"),
            state: folder("XDG_STATE_HOME", ".local/state").join("nova/calendar-sync"),
            nova_path: folder("NOVA_PATH", "/usr/share/nova"),
            icloud: server("NOVA_CALENDAR_ICLOUD", "https://caldav.icloud.com/"),
            google_auth: server(
                "NOVA_CALENDAR_GOOGLE_AUTH",
                "https://accounts.google.com/o/oauth2/v2/auth",
            ),
            google_token: server(
                "NOVA_CALENDAR_GOOGLE_TOKEN",
                "https://oauth2.googleapis.com/token",
            ),
            google_caldav: server(
                "NOVA_CALENDAR_GOOGLE_CALDAV",
                "https://apidata.googleusercontent.com/caldav/v2/",
            ),
            timeout: seconds("NOVA_CALENDAR_TIMEOUT", 30),
            sync_time: seconds("NOVA_CALENDAR_SYNC_SECONDS", 600),
        }
    })
}

/// Seconds since 1970.
pub fn now() -> f64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map_or(0.0, |d| d.as_secs_f64())
}

// ---- accounts

fn account_auth(account: &Json) -> Result<Auth, SyncError> {
    let id = account.text("id");
    let secret = secret_lookup(id)?;
    if account.text("type") != "google" {
        return Ok(Auth::basic(account.text("user"), &secret));
    }
    let tokens =
        parse_object(&secret).ok_or_else(|| SyncError::signin("Google asks to sign in again."))?;
    let client = google::client()?;
    Ok(Auth::Google(GoogleAuth::new(
        Some(id.into()),
        tokens,
        client,
    )))
}

fn new_id() -> String {
    digest::hex(&digest::random(4))
}

fn color_for(config: &Json, server_color: &str) -> Json {
    let calendars = config.list("calendars").iter();
    let used: Vec<String> = calendars.map(|c| c.text("color").into()).collect();
    string(nearest_color(server_color, &used))
}

/// Calendars the server listed, put in the calendar list as <account>'s.
fn add_calendars(config: &mut Json, account: &str, found: Vec<Json>) -> Vec<Json> {
    let mut out = Vec::new();
    for mut calendar in found {
        let id = new_id();
        let server_color = calendar.remove("serverColor").unwrap_or(Json::Null);
        let color = color_for(config, server_color.as_str().unwrap_or(""));
        let name = string(calendar.text("name"));
        for (key, value) in [
            ("id", string(&id)),
            ("account", string(account)),
            ("kind", string("caldav")),
            ("color", color),
            ("shown", Json::Bool(true)),
            ("file", string(format!("{id}.ics"))),
            ("serverName", name),
        ] {
            calendar.set(key, value);
        }
        config.list_mut("calendars").push(calendar.clone());
        out.push(calendar);
    }
    out
}

/// A name new_id gave, and not the calendar on this computer's.
fn own_id(id: &str) -> bool {
    id.len() == 8 && id.bytes().all(|b| matches!(b, b'0'..=b'9' | b'a'..=b'f'))
}

/// A calendar's file and state, once it is gone from the list.
fn forget_calendar(calendar: &Json) {
    let id = calendar.text("id");
    if own_id(id) {
        let _ = std::fs::remove_file(settings().data.join(format!("{id}.ics")));
        let _ = std::fs::remove_file(state_path(id));
    }
}

/// The account's calendars, as the server lists them now: new ones come in,
/// those gone go, and a name changed there follows unless it was changed
/// here. One gone with changes made here not sent stays, marked gone, until
/// the server has it again.
fn refresh_calendars(http: &mut Http, account: &Json) -> Result<Vec<Json>, SyncError> {
    let found = list_calendars(http, account.text("home"))?;
    if found.is_empty() {
        return Err(SyncError::error(
            "The server listed none of the account's calendars.",
        ));
    }
    let id = account.text("id");
    edit_config(|config| {
        let (mut seen, mut new) = (Vec::new(), Vec::new());
        for info in found {
            let key = href_key(info.text("href"));
            let mine = config
                .list_mut("calendars")
                .iter_mut()
                .find(|c| c.text("account") == id && href_key(c.text("href")) == key);
            seen.push(key);
            let Some(calendar) = mine else {
                new.push(info);
                continue;
            };
            if calendar.text("name") == calendar.text("serverName") {
                calendar.set("name", string(info.text("name")));
            }
            calendar.set("serverName", string(info.text("name")));
            calendar.remove("gone");
            for key in ["href", "readOnly", "events", "tasks"] {
                calendar.set(key, info.get(key).cloned().unwrap_or(Json::Null));
            }
        }
        add_calendars(config, id, new);
        config.list_mut("calendars").retain_mut(|c| {
            if c.text("account") != id || seen.contains(&href_key(c.text("href"))) {
                return true;
            }
            if CalendarSync::new(None, c).count_pending().unwrap_or(1) > 0 {
                c.set("gone", Json::Bool(true));
                return true;
            }
            forget_calendar(c);
            false
        });
        Ok(calendars_of(config, id))
    })
}

fn calendars_of(config: &Json, account: &str) -> Vec<Json> {
    let mut calendars = config.list("calendars").to_vec();
    calendars.retain(|c| c.text("account") == account);
    calendars
}

/// An account's calendars synced, each whatever became of the others: how
/// many changes are left to send.
fn sync_account(account: &Json) -> Result<usize, SyncError> {
    let mut http = Http::new(Some(account_auth(account)?), account.text("url"));
    let (mut pending, mut failed) = (0, None);
    let outcome = refresh_calendars(&mut http, account).and_then(|calendars| {
        for calendar in &calendars {
            let mut job = CalendarSync::new(Some(&mut http), calendar);
            let outcome = if calendar.is("gone") {
                job.pending = job.count_pending().unwrap_or(0);
                Err(SyncError::error(format!(
                    "{} is gone from the server. The changes made to it here are kept on this computer.",
                    calendar.text("name")
                )))
            } else {
                job.run()
            };
            pending += job.pending;
            match outcome {
                Err(e) if e.kind != Kind::Error => return Err(e),
                outcome => failed = failed.take().or(outcome.err()),
            }
        }
        Ok(())
    });
    let Some(mut e) = outcome.err().or(failed) else {
        return Ok(pending);
    };
    e.pending = pending;
    if e.kind == Kind::Offline {
        e.pending = calendars_of(&load_config()?, account.text("id"))
            .iter()
            .map(|c| CalendarSync::new(None, c).count_pending().unwrap_or(0))
            .sum();
    }
    Err(e)
}

/// <text> as the address of a server or, with <webcal>, of a calendar.
pub fn normalize_url(text: &str, webcal: bool) -> Result<String, SyncError> {
    let text = text.trim();
    let (scheme, rest) = text.split_once("://").unwrap_or(("https", text));
    let scheme = match scheme.to_ascii_lowercase().as_str() {
        "webcal" | "webcals" if webcal => "https".to_string(),
        scheme => scheme.to_string(),
    };
    let address = format!("{scheme}://{rest}");
    let odd = |c: char| c.is_whitespace() || c == '"' || c == '\\';
    if url::parse(&address).is_none() || address.contains(odd) {
        return Err(SyncError::not_an_address());
    }
    Ok(address)
}

// ---- subscriptions

/// The most megabytes of a subscription, which anybody can have made: the
/// shell reads it whole, and the desktop stands still meanwhile.
const FEED_MB: usize = 10;

/// What a subscription's address gives now: the calendar and its name, and
/// what says whether it has changed.
struct Feed {
    calendar: Component,
    name: String,
    etag: String,
    modified: String,
}

/// The calendar at <address>; none where it is as <etag> and <modified> have
/// it.
fn fetch_feed(address: &str, etag: &str, modified: &str) -> Result<Option<Feed>, SyncError> {
    let at = url::parse(address).ok_or_else(SyncError::not_an_address)?;
    let auth = at
        .user
        .as_ref()
        .map(|(name, password)| Auth::basic(&url::unquote(name), &url::unquote(password)));
    let address = at.to_string();
    let mut headers = vec![("Accept", "text/calendar")];
    headers.extend([("If-None-Match", etag), ("If-Modified-Since", modified)]);
    headers.retain(|(_, value)| !value.is_empty());
    let mut http = Http::new(auth, &address).at_most(FEED_MB);
    let resp = http.request("GET", &address, None, &headers)?;
    if resp.status == 304 {
        return Ok(None);
    }
    dav::check(&resp)?;
    let mut root = ical::parse(resp.text().trim_start_matches('\u{feff}'))?;
    if !root.children.iter().any(|c| c.name == "VCALENDAR") {
        return Err(SyncError::error(
            "There is no calendar at that address. Check it.",
        ));
    }
    let calendar = calendar_of(&mut root);
    // A zone its items name and it does not define.
    let defined = timezones(calendar);
    let missing = zone_ids(&calendar.children)
        .into_iter()
        .filter(|id| !defined.contains_key(id))
        .filter_map(|id| zone::vtimezone(&id));
    calendar.children.extend(missing);
    calendar.children.sort_by_key(is_item);
    Ok(Some(Feed {
        name: dav::chars(unescape(value(calendar, "X-WR-CALNAME")).trim(), 80),
        etag: resp.header("etag").into(),
        modified: resp.header("last-modified").into(),
        calendar: std::mem::take(calendar),
    }))
}

/// Puts a feed's calendar in its file, unless the file has the same but for
/// its stamps, which some servers give anew at every look.
fn keep_feed(subscription: &Json, feed: &Feed) -> Result<(), SyncError> {
    let id = subscription.text("id");
    let path = settings().data.join(subscription.text("file"));
    let text = ical::serialize(std::slice::from_ref(&feed.calendar));
    let mut state = load_state(id);
    state.fields.set("etag", string(&feed.etag));
    state.fields.set("modified", string(&feed.modified));
    let had = store::read_file(&path).ok().flatten().unwrap_or_default();
    let same = ical::parse(&had)
        .is_ok_and(|mut root| ical::canon(calendar_of(&mut root)) == ical::canon(&feed.calendar));
    let written = match same {
        true => Ok(()),
        false => store::replace(&path, &text),
    };
    written.and_then(|()| save_state(id, &state)).map_err(|_| {
        let name = subscription.text("name");
        SyncError::error(format!("The file of {name} could not be written."))
    })
}

fn sync_subscription(subscription: &Json) -> Result<(), SyncError> {
    let id = subscription.text("id");
    let address = secret_lookup(id)?;
    let there = settings().data.join(subscription.text("file")).exists();
    let state = load_state(id).fields;
    let known = |key| if there { state.text(key) } else { "" };
    let Some(feed) = fetch_feed(&address, known("etag"), known("modified"))? else {
        return Ok(());
    };
    keep_feed(subscription, &feed)?;
    if feed.name.is_empty() || feed.name == subscription.text("serverName") {
        return Ok(());
    }
    edit_config(|config| {
        for c in config.list_mut("calendars") {
            if c.text("id") == id {
                if c.text("name") == c.text("serverName") {
                    c.set("name", string(&feed.name));
                }
                c.set("serverName", string(&feed.name));
            }
        }
        Ok(())
    })
}

// ---- commands

fn read_request() -> Result<Json, SyncError> {
    let mut line = String::new();
    let _ = std::io::stdin().lock().read_line(&mut line);
    parse_object(&line).ok_or_else(|| SyncError::error("The request could not be read."))
}

fn cmd_add() -> Result<(), SyncError> {
    let request = read_request()?;
    let kind = request.text("type");
    let s = settings();
    let (address, user, name, auth, mut secret) = if kind == "google" {
        let client = google::client()?;
        let (tokens, email) = google::sign_in(&client)?;
        let auth = Auth::Google(GoogleAuth::new(None, tokens, client));
        (
            s.google_caldav.clone(),
            email,
            "Google".to_string(),
            auth,
            String::new(),
        )
    } else {
        let (user, password) = (request.text("user").trim(), request.text("password"));
        if user.is_empty() || password.is_empty() {
            return Err(SyncError::error("A user name and a password are needed."));
        }
        let (address, name) = if kind == "icloud" {
            (s.icloud.clone(), "iCloud".to_string())
        } else {
            let address = normalize_url(request.text("url"), false)?;
            let at = url::parse(&address).ok_or_else(SyncError::not_an_address)?;
            if at.scheme != "https" && !loopback(&at.host) {
                return Err(SyncError::error(
                    "The address must start with https://, so that the password is not sent in the clear.",
                ));
            }
            (at.to_string(), at.host)
        };
        let auth = Auth::basic(user, password);
        (address, user.to_string(), name, auth, password.to_string())
    };
    let mut http = Http::new(Some(auth), &address);
    let found = match discover(&mut http, &address) {
        Err(e) if e.kind == Kind::Signin && kind == "icloud" => Err(SyncError::signin(
            "The Apple ID or the app-specific password was not accepted.",
        )),
        // Google's own address for an account: by its main calendar's name.
        Err(e) if e.kind == Kind::Error && kind == "google" && !user.is_empty() => {
            let address = format!("{address}{}/user", url::quote(&user, "@"));
            discover(&mut http, &address)
        }
        found => found,
    };
    let (home, principal, calendars) = found?;
    if calendars.is_empty() {
        return Err(SyncError::error("The account has no calendars."));
    }
    if let Some(Auth::Google(google)) = &http.auth {
        secret = json::write(&google.tokens);
    }
    let id = new_id();
    let label = format!("Calendar: {name} ({user})");
    let name = if kind == "google" && !user.is_empty() {
        user.clone()
    } else {
        name
    };
    let account = object([
        ("id", string(&id)),
        ("type", string(kind)),
        ("name", string(&name)),
        ("user", string(&user)),
        ("url", string(&address)),
        ("principal", string(principal)),
        ("home", string(home)),
    ]);
    let mut stored = false;
    let calendars = edit_config(|config| {
        let same = |a: &Json| {
            ["type", "user", "principal", "home"]
                .iter()
                .all(|key| a.text(key) == account.text(key))
        };
        if config.list("accounts").iter().any(same) {
            return Err(SyncError::error("This account is in the Calendar already."));
        }
        secret_store(&id, &label, &secret)?;
        stored = true;
        config.list_mut("accounts").push(account.clone());
        Ok(add_calendars(config, &id, calendars))
    });
    if calendars.is_err() && stored {
        secret_clear(&id);
    }
    let calendars = calendars?;
    let added = [("account", account), ("calendars", Json::Array(calendars))];
    say(&json::write(&object(added)));
    Ok(())
}

fn cmd_subscribe() -> Result<(), SyncError> {
    let address = normalize_url(read_request()?.text("url"), true)?;
    let host = url::parse(&address).map_or(String::new(), |at| at.host);
    let feed = fetch_feed(&address, "", "")?
        .ok_or_else(|| SyncError::error("There is no calendar at that address. Check it."))?;
    let name = if feed.name.is_empty() {
        &host
    } else {
        &feed.name
    };
    let id = new_id();
    let calendar = edit_config(|config| {
        secret_store(&id, &format!("Calendar: subscription to {host}"), &address)?;
        let calendar = object([
            ("id", string(&id)),
            ("kind", string("subscription")),
            ("name", string(name)),
            ("serverName", string(name)),
            ("host", string(&host)),
            ("color", color_for(config, "")),
            ("shown", Json::Bool(true)),
            ("readOnly", Json::Bool(true)),
            ("events", Json::Bool(true)),
            ("tasks", Json::Bool(false)),
            ("file", string(format!("{id}.ics"))),
        ]);
        config.list_mut("calendars").push(calendar.clone());
        Ok(calendar)
    })
    .inspect_err(|_| secret_clear(&id))?;
    keep_feed(&calendar, &feed)?;
    say(&json::write(&object([("calendar", calendar)])));
    Ok(())
}

fn cmd_remove(target: &str) -> Result<(), SyncError> {
    // After a sync running now, which would write the calendars back.
    let _sync = Lock::take("sync.lock")?;
    edit_config(|config| {
        let account = config
            .list("accounts")
            .iter()
            .any(|a| a.text("id") == target);
        let (of, kind) = if account {
            ("account", "caldav")
        } else {
            ("id", "subscription")
        };
        let goes = |c: &Json| c.text(of) == target && c.text("kind") == kind;
        if !account && !config.list("calendars").iter().any(goes) {
            return Err(SyncError::error(format!(
                "There is no account or subscription '{target}'."
            )));
        }
        config
            .list("calendars")
            .iter()
            .filter(|c| goes(c))
            .for_each(forget_calendar);
        config.list_mut("calendars").retain(|c| !goes(c));
        config
            .list_mut("accounts")
            .retain(|a| a.text("id") != target);
        Ok(())
    })?;
    secret_clear(target);
    save_status(target, None)
}

fn cmd_set(target: &str, pairs: &[String]) -> Result<(), SyncError> {
    edit_config(|config| {
        let calendar = config
            .list_mut("calendars")
            .iter_mut()
            .find(|c| c.text("id") == target)
            .ok_or_else(|| SyncError::error(format!("There is no calendar '{target}'.")))?;
        for pair in pairs {
            let (key, value) = pair.split_once('=').unwrap_or((pair.as_str(), ""));
            let value = match (key, value.trim()) {
                ("shown", value @ ("true" | "false")) => Json::Bool(value == "true"),
                ("color", value) if PALETTE.contains(&value) => string(value),
                ("name", value) if !value.is_empty() => string(dav::chars(value, 80)),
                _ => {
                    return Err(SyncError::error(format!(
                        "'{pair}' is not a setting of a calendar."
                    )))
                }
            };
            calendar.set(key, value);
        }
        Ok(())
    })
}

fn cmd_sync(only: Option<&str>) -> Result<u8, SyncError> {
    let _sync = Lock::take("sync.lock")?;
    let config = load_config()?;
    let subscriptions = config.list("calendars").iter();
    let jobs = config
        .list("accounts")
        .iter()
        .chain(subscriptions.filter(|c| c.text("kind") == "subscription"));
    let mut failed = false;
    for job in jobs.filter(|job| only.is_none_or(|id| id == job.text("id"))) {
        let outcome = if job.text("kind") == "subscription" {
            sync_subscription(job).map(|()| 0)
        } else {
            sync_account(job)
        };
        let (state, pending, message) = match outcome {
            Ok(pending) => ("ok", pending, String::new()),
            Err(e) => {
                failed = failed || e.kind != Kind::Offline;
                let state = match e.kind {
                    Kind::Offline => "offline",
                    Kind::Signin => "signin",
                    Kind::Error => "error",
                };
                (state, e.pending, e.words)
            }
        };
        let status = object([
            ("state", string(state)),
            ("at", Json::Number(now().floor())),
            ("pending", Json::Number(pending as f64)),
            ("message", string(message)),
        ]);
        save_status(job.text("id"), Some(status))?;
    }
    sweep()?;
    Ok(u8::from(failed))
}

/// The files and states of calendars no longer in the list go, and what a
/// killed sync left half written; without a list, or with one that cannot be
/// read, none does.
fn sweep() -> Result<(), SyncError> {
    let _config = Lock::take("config.lock")?;
    let Some(config) = load_config().ok().filter(|_| config_path().exists()) else {
        return Ok(());
    };
    let s = settings();
    for (folder, ending) in [(&s.data, ".ics"), (&s.state, ".json")] {
        for file in std::fs::read_dir(folder).into_iter().flatten().flatten() {
            let name = file.file_name().to_string_lossy().into_owned();
            let id = name.strip_suffix(ending).unwrap_or("");
            let known = config.list("calendars").iter().any(|c| c.text("id") == id);
            if own_id(id) && !known || store::left_over(&name) {
                let _ = std::fs::remove_file(file.path());
            }
        }
    }
    Ok(())
}

fn cmd_zones(names: &[&str]) {
    let mut zones = ical::new_calendar();
    let known = names.iter().filter_map(|name| zone::vtimezone(name));
    zones.children.extend(known);
    let _ = write!(std::io::stdout(), "{}", ical::serialize(&[zones]));
}

const USAGE: &str =
    "Usage: nova-calendar-sync [sync] [<id>] | add | subscribe | remove <id> | set <id> <key>=<value>... | google | zones <name>...";

fn run(args: &[&str], pairs: &[String]) -> Result<u8, SyncError> {
    match args {
        [] | ["sync"] => return cmd_sync(None),
        ["sync", id] => return cmd_sync(Some(id)),
        ["add"] => cmd_add()?,
        ["subscribe"] => cmd_subscribe()?,
        ["remove", id] => cmd_remove(id)?,
        ["set", id, _, ..] => cmd_set(id, &pairs[2..])?,
        ["google"] => return Ok(u8::from(google::client().is_err())),
        ["zones", names @ ..] => cmd_zones(names),
        ["-h" | "--help"] => println!("{USAGE}"),
        _ => {
            eprintln!("{USAGE}");
            return Ok(2);
        }
    }
    Ok(0)
}

/// To the shell, which may be gone: println! would panic.
fn say(words: &str) {
    let _ = writeln!(std::io::stdout(), "{words}");
}

/// The program: its arguments run, its exit status.
pub fn main() -> ExitCode {
    let args: Vec<String> = std::env::args().skip(1).collect();
    let words: Vec<&str> = args.iter().map(String::as_str).collect();
    let code = run(&words, &args).unwrap_or_else(|e| {
        let _ = writeln!(std::io::stderr(), "{}", e.words);
        match e.kind {
            Kind::Signin => 3,
            Kind::Offline => 4,
            Kind::Error => 1,
        }
    });
    ExitCode::from(code)
}
