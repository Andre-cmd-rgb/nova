//! What the sync keeps, and where: the calendar list, each calendar's state
//! and file, the accounts' status, the locks, and the secrets, in the login
//! keyring through secret-tool.

use std::collections::BTreeMap;
use std::ffi::{c_char, CString};
use std::fs::{self, DirBuilder, File, OpenOptions};
use std::io::{self, Write};
use std::os::unix::ffi::OsStrExt;
use std::os::unix::fs::{DirBuilderExt, OpenOptionsExt};
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};

use crate::json::{self, object, parse_object, string, Fields, Json};
use crate::{settings, SyncError};

// ---- files

pub fn ensure_folders() -> Result<(), SyncError> {
    let s = settings();
    for folder in [&s.data, &s.state, &s.config] {
        DirBuilder::new()
            .recursive(true)
            .mode(0o700)
            .create(folder)
            .map_err(|e| {
                SyncError::error(format!("The Calendar's folders could not be made ({e})."))
            })?;
    }
    Ok(())
}

/// A file's text, none when it is not there; bytes that are not UTF-8 as
/// U+FFFD.
pub fn read_file(path: &Path) -> io::Result<Option<String>> {
    match fs::read(path) {
        Ok(bytes) => Ok(Some(String::from_utf8_lossy(&bytes).into_owned())),
        Err(e) if e.kind() == io::ErrorKind::NotFound => Ok(None),
        Err(e) => Err(e),
    }
}

/// <text> in a new file beside <path>, private and on the disk; on one that
/// is full, no file.
fn write_beside(path: &Path, text: &str) -> io::Result<PathBuf> {
    let mut name = path.as_os_str().to_owned();
    name.push(format!(".{}.tmp", std::process::id()));
    let new = PathBuf::from(name);
    let mut f = OpenOptions::new()
        .write(true)
        .create(true)
        .truncate(true)
        .mode(0o600)
        .open(&new)?;
    let written = f.write_all(text.as_bytes()).and_then(|()| f.sync_all());
    written.map(|()| new.clone()).inspect_err(|_| {
        let _ = fs::remove_file(&new);
    })
}

/// Whether <name> is a new file write_beside's, of a sync that ended, killed,
/// before it was put in its place.
pub fn left_over(name: &str) -> bool {
    let writer = name.strip_suffix(".tmp").and_then(|n| n.rsplit_once('.'));
    writer.is_some_and(|(_, pid)| {
        pid.parse::<u32>().is_ok() && !Path::new("/proc").join(pid).exists()
    })
}

/// <text> put at <path> in place of what was there.
pub fn replace(path: &Path, text: &str) -> io::Result<()> {
    fs::rename(write_beside(path, text)?, path)
}

const RENAME_NOREPLACE: u32 = 1;
const RENAME_EXCHANGE: u32 = 2;

fn rename(from: &Path, to: &Path, flags: u32) -> io::Result<()> {
    extern "C" {
        fn renameat2(
            from_folder: i32,
            from: *const c_char,
            to_folder: i32,
            to: *const c_char,
            flags: u32,
        ) -> i32;
    }
    const AT_FDCWD: i32 = -100;
    let from = CString::new(from.as_os_str().as_bytes())?;
    let to = CString::new(to.as_os_str().as_bytes())?;
    // SAFETY: two NUL-terminated paths of ours.
    match unsafe { renameat2(AT_FDCWD, from.as_ptr(), AT_FDCWD, to.as_ptr(), flags) } {
        0 => Ok(()),
        _ => Err(io::Error::last_os_error()),
    }
}

/// Puts <text> at <path>, if what is there is still <expected> (none: no
/// file). Else what the shell wrote meanwhile, which is left in place for
/// the caller to merge.
pub fn swap_in(path: &Path, text: &str, expected: Option<&str>) -> io::Result<Option<String>> {
    let new = write_beside(path, text)?;
    let outcome = swap(path, &new, expected);
    let _ = fs::remove_file(&new);
    outcome
}

fn swap(path: &Path, new: &Path, expected: Option<&str>) -> io::Result<Option<String>> {
    let Some(expected) = expected else {
        return match rename(new, path, RENAME_NOREPLACE) {
            Err(e) if e.kind() == io::ErrorKind::AlreadyExists => read_file(path),
            outcome => outcome.map(|()| None),
        };
    };
    match rename(new, path, RENAME_EXCHANGE) {
        // Deleted meanwhile: it stays so.
        Err(e) if e.kind() == io::ErrorKind::NotFound => return Ok(None),
        outcome => outcome?,
    }
    let old = read_file(new)?;
    if old.as_deref() == Some(expected) {
        return Ok(None);
    }
    // Written between the read and the swap: that goes back in place.
    rename(new, path, RENAME_EXCHANGE)?;
    Ok(old)
}

/// A lock of the state folder's, held until dropped.
pub struct Lock {
    _file: File,
}

impl Lock {
    pub fn take(name: &str) -> Result<Lock, SyncError> {
        ensure_folders()?;
        OpenOptions::new()
            .append(true)
            .create(true)
            .mode(0o600)
            .open(settings().state.join(name))
            .and_then(|f| f.lock().map(|()| Lock { _file: f }))
            .map_err(|e| {
                SyncError::error(format!("The Calendar's state could not be locked ({e})."))
            })
    }
}

// ---- the calendar list

pub fn config_path() -> PathBuf {
    settings().config.join("calendars.json")
}

/// The calendar on this computer, first in every list.
fn local_calendar() -> Json {
    object([
        ("id", string("local")),
        ("kind", string("local")),
        ("name", string("Calendar")),
        ("color", string("accent")),
        ("shown", Json::Bool(true)),
        ("file", string("calendar.ics")),
        ("events", Json::Bool(true)),
        ("tasks", Json::Bool(true)),
        ("readOnly", Json::Bool(false)),
    ])
}

pub fn load_config() -> Result<Json, SyncError> {
    let path = config_path();
    let not_a_list = || {
        SyncError::error(format!(
            "{} is not a calendar list; fix it, or move it away",
            path.display()
        ))
    };
    let mut config = match read_file(&path).map_err(|_| not_a_list())? {
        Some(text) => parse_object(&text).ok_or_else(not_a_list)?,
        None => object([
            ("version", Json::Number(1.0)),
            ("accounts", Json::Array(Vec::new())),
            ("calendars", Json::Array(Vec::new())),
        ]),
    };
    for list in ["accounts", "calendars"] {
        if config.get(list).and_then(Json::as_array).is_none() {
            return Err(not_a_list());
        }
        config.list_mut(list).retain(|i| i.as_object().is_some());
    }
    let calendars = config.list_mut("calendars");
    if !calendars.iter().any(|c| c.text("id") == "local") {
        calendars.insert(0, local_calendar());
    }
    Ok(config)
}

/// The calendar list, read and changed under its lock, and written back
/// when <change> succeeds.
pub fn edit_config<T>(
    change: impl FnOnce(&mut Json) -> Result<T, SyncError>,
) -> Result<T, SyncError> {
    let _lock = Lock::take("config.lock")?;
    let mut config = load_config()?;
    let out = change(&mut config)?;
    replace(&config_path(), &(json::write(&config) + "\n"))
        .map_err(|e| SyncError::error(format!("The calendar list could not be written ({e}).")))?;
    Ok(out)
}

// ---- state and status

pub fn state_path(calendar: &str) -> PathBuf {
    settings().state.join(format!("{calendar}.json"))
}

/// What the server has of one item.
#[derive(Debug, Clone, Default)]
pub struct Entry {
    pub href: String,
    pub uid: String,
    pub etag: String,
    pub base: String,
}

/// A calendar's state.
pub struct State {
    /// Its items, by the path of each on the server.
    pub items: BTreeMap<String, Entry>,
    /// What the sync's last write changed in the file: each item, by its
    /// UID, before and after, "" where there was none.
    pub written: BTreeMap<String, [String; 2]>,
    /// The new items sent whose answer has not come, by UID: the server may
    /// have them all the same.
    pub sending: BTreeMap<String, String>,
    /// The sync token and the ctag, or a subscription's ETag and date; and
    /// the mark in the file as that write left it, and the one before.
    pub fields: Json,
}

pub fn load_state(calendar: &str) -> State {
    let mut fields = read_file(&state_path(calendar))
        .ok()
        .flatten()
        .and_then(|text| parse_object(&text))
        .unwrap_or(object([]));
    let mut map = |key| match fields.remove(key) {
        Some(Json::Object(map)) => map,
        _ => BTreeMap::new(),
    };
    let (items, written, sending) = (map("items"), map("written"), map("sending"));
    let entry = |v: Json| Entry {
        href: v.text("href").into(),
        uid: v.text("uid").into(),
        etag: v.text("etag").into(),
        base: v.text("base").into(),
    };
    let versions = |v: Json| ["had", "wrote"].map(|key| v.text(key).to_string());
    State {
        items: items.into_iter().map(|(k, v)| (k, entry(v))).collect(),
        written: written.into_iter().map(|(k, v)| (k, versions(v))).collect(),
        sending: sending
            .iter()
            .filter_map(|(k, v)| Some((k.clone(), v.as_str()?.to_string())))
            .collect(),
        fields,
    }
}

pub fn save_state(calendar: &str, state: &State) -> io::Result<()> {
    let entry = |e: &Entry| {
        object([
            ("href", string(&e.href)),
            ("uid", string(&e.uid)),
            ("etag", string(&e.etag)),
            ("base", string(&e.base)),
        ])
    };
    let versions =
        |[had, wrote]: &[String; 2]| object([("had", string(had)), ("wrote", string(wrote))]);
    let items = state.items.iter().map(|(k, e)| (k.clone(), entry(e)));
    let written = state.written.iter().map(|(k, v)| (k.clone(), versions(v)));
    let sending = state.sending.iter().map(|(k, v)| (k.clone(), string(v)));
    let mut out = state.fields.clone();
    out.set("items", Json::Object(items.collect()));
    out.set("written", Json::Object(written.collect()));
    out.set("sending", Json::Object(sending.collect()));
    replace(&state_path(calendar), &json::write(&out))
}

/// How an account's or a subscription's last sync went; none once it is gone.
pub fn save_status(key: &str, status: Option<Json>) -> Result<(), SyncError> {
    let _lock = Lock::take("status.lock")?;
    let path = state_path("status");
    let mut all = read_file(&path)
        .ok()
        .flatten()
        .and_then(|text| parse_object(&text))
        .unwrap_or(object([]));
    match status {
        Some(status) => all.set(key, status),
        None => drop(all.remove(key)),
    }
    replace(&path, &(json::write(&all) + "\n"))
        .map_err(|e| SyncError::error(format!("The sync's status could not be written ({e}).")))
}

// ---- secrets

/// secret-tool run for <key> with <input>, a minute at most: what it says,
/// none when it fails. A secret goes on its stdin, never on a command line,
/// which everyone on the computer can read.
fn secret_tool(words: &[&str], key: &str, input: &str) -> Option<String> {
    let mut child = Command::new("timeout")
        .args(["60", "secret-tool"])
        .args(words)
        .args(["service", "nova-calendar", "id", key])
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .stderr(Stdio::null())
        .spawn()
        .ok()?;
    let _ = child.stdin.take()?.write_all(input.as_bytes());
    let out = child.wait_with_output().ok()?;
    out.status
        .success()
        .then(|| String::from_utf8_lossy(&out.stdout).into_owned())
}

pub fn secret_store(key: &str, label: &str, secret: &str) -> Result<(), SyncError> {
    secret_tool(&["store", "--label", label], key, secret)
        .map(drop)
        .ok_or_else(|| SyncError::error("The password was not kept. Unlock the keyring first."))
}

pub fn secret_lookup(key: &str) -> Result<String, SyncError> {
    secret_tool(&["lookup"], key, "")
        .filter(|secret| !secret.is_empty())
        .ok_or_else(|| SyncError::signin("Its password is not kept here any more. Sign in again."))
}

pub fn secret_clear(key: &str) {
    let _ = secret_tool(&["clear"], key, "");
}
