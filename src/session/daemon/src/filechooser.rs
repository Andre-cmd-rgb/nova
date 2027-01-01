//! The file picker apps get when they ask the desktop portal for a file to
//! open or a place to save: xdg-desktop-portal's FileChooser, served as
//! org.freedesktop.impl.portal.desktop.nova and shown by the shell's
//! file-picker plugin.
//!
//! The answer is the method's own: 0 and the files' file:// URIs, 1 for a
//! cancel, 2 for anything else. While it is asked, the request is an object
//! at its handle whose Close ends it.
//!
//! The shell listens on $XDG_RUNTIME_DIR/nova/file-picker.sock, a connection
//! a pick: one line goes to it (Pick::line()) and one comes back
//! ({"type":"answer","paths":[...],...} or {"type":"cancel"}); closing the
//! connection takes the window away. Without a shell to ask on, the request
//! goes on to GTK's portal.
//!
//! What an app may not do through the window, since one Enter says yes to it:
//! save under a dot-file's name (plain_name()), start it among hidden folders
//! or the session's runtime files (open_folder()), or be given a file through
//! a link the window did not show (Bounds::unshown()).
//!
//! The same object answers the portal's Wallpaper (wallpaper.rs) and its
//! Inhibit (inhibit.rs): one bus name, one connection.

use std::cell::RefCell;
use std::collections::{BTreeMap, HashMap, HashSet};
use std::fs;
use std::io::{self, BufRead, BufReader, Read, Write};
use std::net::Shutdown;
use std::os::unix::net::UnixStream;
use std::path::{Component, Path, PathBuf};
use std::rc::Rc;
use std::sync::mpsc::{self, Sender};
use std::sync::{Arc, Mutex};
use std::thread;
use std::time::{Duration, Instant};

use nova_sd::poll::{poll, PollFd, POLLIN};
use nova_sd::{
    Bus, Deferred, Error, Interface, Message, Slot, Value, ERROR_INVALID_ARGS, NAME_QUEUE,
};

use crate::common::{write_atomically, Context, Waker};
use crate::inhibit::{self, Inhibitor};
use crate::prompt::Hold;
use crate::say;
use crate::wallpaper;
use nova_sd::json::{self, quote, Json};

pub const DUTY: &str = "file-chooser";

const NAME: &str = "org.freedesktop.impl.portal.desktop.nova";
pub const PATH: &str = "/org/freedesktop/portal/desktop";
const INTERFACE: &str = "org.freedesktop.impl.portal.FileChooser";
const REQUEST: &str = "org.freedesktop.impl.portal.Request";
const ACCESS_DENIED: &str = "org.freedesktop.DBus.Error.AccessDenied";
/// GTK's portal, which asks when the shell cannot.
const GTK: &str = "org.freedesktop.impl.portal.desktop.gtk";
pub const SOCKET: &str = "file-picker.sock";

/// The longest answer the shell may give: many files chosen at once.
const LONGEST: u64 = 16 << 20;
/// How long the shell is waited for while it starts.
const PATIENCE: Duration = Duration::from_secs(3);
/// The apps whose last folder is remembered.
const REMEMBERED: usize = 50;
/// The most characters of an app's words, and of an id, that the window is
/// given: one title of 32 MiB held the shell up for 14 s.
const STRING: usize = 256;
/// The most patterns read of one filter, and the most globs kept of them.
const RULES: usize = 256;
const GLOBS: usize = 512;
/// The most characters of a glob, and the most wildcards: each can have every
/// name in a folder matched from each of its letters on, all over again.
const GLOB: usize = 32;
const WILDCARDS: usize = 3;
/// The most filters, choices and options of a pick.
const LIMIT: usize = 64;
/// The most names SaveFiles saves at once: as many as the window lists, so
/// that none is granted unseen.
const SAVED: usize = 64;
/// The most picks open at once.
const PICKS: usize = 16;

const SUCCESS: u32 = 0;
const CANCELLED: u32 = 1;
const ENDED: u32 = 2;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Mode {
    Open,
    Save,
    Folder,
    SaveFiles,
}

impl Mode {
    fn word(self) -> &'static str {
        match self {
            Mode::Open => "open",
            Mode::Save => "save",
            Mode::Folder => "folder",
            Mode::SaveFiles => "save-files",
        }
    }
}

/// A filter as the app gave it (for the answer) and as globs (for the shell).
#[derive(Debug, Clone, PartialEq)]
pub struct Filter {
    pub name: String,
    pub globs: Vec<String>,
    pub given: Value,
}

/// One of the app's extra options: a list to choose from, or a switch (no
/// options, "true" or "false").
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Choice {
    pub id: String,
    pub label: String,
    pub options: Vec<(String, String)>,
    pub value: String,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Place {
    pub label: String,
    pub path: String,
    pub glyph: &'static str,
}

/// What the window is asked.
#[derive(Debug, Clone, PartialEq)]
pub struct Pick {
    pub mode: Mode,
    pub multiple: bool,
    pub title: String,
    pub app: String,
    pub accept: String,
    pub folder: String,
    pub name: String,
    pub select: String,
    pub files: Vec<String>,
    pub filters: Vec<Filter>,
    pub filter: Option<usize>,
    pub choices: Vec<Choice>,
    pub places: Vec<Place>,
    pub hidden: bool,
}

fn strings(items: &[String]) -> String {
    format!(
        "[{}]",
        items.iter().map(|s| quote(s)).collect::<Vec<_>>().join(",")
    )
}

impl Pick {
    pub fn line(&self) -> String {
        let filters: Vec<String> = self
            .filters
            .iter()
            .map(|f| {
                format!(
                    r#"{{"name":{},"globs":{}}}"#,
                    quote(&f.name),
                    strings(&f.globs)
                )
            })
            .collect();
        let choices: Vec<String> = self
            .choices
            .iter()
            .map(|c| {
                let options: Vec<String> = c
                    .options
                    .iter()
                    .map(|(id, label)| {
                        format!(r#"{{"id":{},"label":{}}}"#, quote(id), quote(label))
                    })
                    .collect();
                format!(
                    r#"{{"id":{},"label":{},"options":[{}],"value":{}}}"#,
                    quote(&c.id),
                    quote(&c.label),
                    options.join(","),
                    quote(&c.value)
                )
            })
            .collect();
        let places: Vec<String> = self
            .places
            .iter()
            .map(|p| {
                format!(
                    r#"{{"label":{},"path":{},"glyph":{}}}"#,
                    quote(&p.label),
                    quote(&p.path),
                    quote(p.glyph)
                )
            })
            .collect();
        format!(
            concat!(
                r#"{{"type":"pick","mode":{},"multiple":{},"title":{},"app":{},"accept":{},"#,
                r#""folder":{},"name":{},"select":{},"files":{},"filters":[{}],"filter":{},"#,
                r#""choices":[{}],"places":[{}],"hidden":{}}}"#
            ),
            quote(self.mode.word()),
            self.multiple,
            quote(&self.title),
            quote(&self.app),
            quote(&self.accept),
            quote(&self.folder),
            quote(&self.name),
            quote(&self.select),
            strings(&self.files),
            filters.join(","),
            self.filter.map_or(-1, |f| f as i64),
            choices.join(","),
            places.join(","),
            self.hidden
        )
    }
}

// ---- the MIME database ---------------------------------------------------------

/// The shared MIME database, by the types' real names.
#[derive(Debug, Default)]
pub struct Mime {
    globs: BTreeMap<String, Vec<String>>,
    /// Each type's direct subtypes.
    children: HashMap<String, Vec<String>>,
    aliases: HashMap<String, String>,
}

impl Mime {
    /// From each <dir>/mime of the data folders.
    pub fn load(data_dirs: &[PathBuf]) -> Mime {
        let read = |name: &str| {
            let files = data_dirs.iter().map(|d| d.join("mime").join(name));
            files
                .filter_map(|f| fs::read_to_string(f).ok())
                .collect::<Vec<_>>()
                .join("\n")
        };
        let mut mime = Mime::default();
        for line in read("aliases").lines() {
            if let Some((alias, kind)) = line.split_once(' ') {
                mime.aliases.insert(alias.to_owned(), kind.to_owned());
            }
        }
        for line in read("subclasses").lines() {
            if let Some((kind, parent)) = line.split_once(' ') {
                let (kind, parent) = (mime.real(kind), mime.real(parent));
                mime.children.entry(parent).or_default().push(kind);
            }
        }
        for line in read("globs2").lines().filter(|l| !l.starts_with('#')) {
            // weight:type:glob[:flags]
            let mut parts = line.split(':').skip(1);
            if let (Some(kind), Some(glob)) = (parts.next(), parts.next()) {
                let kind = mime.real(kind);
                let globs = mime.globs.entry(kind).or_default();
                if !globs.iter().any(|g| g == glob) {
                    globs.push(glob.to_owned());
                }
            }
        }
        mime
    }

    fn real(&self, kind: &str) -> String {
        self.aliases.get(kind).map_or(kind, String::as_str).into()
    }

    /// The globs of <wanted> and its subtypes, as GTK matches it: "image/*"
    /// is every image type, and text/plain every text type, as the spec
    /// says; <wanted>'s own come first.
    pub fn globs_of(&self, wanted: &str) -> Vec<String> {
        if matches!(wanted, "*" | "*/*" | "application/octet-stream") {
            return vec!["*".into()];
        }
        let wanted = self.real(wanted);
        let family = match wanted.as_str() {
            "text/plain" => Some("text/"),
            kind => kind.strip_suffix('*'),
        };
        let mut todo = vec![wanted.as_str()];
        if let Some(family) = family {
            let kinds = self.globs.keys().filter(|k| k.starts_with(family));
            todo.extend(kinds.map(String::as_str));
        }
        let (mut seen, mut out, mut at) = (HashSet::new(), Vec::new(), 0);
        while let Some(&kind) = todo.get(at) {
            at += 1;
            if !seen.insert(kind) {
                continue;
            }
            for glob in self.globs.get(kind).into_iter().flatten() {
                if !out.contains(glob) {
                    out.push(glob.clone());
                }
            }
            let children = self.children.get(kind).into_iter().flatten();
            todo.extend(children.map(String::as_str));
        }
        out
    }
}

// ---- the request ---------------------------------------------------------------

/// A NUL-terminated byte string (a path the portal sends as ay) as text.
fn bytes_text(value: Option<&Value>) -> String {
    let Some(mut bytes) = value.and_then(Value::as_bytes) else {
        return String::new();
    };
    while bytes.last() == Some(&0) {
        bytes.pop();
    }
    String::from_utf8(bytes).unwrap_or_default()
}

/// Whether <name> is one an app may save a file under, shown as it is: no
/// dot-file's (~/.bashrc runs at the next login) and no path, no character
/// that turns or hides text, and no run of spaces that pushes its end out of
/// sight ("Invoice.pdf", 200 spaces, ".desktop").
fn plain_name(name: &str) -> bool {
    let unseen = |c: char| {
        (c != ' ' && c.is_whitespace())
            || c.is_control()
            || c == '\u{2800}' // Braille's blank
            || crate::kind::invisible(c)
    };
    !name.is_empty()
        && name.len() <= 255
        && !name.starts_with(['.', ' '])
        && !name.ends_with(['.', ' '])
        && !name.contains('/')
        && !name.contains("   ")
        && !name.chars().any(unseen)
}

/// SaveFiles' names (its `files`), or none when one is no plain_name() or
/// there are more than the window lists.
fn save_files(options: &Value) -> Option<Vec<String>> {
    let given = options.get("files").and_then(Value::as_list).unwrap_or(&[]);
    if given.len() > SAVED {
        return None;
    }
    given
        .iter()
        .map(|file| Some(bytes_text(Some(file))).filter(|name| plain_name(name)))
        .collect()
}

/// <text> as the window is given it: at most `STRING` characters, the last
/// an ellipsis where it was longer.
fn capped(text: &str) -> String {
    if fits(text) {
        return text.to_owned();
    }
    text.chars().take(STRING - 1).chain(['…']).collect()
}

/// Whether <text> is as short as the window takes an id: cut, the answer
/// could not give it back.
fn fits(text: &str) -> bool {
    text.char_indices().nth(STRING).is_none()
}

/// Whether a folder's names are matched against <glob> in no time.
fn cheap(glob: &str) -> bool {
    let wild = |c: &char| matches!(c, '*' | '?');
    glob.chars().count() <= GLOB && glob.chars().filter(wild).count() <= WILDCARDS
}

/// A label without GTK's mnemonic underscores.
pub fn unmnemonic(text: &str) -> String {
    let mut out = String::with_capacity(text.len());
    let mut chars = text.chars().peekable();
    while let Some(c) = chars.next() {
        if c == '_' {
            if chars.peek() == Some(&'_') {
                out.push('_');
                chars.next();
            }
            continue;
        }
        out.push(c);
    }
    out
}

/// A filter, (sa(us)): its name, and its patterns (0 a glob, 1 a MIME type).
fn filter(value: &Value, mime: &dyn Fn() -> Rc<Mime>) -> Option<Filter> {
    let Value::Struct(fields) = value.unvariant() else {
        return None;
    };
    let name = fields.first()?.as_str()?.trim();
    let mut globs: Vec<String> = Vec::new();
    let mut read = HashSet::new();
    for rule in fields.get(1)?.as_list()?.iter().take(RULES) {
        let Value::Struct(rule) = rule else { continue };
        let (Some(kind), Some(pattern)) = (
            rule.first().and_then(Value::as_u64),
            rule.get(1).and_then(Value::as_str),
        ) else {
            continue;
        };
        if !read.insert((kind, pattern)) {
            continue;
        }
        let found = match kind {
            0 => vec![pattern.to_owned()],
            1 => mime().globs_of(pattern),
            _ => continue,
        };
        for glob in found {
            if globs.len() < GLOBS && cheap(&glob) && !globs.contains(&glob) {
                globs.push(glob);
            }
        }
    }
    // A filter nothing is known of shows everything rather than nothing.
    if globs.is_empty() {
        globs.push("*".into());
    }
    let name = match name {
        "" => capped(&globs.join(", ")),
        name => capped(name),
    };
    Some(Filter {
        name,
        globs,
        given: value.unvariant().clone(),
    })
}

fn choices(value: Option<&Value>) -> Vec<Choice> {
    let mut out = Vec::new();
    let given = value.and_then(Value::as_list).unwrap_or(&[]);
    for choice in given.iter().take(LIMIT) {
        let Value::Struct(fields) = choice else {
            continue;
        };
        let text = |i: usize| {
            fields
                .get(i)
                .and_then(Value::as_str)
                .unwrap_or("")
                .to_owned()
        };
        let (id, label, initial) = (text(0), text(1), text(3));
        if id.is_empty() || !fits(&id) || out.iter().any(|c: &Choice| c.id == id) {
            continue;
        }
        let options: Vec<(String, String)> = fields
            .get(2)
            .and_then(Value::as_list)
            .unwrap_or(&[])
            .iter()
            .filter_map(|o| match o {
                Value::Struct(pair) => Some((
                    pair.first()?.as_str()?.to_owned(),
                    capped(pair.get(1)?.as_str()?),
                )),
                _ => None,
            })
            .filter(|(id, _)| !id.is_empty() && fits(id))
            .take(LIMIT)
            .collect();
        let value = if options.is_empty() {
            if initial == "true" { "true" } else { "false" }.to_owned()
        } else if options.iter().any(|(o, _)| *o == initial) {
            initial
        } else {
            options[0].0.clone()
        };
        out.push(Choice {
            id,
            label: capped(&unmnemonic(&label)),
            options,
            value,
        });
    }
    out
}

/// What is remembered between picks.
#[derive(Debug, Default, Clone, PartialEq, Eq)]
pub struct Memory {
    pub hidden: bool,
    /// The last folder of each app, the latest first.
    pub folders: Vec<(String, String)>,
}

impl Memory {
    pub fn read(path: &Path) -> Memory {
        let text = fs::read_to_string(path).unwrap_or_default();
        let mut memory = Memory::default();
        for line in text.lines() {
            if let Some(hidden) = line.strip_prefix("hidden=") {
                memory.hidden = hidden == "1";
            } else if let Some((app, folder)) = line.split_once('\t') {
                memory.folders.push((app.to_owned(), folder.to_owned()));
            }
        }
        memory
    }

    pub fn write(&self, path: &Path) -> io::Result<()> {
        let mut text = format!("hidden={}\n", u8::from(self.hidden));
        for (app, folder) in &self.folders {
            text.push_str(&format!("{app}\t{folder}\n"));
        }
        if let Some(parent) = path.parent() {
            fs::create_dir_all(parent)?;
        }
        write_atomically(path, &text)
    }

    fn folder(&self, app: &str) -> Option<&str> {
        self.folders
            .iter()
            .find(|(a, _)| a == app)
            .map(|(_, f)| f.as_str())
    }

    fn keep(&mut self, app: &str, folder: &str) {
        if app.contains('\t') || app.contains('\n') || folder.contains('\n') {
            return;
        }
        self.folders.retain(|(a, _)| a != app);
        self.folders.insert(0, (app.to_owned(), folder.to_owned()));
        self.folders.truncate(REMEMBERED);
    }
}

/// Where the picker's sidebar goes: home, the user's folders, GTK's
/// bookmarks, the drives mounted, and the whole computer.
pub fn places(home: &Path, config: &Path, mountinfo: &str, user: &str) -> Vec<Place> {
    let mut out: Vec<Place> = Vec::new();
    let mut add = |label: String, path: String, glyph: &'static str| {
        if !out.iter().any(|p| p.path == path) && Path::new(&path).is_dir() {
            out.push(Place { label, path, glyph });
        }
    };
    let home_text = home.to_string_lossy().into_owned();
    add("Home".into(), home_text.clone(), "home");
    let dirs = fs::read_to_string(config.join("user-dirs.dirs")).unwrap_or_default();
    let named: HashMap<String, String> = dirs
        .lines()
        .filter_map(|l| {
            let (key, value) = l.trim().split_once('=')?;
            let key = key.strip_prefix("XDG_")?.strip_suffix("_DIR")?;
            let value = value.trim().trim_matches('"').replace("$HOME", &home_text);
            Some((key.to_owned(), value))
        })
        .collect();
    for (key, label, glyph) in [
        ("DESKTOP", "Desktop", "desktop"),
        ("DOCUMENTS", "Documents", "documents"),
        ("DOWNLOAD", "Downloads", "downloads"),
        ("MUSIC", "Music", "music"),
        ("PICTURES", "Pictures", "pictures"),
        ("VIDEOS", "Videos", "videos"),
    ] {
        let path = named
            .get(key)
            .cloned()
            .unwrap_or_else(|| format!("{home_text}/{label}"));
        if path != home_text {
            add(label.into(), path, glyph);
        }
    }
    let bookmarks = fs::read_to_string(config.join("gtk-3.0/bookmarks")).unwrap_or_default();
    for line in bookmarks.lines() {
        let (uri, label) = line.split_once(' ').unwrap_or((line, ""));
        let Some(path) = uri.strip_prefix("file://").map(unpercent) else {
            continue;
        };
        let label = if label.trim().is_empty() {
            Path::new(&path)
                .file_name()
                .map(|n| n.to_string_lossy().into_owned())
                .unwrap_or_else(|| path.clone())
        } else {
            label.trim().to_owned()
        };
        add(label, path, "bookmark");
    }
    let media = [format!("/run/media/{user}/"), "/media/".to_owned()];
    for line in mountinfo.lines() {
        let Some(point) = line.split(' ').nth(4).map(unoctal) else {
            continue;
        };
        if media
            .iter()
            .any(|m| point.starts_with(m.as_str()) && point.len() > m.len())
        {
            let label = Path::new(&point)
                .file_name()
                .map(|n| n.to_string_lossy().into_owned())
                .unwrap_or_default();
            add(label, point, "drive");
        }
    }
    add("Computer".into(), "/".into(), "computer");
    out
}

/// mountinfo's \040 and the like.
fn unoctal(text: &str) -> String {
    let bytes = text.as_bytes();
    let mut out = Vec::with_capacity(bytes.len());
    let mut i = 0;
    while i < bytes.len() {
        if bytes[i] == b'\\'
            && i + 3 < bytes.len()
            && bytes[i + 1..i + 4]
                .iter()
                .all(|b| (b'0'..=b'7').contains(b))
        {
            out.push(
                (bytes[i + 1] - b'0') * 64 + (bytes[i + 2] - b'0') * 8 + (bytes[i + 3] - b'0'),
            );
            i += 4;
        } else {
            out.push(bytes[i]);
            i += 1;
        }
    }
    String::from_utf8_lossy(&out).into_owned()
}

pub fn unpercent(text: &str) -> String {
    String::from_utf8_lossy(&unpercent_bytes(text)).into_owned()
}

/// <text>'s %XX undone, as the bytes they are, UTF-8 or not.
pub fn unpercent_bytes(text: &str) -> Vec<u8> {
    let bytes = text.as_bytes();
    let mut out = Vec::with_capacity(bytes.len());
    let mut i = 0;
    while i < bytes.len() {
        let hex = |b: u8| (b as char).to_digit(16).map(|d| d as u8);
        if bytes[i] == b'%' && i + 2 < bytes.len() {
            if let (Some(h), Some(l)) = (hex(bytes[i + 1]), hex(bytes[i + 2])) {
                out.push(h * 16 + l);
                i += 3;
                continue;
            }
        }
        out.push(bytes[i]);
        i += 1;
    }
    out
}

/// A path as a file:// URI: every byte but the unreserved ones and "/"
/// percent-encoded.
pub fn uri(path: &str) -> String {
    let mut out = String::from("file://");
    for b in path.bytes() {
        if b.is_ascii_alphanumeric() || b"/-._~".contains(&b) {
            out.push(b as char);
        } else {
            out.push_str(&format!("%{b:02X}"));
        }
    }
    out
}

/// The portal's call, read: what the window is asked.
pub struct Request<'a> {
    pub mode: Mode,
    pub app_id: &'a str,
    pub title: &'a str,
    pub options: &'a Value,
}

pub fn pick(
    request: &Request,
    mime: &dyn Fn() -> Rc<Mime>,
    memory: &Memory,
    places: Vec<Place>,
    app: String,
    bounds: &Bounds,
) -> Pick {
    let o = request.options;
    let flag = |key: &str| o.get(key).and_then(Value::as_bool).unwrap_or(false);
    let words = |key: &str| o.get(key).and_then(Value::as_str).unwrap_or("");
    let mode = match request.mode {
        Mode::Open if flag("directory") => Mode::Folder,
        mode => mode,
    };
    let (mut filters, mut chosen) = (Vec::new(), None);
    if matches!(mode, Mode::Open | Mode::Save) {
        let given = o.get("filters").and_then(Value::as_list).unwrap_or(&[]);
        filters.extend(given.iter().take(LIMIT).filter_map(|f| filter(f, mime)));
        if let Some(current) = o.get("current_filter").and_then(|f| filter(f, mime)) {
            chosen = filters.iter().position(|f| f.name == current.name);
            if filters.is_empty() {
                filters.push(current);
            }
        }
        chosen = chosen.or((!filters.is_empty()).then_some(0));
    }
    // A name that is no plain file's is none: the user types one.
    let plain = |name: &str| {
        let plain = mode == Mode::Save && plain_name(name);
        if plain { name } else { "" }.to_owned()
    };
    let mut name = plain(words("current_name"));
    // The window starts in the folder the app names, or in that of the file
    // it names, where start_folder() takes it; else in the app's last folder,
    // or home.
    let roots: Vec<String> = places
        .iter()
        .filter(|p| p.path != "/")
        .map(|p| p.path.clone())
        .collect();
    let mut folder = start_folder(&bytes_text(o.get("current_folder")), bounds, &roots);
    let mut select = String::new();
    let current = bytes_text(o.get("current_file"));
    if let (Mode::Save, Some((parent, file))) = (mode, current.rsplit_once('/')) {
        let (parent, file) = (start_folder(parent, bounds, &roots), plain(file));
        if let (Some(parent), false) = (&parent, file.is_empty()) {
            select = format!("{}/{file}", parent.trim_end_matches('/'));
        }
        if name.is_empty() {
            name = file;
        }
        folder = folder.or(parent);
    }
    let last = || {
        let real = open_folder(memory.folder(request.app_id)?, bounds)?;
        as_shown(&real, &bounds.home)
    };
    let folder = folder.or_else(last).unwrap_or_else(|| bounds.home.clone());
    // A request with a name refused never gets here (handle()).
    let files = match mode {
        Mode::SaveFiles => save_files(o).unwrap_or_default(),
        _ => Vec::new(),
    };
    Pick {
        mode,
        multiple: matches!(mode, Mode::Open | Mode::Folder) && flag("multiple"),
        title: capped(unmnemonic(request.title).trim()),
        app: capped(&app),
        accept: capped(unmnemonic(words("accept_label")).trim()),
        folder,
        name,
        select,
        files,
        filters,
        filter: chosen,
        choices: choices(o.get("choices")),
        places,
        hidden: memory.hidden,
    }
}

/// <real>, a path with its links followed, as the window is given it: from
/// <home> as home is written where it is in home, else as it is.
fn as_shown(real: &Path, home: &str) -> Option<String> {
    let rest = fs::canonicalize(home)
        .ok()
        .and_then(|real_home| real.strip_prefix(real_home).ok().map(Path::to_path_buf));
    let shown = match rest {
        Some(rest) if rest.as_os_str().is_empty() => PathBuf::from(home),
        Some(rest) => Path::new(home).join(rest),
        None => real.to_path_buf(),
    };
    shown.to_str().map(str::to_owned)
}

/// The real folder of <path>, its links followed, where the window may start
/// at all: in no hidden folder (~/.config/autostart, a project's .git/hooks),
/// where a file saved is read as settings or run, not in the runtime folder,
/// whose notifications name the commands a click runs, nor among the
/// kernel's. The app's last folder, which the user chose, is held to this
/// alone.
fn open_folder(path: &str, bounds: &Bounds) -> Option<PathBuf> {
    if !path.starts_with('/') {
        return None;
    }
    let real = fs::canonicalize(path).ok().filter(|p| p.is_dir())?;
    (bounds.hidden_places(&real).is_empty() && !bounds.in_runtime(&real) && !kernels(&real))
        .then_some(real)
}

/// Whether <path> is the kernel's, no file of anyone's.
fn kernels(path: &Path) -> bool {
    ["/proc", "/sys", "/dev"]
        .iter()
        .any(|k| path.starts_with(k))
}

/// Where the window may start for an app that names <path>: open_folder() of
/// it, in home or under one of <roots> (the sidebar's places).
fn start_folder(path: &str, bounds: &Bounds, roots: &[String]) -> Option<String> {
    let real = open_folder(path, bounds)?;
    let inside = |root: &String| fs::canonicalize(root).is_ok_and(|root| real.starts_with(root));
    (inside(&bounds.home) || roots.iter().any(inside))
        .then(|| as_shown(&real, &bounds.home))
        .flatten()
}

/// SaveFiles' names in <folder>: each of <files>, or "name(1).ext" and on
/// where one is there already, as GTK's portal does.
pub fn save_names(folder: &str, files: &[String], exists: &dyn Fn(&str) -> bool) -> Vec<String> {
    let mut taken: Vec<String> = Vec::new();
    let folder = folder.trim_end_matches('/');
    for file in files {
        let (stem, rest) = match file.find('.') {
            Some(0) | None => (file.as_str(), ""),
            Some(i) => (&file[..i], &file[i..]),
        };
        let mut path = format!("{folder}/{file}");
        let mut n = 1;
        while exists(&path) || taken.contains(&path) {
            path = format!("{folder}/{stem}({n}){rest}");
            n += 1;
        }
        taken.push(path);
    }
    taken
}

/// The places no file is granted from through a link the window did not show.
#[derive(Debug, Clone, Default)]
pub struct Bounds {
    /// The user's home, as the window shows it.
    pub home: String,
    /// $XDG_RUNTIME_DIR: the session's sockets and Nova's runtime files.
    pub runtime: Option<PathBuf>,
}

impl Bounds {
    /// The hidden folders on <path>, each as the path to it, from home on as
    /// `~/…` however home is written. Places, not names: the window's
    /// `~/Downloads/.ssh` is not `~/.ssh`.
    fn hidden_places(&self, path: &Path) -> Vec<PathBuf> {
        let real_home = fs::canonicalize(&self.home).unwrap_or_default();
        let in_home = path
            .strip_prefix(&self.home)
            .or_else(|_| path.strip_prefix(&real_home));
        let (mut at, rest) = match in_home {
            Ok(rest) => (PathBuf::from("~"), rest),
            Err(_) => (PathBuf::new(), path),
        };
        let mut places = Vec::new();
        for part in rest.components() {
            at.push(part);
            if matches!(part, Component::Normal(name) if name.as_encoded_bytes()[0] == b'.') {
                places.push(at.clone());
            }
        }
        places
    }

    /// Home or the runtime folder, as it is written and as it really is.
    fn guarded(&self, runtime_only: bool) -> Vec<PathBuf> {
        let home = (!runtime_only).then(|| PathBuf::from(&self.home));
        let written = home.into_iter().chain(self.runtime.clone());
        written
            .flat_map(|p| [fs::canonicalize(&p).unwrap_or_else(|_| p.clone()), p])
            .collect()
    }

    fn in_runtime(&self, path: &Path) -> bool {
        self.guarded(true).iter().any(|g| path.starts_with(g))
    }

    /// Whether <path> is home or the runtime folder, or a folder above one.
    fn holds_guarded(&self, path: &Path) -> bool {
        self.guarded(false).iter().any(|g| g.starts_with(path))
    }

    /// Whether <real>, what the window's <shown> path really is, is a place
    /// the window did not show: a hidden folder, the runtime folder, all of
    /// home, or the kernel's (/proc/self/environ, which the portal would
    /// read as its own).
    fn unshown(&self, real: &Path, shown: &Path) -> bool {
        let seen = self.hidden_places(shown);
        self.hidden_places(real).iter().any(|p| !seen.contains(p))
            || (self.in_runtime(real) && !self.in_runtime(shown))
            || (self.holds_guarded(real) && !self.holds_guarded(shown))
            || (kernels(real) && !kernels(shown))
    }
}

/// What the window answered with every link followed; for a save of a new
/// file, its folder's real path and its name. None for what is not there, a
/// link to nothing among it.
fn real_path(path: &str, save: bool) -> Option<PathBuf> {
    if !save || Path::new(path).symlink_metadata().is_ok() {
        return fs::canonicalize(path).ok();
    }
    let (folder, name) = path.rsplit_once('/')?;
    let real = fs::canonicalize(format!("{folder}/")).ok()?;
    (!matches!(name, "" | "." | "..")).then(|| real.join(name))
}

/// The portal's results for an answer, and the folder to remember.
pub type Granted = (Vec<(&'static str, Value)>, String);

/// The window's answer as the portal's results, and the folder to remember;
/// or why it is refused: it does not fit what was asked, or a path in it is
/// really where the window did not show: a link the app made where it may
/// write. The window asks the user about a link of theirs into a hidden
/// folder, and then answers with its real path. What is granted is each
/// path's real one.
pub fn results(
    pick: &Pick,
    answer: &Json,
    exists: &dyn Fn(&str) -> bool,
    bounds: &Bounds,
) -> Result<Granted, String> {
    let paths: Vec<String> = answer
        .get("paths")
        .and_then(Json::as_array)
        .ok_or("an answer with no paths")?
        .iter()
        .filter_map(|p| p.as_str().map(str::to_owned))
        .filter(|p| p.starts_with('/') && !p.contains('\0'))
        .collect();
    let fits = match pick.mode {
        Mode::Open | Mode::Folder => !paths.is_empty() && (pick.multiple || paths.len() == 1),
        Mode::Save | Mode::SaveFiles => paths.len() == 1,
    };
    if !fits {
        return Err(format!(
            "{} paths for a {} pick",
            paths.len(),
            pick.mode.word()
        ));
    }
    let mut real = Vec::new();
    for shown in &paths {
        let found = real_path(shown, pick.mode == Mode::Save)
            .ok_or_else(|| format!("{shown:?} is not there"))?;
        if bounds.unshown(&found, Path::new(shown)) {
            return Err(format!(
                "{shown:?} is really {found:?}, a folder the window did not show"
            ));
        }
        real.push(as_shown(&found, &bounds.home).ok_or_else(|| format!("{found:?} is no text"))?);
    }
    let (uris, kept) = match pick.mode {
        Mode::SaveFiles => {
            let names = save_names(&real[0], &pick.files, exists);
            (
                names.iter().map(|p| uri(p)).collect::<Vec<_>>(),
                paths[0].clone(),
            )
        }
        Mode::Folder => (real.iter().map(|p| uri(p)).collect(), paths[0].clone()),
        _ => {
            let folder = Path::new(&paths[0])
                .parent()
                .map(|p| p.to_string_lossy().into_owned())
                .unwrap_or_default();
            (real.iter().map(|p| uri(p)).collect(), folder)
        }
    };
    let mut out = vec![("uris", Value::strings(&uris))];
    let said = answer.get("choices");
    let chosen: Vec<Value> = pick
        .choices
        .iter()
        .map(|c| {
            let given = said
                .and_then(|s| s.get(&c.id))
                .and_then(Json::as_str)
                .unwrap_or("");
            let valid = if c.options.is_empty() {
                given == "true" || given == "false"
            } else {
                c.options.iter().any(|(id, _)| id == given)
            };
            let value = if valid { given } else { c.value.as_str() };
            Value::Struct(vec![Value::str(c.id.clone()), Value::str(value)])
        })
        .collect();
    if !chosen.is_empty() {
        out.push(("choices", Value::Array("(ss)".into(), chosen)));
    }
    if pick.mode != Mode::SaveFiles {
        let index = answer
            .get("filter")
            .and_then(Json::as_f64)
            .filter(|i| *i >= 0.0)
            .map(|i| i as usize);
        if let Some(filter) = index.or(pick.filter).and_then(|i| pick.filters.get(i)) {
            out.push(("current_filter", filter.given.clone()));
        }
    }
    if pick.mode == Mode::Open || pick.mode == Mode::Folder {
        out.push(("writable", Value::Bool(true)));
    }
    Ok((out, kept))
}

// ---- the duty --------------------------------------------------------------------

/// How the window's pick ended, or a background was set.
#[derive(Debug)]
enum Outcome {
    NoShell,
    Cancelled,
    Answer(Json),
    Failed,
    Wallpaper(u32),
}

/// A pick being answered.
struct Pending {
    deferred: Option<Deferred>,
    member: String,
    args: Vec<Value>,
    pick: Pick,
    app_id: String,
    _ends: [Option<Slot>; 2],
    forwarded: bool,
}

/// A background being set.
struct Setting {
    deferred: Deferred,
    request: wallpaper::Request,
    _ends: [Option<Slot>; 2],
}

enum Call {
    Start(u64),
    Close(u64),
    Wallpaper(u64),
}

#[derive(Default)]
struct State {
    pending: HashMap<u64, Pending>,
    settings: HashMap<u64, Setting>,
    /// A background's answer runs, its request closed or not: no other is
    /// taken until it ends.
    setting: bool,
    calls: Vec<Call>,
    count: u64,
}

/// Where the duty finds what it reads.
#[derive(Clone)]
pub struct Setup {
    pub home: PathBuf,
    pub config: PathBuf,
    pub state: PathBuf,
    pub data_dirs: Vec<PathBuf>,
    pub user: String,
    pub patience: Duration,
    /// $XDG_RUNTIME_DIR.
    pub runtime: Option<PathBuf>,
}

impl Setup {
    fn from_env() -> Setup {
        let env = |key: &str| {
            std::env::var_os(key)
                .filter(|v| !v.is_empty())
                .map(PathBuf::from)
        };
        let home = env("HOME").unwrap_or_else(|| PathBuf::from("/"));
        Setup {
            config: env("XDG_CONFIG_HOME").unwrap_or_else(|| home.join(".config")),
            state: env("XDG_STATE_HOME").unwrap_or_else(|| home.join(".local/state")),
            data_dirs: crate::apps::data_dirs(),
            user: std::env::var("USER").unwrap_or_default(),
            home,
            patience: PATIENCE,
            runtime: env("XDG_RUNTIME_DIR"),
        }
    }

    fn memory(&self) -> PathBuf {
        self.state.join("nova/file-picker")
    }

    pub fn bounds(&self) -> Bounds {
        Bounds {
            home: self.home.to_string_lossy().into_owned(),
            runtime: self.runtime.clone(),
        }
    }
}

/// The app's name for the window, or none where only its id is known.
fn shown_name(app_id: &str, data_dirs: &[PathBuf]) -> String {
    match crate::apps::name(app_id, data_dirs) {
        name if name == app_id && name.contains('.') => String::new(),
        name => name,
    }
}

fn mode_of(member: &str) -> Option<Mode> {
    match member {
        "OpenFile" => Some(Mode::Open),
        "SaveFile" => Some(Mode::Save),
        "SaveFiles" => Some(Mode::SaveFiles),
        _ => None,
    }
}

fn reply(deferred: Deferred, code: u32, results: Vec<(&str, Value)>) {
    let _ = deferred.reply(Ok(vec![Value::Uint32(code), Value::options(results)]));
}

/// What ends request <id>: its object's Close, heard only from <caller>, who
/// made the request (xdg-desktop-portal), and the caller leaving the bus, which
/// leaves nobody to answer.
fn endings(
    bus: &Bus,
    state: &Rc<RefCell<State>>,
    handle: &str,
    id: u64,
    caller: Option<&str>,
) -> [Option<Slot>; 2] {
    let weak = Rc::downgrade(state);
    let left = bus.watch_name(caller.unwrap_or_default(), move |owner| {
        if let (None, Some(state)) = (owner, weak.upgrade()) {
            state.borrow_mut().calls.push(Call::Close(id));
        }
    });
    let weak = Rc::downgrade(state);
    let caller = caller.map(str::to_owned);
    let object = bus.export(
        handle,
        vec![Interface::new(REQUEST).method("Close", "", "")],
        move |close: &Message, _: Vec<Value>| {
            if close.sender() != caller.as_deref() {
                return Err(Error::bus(
                    ACCESS_DENIED,
                    "only who made the request closes it",
                ));
            }
            if let Some(state) = weak.upgrade() {
                state.borrow_mut().calls.push(Call::Close(id));
            }
            Ok(vec![])
        },
    );
    [object.ok(), left.ok().map(|(slot, _)| slot)]
}

/// SetWallpaperURI: answered once the picture is set, or refused.
fn set_wallpaper(
    bus: &Bus,
    state: &Rc<RefCell<State>>,
    call: &Message,
    args: Vec<Value>,
) -> Result<Vec<Value>, Error> {
    let Some(request) = wallpaper::read(&args) else {
        return Ok(vec![Value::Uint32(wallpaper::ENDED)]);
    };
    // One at a time.
    if state.borrow().setting || !state.borrow().settings.is_empty() {
        return Ok(vec![Value::Uint32(wallpaper::ENDED)]);
    }
    let handle = args.first().and_then(Value::as_str).unwrap_or("");
    let deferred = call.defer()?;
    let mut s = state.borrow_mut();
    s.count += 1;
    let id = s.count;
    let ends = endings(bus, state, handle, id, call.sender());
    s.settings.insert(
        id,
        Setting {
            deferred,
            request,
            _ends: ends,
        },
    );
    s.calls.push(Call::Wallpaper(id));
    Ok(vec![])
}

fn handle(
    bus: &Bus,
    state: &Rc<RefCell<State>>,
    setup: &Setup,
    call: &Message,
    args: Vec<Value>,
) -> Result<Vec<Value>, Error> {
    if call.member() == Some("SetWallpaperURI") {
        return set_wallpaper(bus, state, call, args);
    }
    let member = call.member().unwrap_or("").to_owned();
    let mode = mode_of(&member).ok_or_else(|| Error::bus(ERROR_INVALID_ARGS, "no such method"))?;
    let handle = args
        .first()
        .and_then(Value::as_str)
        .unwrap_or("")
        .to_owned();
    let app_id = args.get(1).and_then(Value::as_str).unwrap_or("").to_owned();
    let title = args.get(3).and_then(Value::as_str).unwrap_or("").to_owned();
    let empty = Value::options(Vec::<(&str, Value)>::new());
    let options = args.get(4).unwrap_or(&empty);
    let refused = || {
        Ok(vec![
            Value::Uint32(ENDED),
            Value::options(Vec::<(&str, Value)>::new()),
        ])
    };
    if mode == Mode::SaveFiles && save_files(options).is_none() {
        say!(DUTY, "refused {app_id:?}'s SaveFiles: not all plain names");
        return refused();
    }
    if state.borrow().pending.len() >= PICKS {
        say!(DUTY, "refused {app_id:?}'s {member}: {PICKS} are open");
        return refused();
    }
    let request = Request {
        mode,
        app_id: &app_id,
        title: &title,
        options,
    };
    let mime: RefCell<Option<Rc<Mime>>> = RefCell::new(None);
    let load = || {
        mime.borrow_mut()
            .get_or_insert_with(|| Rc::new(Mime::load(&setup.data_dirs)))
            .clone()
    };
    let mountinfo = fs::read_to_string("/proc/self/mountinfo").unwrap_or_default();
    let pick = pick(
        &request,
        &load,
        &Memory::read(&setup.memory()),
        places(&setup.home, &setup.config, &mountinfo, &setup.user),
        shown_name(&app_id, &setup.data_dirs),
        &setup.bounds(),
    );
    let deferred = call.defer()?;
    let mut s = state.borrow_mut();
    s.count += 1;
    let id = s.count;
    let ends = endings(bus, state, &handle, id, call.sender());
    s.pending.insert(
        id,
        Pending {
            deferred: Some(deferred),
            member,
            args,
            pick,
            app_id,
            _ends: ends,
            forwarded: false,
        },
    );
    s.calls.push(Call::Start(id));
    Ok(vec![])
}

/// The picks on the shell's windows, and what ends each: none until its window
/// is there. One taken away is over, and no window comes up for it.
type Streams = Arc<Mutex<HashMap<u64, Option<UnixStream>>>>;

/// One pick on the shell's window, on its own thread.
fn ask(socket: PathBuf, id: u64, line: String, patience: Duration, streams: Streams) -> Outcome {
    let since = Instant::now();
    let stream = loop {
        if !streams.lock().unwrap().contains_key(&id) {
            return Outcome::Failed;
        }
        match UnixStream::connect(&socket) {
            Ok(stream) => break stream,
            Err(_) if since.elapsed() < patience => thread::sleep(Duration::from_millis(100)),
            Err(_) => {
                streams.lock().unwrap().remove(&id);
                return Outcome::NoShell;
            }
        }
    };
    match streams.lock().unwrap().get_mut(&id) {
        Some(slot) => *slot = stream.try_clone().ok(),
        None => return Outcome::Failed,
    }
    let outcome = (|| {
        (&stream).write_all(format!("{line}\n").as_bytes()).ok()?;
        let mut answer = Vec::new();
        BufReader::new(&stream)
            .take(LONGEST)
            .read_until(b'\n', &mut answer)
            .ok()?;
        let doc = std::str::from_utf8(&answer).ok().and_then(json::parse)?;
        match doc.get("type").and_then(Json::as_str) {
            Some("answer") => Some(Outcome::Answer(doc)),
            Some("cancel") => Some(Outcome::Cancelled),
            _ => None,
        }
    })()
    .unwrap_or(Outcome::Failed);
    streams.lock().unwrap().remove(&id);
    let _ = stream.shutdown(Shutdown::Both);
    outcome
}

struct Chooser<'a> {
    ctx: &'a Context,
    bus: &'a Bus,
    setup: Setup,
    state: Rc<RefCell<State>>,
    outcomes: Sender<(u64, Outcome)>,
    waker: Arc<Waker>,
    streams: Streams,
    /// Each background's answer under way, to stop with its request.
    stops: Arc<Mutex<HashMap<u64, Arc<Hold>>>>,
}

impl Chooser<'_> {
    fn take(&self, call: Call) {
        match call {
            Call::Start(id) => self.start(id),
            Call::Close(id) => self.close(id),
            Call::Wallpaper(id) => self.set_wallpaper(id),
        }
    }

    /// A background to set, on a thread of its own: the card may ask first.
    fn set_wallpaper(&self, id: u64) {
        let Some(request) = self
            .state
            .borrow()
            .settings
            .get(&id)
            .map(|s| s.request.clone())
        else {
            return;
        };
        let app = shown_name(&request.app_id, &self.setup.data_dirs);
        let stop = Arc::new(Hold::default());
        self.stops.lock().unwrap().insert(id, stop.clone());
        let (ctx, outcomes, waker, stops) = (
            self.ctx.clone(),
            self.outcomes.clone(),
            self.waker.clone(),
            self.stops.clone(),
        );
        self.state.borrow_mut().setting = true;
        let spawned = thread::Builder::new()
            .name("wallpaper".into())
            .stack_size(256 * 1024)
            .spawn(move || {
                let code = wallpaper::answer(&ctx, &request, &app, &stop);
                stops.lock().unwrap().remove(&id);
                let _ = outcomes.send((id, Outcome::Wallpaper(code)));
                waker.wake();
            });
        if spawned.is_err() {
            self.stops.lock().unwrap().remove(&id);
            self.outcome(id, Outcome::Wallpaper(wallpaper::ENDED));
        }
    }

    fn start(&self, id: u64) {
        let Some(line) = self.state.borrow().pending.get(&id).map(|p| p.pick.line()) else {
            return;
        };
        let socket = self.ctx.runtime.join(SOCKET);
        self.streams.lock().unwrap().insert(id, None);
        let (outcomes, waker, streams, patience) = (
            self.outcomes.clone(),
            self.waker.clone(),
            self.streams.clone(),
            self.setup.patience,
        );
        let spawned = thread::Builder::new()
            .name("file-picker".into())
            .stack_size(256 * 1024)
            .spawn(move || {
                let outcome = ask(socket, id, line, patience, streams);
                let _ = outcomes.send((id, outcome));
                waker.wake();
            });
        if spawned.is_err() {
            self.streams.lock().unwrap().remove(&id);
            self.finish(id, ENDED, Vec::new());
        }
    }

    /// The request's Close: the window or the card goes, and the answer is 2.
    fn close(&self, id: u64) {
        let setting = self.state.borrow_mut().settings.remove(&id);
        if let Some(setting) = setting {
            if let Some(stop) = self.stops.lock().unwrap().remove(&id) {
                stop.end();
            }
            let _ = setting
                .deferred
                .reply(Ok(vec![Value::Uint32(wallpaper::ENDED)]));
            return;
        }
        let Some(pending) = self.state.borrow_mut().pending.remove(&id) else {
            return;
        };
        if let Some(Some(stream)) = self.streams.lock().unwrap().remove(&id) {
            let _ = stream.shutdown(Shutdown::Both);
        }
        if pending.forwarded {
            let handle = pending.args.first().and_then(Value::as_str).unwrap_or("");
            let _ = self.bus.call_no_reply(GTK, handle, REQUEST, "Close", &[]);
        }
        if let Some(deferred) = pending.deferred {
            reply(deferred, ENDED, Vec::new());
        }
    }

    fn finish(&self, id: u64, code: u32, results: Vec<(&str, Value)>) {
        let Some(pending) = self.state.borrow_mut().pending.remove(&id) else {
            return;
        };
        if let Some(deferred) = pending.deferred {
            reply(deferred, code, results);
        }
    }

    fn outcome(&self, id: u64, outcome: Outcome) {
        match outcome {
            Outcome::Wallpaper(code) => {
                self.state.borrow_mut().setting = false;
                let setting = self.state.borrow_mut().settings.remove(&id);
                if let Some(setting) = setting {
                    let _ = setting.deferred.reply(Ok(vec![Value::Uint32(code)]));
                }
            }
            Outcome::NoShell => self.forward(id),
            Outcome::Cancelled => self.finish(id, CANCELLED, Vec::new()),
            Outcome::Failed => self.finish(id, ENDED, Vec::new()),
            Outcome::Answer(doc) => {
                let answered = {
                    let s = self.state.borrow();
                    let Some(pending) = s.pending.get(&id) else {
                        return;
                    };
                    let exists = |p: &str| Path::new(p).symlink_metadata().is_ok();
                    results(&pending.pick, &doc, &exists, &self.setup.bounds())
                        .map(|(r, kept)| (r, kept, pending.app_id.clone()))
                        .map_err(|why| (why, pending.app_id.clone()))
                };
                let (results, kept, app_id) = match answered {
                    Ok(answered) => answered,
                    Err((why, app_id)) => {
                        say!(DUTY, "refused the window's answer to {app_id:?}: {why}");
                        return self.finish(id, ENDED, Vec::new());
                    }
                };
                let mut memory = Memory::read(&self.setup.memory());
                memory.hidden = doc
                    .get("hidden")
                    .map(|h| matches!(h, Json::Bool(true)))
                    .unwrap_or(memory.hidden);
                memory.keep(&app_id, &kept);
                if let Err(e) = memory.write(&self.setup.memory()) {
                    eprintln!("{DUTY}: could not remember the folder: {e}");
                }
                self.finish(id, SUCCESS, results);
            }
        }
    }

    /// No shell: GTK's portal asks, and its answer is the answer.
    fn forward(&self, id: u64) {
        let mut s = self.state.borrow_mut();
        let Some(pending) = s.pending.get_mut(&id) else {
            return;
        };
        pending.forwarded = true;
        let weak = Rc::downgrade(&self.state);
        let sent = self.bus.call_async(
            GTK,
            PATH,
            INTERFACE,
            &pending.member,
            &pending.args,
            // A window waits for its user as long as it takes.
            Some(Duration::from_micros(u64::MAX)),
            move |answer| {
                let Some(state) = weak.upgrade() else { return };
                let Some(pending) = state.borrow_mut().pending.remove(&id) else {
                    return;
                };
                if let Some(deferred) = pending.deferred {
                    match answer {
                        Ok(values) => {
                            let _ = deferred.reply(Ok(values));
                        }
                        Err(_) => reply(deferred, ENDED, Vec::new()),
                    }
                }
            },
        );
        if sent.is_err() {
            drop(s);
            self.finish(id, ENDED, Vec::new());
        }
    }
}

pub fn serve(bus: &Bus, ctx: &Context, setup: Setup) -> Result<(), String> {
    let waker = Arc::new(Waker::new().map_err(|e| format!("cannot make a waker: {e}"))?);
    let (outcomes, ended) = mpsc::channel();
    let state: Rc<RefCell<State>> = Rc::default();
    let inhibitor = Inhibitor::new(ctx, setup.data_dirs.clone());
    let inhibitor = Rc::new(RefCell::new(inhibitor));
    let (handler_state, handler_bus, handler_setup) = (state.clone(), bus.clone(), setup.clone());
    let handler_inhibitor = inhibitor.clone();
    let _object = bus
        .export(
            PATH,
            vec![
                Interface::new(INTERFACE)
                    .method("OpenFile", "osssa{sv}", "ua{sv}")
                    .method("SaveFile", "osssa{sv}", "ua{sv}")
                    .method("SaveFiles", "osssa{sv}", "ua{sv}"),
                Interface::new(wallpaper::INTERFACE).method("SetWallpaperURI", "osssa{sv}", "u"),
                inhibit::interface(),
            ],
            move |call: &Message, args: Vec<Value>| {
                if call.interface() == Some(inhibit::INTERFACE) {
                    return handler_inhibitor
                        .borrow_mut()
                        .call(&handler_bus, call, args);
                }
                handle(&handler_bus, &handler_state, &handler_setup, call, args)
            },
        )
        .map_err(|e| format!("cannot put the desktop portal on the bus: {e}"))?;
    bus.request_name(NAME, NAME_QUEUE)
        .map_err(|e| format!("cannot ask for {NAME}: {e}"))?;
    let chooser = Chooser {
        ctx,
        bus,
        setup,
        state: state.clone(),
        outcomes,
        waker: waker.clone(),
        streams: Arc::default(),
        stops: Arc::default(),
    };
    loop {
        let mut fds = [bus.poll_fd(), PollFd::new(waker.fd(), POLLIN)];
        if let Err(e) = poll(&mut fds, bus.timeout()) {
            return Err(format!("could not wait: {e}"));
        }
        if let Err(e) = bus.dispatch() {
            return Err(format!("the session bus went: {e}"));
        }
        inhibitor.borrow_mut().settle(bus);
        let calls = std::mem::take(&mut state.borrow_mut().calls);
        for call in calls {
            chooser.take(call);
        }
        if fds[1].ready() {
            waker.drain();
            while let Ok((id, outcome)) = ended.try_recv() {
                chooser.outcome(id, outcome);
            }
        }
    }
}

/// The picture files the background takes, for `--images`.
const PICTURES: [&str; 6] = ["*.jpg", "*.jpeg", "*.png", "*.webp", "*.gif", "*.svg"];

/// nova-file-picker's words, read: the options as the portal would send them.
pub fn cli_options(args: &[String]) -> Result<(String, Value), String> {
    let mut title = String::new();
    let mut options: Vec<(&str, Value)> = Vec::new();
    let mut args = args.iter();
    while let Some(arg) = args.next() {
        let mut value = || {
            args.next()
                .cloned()
                .ok_or_else(|| format!("{arg} needs a value"))
        };
        match arg.as_str() {
            "--title" => title = value()?,
            "--accept" => options.push(("accept_label", Value::str(value()?))),
            "--folder" => {
                let mut bytes: Vec<Value> = value()?.bytes().map(Value::Byte).collect();
                bytes.push(Value::Byte(0));
                options.push(("current_folder", Value::Array("y".into(), bytes)));
            }
            "--multiple" => options.push(("multiple", Value::Bool(true))),
            "--directory" => options.push(("directory", Value::Bool(true))),
            "--images" => {
                let rules = PICTURES
                    .iter()
                    .map(|glob| Value::Struct(vec![Value::Uint32(0), Value::str(*glob)]))
                    .collect();
                let pictures = Value::Struct(vec![
                    Value::str("Pictures"),
                    Value::Array("(us)".into(), rules),
                ]);
                options.push(("filters", Value::Array("(sa(us))".into(), vec![pictures])));
            }
            other => return Err(format!("unknown option {other}")),
        }
    }
    Ok((title, Value::options(options)))
}

/// nova-file-picker: this window for Nova's own programs (Settings' Add
/// Pictures…). Prints the paths chosen, a line each; ends 1 when cancelled,
/// 2 when there was no window to ask on.
///
///   nova-file-picker [--title <t>] [--accept <label>]
///                    [--folder <dir> | --pictures] [--multiple] [--images | --directory]
pub fn main() -> i32 {
    let mut args: Vec<String> = std::env::args().skip(1).collect();
    let setup = Setup::from_env();
    let mountinfo = fs::read_to_string("/proc/self/mountinfo").unwrap_or_default();
    let places = places(&setup.home, &setup.config, &mountinfo, &setup.user);
    if let Some(at) = args.iter().position(|a| a == "--pictures") {
        let pictures = places.iter().find(|p| p.glyph == "pictures");
        let folder = pictures.map(|p| ["--folder".to_owned(), p.path.clone()]);
        args.splice(at..=at, folder.into_iter().flatten());
    }
    let (title, options) = match cli_options(&args) {
        Ok(read) => read,
        Err(e) => {
            eprintln!("nova-file-picker: {e}");
            eprintln!("Usage: nova-file-picker [--title <t>] [--accept <label>] [--folder <dir> | --pictures] [--multiple] [--images | --directory]");
            return 2;
        }
    };
    let ctx = match Context::from_env() {
        Ok(ctx) => ctx,
        Err(e) => {
            eprintln!("nova-file-picker: {e}");
            return 2;
        }
    };
    let request = Request {
        mode: Mode::Open,
        app_id: "nova",
        title: &title,
        options: &options,
    };
    let memory = Memory::read(&setup.memory());
    let mime = || Rc::new(Mime::load(&setup.data_dirs));
    let pick = pick(
        &request,
        &mime,
        &memory,
        places,
        String::new(),
        &setup.bounds(),
    );
    let outcome = ask(
        ctx.runtime.join(SOCKET),
        0,
        pick.line(),
        setup.patience,
        Arc::new(Mutex::new(HashMap::from([(0, None)]))),
    );
    match outcome {
        Outcome::Answer(doc) => {
            let exists = |p: &str| Path::new(p).symlink_metadata().is_ok();
            let (results, _) = match results(&pick, &doc, &exists, &setup.bounds()) {
                Ok(answered) => answered,
                Err(why) => {
                    eprintln!("nova-file-picker: {why}");
                    return 2;
                }
            };
            let uris = results
                .iter()
                .find(|(key, _)| *key == "uris")
                .and_then(|(_, uris)| uris.as_list().map(<[Value]>::to_vec))
                .unwrap_or_default();
            let mut out = io::stdout().lock();
            // A line each: a name with a line break in it cannot be told
            // apart, and is left out.
            for uri in uris.iter().filter_map(Value::as_str) {
                if let Some(path) = uri.strip_prefix("file://").map(unpercent) {
                    if !path.contains('\n') {
                        let _ = writeln!(out, "{path}");
                    }
                }
            }
            0
        }
        Outcome::Cancelled => 1,
        _ => 2,
    }
}

pub fn run(ctx: &Context) -> Result<(), String> {
    let bus = Bus::user().map_err(|e| e.to_string())?;
    serve(&bus, ctx, Setup::from_env())
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::testing::{calls, context, stub, wait_until};
    use nova_sd::testing::{scratch, PrivateBus};
    use std::os::unix::fs::symlink;
    use std::os::unix::net::UnixListener;

    fn rule(kind: u32, pattern: &str) -> Value {
        Value::Struct(vec![Value::Uint32(kind), Value::str(pattern)])
    }

    fn filter_value(name: &str, rules: Vec<Value>) -> Value {
        Value::Struct(vec![Value::str(name), Value::Array("(us)".into(), rules)])
    }

    fn filters_value(filters: Vec<Value>) -> Value {
        Value::Array("(sa(us))".into(), filters)
    }

    /// A choice, (ssa(ss)s).
    fn choice_value(id: &str, label: &str, options: &[(&str, &str)], value: &str) -> Value {
        let options = options
            .iter()
            .map(|(id, label)| Value::Struct(vec![Value::str(*id), Value::str(*label)]))
            .collect();
        Value::Struct(vec![
            Value::str(id),
            Value::str(label),
            Value::Array("(ss)".into(), options),
            Value::str(value),
        ])
    }

    fn choices_value(choices: Vec<Value>) -> Value {
        Value::Array("(ssa(ss)s)".into(), choices)
    }

    fn path_bytes(path: &str) -> Value {
        let bytes = path.bytes().chain([0]).map(Value::Byte).collect();
        Value::Array("y".into(), bytes)
    }

    fn files_value(names: &[&str]) -> Value {
        Value::Array("ay".into(), names.iter().map(|n| path_bytes(n)).collect())
    }

    fn mime_dir(dir: &Path) -> PathBuf {
        let data = dir.join("data");
        fs::create_dir_all(data.join("mime")).unwrap();
        for (file, text) in [
            (
                "globs2",
                "# generated\n50:text/x-python:*.py\n50:text/rust:*.rs\n50:text/plain:*.txt\n\
                 50:image/png:*.png\n50:image/jpeg:*.jpg\n50:image/jpeg:*.jpeg\n\
                 50:application/pdf:*.pdf\n50:application/x-shellscript:*.sh\n",
            ),
            ("aliases", "application/x-pdf application/pdf\n"),
            (
                "subclasses",
                "text/x-python text/plain\napplication/x-shellscript text/plain\n",
            ),
        ] {
            fs::write(data.join("mime").join(file), text).unwrap();
        }
        data
    }

    fn setup(dir: &Path) -> Setup {
        let home = dir.join("home");
        fs::create_dir_all(home.join("Pictures")).unwrap();
        fs::create_dir_all(dir.join("run")).unwrap();
        Setup {
            config: home.join(".config"),
            state: home.join(".local/state"),
            data_dirs: vec![mime_dir(dir)],
            user: "ann".into(),
            home,
            patience: Duration::from_millis(200),
            runtime: Some(dir.join("run")),
        }
    }

    /// What the window is asked for an app's call of <mode>.
    fn picked(setup: &Setup, mode: Mode, options: Vec<(&str, Value)>) -> Pick {
        remembering(setup, mode, options, &Memory::default(), Vec::new())
    }

    fn remembering(
        setup: &Setup,
        mode: Mode,
        options: Vec<(&str, Value)>,
        memory: &Memory,
        places: Vec<Place>,
    ) -> Pick {
        let request = Request {
            mode,
            app_id: "app",
            title: "_Title",
            options: &Value::options(options),
        };
        let mime = || Rc::new(Mime::load(&setup.data_dirs));
        let app = "App".into();
        pick(&request, &mime, memory, places, app, &setup.bounds())
    }

    /// A name the window shows as something else than it is would be picked
    /// for what it seems: both ends refuse the same characters.
    #[test]
    fn the_shell_has_the_same_characters_that_show_as_nothing() {
        let model = include_str!("../../../shell/plugins/file-picker/FilePickerModel.js");
        let (_, table) = model.split_once("var INVISIBLE = [\n").unwrap();
        let (table, _) = table.split_once("\n]").unwrap();
        let ours: Vec<String> = crate::kind::INVISIBLE
            .iter()
            .map(|(from, to)| format!("[0x{from:04X}, 0x{to:04X}]"))
            .collect();
        let shells: Vec<&str> = table
            .lines()
            .map(|line| line.trim().trim_end_matches(','))
            .collect();
        assert_eq!(shells, ours);
    }

    #[test]
    fn mime_types_are_their_globs_with_aliases_and_subtypes() {
        let dir = scratch("fc-mime");
        let mime = Mime::load(&[mime_dir(&dir)]);
        let text = mime.globs_of("text/plain");
        assert_eq!(text[0], "*.txt", "the type's own first");
        for glob in ["*.py", "*.rs", "*.sh"] {
            assert!(text.contains(&glob.to_owned()), "{glob}");
        }
        assert_eq!(mime.globs_of("image/*"), ["*.jpg", "*.jpeg", "*.png"]);
        assert_eq!(mime.globs_of("application/x-pdf"), ["*.pdf"]);
        assert_eq!(mime.globs_of("application/octet-stream"), ["*"]);
        assert!(mime.globs_of("audio/flac").is_empty());
    }

    #[test]
    fn a_pick_says_what_the_app_asked() {
        let dir = scratch("fc-pick");
        let setup = setup(&dir);
        let images = || filter_value("Images", vec![rule(1, "image/*"), rule(0, "*.gif")]);
        let p = picked(
            &setup,
            Mode::Open,
            vec![
                ("multiple", Value::Bool(true)),
                ("accept_label", Value::str("_Import")),
                (
                    "filters",
                    filters_value(vec![
                        filter_value("", vec![rule(0, "*.md")]),
                        images(),
                        filter_value("Sound", vec![rule(1, "audio/flac")]),
                    ]),
                ),
                ("current_filter", images()),
                (
                    "choices",
                    choices_value(vec![
                        choice_value(
                            "encoding",
                            "_Encoding",
                            &[("utf8", "UTF-8"), ("latin1", "Western")],
                            "nonsense",
                        ),
                        choice_value("bom", "Byte order mark", &[], "true"),
                        choice_value("bom", "Twice", &[], ""),
                    ]),
                ),
            ],
        );
        let line = json::parse(&p.line()).unwrap();
        let word = |key: &str| line.get(key).and_then(Json::as_str).unwrap();
        assert_eq!(
            [word("mode"), word("title"), word("app"), word("accept")],
            ["open", "Title", "App", "Import"]
        );
        assert_eq!(line.get("filter").and_then(Json::as_f64), Some(1.0));
        let filters: Vec<String> = p
            .filters
            .iter()
            .map(|f| format!("{}: {}", f.name, f.globs.join(" ")))
            .collect();
        // Nothing is known of a sound here: everything.
        assert_eq!(
            filters,
            ["*.md: *.md", "Images: *.jpg *.jpeg *.png *.gif", "Sound: *"]
        );
        let choices: Vec<(&str, &str)> = p
            .choices
            .iter()
            .map(|c| (c.label.as_str(), c.value.as_str()))
            .collect();
        assert_eq!(choices, [("Encoding", "utf8"), ("Byte order mark", "true")]);

        let folder = picked(
            &setup,
            Mode::Open,
            vec![
                ("directory", Value::Bool(true)),
                ("filters", filters_value(vec![images()])),
            ],
        );
        assert_eq!((folder.mode, folder.filters.len()), (Mode::Folder, 0));

        // Saving over a file the app names: its folder, its name, chosen.
        let cat = setup.home.join("Pictures/cat.png");
        let cat = cat.to_str().unwrap();
        let save = picked(&setup, Mode::Save, vec![("current_file", path_bytes(cat))]);
        assert_eq!((save.name.as_str(), save.select.as_str()), ("cat.png", cat));
        assert_eq!(save.folder, cat.trim_end_matches("/cat.png"));
    }

    /// One Enter in the window says yes to the name an app suggests, and
    /// SaveFiles' names are saved with none asked about by itself.
    #[test]
    fn an_app_saves_under_plain_names_alone() {
        let dir = scratch("fc-names");
        let setup = setup(&dir);
        let long = "x".repeat(256);
        let pushed = format!("Invoice.pdf{}.desktop", " ".repeat(200));
        for bad in [
            "",
            ".vimrc",
            "..",
            "../.bashrc",
            "a/b",
            "a\nb",
            "trail.txt ",
            " lead.txt",
            "dots.",
            "invoice\u{202E}fdp.desktop",
            "a\u{200B}b.txt",
            "a\u{A0}b",
            "a\u{2800}b",
            &pushed,
            &long,
        ] {
            let p = picked(&setup, Mode::Save, vec![("current_name", Value::str(bad))]);
            assert_eq!(p.name, "", "{bad:?}");
            let files = Value::options(vec![("files", files_value(&["notes.txt", bad]))]);
            assert!(save_files(&files).is_none(), "{bad:?}");
        }
        for good in ["Invoice 7 (ü).tar.gz", "日本.txt", "a  b"] {
            let p = picked(&setup, Mode::Save, vec![("current_name", Value::str(good))]);
            assert_eq!(p.name, good);
        }
        let names = |n| Value::options(vec![("files", files_value(&vec!["a"; n]))]);
        assert_eq!(save_files(&names(SAVED)).unwrap().len(), SAVED);
        assert!(save_files(&names(SAVED + 1)).is_none());
    }

    /// A title of 32 MiB held the shell up for 14 s.
    #[test]
    fn an_apps_words_reach_the_window_short() {
        let dir = scratch("fc-short");
        let setup = setup(&dir);
        let big = "W".repeat(1 << 20);
        let many: Vec<Value> = (0..2000).map(|i| rule(0, &format!("*.x{i}"))).collect();
        let p = picked(
            &setup,
            Mode::Open,
            vec![
                ("accept_label", Value::str(big.as_str())),
                (
                    "filters",
                    filters_value(vec![
                        filter_value(&big, vec![rule(0, "*.txt"), rule(0, &big)]),
                        filter_value("Slow", vec![rule(0, "*a*a*a*b"), rule(0, "*.so.?*")]),
                        filter_value("Many", many),
                    ]),
                ),
                (
                    "choices",
                    choices_value(vec![
                        choice_value(&big, "Dropped", &[], "true"),
                        choice_value("kept", &big, &[(&big, "a"), ("b", &big)], "b"),
                    ]),
                ),
            ],
        );
        assert!(p.accept.chars().count() == STRING && p.accept.ends_with('…'));
        assert_eq!(p.filters[0].globs, ["*.txt"]);
        assert_eq!(p.filters[1].globs, ["*.so.?*"]);
        assert_eq!(p.filters[2].globs.len(), RULES);
        assert_eq!((p.choices.len(), p.choices[0].options.len()), (1, 1));
        assert!(p.line().len() < 64 << 10);
    }

    #[test]
    fn places_are_home_the_users_folders_bookmarks_and_drives() {
        let dir = scratch("fc-places");
        let home = dir.join("home");
        for folder in ["Desktop", "Docs", "Downloads", "Projects", "My Stuff"] {
            fs::create_dir_all(home.join(folder)).unwrap();
        }
        let config = home.join(".config");
        fs::create_dir_all(config.join("gtk-3.0")).unwrap();
        fs::write(
            config.join("user-dirs.dirs"),
            "XDG_DOCUMENTS_DIR=\"$HOME/Docs\"\nXDG_MUSIC_DIR=\"$HOME\"\n",
        )
        .unwrap();
        let h = home.display();
        fs::write(
            config.join("gtk-3.0/bookmarks"),
            format!("file://{h}/Projects Work\nfile://{h}/My%20Stuff\nfile://{h}/Downloads Again\nsftp://x/ Server\n"),
        )
        .unwrap();
        let found = places(
            &home,
            &config,
            "36 35 98:0 / / rw - ext4 /dev/root rw\n",
            "ann",
        );
        let found: Vec<(&str, &str)> = found.iter().map(|p| (p.label.as_str(), p.glyph)).collect();
        assert_eq!(
            found,
            [
                ("Home", "home"),
                ("Desktop", "desktop"),
                ("Documents", "documents"),
                ("Downloads", "downloads"),
                ("Work", "bookmark"),
                ("My Stuff", "bookmark"),
                ("Computer", "computer"),
            ]
        );
        assert_eq!(unoctal("/run/media/a/ONE\\040B"), "/run/media/a/ONE B");
        assert_eq!(unpercent("/a%20b%zz%"), "/a b%zz%");
    }

    #[test]
    fn uris_and_save_names_are_the_portals() {
        assert_eq!(
            uri("/home/a/My File #1 ü.txt"),
            "file:///home/a/My%20File%20%231%20%C3%BC.txt"
        );
        let taken = ["/f/a.txt", "/f/a(1).txt", "/f/notes.tar.gz"];
        let files = ["a.txt", "b", "notes.tar.gz", "b"].map(str::to_owned);
        assert_eq!(
            save_names("/f", &files, &|p| taken.contains(&p)),
            ["/f/a(2).txt", "/f/b", "/f/notes(1).tar.gz", "/f/b(1)"]
        );
        assert_eq!(save_names("/", &files[1..2], &|_| false), ["/b"]);
    }

    #[test]
    fn memory_is_kept_between_picks() {
        let dir = scratch("fc-memory");
        let path = dir.join("state/nova/file-picker");
        let mut memory = Memory {
            hidden: true,
            folders: Vec::new(),
        };
        for n in 0..REMEMBERED + 10 {
            memory.keep(&format!("app{n}"), &format!("/f{n}"));
        }
        memory.keep("bad\tid", "/x");
        memory.write(&path).unwrap();
        let read = Memory::read(&path);
        assert!(read.hidden);
        assert_eq!(read.folders.len(), REMEMBERED);
        assert_eq!(read.folder("app10"), Some("/f10"));
        assert_eq!(read.folder("app9"), None);
    }

    /// An app names the folder the window starts in, and a name ready for
    /// one Enter: it starts among the user's own files alone.
    #[test]
    fn the_window_starts_only_among_the_users_own_files() {
        let dir = scratch("fc-start");
        let setup = setup(&dir);
        let home = setup.home.to_str().unwrap().to_owned();
        let (stick, commands) = (dir.join("media/STICK"), dir.join("run/nova/notifications"));
        for folder in [
            setup.home.join("Documents"),
            setup.home.join(".config/autostart"),
            setup.home.join("code/.git/hooks"),
            stick.join("Photos"),
            commands.clone(),
            dir.join("elsewhere"),
        ] {
            fs::create_dir_all(folder).unwrap();
        }
        symlink(&commands, setup.home.join("Startup")).unwrap();
        symlink(setup.home.join("Documents"), setup.home.join("Papers")).unwrap();
        let places = || {
            let place = |path: &Path, glyph| Place {
                label: "P".into(),
                path: path.to_str().unwrap().into(),
                glyph,
            };
            vec![place(&stick, "drive"), place(Path::new("/"), "computer")]
        };
        let start = |folder: &Path, memory: &Memory| {
            let options = vec![("current_folder", path_bytes(folder.to_str().unwrap()))];
            remembering(&setup, Mode::Save, options, memory, places()).folder
        };
        let none = Memory::default();
        let mut memory = Memory::default();
        memory.keep("app", &format!("{home}/Documents"));
        for refused in [
            setup.home.join(".config/autostart"),
            setup.home.join("Documents/../.config/autostart"),
            setup.home.join("code/.git/hooks"),
            setup.home.join("Startup"),
            setup.home.join("gone"),
            commands.clone(),
            dir.join("elsewhere"),
            "/proc/self".into(),
            "/".into(),
        ] {
            assert_eq!(start(&refused, &none), home, "{refused:?}");
            // The app's last folder, which the user chose, before home.
            let last = start(&refused, &memory);
            assert_eq!(last, format!("{home}/Documents"), "{refused:?}");
        }
        // The real folder, with no link nor ".." left for the window to read
        // another way.
        for (named, real) in [
            (setup.home.clone(), home.clone()),
            (setup.home.join("Papers"), format!("{home}/Documents")),
            (
                setup.home.join("Papers/../Pictures"),
                format!("{home}/Pictures"),
            ),
            (
                stick.join("Photos"),
                stick.join("Photos").to_str().unwrap().into(),
            ),
        ] {
            assert_eq!(start(&named, &none), real, "{named:?}");
        }
        memory.keep("app", commands.to_str().unwrap());
        assert_eq!(start(Path::new("/"), &memory), home);
        // A file the app names there: its name alone.
        let invoice = format!("{home}/.config/autostart/Invoice.desktop");
        let p = picked(
            &setup,
            Mode::Save,
            vec![("current_file", path_bytes(&invoice))],
        );
        assert_eq!(
            [p.folder, p.name, p.select],
            [home, "Invoice.desktop".into(), String::new()]
        );
    }

    /// An answer's paths, granted or refused.
    fn granted(setup: &Setup, p: &Pick, path: &str) -> Option<Value> {
        let answer = format!(r#"{{"type":"answer","paths":[{}]}}"#, quote(path));
        let answer = json::parse(&answer).unwrap();
        let granted = results(p, &answer, &|_| false, &setup.bounds());
        granted.ok().map(|(r, _)| r[0].1.clone())
    }

    /// An app can put a link where it may write, in place of its own folder
    /// once the window started there: an answer through one is refused where
    /// it leads to a place the window did not show.
    #[test]
    fn an_answer_goes_through_no_link_into_a_folder_the_window_did_not_show() {
        let dir = scratch("fc-swap");
        let setup = setup(&dir);
        let home = setup.home.to_str().unwrap().to_owned();
        let at = |rest: &str| format!("{home}/{rest}");
        let hooks = dir.join("projects/nova/.git/hooks");
        let commands = dir.join("run/nova/notifications");
        for folder in [".config/autostart", ".ssh", "Downloads"] {
            fs::create_dir_all(at(folder)).unwrap();
        }
        for folder in [&hooks, &commands] {
            fs::create_dir_all(folder).unwrap();
        }
        fs::write(at(".ssh/id"), "key").unwrap();
        let open = picked(&setup, Mode::Open, vec![]);
        let save = picked(&setup, Mode::Save, vec![]);
        let folder = picked(&setup, Mode::Open, vec![("directory", Value::Bool(true))]);
        let files = picked(
            &setup,
            Mode::SaveFiles,
            vec![("files", files_value(&["a.txt"]))],
        );
        let link = at("Downloads/Invoices");
        for target in [
            hooks.clone(),
            commands,
            setup.home.join(".config/autostart"),
            // All of home, or more.
            setup.home.clone(),
            dir.to_path_buf(),
            "/".into(),
            "/proc/self".into(),
        ] {
            let _ = fs::remove_file(&link);
            symlink(&target, &link).unwrap();
            for p in [&folder, &files] {
                assert_eq!(granted(&setup, p, &link), None, "{target:?}");
            }
        }
        // A hidden folder is known by its place, not its name.
        symlink(at(".ssh"), at("Downloads/.ssh")).unwrap();
        assert_eq!(granted(&setup, &open, &at("Downloads/.ssh/id")), None);
        // A link to a file there, and one to nothing that a save would make.
        symlink(at(".ssh/id"), at("Downloads/a.pdf")).unwrap();
        symlink(at(".config/autostart/x.desktop"), at("Downloads/b")).unwrap();
        for (p, file) in [(&open, "a.pdf"), (&save, "a.pdf"), (&save, "b")] {
            let file = format!("{home}/Downloads/{file}");
            assert_eq!(granted(&setup, p, &file), None, "{file}");
        }
        // What the window showed is granted, hidden or not, and a link to a
        // folder no one guards as what it really is.
        let projects = dir.join("projects");
        symlink(&projects, at("Projects")).unwrap();
        let real = projects.join("a.txt").to_str().unwrap().to_owned();
        for (p, shown, real) in [
            (&open, at(".ssh/id"), at(".ssh/id")),
            (&save, at(".config/autostart/x"), at(".config/autostart/x")),
            (&save, at("Projects/a.txt"), real),
            (&folder, home.clone(), home.clone()),
            (&folder, "/".into(), "/".into()),
            (&files, at("Downloads"), at("Downloads/a.txt")),
        ] {
            let uris = Value::strings(&[uri(&real)]);
            assert_eq!(granted(&setup, p, &shown), Some(uris), "{shown}");
        }
    }

    #[test]
    fn the_answer_is_checked_against_the_pick() {
        let dir = scratch("fc-results");
        let setup = setup(&dir);
        let all = || filter_value("All", vec![rule(0, "*")]);
        let p = picked(
            &setup,
            Mode::Open,
            vec![
                (
                    "filters",
                    filters_value(vec![filter_value("Text", vec![rule(0, "*.txt")]), all()]),
                ),
                (
                    "choices",
                    choices_value(vec![choice_value("bom", "BOM", &[], "false")]),
                ),
            ],
        );
        let file = setup.home.join("Pictures/a b.txt");
        fs::write(&file, "a").unwrap();
        let file = quote(file.to_str().unwrap());
        let answer = |paths: &str, rest: &str| {
            let answer = format!(r#"{{"type":"answer","paths":[{paths}]{rest}}}"#);
            let answer = json::parse(&answer).unwrap();
            results(&p, &answer, &|_| false, &setup.bounds())
        };
        let bom = |value: &str| {
            let pair = Value::Struct(vec![Value::str("bom"), Value::str(value)]);
            ("choices", Value::Array("(ss)".into(), vec![pair]))
        };
        let (r, kept) = answer(&file, r#","filter":1,"choices":{"bom":"true"}"#).unwrap();
        assert_eq!(Path::new(&kept), setup.home.join("Pictures"));
        assert_eq!(r[1], bom("true"));
        assert_eq!(r[2], ("current_filter", all()));
        assert_eq!(r[3], ("writable", Value::Bool(true)));
        let (r, _) = answer(&file, r#","choices":{"bom":"maybe"}"#).unwrap();
        assert_eq!(r[1], bom("false"));
        // Two where one was asked for, none, no whole path, nothing there.
        for bad in [
            format!("{file},{file}").as_str(),
            "",
            r#""a.txt""#,
            r#""/nowhere/a.txt""#,
        ] {
            assert!(answer(bad, "").is_err(), "{bad}");
        }
    }

    #[test]
    fn nova_file_picker_asks_as_the_portal_would() {
        let words = |words: &[&str]| words.iter().map(|w| w.to_string()).collect::<Vec<_>>();
        let (title, options) = cli_options(&words(&[
            "--title",
            "Add pictures",
            "--accept",
            "Add",
            "--folder",
            "/home/ann/Pictures",
            "--multiple",
            "--images",
        ]))
        .unwrap();
        assert_eq!(title, "Add pictures");
        assert_eq!(
            bytes_text(options.get("current_folder")),
            "/home/ann/Pictures"
        );
        let mime = || Rc::new(Mime::default());
        let pictures = options.get("filters").and_then(Value::as_list).unwrap();
        let pictures = filter(&pictures[0], &mime).unwrap();
        assert!(pictures.globs.contains(&"*.png".to_owned()));
        assert!(cli_options(&words(&["--nope"])).is_err());
        assert!(cli_options(&words(&["--title"])).is_err());
    }

    // ---- on a bus ----

    /// The shell's window: each pick heard, answered with the next answer
    /// (none: held open, its closing reported).
    struct Shell {
        heard: mpsc::Receiver<String>,
        closed: mpsc::Receiver<()>,
    }

    fn shell(runtime: &Path, answers: Vec<Option<String>>) -> Shell {
        fs::create_dir_all(runtime).unwrap();
        let listener = UnixListener::bind(runtime.join(SOCKET)).unwrap();
        let (tx, heard) = mpsc::channel();
        let (closed_tx, closed) = mpsc::channel();
        thread::spawn(move || {
            for (stream, answer) in listener.incoming().zip(answers) {
                let stream = stream.unwrap();
                let mut line = String::new();
                BufReader::new(&stream).read_line(&mut line).unwrap();
                tx.send(line).unwrap();
                match answer {
                    Some(answer) => writeln!(&stream, "{answer}").unwrap(),
                    None => {
                        let _ = (&stream).read_to_end(&mut Vec::new());
                        closed_tx.send(()).unwrap();
                    }
                }
            }
        });
        Shell { heard, closed }
    }

    /// The duty on a bus, and an app on it.
    fn start(dir: &Path) -> Option<(PrivateBus, Bus, Context, Setup)> {
        let bus = PrivateBus::start()?;
        let (ctx, setup) = (context(dir), setup(dir));
        let (address, duty_ctx, duty_setup) = (bus.address.clone(), ctx.clone(), setup.clone());
        thread::spawn(move || {
            let bus = Bus::connect(&address).unwrap();
            let _ = serve(&bus, &duty_ctx, duty_setup);
        });
        let app = Bus::connect(&bus.address).unwrap();
        wait_until("the portal", || app.name_owner(NAME).unwrap().is_some());
        Some((bus, app, ctx, setup))
    }

    fn handle_of(n: usize) -> String {
        format!("/org/freedesktop/portal/desktop/request/1_1/h{n}")
    }

    fn args(n: usize, options: Vec<(&str, Value)>) -> Vec<Value> {
        vec![
            Value::path(handle_of(n)),
            Value::str(""),
            Value::str(""),
            Value::str("Open a File"),
            Value::options(options),
        ]
    }

    type Answer = Rc<RefCell<Option<Vec<Value>>>>;

    /// Calls <member> without waiting, and gives what its answer comes to.
    fn call_later(bus: &Bus, interface: &str, member: &str, args: &[Value]) -> Answer {
        let answer = Answer::default();
        let put = answer.clone();
        let patience = Some(Duration::from_secs(10));
        bus.call_async(NAME, PATH, interface, member, args, patience, move |a| {
            *put.borrow_mut() = Some(a.unwrap());
        })
        .unwrap();
        bus.flush().unwrap();
        answer
    }

    fn wait_for(bus: &Bus, answer: &Answer) -> Vec<Value> {
        let until = Instant::now() + Duration::from_secs(5);
        while answer.borrow().is_none() {
            assert!(Instant::now() < until, "no answer");
            bus.wait(Some(Duration::from_millis(20))).unwrap();
            bus.dispatch().unwrap();
        }
        answer.borrow_mut().take().unwrap()
    }

    #[test]
    fn an_app_opens_a_file_on_the_window_or_cancels() {
        let dir = scratch("fc-bus-open");
        let Some((_bus, app, ctx, setup)) = start(&dir) else {
            return;
        };
        let notes = setup.home.join("notes.txt");
        fs::write(&notes, "n").unwrap();
        let notes = notes.to_str().unwrap();
        let answer = |paths: &str| {
            Some(format!(
                r#"{{"type":"answer","paths":[{paths}],"hidden":true}}"#
            ))
        };
        let answers = vec![
            answer(&quote(notes)),
            Some(r#"{"type":"cancel"}"#.into()),
            answer(r#""/a","/b""#),
        ];
        let shell = shell(&ctx.runtime, answers);
        let call = |member: &str| {
            app.call(NAME, PATH, INTERFACE, member, &args(1, vec![]))
                .unwrap()
        };
        let opened = call("OpenFile");
        assert_eq!(opened[0], Value::Uint32(SUCCESS));
        assert_eq!(opened[1].get("uris"), Some(&Value::strings(&[uri(notes)])));
        let heard = shell.heard.recv().unwrap();
        assert!(heard.contains(r#""title":"Open a File""#), "{heard}");
        let memory = Memory::read(&setup.memory());
        assert!(memory.hidden);
        assert_eq!(memory.folder(""), setup.home.to_str());

        assert_eq!(call("SaveFile")[0], Value::Uint32(CANCELLED));
        assert!(shell.heard.recv().unwrap().contains(r#""mode":"save""#));
        // An answer that does not fit what was asked is none.
        assert_eq!(call("OpenFile")[0], Value::Uint32(ENDED));
    }

    #[test]
    fn a_folder_full_of_files_is_opened_at_once() {
        let dir = scratch("fc-bus-many");
        let Some((_bus, app, ctx, setup)) = start(&dir) else {
            return;
        };
        let scan = setup.home.join("scan ".repeat(40));
        fs::write(&scan, "s").unwrap();
        let paths = vec![quote(scan.to_str().unwrap()); 25_000].join(",");
        let answer = format!(r#"{{"type":"answer","paths":[{paths}]}}"#);
        let _shell = shell(&ctx.runtime, vec![Some(answer)]);
        let args = args(1, vec![("multiple", Value::Bool(true))]);
        let opened = app.call(NAME, PATH, INTERFACE, "OpenFile", &args).unwrap();
        assert_eq!(opened[0], Value::Uint32(SUCCESS));
        let uris = opened[1].get("uris").and_then(Value::as_list).unwrap();
        assert_eq!(uris.len(), 25_000);
    }

    #[test]
    fn save_files_grants_only_the_names_the_window_lists() {
        let dir = scratch("fc-bus-save-files");
        let Some((_bus, app, ctx, setup)) = start(&dir) else {
            return;
        };
        let into = setup.home.join("Pictures").to_str().unwrap().to_owned();
        let answer = format!(r#"{{"type":"answer","paths":[{}]}}"#, quote(&into));
        let shell = shell(&ctx.runtime, vec![Some(answer)]);
        let save = |names: &[&str]| {
            let args = args(1, vec![("files", files_value(names))]);
            app.call(NAME, PATH, INTERFACE, "SaveFiles", &args).unwrap()
        };
        // A dot-file among them: refused, with no window to say so.
        assert_eq!(save(&["a.txt", ".vimrc"])[0], Value::Uint32(ENDED));
        let saved = save(&["a.txt", "b.txt"]);
        assert_eq!(saved[0], Value::Uint32(SUCCESS));
        let granted = ["a.txt", "b.txt"].map(|n| uri(&format!("{into}/{n}")));
        assert_eq!(saved[1].get("uris"), Some(&Value::strings(&granted)));
        let heard = shell.heard.recv().unwrap();
        assert!(heard.contains(r#""files":["a.txt","b.txt"]"#), "{heard}");
    }

    #[test]
    fn closing_a_request_takes_its_window_away_and_makes_room_for_one() {
        let dir = scratch("fc-bus-close");
        let Some((bus, app, ctx, _)) = start(&dir) else {
            return;
        };
        let shell = shell(&ctx.runtime, vec![None; PICKS + 1]);
        let open = |n: usize| call_later(&app, INTERFACE, "OpenFile", &args(n, vec![]));
        let waiting: Vec<Answer> = (0..PICKS).map(open).collect();
        shell.heard.recv_timeout(Duration::from_secs(5)).unwrap();
        // One more than the most is refused.
        assert_eq!(wait_for(&app, &open(PICKS))[0], Value::Uint32(ENDED));
        assert!(waiting.iter().all(|w| w.borrow().is_none()));
        // Only who made the request (xdg-desktop-portal) closes it.
        let close = |bus: &Bus| bus.call(NAME, &handle_of(0), REQUEST, "Close", &[]);
        assert!(close(&Bus::connect(&bus.address).unwrap()).is_err());
        close(&app).unwrap();
        assert_eq!(wait_for(&app, &waiting[0])[0], Value::Uint32(ENDED));
        shell.closed.recv_timeout(Duration::from_secs(5)).unwrap();
        assert!(close(&app).is_err(), "the request went with it");
        let later = open(PICKS);
        shell.heard.recv_timeout(Duration::from_secs(5)).unwrap();
        assert!(later.borrow().is_none());
    }

    #[test]
    fn a_request_over_before_its_window_is_up_or_whose_portal_left_has_none() {
        let dir = scratch("fc-bus-gone");
        let Some((bus, app, ctx, _)) = start(&dir) else {
            return;
        };
        // The shell does not listen yet, and the app closes its request.
        let early = call_later(&app, INTERFACE, "OpenFile", &args(0, vec![]));
        wait_until("the request", || {
            app.call(NAME, &handle_of(0), REQUEST, "Close", &[]).is_ok()
        });
        let shell = shell(&ctx.runtime, vec![None, None]);
        assert_eq!(wait_for(&app, &early)[0], Value::Uint32(ENDED));
        assert!(shell
            .heard
            .recv_timeout(Duration::from_millis(500))
            .is_err());
        // The portal crashes with a window up: nobody is left to answer.
        let portal = Bus::connect(&bus.address).unwrap();
        let _answer = call_later(&portal, INTERFACE, "OpenFile", &args(1, vec![]));
        shell.heard.recv_timeout(Duration::from_secs(5)).unwrap();
        drop(portal);
        shell.closed.recv_timeout(Duration::from_secs(5)).unwrap();
    }

    #[test]
    fn with_no_shell_gtks_portal_asks() {
        let dir = scratch("fc-bus-gtk");
        let Some((bus, app, _, _)) = start(&dir) else {
            return;
        };
        let address = bus.address.clone();
        thread::spawn(move || {
            let gtk = Bus::connect(&address).unwrap();
            let portal = Interface::new(INTERFACE).method("OpenFile", "osssa{sv}", "ua{sv}");
            let _slot = gtk
                .export(PATH, vec![portal], |_: &Message, args: Vec<Value>| {
                    Ok(vec![
                        Value::Uint32(0),
                        Value::options(vec![("uris", args[3].clone())]),
                    ])
                })
                .unwrap();
            assert!(gtk.request_name(GTK, 0).unwrap());
            while gtk.wait(None).and_then(|()| gtk.dispatch()).is_ok() {}
        });
        wait_until("GTK's portal", || app.name_owner(GTK).unwrap().is_some());
        let answer = app
            .call(NAME, PATH, INTERFACE, "OpenFile", &args(1, vec![]))
            .unwrap();
        assert_eq!(answer[0], Value::Uint32(0));
        assert_eq!(answer[1].get("uris"), Some(&Value::str("Open a File")));
    }

    #[test]
    fn set_as_background_is_answered_on_the_same_object() {
        let dir = scratch("fc-bus-wallpaper");
        let Some((_bus, app, ctx, setup)) = start(&dir) else {
            return;
        };
        stub(&dir, "nova-theme", "exit 0");
        let sea = setup.home.join("Sea at dusk.jpg");
        fs::write(&sea, b"\xff\xd8\xff\xe0\0\x10JFIF\0").unwrap();
        let sea = uri(sea.to_str().unwrap());
        let words = |n: usize, uri: &str, set_on: &str| {
            let mut words = args(n, vec![("set-on", Value::str(set_on))]);
            words[1] = Value::str("org.gnome.Nautilus");
            words[3] = Value::str(uri);
            words
        };
        let set = |n: usize, uri: &str, set_on: &str| {
            let words = words(n, uri, set_on);
            let set = app.call(NAME, PATH, wallpaper::INTERFACE, "SetWallpaperURI", &words);
            set.unwrap()[0].clone()
        };
        let card = crate::prompt::fake::Card::listen(&ctx.runtime, &[Some("{}"), None]);
        assert_eq!(set(1, &sea, "background"), Value::Uint32(0));
        let once = ["nova-theme bg add --set --no-symlinks --stdin"];
        assert_eq!(calls(&dir), once);
        // The lock screen shows the background: none of its own to set.
        assert_eq!(set(1, &sea, "lockscreen"), Value::Uint32(2));
        assert_eq!(
            set(1, "https://example.com/sea.jpg", "both"),
            Value::Uint32(2)
        );

        // One request at a time; its Close takes the card away.
        let asked = words(2, &sea, "background");
        let answer = call_later(&app, wallpaper::INTERFACE, "SetWallpaperURI", &asked);
        wait_until("the card asks", || card.lines().len() == 3);
        assert_eq!(set(3, &sea, "both"), Value::Uint32(2));
        app.call(NAME, &handle_of(2), REQUEST, "Close", &[])
            .unwrap();
        assert_eq!(wait_for(&app, &answer), vec![Value::Uint32(2)]);
        wait_until("the card ended", || card.ended() == [0, 1]);
        assert_eq!(calls(&dir), once);
    }
}
