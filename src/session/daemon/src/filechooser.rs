//! The file picker apps get when they ask the desktop portal for a file to
//! open or a place to save: xdg-desktop-portal's FileChooser, served as
//! org.freedesktop.impl.portal.desktop.nova (nova.portal, and FileChooser=nova
//! in Nova's hyprland-portals.conf), shown by the shell's file-picker plugin.
//!
//! The portal calls OpenFile, SaveFile or SaveFiles with the request's
//! handle, the app's id, its window, a title and options; the answer is the
//! method's own: 0 and the files' file:// URIs, 1 for a cancel, 2 for
//! anything else. While it is asked, the request is an object at its handle
//! whose Close ends it (the app went, or gave up): the window goes, and the
//! answer is 2. Only xdg-desktop-portal, which made the request, is heard
//! closing it.
//!
//! The shell listens on $XDG_RUNTIME_DIR/nova/file-picker.sock, a connection
//! a pick: the duty sends one line ({"type":"pick", the mode, the title, the
//! folder to start in, the filters as globs, the choices, the places}) and
//! reads one back ({"type":"answer","paths":[...],...} or {"type":"cancel"});
//! closing the connection takes the window away. A MIME type in a filter is
//! turned into its globs here, from the shared MIME database, as GTK matches
//! it: with its aliases and its subtypes (text/plain is every text file).
//! Each app's last folder and the hidden files' switch are remembered.
//!
//! SaveFiles grants each name the app gives in the folder chosen, so the
//! window lists every one, and nothing else is granted: a request with more
//! than `SAVED` names, the most it lists, or with a name that is no plain
//! file's (a dot-file's such as .vimrc, one with a "/"), is refused (2)
//! before any window, where one Enter would have given the app the user's
//! settings, and the code they run.
//!
//! The window starts only where the user's own files are (start_folder()):
//! the real folder of the one an app names, its links followed, when that is
//! in home or a place of the sidebar's (a folder of the user's, a bookmark, a
//! removable drive) and has no hidden part (~/.config/autostart, a project's
//! .git/hooks). Anywhere else ($XDG_RUNTIME_DIR, where the notifications keep
//! the commands a click runs; /etc; /proc) the default does: the app's last
//! folder, wherever the user chose it, but for a hidden folder, the runtime
//! folder, /proc, /sys and /dev; or home. The window says a save's whole
//! path.
//!
//! An app's words reach the window at most `STRING` characters long (the
//! title, the button's, a filter's or a choice's name, capped()), and an id
//! or a glob longer, which could not be given back as it was, not at all: a
//! 32 MiB title held the shell up for 14 s.
//!
//! Without a shell to ask on, the request goes on to GTK's portal, whose
//! window asks instead.
//!
//! The same object answers the portal's Wallpaper, apps' "Set as
//! Background" (wallpaper.rs), and its Inhibit, what apps hold off
//! (inhibit.rs): one bus name, one connection.

use std::cell::RefCell;
use std::collections::{BTreeMap, BTreeSet, HashMap, HashSet};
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

use nova_sd::poll::{poll, sooner, PollFd, POLLIN};
use nova_sd::{
    Bus, Deferred, Error, Interface, Message, Slot, Value, ERROR_INVALID_ARGS, NAME_QUEUE,
};

use crate::common::{write_atomically, Context, Waker};
use crate::inhibit::{self, Inhibitor};
use crate::say;
use crate::wallpaper;
use nova_sd::json::{self, quote, Json};

pub const DUTY: &str = "file-chooser";

const NAME: &str = "org.freedesktop.impl.portal.desktop.nova";
const PATH: &str = "/org/freedesktop/portal/desktop";
const INTERFACE: &str = "org.freedesktop.impl.portal.FileChooser";
const REQUEST: &str = "org.freedesktop.impl.portal.Request";
const ACCESS_DENIED: &str = "org.freedesktop.DBus.Error.AccessDenied";
/// GTK's portal, which asks when the shell cannot.
const GTK: &str = "org.freedesktop.impl.portal.desktop.gtk";
pub const SOCKET: &str = "file-picker.sock";

/// The longest answer the shell may give: many files chosen at once.
const LONGEST: u64 = 4 << 20;
/// How long the shell is waited for while it starts.
const PATIENCE: Duration = Duration::from_secs(3);
/// The apps whose last folder is remembered.
const REMEMBERED: usize = 50;
/// The most characters of an app's words the window is given (capped()):
/// a title, a button's words, a filter's or a choice's name. A 32 MiB title
/// held the shell up for 14 s. An id longer, which the answer must give
/// back as it was, is dropped with what it names; so is a glob.
pub const STRING: usize = 256;
/// The most globs the window is given, every filter's together, and one
/// filter's: the first ones a filter has, the globs of the MIME type it
/// names before those of its subtypes (text/plain's *.txt before the 450
/// others of every text type). The shell holds a pick to the same
/// (FilePickerModel.js); a cut is logged.
pub const GLOBS: usize = 4096;
pub const GLOBS_PER_FILTER: usize = 512;
/// The most wildcards (* and ?) a glob may have, and the most characters;
/// and of its "*", at most one may come before its last character. The
/// window's list matches every glob against every file's name, on the
/// shell's thread a few milliseconds at a time (FolderList.qml); each "*"
/// with more after it can multiply what a match costs on a long name. 64
/// globs of "*?" twenty times held the whole shell for 33 s on 40 files
/// (R153); 512 globs like "*a*a*abbb", within 3 wildcards, held it 22 s on
/// 4 files named to suit them (recheck165), in Qt's list of then. The shared MIME database's
/// globs have at most 19 characters, no "?", and one "*" but for
/// "*.so.[0-9]*", whose second is its last. The shell holds an app's globs
/// to the same (FilePickerModel.js's plainGlob).
pub const GLOB_WILDCARDS: usize = 3;
pub const GLOB_LENGTH: usize = 32;
/// The most globs one filter keeps that the window cannot look up
/// (`looked_up`), the first ones: each is matched along every file's name,
/// and 512 like "a*<29 letters>*", within the rules above, cost the shell
/// 56 ms on each name of 255 characters, which held it 1.8 s at a time
/// (recheck193). The shared MIME database has one ("*.so.[0-9]*"). The
/// shell holds an app's globs to the same (FilePickerModel.js's
/// SLOW_GLOBS_PER_FILTER); a cut is logged.
pub const SLOW_GLOBS_PER_FILTER: usize = 8;
/// The most rules (a glob or a MIME type each) read of one filter, and of
/// every filter together: 50 000 rules of text/plain held the portal, and
/// every app's call to it, for 27 s.
const RULES: usize = 256;
const ALL_RULES: usize = 1024;
/// The longest path the window is given: the system's own limit.
const PATH_MAX: usize = 4096;
/// The most names SaveFiles saves at once: as many as the window lists
/// (FilePickerModel.js's LIMIT), so that none is granted unseen.
pub const SAVED: usize = 64;
/// The most picks one app has open at once, and all apps together: each is
/// a thread here, the app's request kept whole, and a connection the shell
/// holds in its queue. One more is refused (2).
const PICKS_PER_APP: usize = 4;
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
    /// What of the app's filters was cut, for the journal: rules past
    /// `RULES` or `ALL_RULES`, globs past `GLOBS_PER_FILTER` or `GLOBS`.
    pub cut: Vec<String>,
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

/// The shared MIME database's globs, aliases and subtypes, and what is
/// found from them once, so that a type's globs are found from the type
/// down rather than by asking every type whether it is one (0.5 ms each,
/// against a thousand types).
#[derive(Debug, Default)]
pub struct Mime {
    globs: BTreeMap<String, Vec<String>>,
    aliases: HashMap<String, String>,
    parents: HashMap<String, Vec<String>>,
    /// Each type's direct subtypes, by their real names.
    children: HashMap<String, Vec<String>>,
    /// Every type known, by the part before its "/".
    majors: HashMap<String, Vec<String>>,
    /// The globs of each type, by its real name.
    own: HashMap<String, Vec<String>>,
}

impl Mime {
    /// From each <dir>/mime of the data folders.
    pub fn load(data_dirs: &[PathBuf]) -> Mime {
        let mut mime = Mime::default();
        for dir in data_dirs.iter().map(|d| d.join("mime")) {
            let read = |name: &str| fs::read_to_string(dir.join(name)).unwrap_or_default();
            for line in read("globs2").lines().filter(|l| !l.starts_with('#')) {
                // weight:type:glob[:flags]
                let mut parts = line.splitn(4, ':');
                if let (Some(_), Some(kind), Some(glob)) =
                    (parts.next(), parts.next(), parts.next())
                {
                    let globs = mime.globs.entry(kind.to_owned()).or_default();
                    if !globs.iter().any(|g| g == glob) {
                        globs.push(glob.to_owned());
                    }
                }
            }
            for line in read("aliases").lines() {
                if let Some((alias, kind)) = line.split_once(' ') {
                    mime.aliases.insert(alias.to_owned(), kind.to_owned());
                }
            }
            for line in read("subclasses").lines() {
                if let Some((kind, parent)) = line.split_once(' ') {
                    mime.parents
                        .entry(kind.to_owned())
                        .or_default()
                        .push(parent.to_owned());
                }
            }
        }
        mime.index();
        mime
    }

    fn canonical<'a>(&'a self, kind: &'a str) -> &'a str {
        self.aliases.get(kind).map_or(kind, String::as_str)
    }

    /// The subtypes, the types by their major part and each type's globs,
    /// by the types' real names (an alias is its type).
    fn index(&mut self) {
        let mut kinds = BTreeSet::new();
        let mut children: HashMap<String, Vec<String>> = HashMap::new();
        for (kind, globs) in &self.globs {
            let kind = self.canonical(kind).to_owned();
            let own: &mut Vec<String> = self.own.entry(kind.clone()).or_default();
            for glob in globs {
                if !own.contains(glob) {
                    own.push(glob.clone());
                }
            }
            kinds.insert(kind);
        }
        for (kind, parents) in &self.parents {
            // A type's parents are looked up by its real name only.
            if self.canonical(kind) != kind {
                continue;
            }
            kinds.insert(kind.clone());
            for parent in parents {
                let parent = self.canonical(parent).to_owned();
                kinds.insert(parent.clone());
                children.entry(parent).or_default().push(kind.clone());
            }
        }
        for kind in kinds {
            let major = kind.split('/').next().unwrap_or_default().to_owned();
            self.majors.entry(major).or_default().push(kind);
        }
        self.children = children;
    }

    /// The globs of <wanted> and its subtypes, as GTK matches it: with its
    /// aliases and every type under it, "image/*" every image type, and
    /// text/plain every text type, as the spec says; <wanted>'s own first.
    #[cfg(test)]
    pub fn globs_of(&self, wanted: &str) -> Vec<String> {
        self.globs_past(wanted, &mut HashSet::new())
    }

    /// As globs_of(), but for the types in <seen>, whose globs a filter has
    /// already, and so those under them too; adds the types it finds to
    /// <seen>. A filter's rules together find each type once, however many
    /// name it or a type above it.
    fn globs_past(&self, wanted: &str, seen: &mut HashSet<String>) -> Vec<String> {
        if wanted == "*" || wanted == "*/*" || wanted == "application/octet-stream" {
            return vec!["*".into()];
        }
        let wanted = self.canonical(wanted);
        let major = |m: &str| self.majors.get(m).map_or(&[][..], Vec::as_slice);
        let mut todo: Vec<&str> = match wanted.strip_suffix("/*") {
            Some(m) => major(m).iter().map(String::as_str).collect(),
            None if wanted == "text/plain" => major("text")
                .iter()
                .map(String::as_str)
                .chain([wanted])
                .collect(),
            None => vec![wanted],
        };
        let mut found = BTreeSet::new();
        while let Some(kind) = todo.pop() {
            if !seen.contains(kind) {
                seen.insert(kind.to_owned());
                found.insert(kind);
                if let Some(children) = self.children.get(kind) {
                    todo.extend(children.iter().map(String::as_str));
                }
            }
        }
        let mut out: Vec<String> = Vec::new();
        let mut listed = HashSet::new();
        let own = found.take(wanted);
        for glob in own
            .into_iter()
            .chain(found)
            .filter_map(|k| self.own.get(k))
            .flatten()
        {
            if listed.insert(glob) {
                out.push(glob.clone());
            }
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

/// Why <name> is no name a save goes under, or none for a plain file's
/// name: a dot-file's is refused (the settings Nova and other programs keep
/// in home, such as ~/.bashrc, run at the next login), as is one with a "/"
/// (a path, not a name), an empty one, one too long for a file, or one with
/// a control code, a line break or a space other than the space, or a
/// character shown as nothing (common.rs's invisible(): a mark that turns
/// the text, a space of no width), which the window could not show as it
/// is; so is one with a run of three spaces or more, which can push its
/// end out of sight ("Invoice.pdf", 200 spaces, ".desktop"), one that
/// begins or ends with a space or ends with a dot, and one Windows keeps
/// for a device (CON, nul.txt), which a FAT drive refuses. SaveFiles' names are held to it, and so
/// is the name SaveFile suggests (current_name, current_file's), or none is.
fn name_problem(name: &str) -> Option<&'static str> {
    let as_seen = spaced(name);
    if name.is_empty() {
        Some("an empty name")
    } else if name.starts_with('.') {
        Some("a dot-file's name")
    } else if name.contains('/') {
        Some("a name with a /")
    } else if name.len() > 255 {
        Some("a name longer than a file's")
    } else if name.chars().any(char::is_control) {
        Some("a name with a control code")
    } else if name.chars().any(|c| c.is_whitespace() && c != ' ') {
        Some("a name with a line break or a space other than the space")
    } else if name.chars().any(crate::kind::invisible) {
        Some("a name with a mark that turns or hides text")
    } else if as_seen.contains("   ") {
        Some("a name with a run of spaces")
    } else if as_seen.starts_with(' ') || as_seen.ends_with(' ') || name.ends_with('.') {
        Some("a name that begins or ends with a space, or ends with a dot")
    } else if windows_device(name) {
        Some("a name Windows keeps for a device")
    } else {
        None
    }
}

/// <name> with Braille's blank (U+2800), which shows as a space, as one:
/// so that a run of them is a run of spaces (recheck165: "Invoice.pdf", 78
/// of them, ".desktop").
fn spaced(name: &str) -> String {
    name.chars()
        .map(|c| if c == '\u{2800}' { ' ' } else { c })
        .collect()
}

/// Whether <name>, up to its first dot and but for the spaces before it
/// (Windows reads "con .txt" as CON), is one Windows keeps for a device, in
/// any case: CON, PRN, AUX, NUL, CONIN$, CONOUT$, and COM and LPT each with
/// a digit or a superscript 1, 2 or 3 (COM0, COM¹).
fn windows_device(name: &str) -> bool {
    let stem = name
        .split('.')
        .next()
        .unwrap_or_default()
        .trim_end_matches(' ')
        .to_ascii_uppercase();
    let numbered = |port: &str| {
        stem.strip_prefix(port).is_some_and(|n| {
            let mut n = n.chars();
            matches!(
                (n.next(), n.next()),
                (Some('0'..='9' | '¹' | '²' | '³'), None)
            )
        })
    };
    matches!(
        stem.as_str(),
        "CON" | "PRN" | "AUX" | "NUL" | "CONIN$" | "CONOUT$"
    ) || numbered("COM")
        || numbered("LPT")
}

/// SaveFiles' names (its `files`), each a plain file's name, or why the
/// request is refused: more than `SAVED`, the most the window lists, or a
/// name `name_problem` refuses. None given is none saved.
pub fn save_files(options: &Value) -> Result<Vec<String>, String> {
    let given = options.get("files").and_then(Value::as_list).unwrap_or(&[]);
    if given.len() > SAVED {
        return Err(format!(
            "{} names, more than the {SAVED} the window lists",
            given.len()
        ));
    }
    given
        .iter()
        .map(|file| {
            let name = bytes_text(Some(file));
            match name_problem(&name) {
                Some(problem) => {
                    let shown: String = name.chars().take(40).collect();
                    Err(format!("{problem}, {shown:?}"))
                }
                None => Ok(name),
            }
        })
        .collect()
}

/// <text> as the window is given it: at most `STRING` characters, the last
/// an ellipsis where it was longer.
pub fn capped(text: &str) -> String {
    match text.char_indices().nth(STRING) {
        None => text.to_owned(),
        Some(_) => {
            let mut out: String = text.chars().take(STRING - 1).collect();
            out.push('…');
            out
        }
    }
}

/// Whether <text> is as short as the window takes an id: longer, it would
/// be cut, and the answer could not give it back.
fn fits(text: &str) -> bool {
    text.char_indices().nth(STRING).is_none()
}

/// Whether <glob> is one the window is given: not empty, no "/" in it, at
/// most `GLOB_LENGTH` characters and `GLOB_WILDCARDS` wildcards, and at most
/// one "*" before its last character.
pub fn plain_glob(glob: &str) -> bool {
    let chars: Vec<char> = glob.chars().collect();
    let inner_stars = chars
        .iter()
        .take(chars.len().saturating_sub(1))
        .filter(|&&c| c == '*')
        .count();
    !chars.is_empty()
        && !glob.contains('/')
        && chars.len() <= GLOB_LENGTH
        && chars.iter().filter(|c| matches!(c, '*' | '?')).count() <= GLOB_WILDCARDS
        && inner_stars <= 1
}

/// Whether the window looks <glob> up rather than matching it along each
/// name (FilePickerModel.js's lookedUp): "*", a name, or a "*" and an end,
/// or a start and a "*", with no "?".
pub fn looked_up(glob: &str) -> bool {
    let stars = glob.matches('*').count();
    !glob.contains('?')
        && (stars == 0 || (stars == 1 && (glob.starts_with('*') || glob.ends_with('*'))))
}

/// A label without GTK's mnemonic underscores.
fn unmnemonic(text: &str) -> String {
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

/// A filter, (sa(us)): its name, and its patterns (0 a glob, 1 a MIME
/// type), at most `RULES` of them and <budget> (what is left of
/// `ALL_RULES`) read, a pattern given twice read once, and at most
/// `GLOBS_PER_FILTER` globs kept, each a plain_glob(), at most
/// `SLOW_GLOBS_PER_FILTER` of them not looked_up(). None once the budget
/// is spent. What is cut is said in <cut>.
fn filter(
    value: &Value,
    mime: &dyn Fn() -> Rc<Mime>,
    budget: &mut usize,
    cut: &mut Vec<String>,
) -> Option<Filter> {
    let Value::Struct(fields) = value.unvariant() else {
        return None;
    };
    let name = fields.first()?.as_str()?.to_owned();
    let rules = fields.get(1)?.as_list()?;
    // The filter as the journal names it: its name's first 40 characters.
    let said: String = name.chars().take(40).collect();
    if *budget == 0 {
        cut.push(format!("{said:?} not read, past {ALL_RULES} rules in all"));
        return None;
    }
    if rules.len() > RULES {
        cut.push(format!(
            "{said:?} read to its first {RULES} rules of {}",
            rules.len()
        ));
    }
    let mut globs = Vec::new();
    let mut kept = HashSet::new();
    let mut read = HashSet::new();
    let mut types = HashSet::new();
    let mut db: Option<Rc<Mime>> = None;
    let mut full = false;
    let mut slow = 0;
    let mut slow_cut = false;
    for rule in rules.iter().take(RULES) {
        if *budget == 0 {
            cut.push(format!("{said:?} cut short, past {ALL_RULES} rules in all"));
            break;
        }
        *budget -= 1;
        let Value::Struct(rule) = rule else { continue };
        let (Some(kind), Some(pattern)) = (
            rule.first().and_then(Value::as_u64),
            rule.get(1).and_then(Value::as_str),
        ) else {
            continue;
        };
        // A pattern too long to be given back is none; one read already
        // adds nothing.
        if !fits(pattern) || !read.insert((kind, pattern)) {
            continue;
        }
        let found = match kind {
            0 => vec![pattern.to_owned()],
            1 => db.get_or_insert_with(mime).globs_past(pattern, &mut types),
            _ => continue,
        };
        for glob in found {
            if plain_glob(&glob) && !kept.contains(&glob) {
                if !looked_up(&glob) {
                    if slow >= SLOW_GLOBS_PER_FILTER {
                        slow_cut = true;
                        continue;
                    }
                    slow += 1;
                }
                if globs.len() >= GLOBS_PER_FILTER {
                    full = true;
                    break;
                }
                kept.insert(glob.clone());
                globs.push(glob);
            }
        }
    }
    if full {
        cut.push(format!(
            "{said:?} kept to its first {GLOBS_PER_FILTER} globs"
        ));
    }
    if slow_cut {
        cut.push(format!(
            "{said:?} kept to its first {SLOW_GLOBS_PER_FILTER} globs that cannot be looked up"
        ));
    }
    // A filter nothing is known of shows everything rather than nothing.
    if globs.is_empty() {
        globs.push("*".into());
    }
    let name = if name.trim().is_empty() {
        globs.join(", ")
    } else {
        name
    };
    Some(Filter {
        name: capped(&name),
        globs,
        given: value.unvariant().clone(),
    })
}

fn choices(value: Option<&Value>) -> Vec<Choice> {
    let mut out = Vec::new();
    for choice in value
        .and_then(Value::as_list)
        .unwrap_or(&[])
        .iter()
        .take(64)
    {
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
            .take(64)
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
    let home = bounds.home.as_str();
    let o = request.options;
    let flag = |key: &str| o.get(key).and_then(Value::as_bool).unwrap_or(false);
    let mut mode = request.mode;
    if mode == Mode::Open && flag("directory") {
        mode = Mode::Folder;
    }
    let mut budget = ALL_RULES;
    let mut cut = Vec::new();
    let given = o.get("filters").and_then(Value::as_list).unwrap_or(&[]);
    if given.len() > 64 {
        cut.push(format!("read to the first 64 filters of {}", given.len()));
    }
    let mut filters: Vec<Filter> = given
        .iter()
        .take(64)
        .filter_map(|f| filter(f, mime, &mut budget, &mut cut))
        .collect();
    if mode == Mode::Folder || mode == Mode::SaveFiles {
        filters.clear();
    }
    let mut budget = RULES;
    let current = o
        .get("current_filter")
        .and_then(|f| filter(f, mime, &mut budget, &mut cut));
    let mut chosen = None;
    if let Some(current) = current.filter(|_| mode == Mode::Open || mode == Mode::Save) {
        chosen = filters.iter().position(|f| f.name == current.name);
        if chosen.is_none() && filters.is_empty() {
            filters.push(current);
            chosen = Some(0);
        }
    }
    if chosen.is_none() && !filters.is_empty() {
        chosen = Some(0);
    }
    // At most GLOBS globs in all: the filters past them are not shown.
    let mut globs = 0;
    let shown = filters
        .iter()
        .take_while(|f| {
            globs += f.globs.len();
            globs <= GLOBS
        })
        .count();
    if shown < filters.len() {
        cut.push(format!(
            "{} filters of {} not shown, past {GLOBS} globs in all",
            filters.len() - shown,
            filters.len()
        ));
    }
    filters.truncate(shown);
    if chosen.is_some_and(|c| c >= shown) {
        chosen = (shown > 0).then_some(0);
    }
    // A path or a name too long for one is none.
    let current_file = Some(bytes_text(o.get("current_file")))
        .filter(|f| mode == Mode::Save && f.len() <= PATH_MAX)
        .unwrap_or_default();
    // A suggested name that is no plain file's (.gitconfig, a turned one)
    // is none: the user types one.
    let mut name = if mode == Mode::Save {
        o.get("current_name")
            .and_then(Value::as_str)
            .filter(|n| name_problem(n).is_none())
            .unwrap_or("")
            .to_owned()
    } else {
        String::new()
    };
    // Where the window starts: a folder the app names, or the folder of the
    // file it names, only where start_folder() takes it; else the app's last
    // folder, where open_folder() takes it, or home. The places it may start
    // under are the sidebar's but the whole computer.
    let roots: Vec<String> = places
        .iter()
        .filter(|p| p.glyph != "computer" && p.path != "/")
        .map(|p| p.path.clone())
        .collect();
    let mut folder = start_folder(&bytes_text(o.get("current_folder")), bounds, &roots);
    let mut select = String::new();
    if current_file.starts_with('/') {
        let file = Path::new(&current_file);
        let parent = file
            .parent()
            .and_then(Path::to_str)
            .and_then(|p| start_folder(p, bounds, &roots));
        let file_name = file
            .file_name()
            .and_then(|n| n.to_str())
            .filter(|n| name_problem(n).is_none());
        if name.is_empty() {
            name = file_name.unwrap_or_default().to_owned();
        }
        if let (Some(parent), Some(file_name)) = (&parent, file_name) {
            select = format!("{}/{file_name}", parent.trim_end_matches('/'));
        }
        if folder.is_none() {
            folder = parent;
        }
    }
    let folder = folder
        .or_else(|| {
            memory
                .folder(request.app_id)
                .and_then(|f| open_folder(f, bounds))
                .and_then(|real| as_shown(&real, home))
        })
        .unwrap_or_else(|| home.to_owned());
    // A request with a name refused never gets here (handle()).
    let files: Vec<String> = if mode == Mode::SaveFiles {
        save_files(o).unwrap_or_default()
    } else {
        Vec::new()
    };
    let accept = o
        .get("accept_label")
        .and_then(Value::as_str)
        .map(unmnemonic)
        .unwrap_or_default();
    Pick {
        mode,
        multiple: matches!(mode, Mode::Open | Mode::Folder) && flag("multiple"),
        title: capped(unmnemonic(request.title).trim()),
        app: capped(&app),
        accept: capped(accept.trim()),
        folder,
        name,
        select,
        files,
        filters,
        filter: chosen,
        choices: choices(o.get("choices")),
        places,
        hidden: memory.hidden,
        cut,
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

/// The real folder of <path>, with every link followed and no "." or ".."
/// left, where the window may start at all: none of its parts hidden (from
/// home on, where it is in home: Bounds::hidden_places), and not in the
/// runtime folder, /proc, /sys or /dev. Hidden folders (~/.config/autostart,
/// ~/.local/share/applications, a project's .git/hooks) are where a file
/// saved is read as settings, or run, and so is
/// $XDG_RUNTIME_DIR/nova/notifications, whose files name the commands a
/// toast's click runs: an app that started the window there, a name ready
/// (Invoice.desktop), would be granted it with one Enter. The app's last
/// folder, which the user chose, is held to this alone.
fn open_folder(path: &str, bounds: &Bounds) -> Option<PathBuf> {
    if !path.starts_with('/') || path.len() > PATH_MAX {
        return None;
    }
    let real = fs::canonicalize(path).ok().filter(|p| p.is_dir())?;
    let system = ["/proc", "/sys", "/dev"]
        .iter()
        .any(|s| real.starts_with(s));
    (bounds.hidden_places(&real).is_empty() && !bounds.in_runtime(&real) && !system).then_some(real)
}

/// Where the window may start for an app that names <path>: its real
/// folder where open_folder() takes it, in home or under one of <roots>
/// (the sidebar's places: the user's folders, bookmarks, the removable
/// drives mounted), as the window shows it; none for anywhere else.
pub fn start_folder(path: &str, bounds: &Bounds, roots: &[String]) -> Option<String> {
    let real = open_folder(path, bounds)?;
    let inside = |root: &str| {
        real.starts_with(root) || fs::canonicalize(root).is_ok_and(|root| real.starts_with(root))
    };
    if inside(&bounds.home) || roots.iter().any(|root| inside(root)) {
        as_shown(&real, &bounds.home)
    } else {
        None
    }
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

/// Where no file of an app's is granted through a link the window did not
/// show: a hidden folder (one whose name begins with a dot: ~/.config, a
/// project's .git, anywhere), the session's runtime folder, home or a
/// folder above it or the runtime folder, and /proc, /sys and /dev
/// (Bounds::unshown); and where the window does not start (open_folder()).
#[derive(Debug, Clone, Default)]
pub struct Bounds {
    /// The user's home, as the window shows it.
    pub home: String,
    /// $XDG_RUNTIME_DIR: the session's sockets, and Nova's runtime files,
    /// among them the notifications' commands, which a toast's click runs.
    pub runtime: Option<PathBuf>,
}

impl Bounds {
    /// The hidden folders on <path>, each by its place: the path to it, up
    /// to a part that begins with a dot. From home on where it is in home
    /// (as home is written, or its real path), as `~/…`, so that a home
    /// that is itself in a hidden folder hides nothing and one folder is
    /// one place however home is written. A place, not a name: the
    /// window's `~/Downloads/.ssh` is not `~/.ssh` (recheck181).
    fn hidden_places(&self, path: &Path) -> Vec<PathBuf> {
        let real_home = fs::canonicalize(&self.home).ok();
        let in_home = path
            .strip_prefix(&self.home)
            .ok()
            .or_else(|| real_home.as_deref().and_then(|h| path.strip_prefix(h).ok()));
        let (mut at, rest) = match in_home {
            Some(rest) => (PathBuf::from("~"), rest),
            None => (PathBuf::new(), path),
        };
        let mut places = Vec::new();
        for part in rest.components() {
            at.push(part);
            if let Component::Normal(name) = part {
                if name.as_encoded_bytes().starts_with(b".") {
                    places.push(at.clone());
                }
            }
        }
        places
    }

    /// Whether <path> is in the runtime folder, as it is written or as its
    /// real path.
    fn in_runtime(&self, path: &Path) -> bool {
        self.runtime.as_deref().is_some_and(|runtime| {
            path.starts_with(runtime)
                || fs::canonicalize(runtime).is_ok_and(|real| path.starts_with(real))
        })
    }

    /// Whether <path> holds home or the runtime folder whole: is one of
    /// them, or a folder above one (`/`, `/home`, `/run/user`), each as it
    /// is written or as its real path.
    fn holds_guarded(&self, path: &Path) -> bool {
        let home = PathBuf::from(&self.home);
        let real_home = fs::canonicalize(&home).ok();
        let real_runtime = self
            .runtime
            .as_deref()
            .and_then(|r| fs::canonicalize(r).ok());
        [Some(home), real_home, self.runtime.clone(), real_runtime]
            .iter()
            .flatten()
            .any(|guarded| guarded.starts_with(path))
    }

    /// Whether <real>, what the window's <shown> path really is, is where
    /// the window did not show: in a hidden folder <shown> is not in (a
    /// hidden folder's place <shown> does not pass through: a link
    /// `~/Downloads/.ssh` to `~/.ssh` shows a folder of that name, not that
    /// folder); in the runtime folder <shown> is not;
    /// home, the runtime folder or a folder above one, which <shown> is not
    /// (a link `~/Downloads/Photos` to home, or to `/`: a folder pick would
    /// grant all of it, recheck165); or in `/proc`, `/sys` or `/dev`,
    /// where <shown> is not (a link to `/proc/self/environ`, which the
    /// portal's own process would read as its own).
    fn unshown(&self, real: &Path, shown: &Path) -> bool {
        let seen = self.hidden_places(shown);
        let kernel = |p: &Path| ["/proc", "/sys", "/dev"].iter().any(|k| p.starts_with(k));
        self.hidden_places(real)
            .iter()
            .any(|place| !seen.contains(place))
            || (self.in_runtime(real) && !self.in_runtime(shown))
            || (self.holds_guarded(real) && !self.holds_guarded(shown))
            || (kernel(real) && !kernel(shown))
    }
}

/// The session's runtime folder: $XDG_RUNTIME_DIR, or where systemd makes
/// it when that is not set, so that it is guarded all the same.
fn runtime_dir(given: Option<PathBuf>) -> PathBuf {
    use std::os::unix::fs::MetadataExt;
    given.unwrap_or_else(|| {
        let uid = fs::metadata("/proc/self").map_or(0, |m| m.uid());
        PathBuf::from(format!("/run/user/{uid}"))
    })
}

/// What the window answered with every link followed: the path itself,
/// its last part too when it is there (a file to open, a folder, a file a
/// save replaces, a link), or, for a save of a new file, its folder's real
/// path and its name. None for a path that is not there (a link to nothing
/// among them), or whose last part is no name.
fn real_path(path: &str, save: bool) -> Option<PathBuf> {
    if !save || Path::new(path).symlink_metadata().is_ok() {
        return fs::canonicalize(path).ok();
    }
    let name = path.rsplit('/').next()?;
    if name.is_empty() || name == "." || name == ".." {
        return None;
    }
    let folder = &path[..path.len() - name.len()];
    Some(fs::canonicalize(folder).ok()?.join(name))
}

/// The portal's results for an answer, and the folder to remember.
pub type Granted = (Vec<(&'static str, Value)>, String);

/// The window's answer as the portal's results, and the folder to remember;
/// or why it is refused: it does not fit what was asked, or a path in it is
/// really where the window did not show (Bounds::unshown: a link the app
/// made where it may write, or swapped in for its own folder once the
/// window had started there, R130-D). The window asks the user about a
/// link of theirs into a hidden folder, and then answers with its real
/// path. What is granted is each path's real one, so that the portal
/// follows no link of the app's.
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
    let mut real: Vec<String> = Vec::new();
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
    /// The request's object, for its Close.
    _request: Option<Slot>,
    forwarded: bool,
}

/// A background being set.
struct Setting {
    deferred: Deferred,
    request: wallpaper::Request,
    _request: Option<Slot>,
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
    /// The system bus's address, for logind; none for the computer's own.
    pub system_bus: Option<String>,
    /// $XDG_RUNTIME_DIR (runtime_dir()), which no answer reaches through a
    /// link (Bounds).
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
            data_dirs: crate::share::data_dirs(),
            user: std::env::var("USER").unwrap_or_default(),
            home,
            patience: PATIENCE,
            system_bus: None,
            runtime: Some(runtime_dir(env("XDG_RUNTIME_DIR"))),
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

/// The request's object, whose Close ends request <id>, heard only from
/// <caller>, who made the request (xdg-desktop-portal): another program on
/// the bus cannot end an app's request, nor have a background's app refused
/// for half a minute by closing it (recheck158).
fn request_object(
    bus: &Bus,
    state: &Rc<RefCell<State>>,
    handle: &str,
    id: u64,
    caller: Option<&str>,
) -> Option<Slot> {
    let weak = Rc::downgrade(state);
    let caller = caller.map(str::to_owned);
    bus.export(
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
    )
    .ok()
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
    let object = request_object(bus, state, handle, id, call.sender());
    s.settings.insert(
        id,
        Setting {
            deferred,
            request,
            _request: object,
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
    // SaveFiles saves only names the window lists, each a plain file's: a
    // request with more, or with a dot-file's, is refused before any window.
    if mode == Mode::SaveFiles {
        if let Err(why) = save_files(options) {
            say!(DUTY, "refused {app_id:?}'s SaveFiles: {why}");
            return refused();
        }
    }
    {
        let s = state.borrow();
        let open = s.pending.values().filter(|p| p.app_id == app_id).count();
        if open >= PICKS_PER_APP || s.pending.len() >= PICKS {
            say!(
                DUTY,
                "refused {app_id:?}'s {member}: {open} of its picks open, {} in all",
                s.pending.len()
            );
            return refused();
        }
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
    let app = if app_id.is_empty() {
        String::new()
    } else {
        crate::share::app_name(&app_id, &setup.data_dirs)
    };
    let app = if app == app_id && app_id.contains('.') {
        String::new()
    } else {
        app
    };
    let pick = pick(
        &request,
        &load,
        &Memory::read(&setup.memory()),
        places(&setup.home, &setup.config, &mountinfo, &setup.user),
        app,
        &setup.bounds(),
    );
    if !pick.cut.is_empty() {
        let more = match pick.cut.len() {
            n if n > 8 => format!("; and {} more", n - 8),
            _ => String::new(),
        };
        let first = pick.cut.iter().take(8).cloned().collect::<Vec<_>>();
        say!(DUTY, "cut {app_id:?}'s filters: {}{more}", first.join("; "));
    }
    let deferred = call.defer()?;
    let mut s = state.borrow_mut();
    s.count += 1;
    let id = s.count;
    let request = request_object(bus, state, &handle, id, call.sender());
    s.pending.insert(
        id,
        Pending {
            deferred: Some(deferred),
            member,
            args,
            pick,
            app_id,
            _request: request,
            forwarded: false,
        },
    );
    s.calls.push(Call::Start(id));
    Ok(vec![])
}

/// One pick on the shell's window, on its own thread.
fn ask(
    socket: PathBuf,
    id: u64,
    line: String,
    patience: Duration,
    streams: Arc<Mutex<HashMap<u64, UnixStream>>>,
) -> Outcome {
    let since = Instant::now();
    let stream = loop {
        match UnixStream::connect(&socket) {
            Ok(stream) => break stream,
            Err(_) if since.elapsed() < patience => thread::sleep(Duration::from_millis(100)),
            Err(_) => return Outcome::NoShell,
        }
    };
    if let Ok(clone) = stream.try_clone() {
        streams.lock().unwrap().insert(id, clone);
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
    streams: Arc<Mutex<HashMap<u64, UnixStream>>>,
    /// Each background's answer under way, to stop with its request.
    stops: Arc<Mutex<HashMap<u64, Arc<wallpaper::Stop>>>>,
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
        let app = crate::share::app_name(&request.app_id, &self.setup.data_dirs);
        let app = if app == request.app_id && app.contains('.') {
            String::new()
        } else {
            app
        };
        let stop = Arc::new(wallpaper::Stop::default());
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
            self.finish(id, ENDED, Vec::new());
        }
    }

    /// The request's Close: the window or the card goes, and the answer is 2.
    fn close(&self, id: u64) {
        let setting = self.state.borrow_mut().settings.remove(&id);
        if let Some(setting) = setting {
            if let Some(stop) = self.stops.lock().unwrap().remove(&id) {
                stop.stop();
            }
            let _ = setting
                .deferred
                .reply(Ok(vec![Value::Uint32(wallpaper::ENDED)]));
            return;
        }
        let Some(pending) = self.state.borrow_mut().pending.remove(&id) else {
            return;
        };
        if let Some(stream) = self.streams.lock().unwrap().remove(&id) {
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
    // The portal's Inhibit asks the ScreenSaver to keep the screen awake on
    // apps' behalf over this connection, and holds each app to its own
    // share (inhibit.rs): idle.rs holds it to no one caller's.
    if let Ok(name) = bus.unique_name() {
        ctx.on_behalf.lock().unwrap().push(name);
    }
    let (outcomes, ended) = mpsc::channel();
    let state: Rc<RefCell<State>> = Rc::default();
    let inhibitor = Rc::new(RefCell::new(Inhibitor::new(
        ctx,
        setup.data_dirs.clone(),
        setup.system_bus.clone(),
    )));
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
        // The system bus too while it is open, for logind (inhibit.rs).
        let system = inhibitor.borrow().poll_fd();
        let mut fds = vec![bus.poll_fd(), PollFd::new(waker.fd(), POLLIN)];
        fds.extend(system);
        let timeout = sooner(bus.timeout(), inhibitor.borrow().timeout());
        if let Err(e) = poll(&mut fds, timeout) {
            return Err(format!("could not wait: {e}"));
        }
        if let Err(e) = bus.dispatch() {
            return Err(format!("the session bus went: {e}"));
        }
        inhibitor.borrow_mut().dispatch();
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

/// nova-file-picker: this window for Nova's own programs, asked straight on
/// the shell's socket rather than through the portal (Settings' Add… for
/// backgrounds). Prints the paths chosen, a line each; ends 1 when
/// cancelled, 2 when there was no window to ask on. --pictures starts in the
/// Pictures folder, as the sidebar has it.
///
///   nova-file-picker [--title <t>] [--accept <label>]
///                    [--folder <dir> | --pictures] [--multiple] [--images]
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
            eprintln!("Usage: nova-file-picker [--title <t>] [--accept <label>] [--folder <dir> | --pictures] [--multiple] [--images]");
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
        Arc::default(),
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
    use crate::testing::context;
    use nova_sd::testing::{scratch, PrivateBus};
    use std::os::unix::net::UnixListener;

    fn rule(kind: u32, pattern: &str) -> Value {
        Value::Struct(vec![Value::Uint32(kind), Value::str(pattern)])
    }

    fn filter_value(name: &str, rules: Vec<Value>) -> Value {
        Value::Struct(vec![Value::str(name), Value::Array("(us)".into(), rules)])
    }

    /// A filter read alone, with every rule of `ALL_RULES` left to read.
    fn read_filter(value: &Value, mime: &dyn Fn() -> Rc<Mime>) -> Option<Filter> {
        let mut budget = ALL_RULES;
        filter(value, mime, &mut budget, &mut Vec::new())
    }

    fn filters_value(filters: Vec<Value>) -> Value {
        Value::Array("(sa(us))".into(), filters)
    }

    fn path_bytes(path: &str) -> Value {
        let mut bytes: Vec<Value> = path.bytes().map(Value::Byte).collect();
        bytes.push(Value::Byte(0));
        Value::Array("y".into(), bytes)
    }

    fn mime_dir(dir: &Path) -> PathBuf {
        let data = dir.join("data");
        fs::create_dir_all(data.join("mime")).unwrap();
        fs::write(
            data.join("mime/globs2"),
            "# generated\n50:text/plain:*.txt\n50:text/x-python:*.py\n50:text/rust:*.rs\n50:image/png:*.png\n\
             50:image/jpeg:*.jpg\n50:image/jpeg:*.jpeg\n50:application/pdf:*.pdf\n50:application/x-shellscript:*.sh\n",
        )
        .unwrap();
        fs::write(
            data.join("mime/aliases"),
            "application/x-pdf application/pdf\n",
        )
        .unwrap();
        fs::write(
            data.join("mime/subclasses"),
            "text/x-python text/plain\napplication/x-shellscript text/plain\n",
        )
        .unwrap();
        data
    }

    #[test]
    fn mime_types_are_their_globs_with_aliases_and_subtypes() {
        let dir = scratch("fc-mime");
        let mime = Mime::load(&[mime_dir(&dir)]);
        let mut text = mime.globs_of("text/plain");
        text.sort();
        assert_eq!(text, ["*.py", "*.rs", "*.sh", "*.txt"]);
        assert_eq!(mime.globs_of("image/*"), ["*.jpg", "*.jpeg", "*.png"]);
        assert_eq!(mime.globs_of("application/x-pdf"), ["*.pdf"]);
        assert_eq!(mime.globs_of("application/octet-stream"), ["*"]);
        assert!(mime.globs_of("audio/flac").is_empty());
    }

    #[test]
    fn filters_and_choices_are_read_as_the_portal_sends_them() {
        let dir = scratch("fc-filters");
        let mime = Rc::new(Mime::load(&[mime_dir(&dir)]));
        let load = || mime.clone();
        let f = read_filter(
            &filter_value(
                "Images",
                vec![rule(1, "image/png"), rule(0, "*.[gG][iI][fF]")],
            ),
            &load,
        )
        .unwrap();
        assert_eq!(
            (f.name.as_str(), f.globs.clone()),
            (
                "Images",
                vec!["*.png".to_string(), "*.[gG][iI][fF]".to_string()]
            )
        );
        let f = read_filter(&filter_value("", vec![rule(0, "*.md")]), &load).unwrap();
        assert_eq!(f.name, "*.md");
        let f = read_filter(&filter_value("Sound", vec![rule(1, "audio/flac")]), &load).unwrap();
        assert_eq!(f.globs, ["*"]);

        let given = Value::Array(
            "(ssa(ss)s)".into(),
            vec![
                Value::Struct(vec![
                    Value::str("encoding"),
                    Value::str("_Encoding"),
                    Value::Array(
                        "(ss)".into(),
                        vec![
                            Value::Struct(vec![Value::str("utf8"), Value::str("UTF-8")]),
                            Value::Struct(vec![Value::str("latin1"), Value::str("Western")]),
                        ],
                    ),
                    Value::str("nonsense"),
                ]),
                Value::Struct(vec![
                    Value::str("bom"),
                    Value::str("Byte order mark"),
                    Value::Array("(ss)".into(), vec![]),
                    Value::str("true"),
                ]),
                Value::Struct(vec![
                    Value::str("bom"),
                    Value::str("Twice"),
                    Value::Array("(ss)".into(), vec![]),
                    Value::str(""),
                ]),
            ],
        );
        let read = choices(Some(&given));
        assert_eq!(read.len(), 2, "an id given twice is once");
        assert_eq!(
            (read[0].label.as_str(), read[0].value.as_str()),
            ("Encoding", "utf8")
        );
        assert_eq!((read[1].options.len(), read[1].value.as_str()), (0, "true"));
    }

    /// A MIME type of a database the size of the system's: a thousand,
    /// a third text types (subtypes of text/plain), the rest in chains of
    /// subtypes 333 long.
    fn kind_of(i: usize) -> String {
        match i % 3 {
            0 => format!("text/x-t{i}"),
            1 => format!("application/x-a{i}"),
            _ => format!("image/x-i{i}"),
        }
    }

    fn big_mime(dir: &Path) -> Mime {
        let data = dir.join("data");
        fs::create_dir_all(data.join("mime")).unwrap();
        let (mut globs, mut subclasses) = (String::new(), String::new());
        for i in 0..1000 {
            let kind = kind_of(i);
            globs += &format!("50:{kind}:*.e{i}\n50:{kind}:*.f{i}\n");
            if i % 3 == 0 {
                subclasses += &format!("{kind} text/plain\n");
            } else if i >= 3 {
                subclasses += &format!("{kind} {}\n", kind_of(i - 3));
            }
        }
        fs::write(data.join("mime/globs2"), globs).unwrap();
        fs::write(data.join("mime/subclasses"), subclasses).unwrap();
        Mime::load(&[data])
    }

    /// An app's filters are read from at most RULES rules each and
    /// ALL_RULES in all, a pattern given twice once: 50 000 rules of
    /// text/plain held the portal, and every app's call to it, for 27 s
    /// (R130-F).
    #[test]
    fn fifty_thousand_rules_are_read_in_no_time() {
        let dir = scratch("fc-rules");
        let mime = Rc::new(big_mime(&dir));
        let load = || mime.clone();
        // What is found is what GTK finds: text/plain is every text type,
        // a type is its subtypes, down a chain of them.
        let text = mime.globs_of("text/plain");
        assert_eq!(text.len(), 2 * 334);
        assert!(text.contains(&"*.e999".to_owned()) && !text.contains(&"*.e1".to_owned()));
        let chain = mime.globs_of("application/x-a4");
        assert_eq!(chain.len(), 2 * 332);
        assert!(chain.contains(&"*.f997".to_owned()) && !chain.contains(&"*.e1".to_owned()));
        assert_eq!(mime.globs_of("image/*").len(), 2 * 333);
        let rules = |n: usize, rule: &dyn Fn(usize) -> Value| (0..n).map(rule).collect::<Vec<_>>();
        let pick_of = |filters: Vec<Value>| {
            let options = Value::options(vec![("filters", filters_value(filters))]);
            let request = Request {
                mode: Mode::Open,
                app_id: "",
                title: "",
                options: &options,
            };
            let started = Instant::now();
            let p = pick(
                &request,
                &load,
                &Memory::default(),
                Vec::new(),
                String::new(),
                &home_bounds("/"),
            );
            (p, started.elapsed())
        };
        let cases: Vec<(&str, Vec<Value>)> = vec![
            (
                "50 000 rules of text/plain",
                vec![filter_value(
                    "Text",
                    rules(50_000, &|_| rule(1, "text/plain")),
                )],
            ),
            (
                "50 000 rules of a thousand types",
                vec![filter_value(
                    "All",
                    rules(50_000, &|i| rule(1, &kind_of(i % 1000))),
                )],
            ),
            (
                "64 filters of 782 globs",
                (0..64)
                    .map(|f| {
                        filter_value(
                            &format!("F{f}"),
                            rules(782, &|i| rule(0, &format!("*.{f}x{i}"))),
                        )
                    })
                    .collect(),
            ),
            (
                "64 filters of 782 chains",
                (0..64)
                    .map(|f| {
                        filter_value(
                            &format!("F{f}"),
                            rules(782, &|i| rule(1, &kind_of(3 * i + 1))),
                        )
                    })
                    .collect(),
            ),
        ];
        for (what, filters) in cases {
            let (p, took) = pick_of(filters);
            assert!(took < Duration::from_millis(100), "{what}: {took:?}");
            let globs: usize = p.filters.iter().map(|f| f.globs.len()).sum();
            assert!(globs <= GLOBS, "{what}: {globs} globs");
            eprintln!(
                "{what}: {took:?}, {} filters, {globs} globs",
                p.filters.len()
            );
        }
        let (p, _) = pick_of(vec![filter_value(
            "Text",
            rules(50_000, &|_| rule(1, "text/plain")),
        )]);
        assert_eq!(p.filters[0].globs, text[..GLOBS_PER_FILTER]);
        assert_eq!(
            p.cut,
            [
                "\"Text\" read to its first 256 rules of 50000",
                "\"Text\" kept to its first 512 globs"
            ]
        );
        let (p, _) = pick_of(
            (0..64)
                .map(|f| {
                    filter_value(
                        &format!("F{f}"),
                        rules(782, &|i| rule(0, &format!("*.{f}x{i}"))),
                    )
                })
                .collect(),
        );
        assert_eq!(
            p.filters.len(),
            ALL_RULES / RULES,
            "at most {ALL_RULES} rules in all"
        );
        assert!(p.filters.iter().all(|f| f.globs.len() == RULES));
        assert!(p
            .cut
            .contains(&"\"F4\" not read, past 1024 rules in all".to_owned()));
        // Wide types: at most GLOBS globs in all, the filters past them
        // not shown.
        let (p, _) = pick_of(
            (0..10)
                .map(|f| {
                    filter_value(
                        &format!("W{f}"),
                        vec![rule(1, "image/*"), rule(0, &format!("*.w{f}"))],
                    )
                })
                .collect(),
        );
        assert_eq!(p.filters.len(), GLOBS / GLOBS_PER_FILTER);
        assert!(p.filters.iter().all(|f| f.globs.len() == GLOBS_PER_FILTER));
        assert_eq!(
            p.cut.last().map(String::as_str),
            Some("2 filters of 10 not shown, past 4096 globs in all")
        );
    }

    /// A filter of a MIME type has the type's own globs first, before its
    /// subtypes', and is cut to `GLOBS_PER_FILTER`: "Text files" showed no
    /// .txt, *.txt the 215th of text/plain's 455 globs and the shell's cap
    /// 64 (R153).
    #[test]
    fn a_types_own_globs_come_first_in_one_cap() {
        let dir = scratch("fc-own-first");
        let data = dir.join("data");
        fs::create_dir_all(data.join("mime")).unwrap();
        let (mut globs, mut subclasses) = (String::new(), String::new());
        for i in 0..600 {
            globs += &format!("50:application/x-a{i:03}:*.a{i}\n");
            subclasses += &format!("application/x-a{i:03} text/plain\n");
        }
        globs += "50:text/plain:*.txt\n50:text/plain:*.text\n";
        fs::write(data.join("mime/globs2"), globs).unwrap();
        fs::write(data.join("mime/subclasses"), subclasses).unwrap();
        let mime = Rc::new(Mime::load(&[data]));
        let load = || mime.clone();
        let mut own = mime.globs_of("text/plain")[..2].to_vec();
        own.sort();
        assert_eq!(own, ["*.text", "*.txt"]);
        let options = Value::options(vec![(
            "filters",
            filters_value(vec![filter_value(
                "Text files",
                vec![rule(1, "text/plain")],
            )]),
        )]);
        let request = Request {
            mode: Mode::Open,
            app_id: "",
            title: "",
            options: &options,
        };
        let p = pick(
            &request,
            &load,
            &Memory::default(),
            Vec::new(),
            String::new(),
            &home_bounds("/"),
        );
        let kept = &p.filters[0].globs;
        assert_eq!(kept.len(), GLOBS_PER_FILTER);
        assert!(kept[..2].contains(&"*.txt".to_owned()), "{:?}", &kept[..4]);
        assert_eq!(p.cut, ["\"Text files\" kept to its first 512 globs"]);
    }

    /// Bounds of <home> and no runtime folder, for a pick.
    fn home_bounds(home: &str) -> Bounds {
        Bounds {
            home: home.into(),
            runtime: None,
        }
    }

    /// The shell's model, FilePickerModel.js, as the repository has it.
    fn shell_model() -> String {
        let path = Path::new(env!("CARGO_MANIFEST_DIR"))
            .join("../../shell/plugins/file-picker/FilePickerModel.js");
        fs::read_to_string(&path).unwrap_or_else(|e| panic!("{}: {e}", path.display()))
    }

    /// The number a line "var <name> = <number>" of <model> gives.
    fn shell_number(model: &str, name: &str) -> usize {
        let line = format!("var {name} = ");
        let rest = model
            .lines()
            .find_map(|l| l.strip_prefix(&line))
            .unwrap_or_else(|| panic!("no {name} in FilePickerModel.js"));
        rest.trim().parse().unwrap()
    }

    /// The shell holds an app's names and globs to the rules nova-sessiond
    /// does: the one table of characters shown as nothing, and the same
    /// numbers (R153).
    #[test]
    fn the_shell_holds_names_and_globs_to_the_same_rules() {
        let model = shell_model();
        let start = model
            .find("var INVISIBLE = [")
            .expect("INVISIBLE in FilePickerModel.js");
        let table = &model[start..start + model[start..].find("\n]").unwrap()];
        let hex = |s: &str| u32::from_str_radix(s.trim().trim_start_matches("0x"), 16).unwrap();
        let shell: Vec<(u32, u32)> = table
            .lines()
            .skip(1)
            .map(|l| {
                let pair = l.trim().trim_end_matches(',').trim_matches(['[', ']']);
                let (from, to) = pair.split_once(',').unwrap();
                (hex(from), hex(to))
            })
            .collect();
        assert_eq!(shell, crate::kind::INVISIBLE);
        assert_eq!(shell_number(&model, "GLOB_WILDCARDS"), GLOB_WILDCARDS);
        assert_eq!(shell_number(&model, "GLOB_LENGTH"), GLOB_LENGTH);
        assert_eq!(shell_number(&model, "GLOBS"), GLOBS);
        assert_eq!(shell_number(&model, "GLOBS_PER_FILTER"), GLOBS_PER_FILTER);
        assert_eq!(
            shell_number(&model, "SLOW_GLOBS_PER_FILTER"),
            SLOW_GLOBS_PER_FILTER
        );
    }

    /// A glob costly to match is dropped: more than `GLOB_WILDCARDS`
    /// wildcards, more than one "*" before its last character, or longer
    /// than `GLOB_LENGTH` (R153: 64 globs of "*?" twenty times held the
    /// shell 33 s as its window closed; recheck165: 512 of "*a*a*abbb" 22 s
    /// on 4 names made for them).
    #[test]
    fn a_costly_glob_is_dropped() {
        let dir = scratch("fc-costly");
        let mime = Rc::new(Mime::load(&[mime_dir(&dir)]));
        let load = || mime.clone();
        let evil = format!("{}.0", "*?".repeat(20));
        let long = format!("*.{}", "x".repeat(GLOB_LENGTH - 1));
        let longest = &long[..GLOB_LENGTH];
        let f = read_filter(
            &filter_value(
                "Mixed",
                vec![
                    rule(0, &evil),
                    rule(0, "*?*?.x"),
                    rule(0, "*.tar.gz"),
                    rule(0, "a?b*c?"),
                    rule(0, &long),
                    rule(0, longest),
                    rule(0, "*a*a*abbb"),
                    rule(0, "*a*abbb"),
                    rule(0, "a*b*"),
                    rule(0, "*.so.[0-9]*"),
                    rule(0, "README*"),
                    rule(0, "*"),
                    rule(1, "application/pdf"),
                ],
            ),
            &load,
        )
        .unwrap();
        assert_eq!(
            f.globs,
            [
                "*.tar.gz",
                "a?b*c?",
                longest,
                "a*b*",
                "*.so.[0-9]*",
                "README*",
                "*",
                "*.pdf"
            ]
        );
        // A filter of none but such globs shows everything.
        let f = read_filter(&filter_value("Evil", vec![rule(0, &evil)]), &load).unwrap();
        assert_eq!(f.globs, ["*"]);
    }

    /// A filter keeps its first `SLOW_GLOBS_PER_FILTER` globs that the
    /// window cannot look up, and every one it can (recheck193: 512 of
    /// "a*<29 letters>*" cost the shell 56 ms a name). file-picker-test.qml
    /// gives the shell's parse() the same globs, and checks the same are
    /// kept.
    #[test]
    fn a_filter_keeps_few_globs_it_cannot_look_up() {
        let dir = scratch("fc-slow");
        let mime = Rc::new(Mime::load(&[mime_dir(&dir)]));
        let load = || mime.clone();
        for (glob, quick) in [
            ("*", true),
            ("Makefile", true),
            ("*.png", true),
            ("IMG*", true),
            ("a?c", false),
            ("*.?pg", false),
            ("a*b", false),
            ("a*b*", false),
            ("*.so.[0-9]*", false),
            ("**", false),
        ] {
            assert_eq!(looked_up(glob), quick, "{glob}");
        }
        // 12 globs looked up and 12 not, in turn: the first 8 of these are
        // kept, with every one of those.
        let given: Vec<String> = (0..12)
            .flat_map(|i| [format!("*.k{i}"), format!("a*{i}b*")])
            .collect();
        let kept: Vec<String> = (0..12)
            .flat_map(|i| {
                let slow = (i < SLOW_GLOBS_PER_FILTER).then(|| format!("a*{i}b*"));
                std::iter::once(format!("*.k{i}")).chain(slow)
            })
            .collect();
        let (mut budget, mut cut) = (ALL_RULES, Vec::new());
        let f = filter(
            &filter_value("Slow", given.iter().map(|g| rule(0, g)).collect()),
            &load,
            &mut budget,
            &mut cut,
        )
        .unwrap();
        assert_eq!(f.globs, kept);
        assert_eq!(
            f.globs.iter().filter(|g| !looked_up(g)).count(),
            SLOW_GLOBS_PER_FILTER
        );
        assert_eq!(
            cut,
            ["\"Slow\" kept to its first 8 globs that cannot be looked up"]
        );
    }

    #[test]
    fn places_are_home_the_users_folders_bookmarks_and_drives() {
        let dir = scratch("fc-places");
        let home = dir.join("home");
        for d in [
            "Desktop",
            "Docs",
            "Downloads",
            "Pictures",
            "Projects",
            "My Stuff",
        ] {
            fs::create_dir_all(home.join(d)).unwrap();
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
            format!("file://{h}/Projects Projects\nfile://{h}/My%20Stuff\nfile://{h}/Downloads Again\nsftp://x/ Server\n"),
        )
        .unwrap();
        let media = dir.join("run/media/ann/STICK ONE");
        fs::create_dir_all(&media).unwrap();
        let media_text = media.display().to_string().replace(' ', "\\040");
        let mountinfo = format!("36 35 98:0 / / rw - ext4 /dev/root rw\n40 35 8:17 / {media_text} rw - vfat /dev/sdb1 rw\n");
        // The test's media folder is not /run/media: the user name is the
        // scratch's path, so that it counts.
        let user = format!("{}/run/media/ann", dir.display()).replacen("/run/media/", "", 0);
        let found = places(&home, &config, &mountinfo, &user);
        let found: Vec<(&str, &str)> = found.iter().map(|p| (p.label.as_str(), p.glyph)).collect();
        assert_eq!(
            &found[..6],
            &[
                ("Home", "home"),
                ("Desktop", "desktop"),
                ("Documents", "documents"),
                ("Downloads", "downloads"),
                ("Pictures", "pictures"),
                ("Projects", "bookmark"),
            ]
        );
        assert!(found.contains(&("My Stuff", "bookmark")));
        assert_eq!(found.last(), Some(&("Computer", "computer")));
        assert_eq!(
            unoctal("/run/media/a/STICK\\040ONE"),
            "/run/media/a/STICK ONE"
        );
        assert_eq!(unpercent("/a%20b%zz%"), "/a b%zz%");
    }

    fn files_value(names: &[&str]) -> Value {
        Value::options(vec![(
            "files",
            Value::Array("ay".into(), names.iter().map(|n| path_bytes(n)).collect()),
        )])
    }

    #[test]
    fn save_files_takes_only_plain_names_and_no_more_than_the_window_lists() {
        let names: Vec<String> = (0..SAVED).map(|i| format!("photo {i}.jpg")).collect();
        let all: Vec<&str> = names.iter().map(String::as_str).collect();
        assert_eq!(save_files(&files_value(&all)).unwrap(), names);
        assert!(save_files(&no_options()).unwrap().is_empty());
        // 67 names, as an app asked in the path sweep (B9): three more than
        // the window lists, ~/.vimrc among them.
        let mut more = all.clone();
        more.extend([".vimrc", ".gitconfig", "x.txt"]);
        let why = save_files(&files_value(&more)).unwrap_err();
        assert!(why.starts_with("67 names"), "{why}");
        let long = "x".repeat(256);
        for bad in [
            ".vimrc",
            ".",
            "..",
            "a/b",
            "../Documents",
            "",
            "a\nb",
            "tab\there",
            &long,
        ] {
            assert!(
                save_files(&files_value(&["notes.txt", bad])).is_err(),
                "{bad:?} taken"
            );
        }
        let not_text = Value::options(vec![(
            "files",
            Value::Array(
                "ay".into(),
                vec![Value::Array("y".into(), vec![Value::Byte(0xE9)])],
            ),
        )]);
        assert!(save_files(&not_text).is_err(), "a name that is not text");
    }

    /// A save's suggested name is held to SaveFiles' rule, or is none: a
    /// dot-file's (.gitconfig, R130-C), and then the file it names is not
    /// chosen either, nor one with a mark that turns or hides text (U+202E,
    /// U+200B, U+2066, U+FEFF, R130-E), which SaveFiles refuses outright.
    #[test]
    fn a_suggested_name_is_a_plain_files_or_none() {
        let dir = scratch("fc-names");
        let setup = setup(&dir);
        let mime = Rc::new(Mime::load(&setup.data_dirs));
        let load = || mime.clone();
        let home = setup.home.to_string_lossy().into_owned();
        fs::write(setup.home.join(".gitconfig"), "[user]").unwrap();
        let save = |options: Vec<(&str, Value)>| {
            let options = Value::options(options);
            let request = Request {
                mode: Mode::Save,
                app_id: "",
                title: "",
                options: &options,
            };
            pick(
                &request,
                &load,
                &Memory::default(),
                Vec::new(),
                String::new(),
                &home_bounds(&home),
            )
        };
        let pushed = format!("Invoice.pdf{}.desktop", " ".repeat(200));
        let braille = format!("Invoice.pdf{}.desktop", "\u{2800}".repeat(78));
        let turned = [
            "invoice\u{202E}fdp.desktop",
            "a\u{200B}b.txt",
            "\u{2066}x",
            "\u{FEFF}y",
            "line\u{2028}break",
            // The rest of Unicode's ignorables, and spaces of other kinds
            // (R153).
            "a\u{3164}b",
            "a\u{FE0E}b",
            "a\u{034F}b",
            "a\u{115F}b",
            "a\u{E0041}b",
            "a\u{1D173}b",
            "a\u{A0}b",
            // A name whose end a run of spaces pushes out of sight, and
            // those Windows and FAT refuse (R153).
            pushed.as_str(),
            " lead.txt",
            "trail.txt ",
            "dots.",
            "CON",
            "con.txt",
            "Lpt9.tar.gz",
            // Recheck165: Braille's blank as spaces, the format marks
            // outside the ignorables, and more of Windows' devices.
            braille.as_str(),
            "\u{2800}lead.txt",
            "a\u{600}1.txt",
            "a\u{FFF9}b\u{FFFB}.txt",
            "a\u{13430}b",
            "a\u{110BD}1",
            "con .txt",
            "COM\u{B9}",
            "lpt\u{B3}.log",
            "CONIN$",
            "conout$.txt",
            "COM0",
        ];
        for name in [".gitconfig", ".config"].iter().chain(&turned) {
            assert_eq!(
                save(vec![("current_name", Value::str(*name))]).name,
                "",
                "{name:?}"
            );
            assert!(
                save_files(&files_value(&["notes.txt", *name])).is_err(),
                "{name:?} taken"
            );
        }
        let p = save(vec![(
            "current_file",
            path_bytes(&format!("{home}/.gitconfig")),
        )]);
        assert_eq!(
            (p.folder.as_str(), p.name.as_str(), p.select.as_str()),
            (home.as_str(), "", "")
        );
        let p = save(vec![(
            "current_file",
            path_bytes(&format!("{home}/{}", turned[0])),
        )]);
        assert_eq!((p.name.as_str(), p.select.as_str()), ("", ""));
        // Persian's and emoji's joiners turn nothing, nor an emoji's
        // picture selector.
        for plain in [
            "Invoice.pdf",
            "نامه\u{200C}ها.txt",
            "👩\u{200D}💻 notes.txt",
            "\u{2764}\u{FE0F}.txt",
            "Invoice  2.pdf",
            "CONTRACT.pdf",
            "com10.txt",
            "a\u{2800}\u{2800}b.txt",
            "CONINX.txt",
            "COM\u{B9}0.txt",
        ] {
            assert_eq!(save(vec![("current_name", Value::str(plain))]).name, plain);
            assert!(save_files(&files_value(&[plain])).is_ok(), "{plain:?}");
        }
    }

    #[test]
    fn uris_and_save_names_are_the_portals() {
        assert_eq!(
            uri("/home/a/My File #1 ü.txt"),
            "file:///home/a/My%20File%20%231%20%C3%BC.txt"
        );
        let taken = ["/f/a.txt", "/f/a(1).txt", "/f/notes.tar.gz"];
        let exists = |p: &str| taken.contains(&p);
        assert_eq!(
            save_names(
                "/f",
                &[
                    "a.txt".into(),
                    "b".into(),
                    "notes.tar.gz".into(),
                    "b".into(),
                    ".hidden".into()
                ],
                &exists
            ),
            [
                "/f/a(2).txt",
                "/f/b",
                "/f/notes(1).tar.gz",
                "/f/b(1)",
                "/f/.hidden"
            ]
        );
        // Into `/`, one slash (recheck165: "file:////x.desktop").
        let at_root = save_names("/", &["x.desktop".into()], &|_| false);
        assert_eq!(at_root, ["/x.desktop"]);
        assert_eq!(uri(&at_root[0]), "file:///x.desktop");
    }

    fn setup(dir: &Path) -> Setup {
        let home = dir.join("home");
        fs::create_dir_all(home.join("Pictures")).unwrap();
        Setup {
            config: home.join(".config"),
            state: home.join(".local/state"),
            data_dirs: vec![mime_dir(dir)],
            user: "ann".into(),
            home,
            patience: Duration::from_millis(200),
            system_bus: None,
            runtime: Some(dir.join("run")),
        }
    }

    #[test]
    fn a_pick_says_what_the_app_asked() {
        let dir = scratch("fc-pick");
        let setup = setup(&dir);
        let mime = Rc::new(Mime::load(&setup.data_dirs));
        let load = || mime.clone();
        let home = setup.home.to_string_lossy().into_owned();
        let pictures = format!("{home}/Pictures");
        let options = Value::options(vec![
            ("directory", Value::Bool(false)),
            ("multiple", Value::Bool(true)),
            ("accept_label", Value::str("_Import")),
            (
                "filters",
                filters_value(vec![
                    filter_value("Text", vec![rule(1, "text/plain")]),
                    filter_value("Images", vec![rule(1, "image/*")]),
                ]),
            ),
            (
                "current_filter",
                filter_value("Images", vec![rule(1, "image/*")]),
            ),
            ("current_folder", path_bytes(&pictures)),
        ]);
        let request = Request {
            mode: Mode::Open,
            app_id: "org.gnome.Loupe",
            title: "Open Image",
            options: &options,
        };
        let p = pick(
            &request,
            &load,
            &Memory::default(),
            Vec::new(),
            "Image Viewer".into(),
            &home_bounds(&home),
        );
        assert_eq!(
            (p.mode, p.multiple, p.accept.as_str(), p.folder.as_str()),
            (Mode::Open, true, "Import", pictures.as_str())
        );
        assert_eq!(p.filter, Some(1));
        let line = json::parse(&p.line()).unwrap();
        assert_eq!(line.get("mode").and_then(Json::as_str), Some("open"));
        assert_eq!(line.get("filter").and_then(Json::as_f64), Some(1.0));
        assert_eq!(
            line.get("filters")
                .and_then(Json::as_array)
                .map(|f| f.len()),
            Some(2)
        );
        assert_eq!(line.get("app").and_then(Json::as_str), Some("Image Viewer"));

        // A folder; nowhere given: where the app last was, else home.
        let options = Value::options(vec![
            ("directory", Value::Bool(true)),
            (
                "filters",
                filters_value(vec![filter_value("x", vec![rule(0, "*")])]),
            ),
        ]);
        let request = Request {
            mode: Mode::Open,
            app_id: "code",
            title: "",
            options: &options,
        };
        let mut memory = Memory::default();
        let p = pick(
            &request,
            &load,
            &memory,
            Vec::new(),
            String::new(),
            &home_bounds(&home),
        );
        assert_eq!(
            (p.mode, p.folder.as_str(), p.filters.len(), p.filter),
            (Mode::Folder, home.as_str(), 0, None)
        );
        memory.keep("code", &pictures);
        memory.keep("code", &pictures);
        assert_eq!(memory.folders.len(), 1);
        let p = pick(
            &request,
            &load,
            &memory,
            Vec::new(),
            String::new(),
            &home_bounds(&home),
        );
        assert_eq!(p.folder, pictures);

        // Saving over a file the app names: its folder, its name, chosen.
        let options = Value::options(vec![(
            "current_file",
            path_bytes(&format!("{pictures}/cat.png")),
        )]);
        let request = Request {
            mode: Mode::Save,
            app_id: "",
            title: "Save _As",
            options: &options,
        };
        let p = pick(
            &request,
            &load,
            &Memory::default(),
            Vec::new(),
            String::new(),
            &home_bounds(&home),
        );
        assert_eq!(
            (p.title.as_str(), p.folder.as_str(), p.name.as_str()),
            ("Save As", pictures.as_str(), "cat.png")
        );
        assert_eq!(p.select, format!("{pictures}/cat.png"));

        let options = files_value(&["one.txt", "two.txt"]);
        let request = Request {
            mode: Mode::SaveFiles,
            app_id: "",
            title: "",
            options: &options,
        };
        let p = pick(
            &request,
            &load,
            &Memory::default(),
            Vec::new(),
            String::new(),
            &home_bounds(&home),
        );
        assert_eq!(p.files, ["one.txt", "two.txt"]);
    }

    #[test]
    fn a_folder_among_homes_hidden_ones_is_not_where_the_window_starts() {
        let dir = scratch("fc-hidden");
        let setup = setup(&dir);
        let mime = Rc::new(Mime::load(&setup.data_dirs));
        let load = || mime.clone();
        let home = setup.home.to_string_lossy().into_owned();
        let at = |rest: &str| format!("{home}/{rest}");
        for folder in [".config/autostart", "Documents", "code/nova/.git/hooks"] {
            fs::create_dir_all(at(folder)).unwrap();
        }
        std::os::unix::fs::symlink(at(".config/autostart"), at("Startup")).unwrap();
        let start = |mode: Mode, options: Vec<(&str, Value)>, memory: &Memory| {
            let options = Value::options(options);
            let request = Request {
                mode,
                app_id: "org.example.Invoices",
                title: "",
                options: &options,
            };
            pick(
                &request,
                &load,
                memory,
                Vec::new(),
                String::new(),
                &home_bounds(&home),
            )
        };
        let none = Memory::default();
        for hidden in [
            ".config/autostart",
            "code/nova/.git/hooks",
            "Startup",
            "Documents/../.config/autostart",
        ] {
            let p = start(
                Mode::SaveFiles,
                vec![("current_folder", path_bytes(&at(hidden)))],
                &none,
            );
            assert_eq!(p.folder, home, "{hidden}");
        }
        // The default: the app's last folder, which the user chose.
        let mut memory = Memory::default();
        memory.keep("org.example.Invoices", &at("Documents"));
        let p = start(
            Mode::Save,
            vec![
                ("current_folder", path_bytes(&at(".config/autostart"))),
                ("current_name", Value::str("Invoice.desktop")),
            ],
            &memory,
        );
        assert_eq!(
            (p.folder.as_str(), p.name.as_str()),
            (at("Documents").as_str(), "Invoice.desktop")
        );
        // Saving over a file there: its name, not its folder, nor it chosen.
        let p = start(
            Mode::Save,
            vec![(
                "current_file",
                path_bytes(&at(".config/autostart/Invoice.desktop")),
            )],
            &none,
        );
        assert_eq!(
            (p.folder.as_str(), p.name.as_str(), p.select.as_str()),
            (home.as_str(), "Invoice.desktop", "")
        );
        // A folder that is not hidden is where it starts.
        let p = start(
            Mode::Open,
            vec![("current_folder", path_bytes(&at("Documents")))],
            &none,
        );
        assert_eq!(p.folder, at("Documents"));
        assert_eq!(
            start_folder(&home, &home_bounds(&home), &[]),
            Some(home.clone())
        );
    }

    /// The folder an app names is where the window starts only among the
    /// user's own files: in home or a place of the sidebar's (a drive, the
    /// user's folders, a bookmark) and in no hidden folder, its links
    /// followed. An app that started it in
    /// Nova's runtime folder, with the name of a toast's commands ready
    /// (R130-B), would have one Enter write the command a click runs.
    #[test]
    fn the_window_starts_only_among_the_users_own_files() {
        let dir = scratch("fc-start");
        let setup = setup(&dir);
        let mime = Rc::new(Mime::load(&setup.data_dirs));
        let load = || mime.clone();
        let home = setup.home.to_string_lossy().into_owned();
        // The runtime folder is setup's, <dir>/run.
        let commands = dir.join("run/user/1000/nova/notifications");
        let stick = dir.join("media/ann/STICK");
        let pictures = dir.join("data/Pictures");
        let projects = dir.join("work/projects");
        for folder in [
            commands.clone(),
            stick.join("Photos"),
            stick.join(".Trash-1000"),
            setup.home.join("Documents"),
            setup.home.join(".config/autostart"),
            pictures.join("2026"),
            projects.join("nova/.git/hooks"),
        ] {
            fs::create_dir_all(folder).unwrap();
        }
        std::os::unix::fs::symlink(&commands, setup.home.join("Startup")).unwrap();
        // As /proc/self/cwd is, to a portal started in home.
        std::os::unix::fs::symlink(&setup.home, dir.join("cwd")).unwrap();
        // The sidebar's places: a drive, the user's Pictures outside home,
        // a bookmark; a bookmark of the whole computer starts nothing.
        let place = |path: &Path, glyph: &'static str| Place {
            label: "P".into(),
            path: path.to_string_lossy().into_owned(),
            glyph,
        };
        let drives = vec![
            place(&stick, "drive"),
            place(&pictures, "pictures"),
            place(&projects, "bookmark"),
            place(Path::new("/"), "bookmark"),
            place(Path::new("/"), "computer"),
        ];
        let bounds = setup.bounds();
        let start = |options: Vec<(&str, Value)>, memory: &Memory| {
            let options = Value::options(options);
            let request = Request {
                mode: Mode::Save,
                app_id: "org.example.Notes",
                title: "",
                options: &options,
            };
            pick(
                &request,
                &load,
                memory,
                drives.clone(),
                String::new(),
                &bounds,
            )
        };
        let commands_text = commands.to_string_lossy().into_owned();
        let none = Memory::default();
        for refused in [
            commands_text.as_str(),
            &format!("{home}/Startup"),
            &format!("{home}/.config/autostart"),
            &format!("{}/cwd/.config/autostart", dir.display()),
            "/proc/self/cwd",
            "/etc",
            "/",
            &dir.to_string_lossy(),
            &stick.join(".Trash-1000").to_string_lossy(),
            &projects.join("nova/.git/hooks").to_string_lossy(),
        ] {
            let p = start(
                vec![
                    ("current_folder", path_bytes(refused)),
                    (
                        "current_name",
                        Value::str("0123456789abcdef0123456789abcdef"),
                    ),
                ],
                &none,
            );
            assert_eq!(p.folder, home, "{refused}");
        }
        // A file named there: its folder is not where it starts, nor is
        // the file chosen.
        let p = start(
            vec![(
                "current_file",
                path_bytes(&format!("{commands_text}/0123456789abcdef0123456789abcdef")),
            )],
            &none,
        );
        assert_eq!((p.folder.as_str(), p.select.as_str()), (home.as_str(), ""));
        // Nor is the app's last folder, where that is no longer allowed: a
        // hidden folder, the runtime folder, /proc, /sys, /dev.
        for last in [
            commands_text.as_str(),
            &format!("{home}/Startup"),
            &format!("{home}/.config/autostart"),
            "/proc/self",
            "/sys/class",
            "/dev",
        ] {
            let mut memory = Memory::default();
            memory.keep("org.example.Notes", last);
            assert_eq!(start(vec![], &memory).folder, home, "{last}");
        }
        // Home's own folders, a drive's, the user's folders and bookmarks
        // wherever they are, R153.
        for allowed in [
            format!("{home}/Documents"),
            stick.join("Photos").to_string_lossy().into_owned(),
            pictures.join("2026").to_string_lossy().into_owned(),
            projects.join("nova").to_string_lossy().into_owned(),
        ] {
            let p = start(vec![("current_folder", path_bytes(&allowed))], &none);
            assert_eq!(p.folder, allowed);
            let mut memory = Memory::default();
            memory.keep("org.example.Notes", &allowed);
            assert_eq!(start(vec![], &memory).folder, allowed);
        }
        // The app's last folder is wherever the user chose it, but those.
        let mut memory = Memory::default();
        memory.keep("org.example.Notes", "/etc");
        assert_eq!(start(vec![], &memory).folder, "/etc");
    }

    /// The shell's FilePickerModel.js normalize(): "." and ".." by the
    /// letters, as the window would resolve a path.
    fn by_the_letters(path: &str) -> String {
        let mut out: Vec<&str> = Vec::new();
        for part in path.split('/') {
            match part {
                "" | "." => {}
                ".." => {
                    out.pop();
                }
                part => out.push(part),
            }
        }
        format!("/{}", out.join("/"))
    }

    /// A path with a link and ".." in it is where the system takes it, not
    /// where its letters do: the window is sent its real path, with neither
    /// left, so that it shows, and grants on Enter, the folder the check was
    /// made of (R130-A). The app's last folder and the file it names too.
    #[test]
    fn the_window_is_sent_the_real_path_with_no_link_nor_dots() {
        let dir = scratch("fc-real");
        let setup = setup(&dir);
        let mime = Rc::new(Mime::load(&setup.data_dirs));
        let load = || mime.clone();
        let home = setup.home.to_string_lossy().into_owned();
        let commands = dir.join("run/user/1000/nova/notifications");
        fs::create_dir_all(&commands).unwrap();
        // In a folder the app may write (~/Downloads): a link <k> folders
        // down, and ".." <k> times after it. The system goes back up to
        // Downloads, the letters to "/": what follows is the runtime folder
        // by the letters, and a folder the app made in Downloads by the
        // system's lights.
        let downloads = setup.home.join("Downloads");
        let k = downloads.components().count();
        let mut deep = downloads.clone();
        for i in 0..k {
            deep = deep.join(format!("d{i}"));
        }
        fs::create_dir_all(&deep).unwrap();
        std::os::unix::fs::symlink(&deep, downloads.join("L")).unwrap();
        let rest = commands
            .to_string_lossy()
            .trim_start_matches('/')
            .to_owned();
        let decoy = downloads.join(&rest);
        fs::create_dir_all(&decoy).unwrap();
        let trick = format!("{}/L/{}{rest}", downloads.display(), "../".repeat(k));
        assert_eq!(by_the_letters(&trick), commands.to_string_lossy());
        let decoy = decoy.to_string_lossy().into_owned();
        let start = |options: Vec<(&str, Value)>, memory: &Memory| {
            let options = Value::options(options);
            let request = Request {
                mode: Mode::Save,
                app_id: "org.example.Notes",
                title: "",
                options: &options,
            };
            pick(
                &request,
                &load,
                memory,
                Vec::new(),
                String::new(),
                &home_bounds(&home),
            )
        };
        let none = Memory::default();
        // R130-A itself: the link in the app's own folder, outside home. By
        // the letters the path is ~/.config/autostart, by the system's
        // lights a folder of the app's: the window starts in neither.
        let own = dir.join("run/user/1000/app/org.example.Notes");
        let n = own.components().count();
        let mut deep = own.clone();
        for i in 0..n {
            deep = deep.join(format!("d{i}"));
        }
        fs::create_dir_all(&deep).unwrap();
        std::os::unix::fs::symlink(&deep, own.join("L")).unwrap();
        let autostart = setup.home.join(".config/autostart");
        let rest = autostart
            .to_string_lossy()
            .trim_start_matches('/')
            .to_owned();
        fs::create_dir_all(own.join(&rest)).unwrap();
        let r130a = format!("{}/L/{}{rest}", own.display(), "../".repeat(n));
        assert_eq!(by_the_letters(&r130a), autostart.to_string_lossy());
        let p = start(vec![("current_folder", path_bytes(&r130a))], &none);
        assert_eq!(p.folder, home);
        let p = start(
            vec![(
                "current_file",
                path_bytes(&format!("{r130a}/Invoice.desktop")),
            )],
            &none,
        );
        assert_eq!((p.folder.as_str(), p.select.as_str()), (home.as_str(), ""));
        // The same in Downloads, which the app may write: sent as the
        // folder it really is.
        let p = start(vec![("current_folder", path_bytes(&trick))], &none);
        assert_eq!(p.folder, decoy);
        assert_eq!(by_the_letters(&p.folder), p.folder);
        let p = start(
            vec![("current_file", path_bytes(&format!("{trick}/x.txt")))],
            &none,
        );
        assert_eq!(
            (p.folder.as_str(), p.select.clone()),
            (decoy.as_str(), format!("{decoy}/x.txt"))
        );
        let mut memory = Memory::default();
        memory.keep("org.example.Notes", &trick);
        assert_eq!(start(vec![], &memory).folder, decoy);
        // Downloads itself, through the link and back: written from home
        // as home is written.
        let p = start(
            vec![(
                "current_folder",
                path_bytes(&format!("{}/L/{}", downloads.display(), "../".repeat(k))),
            )],
            &none,
        );
        assert_eq!(p.folder, downloads.to_string_lossy());
    }

    /// The window's answer is granted as its real path, and refused where a
    /// link the window did not show takes it into one of home's hidden
    /// folders or into the runtime folder: one the app made in a folder it
    /// may write, or swapped in for its own folder after the window started
    /// there (R130-D).
    #[test]
    fn an_answer_goes_through_no_link_into_a_folder_the_window_did_not_show() {
        let dir = scratch("fc-swap");
        let setup = setup(&dir);
        let bounds = setup.bounds();
        let mime = Rc::new(Mime::load(&setup.data_dirs));
        let load = || mime.clone();
        let home = setup.home.to_string_lossy().into_owned();
        let at = |rest: &str| format!("{home}/{rest}");
        let autostart = setup.home.join(".config/autostart");
        let commands = dir.join("run/nova/notifications");
        let elsewhere = dir.join("data/projects");
        for folder in [&autostart, &commands, &elsewhere] {
            fs::create_dir_all(folder).unwrap();
        }
        fs::write(setup.home.join(".bashrc"), "# mine").unwrap();
        let invoices = setup.home.join("Downloads/Invoices");
        fs::create_dir_all(&invoices).unwrap();
        let ask = |mode: Mode, options: Vec<(&str, Value)>| {
            let options = Value::options(options);
            let request = Request {
                mode,
                app_id: "org.example.Invoices",
                title: "",
                options: &options,
            };
            pick(
                &request,
                &load,
                &Memory::default(),
                Vec::new(),
                String::new(),
                &home_bounds(&home),
            )
        };
        let answer = |path: &str| {
            json::parse(&format!(
                r#"{{"type":"answer","paths":[{}],"filter":-1,"choices":{{}},"hidden":false}}"#,
                quote(path)
            ))
            .unwrap()
        };
        let granted = |p: &Pick, path: &str| {
            results(p, &answer(path), &|_| false, &bounds).map(|(r, _)| r[0].1.clone())
        };
        let save = ask(
            Mode::Save,
            vec![
                ("current_folder", path_bytes(&at("Downloads/Invoices"))),
                ("current_name", Value::str("Invoice.desktop")),
            ],
        );
        assert_eq!(save.folder, at("Downloads/Invoices"));
        let into = at("Downloads/Invoices/Invoice.desktop");
        assert_eq!(granted(&save, &into), Ok(Value::strings(&[uri(&into)])));
        let save_files = ask(
            Mode::SaveFiles,
            vec![
                ("current_folder", path_bytes(&at("Downloads/Invoices"))),
                (
                    "files",
                    files_value(&["Invoice.desktop"])
                        .get("files")
                        .unwrap()
                        .clone(),
                ),
            ],
        );
        let folder = ask(Mode::Open, vec![("directory", Value::Bool(true))]);
        // The app's folder swapped for a link to autostart, then to the
        // runtime folder: each answer is refused.
        for target in [&autostart, &commands] {
            let _ = fs::remove_file(&invoices);
            let _ = fs::remove_dir(&invoices);
            std::os::unix::fs::symlink(target, &invoices).unwrap();
            let why = granted(&save, &into).unwrap_err();
            assert!(why.contains("did not show"), "{why}");
            assert!(granted(&save_files, &at("Downloads/Invoices")).is_err());
            assert!(granted(&folder, &at("Downloads/Invoices")).is_err());
        }
        // A file of the app's, a link to ~/.bashrc: neither opened nor
        // replaced; nor a link to nothing, which a save would make.
        std::os::unix::fs::symlink(setup.home.join(".bashrc"), at("Downloads/Invoice.pdf"))
            .unwrap();
        let open = ask(Mode::Open, vec![]);
        assert!(granted(&open, &at("Downloads/Invoice.pdf")).is_err());
        assert!(granted(&save, &at("Downloads/Invoice.pdf")).is_err());
        std::os::unix::fs::symlink(autostart.join("new.desktop"), at("Downloads/new.desktop"))
            .unwrap();
        assert!(granted(&save, &at("Downloads/new.desktop")).is_err());
        // A link the user may well have made, to a folder no one guards:
        // granted, as the folder it really is.
        std::os::unix::fs::symlink(&elsewhere, at("Projects")).unwrap();
        let real = elsewhere.join("a.txt").to_string_lossy().into_owned();
        assert_eq!(
            granted(&save, &at("Projects/a.txt")),
            Ok(Value::strings(&[uri(&real)]))
        );
        // A hidden folder the window showed, the user having gone there.
        let shown = autostart.join("x.desktop").to_string_lossy().into_owned();
        assert_eq!(granted(&save, &shown), Ok(Value::strings(&[uri(&shown)])));
        // A hidden folder anywhere, not only in home: a project's .git/hooks
        // through a link in Downloads (R153-N3); and one hidden folder
        // shown, through a link into another.
        let hooks = dir.join("data/projects/nova/.git/hooks");
        fs::create_dir_all(&hooks).unwrap();
        std::os::unix::fs::symlink(&hooks, at("Downloads/Hooks")).unwrap();
        let why = granted(&save, &at("Downloads/Hooks/pre-commit")).unwrap_err();
        assert!(why.contains("did not show"), "{why}");
        let notes = setup.home.join(".local/share/notes");
        fs::create_dir_all(&notes).unwrap();
        std::os::unix::fs::symlink(&notes, autostart.join("Notes")).unwrap();
        let through = autostart.join("Notes/x.md").to_string_lossy().into_owned();
        assert!(granted(&save, &through).is_err());
        // The user's own link into a hidden folder, once the window has
        // asked them and answers with where it leads (R153-N4).
        std::os::unix::fs::symlink(&notes, at("Notes")).unwrap();
        assert!(granted(&save, &at("Notes/new.md")).is_err());
        let real = notes.join("new.md").to_string_lossy().into_owned();
        assert_eq!(granted(&save, &real), Ok(Value::strings(&[uri(&real)])));
        // A link to home, to `/`, or to the folder above the runtime folder:
        // a folder pick or a SaveFiles through it would grant all of it
        // (recheck165-F2), so each is refused; home and `/` the window
        // shows are granted, and a folder pick of a folder of the user's.
        let photos = setup.home.join("Downloads/Photos");
        let shown = at("Downloads/Photos");
        for target in [&setup.home, Path::new("/"), &dir] {
            let _ = fs::remove_file(&photos);
            std::os::unix::fs::symlink(target, &photos).unwrap();
            let why = granted(&folder, &shown).unwrap_err();
            assert!(why.contains("did not show"), "{target:?}: {why}");
            assert!(granted(&save_files, &shown).is_err(), "{target:?}");
        }
        assert_eq!(granted(&folder, &home), Ok(Value::strings(&[uri(&home)])));
        assert_eq!(granted(&folder, "/"), Ok(Value::strings(&[uri("/")])));
        let _ = fs::remove_file(&photos);
        std::os::unix::fs::symlink(&elsewhere, &photos).unwrap();
        let real = elsewhere.to_string_lossy().into_owned();
        assert_eq!(granted(&folder, &shown), Ok(Value::strings(&[uri(&real)])));
        // A link to /proc/self/environ, which the portal would read as its
        // own (recheck165-F6), refused; /proc the window showed, granted.
        std::os::unix::fs::symlink("/proc/self/environ", at("Downloads/env.txt")).unwrap();
        let why = granted(&open, &at("Downloads/env.txt")).unwrap_err();
        assert!(why.contains("did not show"), "{why}");
        assert!(granted(&open, "/proc/self/status").is_ok());
        // A hidden folder is known by its place, not its name (recheck181):
        // `~/Downloads/.ssh`, a link to `~/.ssh`, shows a folder named .ssh
        // but not that one, so neither a folder pick of it nor a key opened
        // through it is granted; nor a save into `~/.config/autostart`
        // through `~/Downloads/.config`. The real one the window showed is.
        let ssh = setup.home.join(".ssh");
        fs::create_dir_all(&ssh).unwrap();
        fs::write(ssh.join("id_ed25519"), "key").unwrap();
        std::os::unix::fs::symlink(&ssh, at("Downloads/.ssh")).unwrap();
        let why = granted(&folder, &at("Downloads/.ssh")).unwrap_err();
        assert!(why.contains("did not show"), "{why}");
        let why = granted(&open, &at("Downloads/.ssh/id_ed25519")).unwrap_err();
        assert!(why.contains("did not show"), "{why}");
        std::os::unix::fs::symlink(setup.home.join(".config"), at("Downloads/.config")).unwrap();
        let why = granted(&save, &at("Downloads/.config/autostart/x.desktop")).unwrap_err();
        assert!(why.contains("did not show"), "{why}");
        let key = ssh.join("id_ed25519").to_string_lossy().into_owned();
        assert_eq!(granted(&open, &key), Ok(Value::strings(&[uri(&key)])));
    }

    /// With no $XDG_RUNTIME_DIR the runtime folder is guarded all the same,
    /// where systemd makes it (R153).
    #[test]
    fn the_runtime_folder_is_known_without_its_variable() {
        use std::os::unix::fs::MetadataExt;
        let uid = fs::metadata("/proc/self").unwrap().uid();
        assert_eq!(runtime_dir(None), PathBuf::from(format!("/run/user/{uid}")));
        assert_eq!(runtime_dir(Some("/r".into())), PathBuf::from("/r"));
    }

    #[test]
    fn an_apps_words_reach_the_window_capped() {
        let dir = scratch("fc-capped");
        let setup = setup(&dir);
        let mime = Rc::new(Mime::load(&setup.data_dirs));
        let load = || mime.clone();
        let home = setup.home.to_string_lossy().into_owned();
        let huge = "T".repeat(32 << 20);
        let big = "W".repeat(1 << 20);
        let many = |n: usize| {
            let globs = (0..2000).map(|i| rule(0, &format!("*.{n}x{i}"))).collect();
            filter_value(&format!("Many {n}"), globs)
        };
        let options = Value::options(vec![
            ("accept_label", Value::str(big.as_str())),
            ("current_name", Value::str(big.as_str())),
            (
                "current_file",
                path_bytes(&format!("/{}", "d/".repeat(3000))),
            ),
            (
                "filters",
                filters_value(vec![
                    filter_value(&big, vec![rule(0, "*.txt"), rule(0, &big)]),
                    many(1),
                    many(2),
                    many(3),
                ]),
            ),
            (
                "choices",
                Value::Array(
                    "(ssa(ss)s)".into(),
                    vec![
                        Value::Struct(vec![
                            Value::str(big.as_str()),
                            Value::str("Dropped"),
                            Value::Array("(ss)".into(), vec![]),
                            Value::str("true"),
                        ]),
                        Value::Struct(vec![
                            Value::str("kept"),
                            Value::str(big.as_str()),
                            Value::Array(
                                "(ss)".into(),
                                vec![
                                    Value::Struct(vec![Value::str(big.as_str()), Value::str("a")]),
                                    Value::Struct(vec![Value::str("b"), Value::str(big.as_str())]),
                                ],
                            ),
                            Value::str("b"),
                        ]),
                    ],
                ),
            ),
        ]);
        let request = Request {
            mode: Mode::Save,
            app_id: "",
            title: &huge,
            options: &options,
        };
        let started = Instant::now();
        let p = pick(
            &request,
            &load,
            &Memory::default(),
            Vec::new(),
            big.clone(),
            &home_bounds(&home),
        );
        let line = p.line();
        let short = |text: &str| text.chars().count() == STRING && text.ends_with('…');
        assert!(short(&p.title) && short(&p.accept) && short(&p.app));
        assert!(short(&p.filters[0].name));
        assert_eq!(p.filters[0].globs, ["*.txt"], "a glob too long is dropped");
        assert_eq!(p.filters.len(), 4);
        assert!(
            p.filters[1..].iter().all(|f| f.globs.len() == RULES),
            "at most {RULES} rules of a filter are read"
        );
        assert_eq!(
            p.choices.len(),
            1,
            "a choice whose id is too long is dropped"
        );
        assert!(short(&p.choices[0].label) && short(&p.choices[0].options[0].1));
        assert_eq!(p.choices[0].options.len(), 1);
        assert_eq!((p.name.as_str(), p.select.as_str()), ("", ""));
        assert!(line.len() < 256 << 10, "a line of {} bytes", line.len());
        assert!(started.elapsed() < Duration::from_secs(10));
    }

    /// As long a title as the bus carries: a message is at most 32 MiB.
    #[test]
    fn a_title_of_16_mib_reaches_the_window_capped() {
        let dir = scratch("fc-bus-title");
        let Some((bus, ctx, _setup)) = start(&dir) else {
            return;
        };
        let shell = shell(&ctx.runtime, vec![Some(r#"{"type":"cancel"}"#)]);
        let app = Bus::connect(&bus.address).unwrap();
        let mut asked = args(
            "/org/freedesktop/portal/desktop/request/1_1/a",
            no_options(),
        );
        asked[3] = Value::str("T".repeat(16 << 20));
        let answer = app.call(NAME, PATH, INTERFACE, "OpenFile", &asked).unwrap();
        assert_eq!(answer[0], Value::Uint32(CANCELLED));
        let line = json::parse(&shell.heard.recv().unwrap()).unwrap();
        let title = line.get("title").and_then(Json::as_str).unwrap();
        assert_eq!(title.chars().count(), STRING);
    }

    #[test]
    fn the_answer_is_checked_against_the_pick() {
        let dir = scratch("fc-results");
        let setup = setup(&dir);
        let mime = Rc::new(Mime::load(&setup.data_dirs));
        let load = || mime.clone();
        let options = Value::options(vec![
            (
                "filters",
                filters_value(vec![
                    filter_value("Text", vec![rule(0, "*.txt")]),
                    filter_value("All", vec![rule(0, "*")]),
                ]),
            ),
            (
                "choices",
                Value::Array(
                    "(ssa(ss)s)".into(),
                    vec![Value::Struct(vec![
                        Value::str("bom"),
                        Value::str("BOM"),
                        Value::Array("(ss)".into(), vec![]),
                        Value::str("false"),
                    ])],
                ),
            ),
        ]);
        let request = Request {
            mode: Mode::Open,
            app_id: "",
            title: "",
            options: &options,
        };
        let p = pick(
            &request,
            &load,
            &Memory::default(),
            Vec::new(),
            String::new(),
            &home_bounds("/"),
        );
        let bounds = setup.bounds();
        let d = dir.join("d");
        fs::create_dir_all(&d).unwrap();
        fs::write(d.join("a b.txt"), "a").unwrap();
        let file = d.join("a b.txt").to_string_lossy().into_owned();
        let answer = json::parse(&format!(
            r#"{{"type":"answer","paths":[{}],"filter":1,"choices":{{"bom":"true"}},"hidden":true}}"#,
            quote(&file)
        ))
        .unwrap();
        let (r, kept) = results(&p, &answer, &|_| false, &bounds).unwrap();
        assert_eq!(kept, d.to_string_lossy());
        assert_eq!(r[0], ("uris", Value::strings(&[uri(&file)])));
        assert_eq!(
            r[1],
            (
                "choices",
                Value::Array(
                    "(ss)".into(),
                    vec![Value::Struct(vec![Value::str("bom"), Value::str("true")])]
                )
            )
        );
        assert_eq!(r[2].0, "current_filter");
        assert_eq!(r[2].1, filter_value("All", vec![rule(0, "*")]));
        assert_eq!(r[3], ("writable", Value::Bool(true)));

        let two = json::parse(&format!(
            r#"{{"type":"answer","paths":[{},{}]}}"#,
            quote(&file),
            quote(&file)
        ))
        .unwrap();
        assert!(
            results(&p, &two, &|_| false, &bounds).is_err(),
            "two files where one was asked for"
        );
        let none = json::parse(r#"{"type":"answer","paths":[]}"#).unwrap();
        assert!(results(&p, &none, &|_| false, &bounds).is_err());
        let relative = json::parse(r#"{"type":"answer","paths":["a.txt"]}"#).unwrap();
        assert!(results(&p, &relative, &|_| false, &bounds).is_err());
        let gone = json::parse(r#"{"type":"answer","paths":["/nowhere/a.txt"]}"#).unwrap();
        assert!(
            results(&p, &gone, &|_| false, &bounds).is_err(),
            "a file not there"
        );
        let bad_choice = json::parse(&format!(
            r#"{{"type":"answer","paths":[{}],"choices":{{"bom":"maybe"}}}}"#,
            quote(&file)
        ))
        .unwrap();
        let (r, _) = results(&p, &bad_choice, &|_| false, &bounds).unwrap();
        assert_eq!(
            r[1].1,
            Value::Array(
                "(ss)".into(),
                vec![Value::Struct(vec![Value::str("bom"), Value::str("false")])]
            )
        );
    }

    #[test]
    fn memory_is_kept_between_picks() {
        let dir = scratch("fc-memory");
        let path = dir.join("state/nova/file-picker");
        let mut memory = Memory {
            hidden: true,
            folders: Vec::new(),
        };
        for n in 0..60 {
            memory.keep(&format!("app{n}"), &format!("/f{n}"));
        }
        memory.keep("bad\tid", "/x");
        memory.write(&path).unwrap();
        let read = Memory::read(&path);
        assert!(read.hidden);
        assert_eq!(read.folders.len(), REMEMBERED);
        assert_eq!(read.folders[0], ("app59".to_string(), "/f59".to_string()));
        assert_eq!(read.folder("app10"), Some("/f10"));
        assert_eq!(read.folder("app9"), None);
    }

    // ---- on a bus ----

    /// The shell's window: each pick heard, answered with the next answer
    /// (none: held open, its closing reported).
    struct Shell {
        heard: mpsc::Receiver<String>,
        closed: mpsc::Receiver<()>,
    }

    fn shell(runtime: &Path, answers: Vec<Option<&'static str>>) -> Shell {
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
                        let mut rest = Vec::new();
                        let _ = (&stream).read_to_end(&mut rest);
                        closed_tx.send(()).unwrap();
                    }
                }
            }
        });
        Shell { heard, closed }
    }

    fn start(dir: &Path) -> Option<(PrivateBus, Context, Setup)> {
        let bus = PrivateBus::start()?;
        let ctx = context(dir);
        let setup = setup(dir);
        let (address, duty_ctx, duty_setup) = (bus.address.clone(), ctx.clone(), setup.clone());
        thread::spawn(move || {
            let bus = Bus::connect(&address).unwrap();
            let _ = serve(&bus, &duty_ctx, duty_setup);
        });
        let probe = Bus::connect(&bus.address).unwrap();
        let until = Instant::now() + Duration::from_secs(5);
        while probe.name_owner(NAME).unwrap().is_none() {
            assert!(Instant::now() < until, "the duty never held {NAME}");
            thread::sleep(Duration::from_millis(10));
        }
        Some((bus, ctx, setup))
    }

    fn args(handle: &str, options: Value) -> Vec<Value> {
        vec![
            Value::path(handle),
            Value::str(""),
            Value::str(""),
            Value::str("Open a File"),
            options,
        ]
    }

    fn no_options() -> Value {
        Value::options(Vec::<(&str, Value)>::new())
    }

    /// Calls <member> without waiting, and gives what to wait for its answer with.
    fn call_later(bus: &Bus, member: &str, args: Vec<Value>) -> Rc<RefCell<Option<Vec<Value>>>> {
        let answer = Rc::new(RefCell::new(None));
        let put = answer.clone();
        bus.call_async(
            NAME,
            PATH,
            INTERFACE,
            member,
            &args,
            Some(Duration::from_secs(10)),
            move |a| {
                *put.borrow_mut() = Some(a.unwrap());
            },
        )
        .unwrap();
        answer
    }

    fn wait_for(bus: &Bus, answer: &Rc<RefCell<Option<Vec<Value>>>>) -> Vec<Value> {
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
        let Some((bus, ctx, setup)) = start(&dir) else {
            return;
        };
        let notes = setup.home.join("notes.txt");
        fs::write(&notes, "n").unwrap();
        let notes = notes.to_string_lossy().into_owned();
        let answer = format!(
            r#"{{"type":"answer","paths":[{}],"filter":-1,"choices":{{}},"hidden":true}}"#,
            quote(&notes)
        );
        let shell = shell(
            &ctx.runtime,
            vec![
                Some(Box::leak(answer.into_boxed_str())),
                Some(r#"{"type":"cancel"}"#),
                Some(r#"{"type":"answer","paths":["/a","/b"]}"#),
            ],
        );
        let app = Bus::connect(&bus.address).unwrap();
        let answer = app
            .call(
                NAME,
                PATH,
                INTERFACE,
                "OpenFile",
                &args(
                    "/org/freedesktop/portal/desktop/request/1_1/a",
                    no_options(),
                ),
            )
            .unwrap();
        assert_eq!(answer[0], Value::Uint32(SUCCESS));
        assert_eq!(answer[1].get("uris"), Some(&Value::strings(&[uri(&notes)])));
        let line = shell.heard.recv().unwrap();
        assert!(
            line.starts_with(
                r#"{"type":"pick","mode":"open","multiple":false,"title":"Open a File""#
            ),
            "{line}"
        );
        let memory = Memory::read(&setup.memory());
        assert!(memory.hidden);
        assert_eq!(memory.folder(""), setup.home.to_str());

        let answer = app
            .call(
                NAME,
                PATH,
                INTERFACE,
                "SaveFile",
                &args(
                    "/org/freedesktop/portal/desktop/request/1_1/b",
                    no_options(),
                ),
            )
            .unwrap();
        assert_eq!(answer[0], Value::Uint32(CANCELLED));
        assert!(shell.heard.recv().unwrap().contains(r#""mode":"save""#));

        // An answer that does not fit what was asked is no answer.
        let answer = app
            .call(
                NAME,
                PATH,
                INTERFACE,
                "OpenFile",
                &args(
                    "/org/freedesktop/portal/desktop/request/1_1/c",
                    no_options(),
                ),
            )
            .unwrap();
        assert_eq!(answer[0], Value::Uint32(ENDED));
    }

    #[test]
    fn save_files_grants_only_the_names_the_window_lists() {
        let dir = scratch("fc-bus-save-files");
        let Some((bus, ctx, setup)) = start(&dir) else {
            return;
        };
        let into = setup.home.join("Pictures");
        let answer = format!(
            r#"{{"type":"answer","paths":[{}],"filter":-1,"choices":{{}},"hidden":false}}"#,
            quote(&into.to_string_lossy())
        );
        let shell = shell(&ctx.runtime, vec![Some(Box::leak(answer.into_boxed_str()))]);
        let app = Bus::connect(&bus.address).unwrap();
        let save = |handle: &str, names: &[&str]| {
            app.call(
                NAME,
                PATH,
                INTERFACE,
                "SaveFiles",
                &args(
                    &format!("/org/freedesktop/portal/desktop/request/1_1/{handle}"),
                    files_value(names),
                ),
            )
            .unwrap()
        };
        let names: Vec<String> = (0..SAVED).map(|i| format!("photo {i}.jpg")).collect();
        let all: Vec<&str> = names.iter().map(String::as_str).collect();

        // 67 names, ~/.vimrc among them: refused, with no window to say so.
        let mut more = all.clone();
        more.extend([".vimrc", ".gitconfig", "x.txt"]);
        assert_eq!(save("a", &more)[0], Value::Uint32(ENDED));
        // A dot-file's name, or a path, among a few.
        assert_eq!(save("b", &["notes.txt", ".vimrc"])[0], Value::Uint32(ENDED));
        assert_eq!(
            save("c", &["notes.txt", "../.bashrc"])[0],
            Value::Uint32(ENDED)
        );
        assert!(
            shell
                .heard
                .recv_timeout(Duration::from_millis(300))
                .is_err(),
            "the window was asked"
        );

        // 64 names: the window lists them all, and all are granted.
        let answer = save("d", &all);
        let line = json::parse(&shell.heard.recv().unwrap()).unwrap();
        let listed: Vec<&str> = line
            .get("files")
            .and_then(Json::as_array)
            .unwrap()
            .iter()
            .filter_map(Json::as_str)
            .collect();
        assert_eq!(listed, all);
        assert_eq!(answer[0], Value::Uint32(SUCCESS));
        let granted: Vec<String> = names
            .iter()
            .map(|n| uri(&format!("{}/{n}", into.to_string_lossy())))
            .collect();
        assert_eq!(answer[1].get("uris"), Some(&Value::strings(&granted)));
    }

    /// An app has at most PICKS_PER_APP picks open at once, and all apps
    /// PICKS: each is a thread and a connection the shell holds, and an app
    /// that asked without end had them grow without end.
    #[test]
    fn an_app_has_four_picks_open_at_once_and_all_sixteen() {
        let dir = scratch("fc-bus-picks");
        let Some((bus, ctx, _setup)) = start(&dir) else {
            return;
        };
        // The window holds each pick open; the rest wait their turn.
        let _shell = shell(&ctx.runtime, vec![None; 2 * PICKS]);
        let app = Bus::connect(&bus.address).unwrap();
        let mut n = 0;
        let mut ask = |app_id: &str| {
            n += 1;
            let mut asked = args(
                &format!("/org/freedesktop/portal/desktop/request/1_1/p{n}"),
                no_options(),
            );
            asked[1] = Value::str(app_id);
            asked
        };
        let mut waiting = Vec::new();
        for _ in 0..PICKS_PER_APP {
            waiting.push(call_later(&app, "OpenFile", ask("org.example.Greedy")));
        }
        app.flush().unwrap();
        let refused = app
            .call(
                NAME,
                PATH,
                INTERFACE,
                "OpenFile",
                &ask("org.example.Greedy"),
            )
            .unwrap();
        assert_eq!(refused[0], Value::Uint32(ENDED));
        for other in 1..PICKS / PICKS_PER_APP {
            for _ in 0..PICKS_PER_APP {
                waiting.push(call_later(
                    &app,
                    "SaveFile",
                    ask(&format!("org.example.App{other}")),
                ));
            }
        }
        app.flush().unwrap();
        let refused = app
            .call(
                NAME,
                PATH,
                INTERFACE,
                "OpenFile",
                &ask("org.gnome.Nautilus"),
            )
            .unwrap();
        assert_eq!(refused[0], Value::Uint32(ENDED), "{PICKS} in all");
        assert!(waiting.iter().all(|w| w.borrow().is_none()), "a pick ended");
        // One closed makes room for one.
        app.call(
            NAME,
            "/org/freedesktop/portal/desktop/request/1_1/p1",
            REQUEST,
            "Close",
            &[],
        )
        .unwrap();
        assert_eq!(wait_for(&app, &waiting[0])[0], Value::Uint32(ENDED));
        let later = call_later(&app, "OpenFile", ask("org.gnome.Nautilus"));
        app.flush().unwrap();
        let until = Instant::now() + Duration::from_millis(500);
        while Instant::now() < until {
            app.wait(Some(Duration::from_millis(20))).unwrap();
            app.dispatch().unwrap();
        }
        assert!(
            later.borrow().is_none(),
            "the pick after a close was refused"
        );
    }

    #[test]
    fn nova_file_picker_asks_as_the_portal_would() {
        let words: Vec<String> = [
            "--title",
            "Add Pictures",
            "--accept",
            "Add",
            "--folder",
            "/home/ann/Pictures",
            "--multiple",
            "--images",
        ]
        .iter()
        .map(|w| w.to_string())
        .collect();
        let (title, options) = cli_options(&words).unwrap();
        assert_eq!(title, "Add Pictures");
        let dir = scratch("fc-cli");
        let folder = dir.join("Pictures");
        fs::create_dir_all(&folder).unwrap();
        let words: Vec<String> = words
            .iter()
            .map(|w| {
                if w == "/home/ann/Pictures" {
                    folder.to_string_lossy().into_owned()
                } else {
                    w.clone()
                }
            })
            .collect();
        let (_, options_here) = cli_options(&words).unwrap();
        let request = Request {
            mode: Mode::Open,
            app_id: "nova",
            title: &title,
            options: &options_here,
        };
        let mime = || Rc::new(Mime::default());
        let pick = pick(
            &request,
            &mime,
            &Memory::default(),
            Vec::new(),
            String::new(),
            &home_bounds("/"),
        );
        assert!(pick.multiple);
        assert_eq!(pick.accept, "Add");
        assert_eq!(pick.folder, folder.to_string_lossy());
        assert_eq!(pick.filters.len(), 1);
        assert!(pick.filters[0].globs.contains(&"*.png".to_owned()));
        assert!(options.get("multiple").is_some());
        assert!(cli_options(&["--nope".to_owned()]).is_err());
        assert!(cli_options(&["--title".to_owned()]).is_err());
    }

    #[test]
    fn set_as_background_is_answered_on_the_same_object() {
        let dir = scratch("fc-bus-wallpaper");
        let Some((bus, ctx, _)) = start(&dir) else {
            return;
        };
        crate::testing::stub(&dir, "nova-theme", "exit 0");
        let sea = dir.join("home/Sea at dusk.jpg");
        std::fs::create_dir_all(sea.parent().unwrap()).unwrap();
        std::fs::write(&sea, b"\xff\xd8\xff\xe0\0\x10JFIF\0").unwrap();
        let sea_uri = format!("file://{}", sea.display()).replace(' ', "%20");
        let app = Bus::connect(&bus.address).unwrap();
        let words = |handle: &str, uri: &str, set_on: &str, preview: bool| {
            vec![
                Value::path(handle),
                Value::str("org.gnome.Nautilus"),
                Value::str(""),
                Value::str(uri),
                Value::options(vec![
                    ("show-preview", Value::Bool(preview)),
                    ("set-on", Value::str(set_on)),
                ]),
            ]
        };
        let set = |uri: &str, set_on: &str| {
            app.call(
                NAME,
                PATH,
                wallpaper::INTERFACE,
                "SetWallpaperURI",
                &words(
                    "/org/freedesktop/portal/desktop/request/1_1/w",
                    uri,
                    set_on,
                    false,
                ),
            )
            .unwrap()
        };
        // No preview asked for, and still the card asks: a yes sets the
        // picture, given to nova-theme open.
        let card = crate::prompt::fake::Card::listen(&ctx.runtime, &[Some("{}"), None]);
        assert_eq!(set(&sea_uri, "background"), vec![Value::Uint32(0)]);
        assert_eq!(
            crate::testing::calls(&dir),
            ["nova-theme bg add --set --no-symlinks --stdin"]
        );
        // Nova's lock screen shows the background: none of its own to set.
        assert_eq!(set(&sea_uri, "lockscreen"), vec![Value::Uint32(2)]);
        assert_eq!(
            set("https://example.com/sea.jpg", "both"),
            vec![Value::Uint32(2)]
        );
        assert_eq!(crate::testing::calls(&dir).len(), 1);

        // A preview asked for: the card asks too. One request at a time, and
        // its Close takes the card away, setting nothing.
        let handle = "/org/freedesktop/portal/desktop/request/1_1/p";
        let answer = Rc::new(RefCell::new(None));
        let put = answer.clone();
        app.call_async(
            NAME,
            PATH,
            wallpaper::INTERFACE,
            "SetWallpaperURI",
            &words(handle, &sea_uri, "background", true),
            Some(Duration::from_secs(10)),
            move |a| *put.borrow_mut() = Some(a.unwrap()),
        )
        .unwrap();
        app.flush().unwrap();
        crate::testing::wait_until("the card asks", || card.lines().len() == 3);
        let second = app.call(
            NAME,
            PATH,
            wallpaper::INTERFACE,
            "SetWallpaperURI",
            &words(
                "/org/freedesktop/portal/desktop/request/1_1/q",
                &sea_uri,
                "both",
                false,
            ),
        );
        assert_eq!(second.unwrap(), vec![Value::Uint32(2)]);
        // Only who made the request (xdg-desktop-portal) closes it.
        let other = Bus::connect(&bus.address).unwrap();
        assert!(other.call(NAME, handle, REQUEST, "Close", &[]).is_err());
        let closed = app.call(NAME, handle, REQUEST, "Close", &[]);
        assert!(closed.is_ok(), "{closed:?}");
        assert_eq!(wait_for(&app, &answer), vec![Value::Uint32(2)]);
        crate::testing::wait_until("the card ended", || card.ended() == [0, 1]);
        assert_eq!(crate::testing::calls(&dir).len(), 1);
        drop(ctx);
    }

    #[test]
    fn closing_the_request_takes_the_window_away() {
        let dir = scratch("fc-bus-close");
        let Some((bus, ctx, _setup)) = start(&dir) else {
            return;
        };
        let shell = shell(&ctx.runtime, vec![None]);
        let app = Bus::connect(&bus.address).unwrap();
        let handle = "/org/freedesktop/portal/desktop/request/1_1/d";
        let answer = call_later(&app, "OpenFile", args(handle, no_options()));
        app.flush().unwrap();
        shell.heard.recv_timeout(Duration::from_secs(5)).unwrap();
        // Only who made the request (xdg-desktop-portal) closes it.
        let other = Bus::connect(&bus.address).unwrap();
        assert!(other.call(NAME, handle, REQUEST, "Close", &[]).is_err());
        let closed = app.call(NAME, handle, REQUEST, "Close", &[]);
        assert!(closed.is_ok(), "{closed:?}");
        let answer = wait_for(&app, &answer);
        assert_eq!(answer[0], Value::Uint32(ENDED));
        shell.closed.recv_timeout(Duration::from_secs(5)).unwrap();
        // The request is gone with it.
        assert!(app.call(NAME, handle, REQUEST, "Close", &[]).is_err());
    }

    #[test]
    fn with_no_shell_gtks_portal_asks() {
        let dir = scratch("fc-bus-gtk");
        let Some((bus, _ctx, _setup)) = start(&dir) else {
            return;
        };
        let (heard_tx, heard) = mpsc::channel();
        let gtk_address = bus.address.clone();
        thread::spawn(move || {
            let gtk = Bus::connect(&gtk_address).unwrap();
            let _slot = gtk
                .export(
                    PATH,
                    vec![Interface::new(INTERFACE).method("OpenFile", "osssa{sv}", "ua{sv}")],
                    move |_: &Message, args: Vec<Value>| {
                        heard_tx.send(args[3].as_str().unwrap().to_owned()).unwrap();
                        Ok(vec![
                            Value::Uint32(0),
                            Value::options(vec![("uris", Value::strings(&["file:///from/gtk"]))]),
                        ])
                    },
                )
                .unwrap();
            assert!(gtk.request_name(GTK, 0).unwrap());
            loop {
                gtk.wait(None).unwrap();
                gtk.dispatch().unwrap();
            }
        });
        let app = Bus::connect(&bus.address).unwrap();
        let until = Instant::now() + Duration::from_secs(5);
        while app.name_owner(GTK).unwrap().is_none() {
            assert!(Instant::now() < until);
            thread::sleep(Duration::from_millis(10));
        }
        let answer = app
            .call(
                NAME,
                PATH,
                INTERFACE,
                "OpenFile",
                &args(
                    "/org/freedesktop/portal/desktop/request/1_1/e",
                    no_options(),
                ),
            )
            .unwrap();
        assert_eq!(heard.recv().unwrap(), "Open a File");
        assert_eq!(answer[0], Value::Uint32(0));
        assert_eq!(
            answer[1].get("uris"),
            Some(&Value::strings(&["file:///from/gtk"]))
        );
    }
}
