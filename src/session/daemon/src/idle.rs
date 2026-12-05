//! Keeps the screen awake while an app asks to (org.freedesktop.ScreenSaver).
//!
//! Video players, calls, games and file transfers ask the desktop to keep the
//! screen on through org.freedesktop.ScreenSaver: directly, or through the
//! desktop portal's Inhibit, which xdg-desktop-portal-gtk passes on to it. The
//! shell's idle timer only sees Wayland's own idle inhibitors, so without this
//! the requests failed, and the screen locked in the middle of a film.
//!
//! This owns that name for the session and keeps the requests that are held:
//! each until it is let go, or until the app that asked leaves the bus,
//! however it ends. While any is held, the file
//! $XDG_RUNTIME_DIR/nova/idle-inhibitors lists them, one "app<TAB>reason" a
//! line, each app and reason once, and the shell's idle service, which
//! watches it, counts no one away. The file is written only when what it
//! says changes: a browser's next wake lock for the same video, asked before
//! it lets go of the last, writes nothing. Lock locks the screen, as the
//! interface has it.
//!
//! An app holds at most `PER_APP` requests at once, and all of them
//! together at most `ALL`: one more is refused
//! (org.freedesktop.DBus.Error.LimitsExceeded), so that an app that asked
//! without end cannot grow the list, nor the work each request makes,
//! without end. An app is the app its process's unit is for (owner()):
//! the id in its scope's or service's name, as systemd's desktop
//! integration names an app's (trayquit.rs's unit_app(): every window of a
//! Flatpak, each its own sandbox, is one app); else the unit itself, or the
//! process where it has none. One that asks over many connections, from
//! many processes, or as many instances, has one share, not one each (16
//! connections took all 256). The desktop portal's Inhibit, which
//! asks on apps' behalf over one connection of this daemon's and holds each
//! app to its own share (inhibit.rs), counts against `ALL` alone.
//!
//! The journal hears when an app starts keeping the screen awake and when it
//! stops, at debug priority, not each request: a browser takes and drops a
//! video's wake lock with every pause, often a new one before the last is
//! let go, a few hundred times a day, and the listing says what is held now.
//! An app is known by the name it gives, so one that asks over two
//! connections (its own, and the desktop portal's for it) is heard once.

use std::cell::{Cell, RefCell};
use std::collections::HashMap;
use std::fs;
use std::path::{Path, PathBuf};
use std::rc::{Rc, Weak};
use std::time::Duration;

use nova_sd::poll::{poll, sooner};
use nova_sd::{Bus, Interface, Message, Slot, Value, NAME_QUEUE};

use crate::common::{remove, write_atomically, Context};
use crate::kind::as_shown;
use crate::trayquit;
use crate::{debug, say};

pub const DUTY: &str = "idle-inhibitors";
pub const NAME: &str = "org.freedesktop.ScreenSaver";
/// The most requests one app holds at once, and all apps together.
pub const PER_APP: usize = 16;
pub const ALL: usize = 256;
const LIMITS: &str = "org.freedesktop.DBus.Error.LimitsExceeded";
const PATHS: [&str; 2] = ["/org/freedesktop/ScreenSaver", "/ScreenSaver"];

/// The file the shell's idle service watches.
pub fn listing(ctx: &Context) -> PathBuf {
    ctx.runtime.join("idle-inhibitors")
}

/// An app's words as one plain line, at most <limit> characters: a space for
/// what would not show as itself (a tab, a line break, a mark that turns text
/// around; kind.rs's rule, the one the portal's card and a copy's name keep).
pub fn one_line(text: &str, limit: usize) -> String {
    let clean: String = text.chars().map(|c| as_shown(c).unwrap_or(' ')).collect();
    clean
        .split_whitespace()
        .collect::<Vec<_>>()
        .join(" ")
        .chars()
        .take(limit)
        .collect()
}

/// One request held.
struct Request {
    cookie: u32,
    /// The connection that asked, which alone lets go of it.
    sender: String,
    /// Whose share it counts against (owner()); none for the portal's,
    /// which holds each app to its own.
    owner: Option<String>,
    app: String,
    reason: String,
}

/// Who a caller is, for its share: the app its process's unit is for, as
/// /proc/<pid>/cgroup has it, where the unit's name says (each of a
/// Flatpak's sandboxes: "flatpak <id>"; an app's scope or service: "app
/// <id>"); else the unit itself; the process itself where it has no unit;
/// none where it is gone. So the connections, processes and instances of
/// one app are one; and a Flatpak is apart from a native app of the same
/// id, as a Flatpak installed from anywhere may take any id
/// (com.mitchellh.ghostty), and would hold the terminal's share (and so
/// that of all started from it), recheck165-F7.
pub fn owner(proc: &Path, pid: u32) -> Option<String> {
    let cgroup = fs::read_to_string(proc.join(pid.to_string()).join("cgroup")).ok();
    // The unified hierarchy's line, "0::<path>"; its last unit.
    let path = cgroup
        .as_deref()
        .and_then(|c| c.lines().find_map(|l| l.strip_prefix("0::")))
        .unwrap_or("");
    let parts: Vec<&str> = path.split('/').collect();
    // In a user's manager (/user.slice/user-<uid>.slice/user@<uid>.service),
    // the app its unit is for.
    let uid = parts.get(2).and_then(|p| {
        p.strip_prefix("user-")?
            .strip_suffix(".slice")?
            .parse()
            .ok()
    });
    if let Some(place) = uid.and_then(|uid| trayquit::place(path, uid)) {
        if let Some(id) = trayquit::flatpak_app(&place) {
            return Some(format!("flatpak {id}"));
        }
        if let Some(id) = trayquit::unit_app(&place, &[]) {
            return Some(format!("app {id}"));
        }
    }
    match parts
        .iter()
        .rposition(|p| p.ends_with(".scope") || p.ends_with(".service"))
    {
        Some(unit) => Some(parts[..=unit].join("/")),
        None if proc.join(pid.to_string()).exists() => Some(format!("process {pid}")),
        None => None,
    }
}

/// The requests held now, in the order they came.
pub struct Held {
    path: PathBuf,
    requests: Vec<Request>,
    watches: HashMap<String, Slot>,
    /// Each caller's owner, asked once while it holds a request.
    owners: HashMap<String, String>,
    cookie: u32,
    /// What the listing says, so that it is written only when that changes
    /// ("" while there is no file).
    written: String,
}

impl Held {
    pub fn new(path: PathBuf) -> Held {
        Held {
            path,
            requests: Vec::new(),
            watches: HashMap::new(),
            owners: HashMap::new(),
            cookie: 0,
            written: String::new(),
        }
    }

    /// A new request's cookie: the next after the last, from 1 to 2^32-1 and
    /// round again, skipping those still held.
    fn next_cookie(&mut self) -> u32 {
        loop {
            self.cookie = self.cookie % 0xFFFF_FFFF + 1;
            if !self.requests.iter().any(|r| r.cookie == self.cookie) {
                return self.cookie;
            }
        }
    }

    /// A request of <sender>'s for <app>, counted against <owner>'s share
    /// (none: the portal's): its cookie, and the journal's line if the app
    /// had none held until now; or why it is refused: `ALL` held, or
    /// `PER_APP` of <owner>'s, over any of its connections.
    pub fn add(
        &mut self,
        sender: &str,
        owner: Option<&str>,
        app: &str,
        reason: &str,
    ) -> Result<(u32, Option<String>), String> {
        if self.requests.len() >= ALL {
            return Err(format!("{ALL} requests are held already"));
        }
        if let Some(owner) = owner {
            let held = self
                .requests
                .iter()
                .filter(|r| r.owner.as_deref() == Some(owner))
                .count();
            if held >= PER_APP {
                return Err(format!("this app holds {PER_APP} requests already"));
            }
        }
        let cookie = self.next_cookie();
        let app = Some(one_line(app, 120))
            .filter(|a| !a.is_empty())
            .unwrap_or("an app".into());
        let reason = one_line(reason, 120);
        let line = (!self.holds(&app)).then(|| format!("{app} keeps the screen awake: {reason}"));
        self.requests.push(Request {
            cookie,
            sender: sender.into(),
            owner: owner.map(str::to_owned),
            app,
            reason,
        });
        self.publish();
        Ok((cookie, line))
    }

    /// <sender> lets go of <cookie>: the journal's line if its app now
    /// holds none.
    pub fn remove(&mut self, cookie: u32, sender: &str) -> Option<String> {
        // Only the app that asked lets go of its own.
        let at = self
            .requests
            .iter()
            .position(|r| r.cookie == cookie && r.sender == sender)?;
        let app = self.requests.remove(at).app;
        self.unwatch(sender);
        self.publish();
        (!self.holds(&app)).then(|| format!("{app} lets the screen sleep"))
    }

    /// The app that was <sender> has left the bus: what it held goes with it.
    /// The journal's lines, for each app that now holds none.
    pub fn gone(&mut self, sender: &str) -> Vec<String> {
        let before = self.requests.len();
        let mut apps: Vec<String> = Vec::new();
        for r in &self.requests {
            if r.sender == sender && !apps.contains(&r.app) {
                apps.push(r.app.clone());
            }
        }
        self.requests.retain(|r| r.sender != sender);
        self.unwatch(sender);
        if self.requests.len() != before {
            self.publish();
        }
        apps.into_iter()
            .filter(|app| !self.holds(app))
            .map(|app| format!("{app} lets the screen sleep (it left the bus)"))
            .collect()
    }

    /// Whether <app>, by the name it gives, holds a request over any
    /// connection.
    fn holds(&self, app: &str) -> bool {
        self.requests.iter().any(|r| r.app == app)
    }

    fn unwatch(&mut self, sender: &str) {
        if !self.requests.iter().any(|r| r.sender == sender) {
            self.watches.remove(sender);
            self.owners.remove(sender);
        }
    }

    pub fn clear(&mut self) {
        self.requests.clear();
        self.watches.clear();
        self.owners.clear();
        self.publish();
    }

    /// The listing, or no file while nothing is held; written only when
    /// what it says changes.
    pub fn publish(&mut self) {
        let lines: String = self
            .lines()
            .iter()
            .map(|line| format!("{line}\n"))
            .collect();
        if lines == self.written {
            return;
        }
        let written = if lines.is_empty() {
            remove(&self.path)
        } else {
            write_atomically(&self.path, &lines)
        };
        match written {
            Ok(()) => self.written = lines,
            Err(e) => say!(DUTY, "could not write {}: {e}", self.path.display()),
        }
    }

    /// Each app and reason held, once, in the order they first came.
    pub fn lines(&self) -> Vec<String> {
        let mut out: Vec<String> = Vec::new();
        for Request { app, reason, .. } in &self.requests {
            let line = format!("{app}\t{reason}");
            if !out.contains(&line) {
                out.push(line);
            }
        }
        out
    }
}

fn interface() -> Interface {
    Interface::new(NAME)
        .method("Inhibit", "ss", "u")
        .method("UnInhibit", "u", "")
        .method("Lock", "", "")
        .method("GetActive", "", "b")
        .method("SetActive", "b", "b")
        .method("GetActiveTime", "", "u")
        .method("GetSessionIdleTime", "", "u")
        .method("SimulateUserActivity", "", "")
        .signal("ActiveChanged", "b")
}

/// Writes what Held says of the apps to the journal, at debug priority.
fn journal(lines: impl IntoIterator<Item = String>) {
    for line in lines {
        debug!(DUTY, "{line}");
    }
}

/// <sender>'s owner (owner()), asked of the bus once while it holds a
/// request; the connection itself where the bus cannot say whose it is.
fn owner_of(held: &Rc<RefCell<Held>>, bus: &Bus, proc: &Path, sender: &str) -> String {
    if let Some(known) = held.borrow().owners.get(sender) {
        return known.clone();
    }
    let pid = bus
        .call_timeout(
            "org.freedesktop.DBus",
            "/org/freedesktop/DBus",
            "org.freedesktop.DBus",
            "GetConnectionUnixProcessID",
            &[Value::str(sender)],
            Some(Duration::from_secs(1)),
        )
        .ok()
        .and_then(|answer| answer.first().and_then(Value::as_u64));
    let found = pid
        .and_then(|pid| owner(proc, pid as u32))
        .unwrap_or_else(|| format!("connection {sender}"));
    held.borrow_mut()
        .owners
        .insert(sender.to_owned(), found.clone());
    found
}

/// Watches <sender> leave the bus, once per app however many it holds.
fn watch(held: &Rc<RefCell<Held>>, bus: &Bus, sender: &str) {
    if held.borrow().watches.contains_key(sender) {
        return;
    }
    let weak: Weak<RefCell<Held>> = Rc::downgrade(held);
    let who = sender.to_owned();
    match bus.watch_name(sender, move |owner| {
        if owner.is_none() {
            if let Some(held) = weak.upgrade() {
                let lines = held.borrow_mut().gone(&who);
                journal(lines);
            }
        }
    }) {
        Ok((slot, owner)) => {
            held.borrow_mut().watches.insert(sender.to_owned(), slot);
            // Gone already, before it could be watched.
            if owner.is_none() {
                let lines = held.borrow_mut().gone(sender);
                journal(lines);
            }
        }
        Err(e) => say!(DUTY, "could not watch {sender}: {e}"),
    }
}

/// Serves the name on <bus> until the bus goes.
pub fn serve(bus: &Bus, ctx: &Context) -> Result<(), String> {
    let path = listing(ctx);
    ctx.runtime_dir()
        .map_err(|e| format!("no runtime folder: {e}"))?;
    // A file left by a run that ended holds nothing any more.
    let _ = remove(&path);
    let held = Rc::new(RefCell::new(Held::new(path)));
    let mut objects = Vec::new();
    for object in PATHS {
        let held = held.clone();
        let ctx = ctx.clone();
        let handler = move |call: &Message, args: Vec<Value>| -> nova_sd::Result<Vec<Value>> {
            let sender = call.sender().unwrap_or_default().to_owned();
            Ok(match (call.member().unwrap_or_default(), args.as_slice()) {
                ("Inhibit", [app, reason]) => {
                    let app = app.as_str().unwrap_or_default();
                    let behalf = ctx.on_behalf.lock().unwrap().contains(&sender);
                    let owner = (!behalf).then(|| owner_of(&held, &call.bus(), &ctx.proc, &sender));
                    let added = held.borrow_mut().add(
                        &sender,
                        owner.as_deref(),
                        app,
                        reason.as_str().unwrap_or_default(),
                    );
                    let (cookie, line) = match added {
                        Ok(added) => added,
                        Err(why) => {
                            // Nothing held: its owner is asked again next time.
                            held.borrow_mut().unwatch(&sender);
                            return Err(nova_sd::Error::bus(LIMITS, why));
                        }
                    };
                    journal(line);
                    watch(&held, &call.bus(), &sender);
                    vec![Value::Uint32(cookie)]
                }
                ("UnInhibit", [cookie]) => {
                    let cookie = cookie.as_u64().unwrap_or_default() as u32;
                    let line = held.borrow_mut().remove(cookie, &sender);
                    journal(line);
                    vec![]
                }
                ("Lock", _) => {
                    ctx.spawn(&["nova-system-lock"], false);
                    vec![]
                }
                // The rest of the interface: nothing is ever active, and
                // SetActive turns nothing on; input is the shell's to see,
                // and only the shell locks after a while unused.
                ("GetActive" | "SetActive", _) => vec![Value::Bool(false)],
                ("GetActiveTime" | "GetSessionIdleTime", _) => vec![Value::Uint32(0)],
                _ => vec![],
            })
        };
        objects.push(
            bus.export(object, vec![interface()], handler)
                .map_err(|e| e.to_string())?,
        );
    }
    // The name, waited for in the bus's queue while another program has it,
    // and served the moment the bus hands it over (NameAcquired). Lost to
    // another (NameLost), the apps' holds go with it, as their calls go to
    // the new owner now, and the queue is joined again.
    let owned = Rc::new(Cell::new(false));
    let lost = Rc::new(Cell::new(false));
    let told = |member: &str| {
        nova_sd::rule(&[
            ("type", "signal"),
            ("sender", "org.freedesktop.DBus"),
            ("interface", "org.freedesktop.DBus"),
            ("member", member),
            ("arg0", NAME),
        ])
        .map_err(|e| e.to_string())
    };
    let owned_now = owned.clone();
    let _acquired = bus
        .add_match(&told("NameAcquired")?, move |_| owned_now.set(true))
        .map_err(|e| e.to_string())?;
    let (owned_now, lost_now) = (owned.clone(), lost.clone());
    let _lost = bus
        .add_match(&told("NameLost")?, move |_| {
            owned_now.set(false);
            lost_now.set(true);
        })
        .map_err(|e| e.to_string())?;
    let queue = || match bus.request_name(NAME, NAME_QUEUE) {
        Ok(true) => {
            owned.set(true);
            Ok(())
        }
        Ok(false) => {
            say!(DUTY, "{NAME} is another program's: waiting for it");
            Ok(())
        }
        Err(e) => Err(format!("could not ask for {NAME}: {e}")),
    };
    queue()?;
    let mut serving = false;
    let ended = loop {
        if lost.take() {
            held.borrow_mut().clear();
            say!(DUTY, "another program took {NAME}");
            if let Err(e) = queue() {
                break e;
            }
        }
        if owned.get() != serving {
            serving = owned.get();
            if serving {
                say!(DUTY, "serving {NAME}");
            }
        }
        let mut fds = [bus.poll_fd()];
        if let Err(e) = poll(&mut fds, sooner(bus.timeout(), None)) {
            break format!("could not wait: {e}");
        }
        if let Err(e) = bus.dispatch() {
            break format!("the session bus went: {e}");
        }
    };
    // Ended, it holds nothing: the shell counts idle time again.
    drop(objects);
    held.borrow_mut().clear();
    Err(ended)
}

pub fn run(ctx: &Context) -> Result<(), String> {
    let bus = Bus::user().map_err(|e| e.to_string())?;
    serve(&bus, ctx)
}

/// Takes the listing away, as the daemon stops.
pub fn clean_up(ctx: &Context) {
    let _ = remove(&listing(ctx));
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn an_apps_words_are_one_plain_line() {
        assert_eq!(one_line("Playing\tvideo\n", 120), "Playing video");
        assert_eq!(one_line("  a\u{7}b\u{200B}c  ", 120), "a b c");
        assert_eq!(one_line("\u{2028}x\u{85}y", 120), "x y");
        // Whatever the shared table has shown as nothing (R153): a Hangul
        // filler, a text selector, a musical format mark; the joiner of an
        // emoji stays.
        assert_eq!(
            one_line("a\u{3164}b\u{FE0E}c\u{1D173}d 👩\u{200D}💻", 120),
            "a b c d 👩\u{200D}💻"
        );
        assert_eq!(one_line(&"é".repeat(200), 120).chars().count(), 120);
        assert_eq!(one_line("", 120), "");
    }

    #[test]
    fn the_journal_hears_each_app_start_and_stop_keeping_the_screen_awake_not_each_request() {
        let dir = nova_sd::testing::scratch("idle-changes");
        let mut held = Held::new(dir.join("idle-inhibitors"));
        let mut heard = Vec::new();
        let (chrome, line) = held
            .add(":1.7", Some(":1.7"), "Chrome", "Video Wake Lock")
            .unwrap();
        heard.extend(line);
        let (_, line) = held.add(":1.9", Some(":1.9"), "mpv", "Playing").unwrap();
        heard.extend(line);
        // Chrome's next video before it lets go of the last, and over the
        // desktop portal's connection: Chrome holds one already.
        let (next, line) = held
            .add(":1.7", Some(":1.7"), "Chrome", "Video Wake Lock")
            .unwrap();
        heard.extend(line);
        let (portal, line) = held
            .add(":1.30", Some(":1.30"), "Chrome", "Video Wake Lock")
            .unwrap();
        heard.extend(line);
        heard.extend(held.remove(chrome, ":1.7"));
        heard.extend(held.remove(next, ":1.7"));
        // Only its own: the portal's cookie is not Chrome's own connection's.
        heard.extend(held.remove(portal, ":1.7"));
        heard.extend(held.gone(":1.9"));
        heard.extend(held.remove(portal, ":1.30"));
        // Gone with nothing held: nothing.
        heard.extend(held.gone(":1.7"));
        assert_eq!(
            heard,
            [
                "Chrome keeps the screen awake: Video Wake Lock",
                "mpv keeps the screen awake: Playing",
                "mpv lets the screen sleep (it left the bus)",
                "Chrome lets the screen sleep",
            ]
        );
        assert!(held.lines().is_empty());
    }

    #[test]
    fn cookies_go_round_and_skip_those_held() {
        let dir = nova_sd::testing::scratch("cookies");
        let mut held = Held::new(dir.join("idle-inhibitors"));
        held.cookie = 0xFFFF_FFFE;
        assert_eq!(
            held.add(":1.1", Some(":1.1"), "a", "").unwrap().0,
            0xFFFF_FFFF
        );
        assert_eq!(held.add(":1.1", Some(":1.1"), "b", "").unwrap().0, 1);
        held.cookie = 0xFFFF_FFFE;
        assert_eq!(held.add(":1.1", Some(":1.1"), "", "r").unwrap().0, 2);
        assert_eq!(held.lines(), vec!["a\t", "b\t", "an app\tr"]);
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn an_app_holds_its_share_and_all_together_no_more() {
        let dir = nova_sd::testing::scratch("idle-caps");
        let mut held = Held::new(dir.join("idle-inhibitors"));
        let greedy = Some("app.slice/app-flatpak-org.example.Greedy-1.scope");
        for _ in 0..PER_APP {
            held.add(":1.7", greedy, "Greedy", "again").unwrap();
        }
        let refused = held.add(":1.7", greedy, "Greedy", "again").unwrap_err();
        assert!(refused.contains("16"), "{refused}");
        // Nor over a connection of its own for each (R130-I): the same app.
        for c in 0..PER_APP {
            let sender = format!(":1.{}", 500 + c);
            assert!(held.add(&sender, greedy, "Greedy", "").is_err(), "{sender}");
        }
        // Another app has its own share; the portal, asking for many apps
        // over one connection, is held to none.
        held.add(":1.8", Some("app.slice/app-mpv-2.scope"), "mpv", "Playing")
            .unwrap();
        for i in 0..40 {
            held.add(":1.30", None, &format!("App {i}"), "").unwrap();
        }
        let mut n = 100;
        while held.requests.len() < ALL {
            n += 1;
            let owner = format!("app.slice/app-many-{n}.scope");
            for _ in 0..PER_APP.min(ALL - held.requests.len()) {
                held.add(&format!(":1.{n}"), Some(&owner), "Many", "")
                    .unwrap();
            }
        }
        assert!(held.add(":1.9", Some("late"), "Late", "").is_err());
        assert!(held.add(":1.30", None, "Late", "").is_err(), "{ALL} in all");
        // One let go makes room again.
        let cookie = held.requests[0].cookie;
        held.remove(cookie, ":1.7");
        held.add(":1.9", Some("late"), "Late", "").unwrap();
        let _ = std::fs::remove_dir_all(&dir);
    }

    /// An app is the app its process's unit is for: every scope of its,
    /// each of its Flatpak sandboxes; else the unit, or the process where
    /// there is none.
    #[test]
    fn an_app_is_the_app_its_process_runs_for() {
        let dir = nova_sd::testing::scratch("idle-owner");
        let cgroup = |pid: u32, text: &str| {
            fs::create_dir_all(dir.join(pid.to_string())).unwrap();
            fs::write(dir.join(format!("{pid}/cgroup")), text).unwrap();
        };
        let user = "/user.slice/user-1000.slice/user@1000.service";
        cgroup(
            10,
            &format!("0::{user}/app.slice/app-flatpak-org.example.Films-4242.scope\n"),
        );
        cgroup(
            11,
            &format!("0::{user}/app.slice/app-flatpak-org.example.Films-4242.scope/sub\n"),
        );
        cgroup(
            12,
            &format!("0::{user}/app.slice/app-nova\\x2dlaunch-mpv-7.service\n"),
        );
        cgroup(13, "0::/\n");
        // A second instance of the Flatpak, its own sandbox (R153), and a
        // window nova-launch started in a scope of its own.
        cgroup(
            15,
            &format!("0::{user}/app.slice/app-flatpak-org.example.Films-4343.scope\n"),
        );
        cgroup(
            16,
            &format!("0::{user}/app.slice/app-Hyprland-org.example.Films-0a1b2c3d.scope\n"),
        );
        // A unit no app's: a service of the session's.
        cgroup(17, &format!("0::{user}/session.slice/pipewire.service\n"));
        let films = Some("flatpak org.example.Films".to_string());
        assert_eq!(owner(&dir, 10), films);
        assert_eq!(owner(&dir, 11), films);
        assert_eq!(owner(&dir, 15), films);
        // A native app of the same id is apart: a Flatpak may take any id
        // (recheck165-F7).
        let native = Some("app org.example.Films".to_string());
        assert_eq!(owner(&dir, 16), native);
        assert_eq!(owner(&dir, 12), Some("app mpv-7".into()));
        assert_eq!(
            owner(&dir, 17),
            Some(format!("{user}/session.slice/pipewire.service"))
        );
        assert_eq!(owner(&dir, 13), Some("process 13".into()));
        assert_eq!(owner(&dir, 14), None);
        // So two instances of a Flatpak share one 16.
        let mut held = Held::new(dir.join("idle-inhibitors"));
        let (first, second) = (owner(&dir, 10).unwrap(), owner(&dir, 15).unwrap());
        for _ in 0..PER_APP {
            held.add(":1.7", Some(&first), "Films", "").unwrap();
        }
        let refused = held.add(":1.8", Some(&second), "Films", "").unwrap_err();
        assert!(refused.contains("16"), "{refused}");
        // And a Flatpak at its 16 leaves the native app its own.
        assert!(held.add(":1.9", native.as_deref(), "Films", "").is_ok());
        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn the_listing_is_written_only_when_what_it_says_changes() {
        use std::os::unix::fs::MetadataExt;
        let dir = nova_sd::testing::scratch("idle-writes");
        let path = dir.join("idle-inhibitors");
        let mut held = Held::new(path.clone());
        let file = || fs::metadata(&path).map(|m| m.ino()).ok();
        let (first, _) = held
            .add(":1.7", Some(":1.7"), "Chrome", "Video Wake Lock")
            .unwrap();
        let written = file();
        // The next video's lock before the last is let go, a dozen times.
        for _ in 0..12 {
            let (next, _) = held
                .add(":1.7", Some(":1.7"), "Chrome", "Video Wake Lock")
                .unwrap();
            held.remove(next, ":1.7");
        }
        assert_eq!(file(), written, "the same words were written again");
        assert_eq!(
            fs::read_to_string(&path).unwrap(),
            "Chrome\tVideo Wake Lock\n"
        );
        held.add(":1.9", Some(":1.9"), "mpv", "Playing").unwrap();
        assert_ne!(file(), written);
        assert_eq!(
            fs::read_to_string(&path).unwrap(),
            "Chrome\tVideo Wake Lock\nmpv\tPlaying\n"
        );
        held.gone(":1.9");
        held.remove(first, ":1.7");
        assert_eq!(file(), None);
        let _ = fs::remove_dir_all(&dir);
    }

    use crate::testing::{calls, context, duty, stub, wait_until, zombies};
    use nova_sd::testing::{scratch, PrivateBus};
    use std::fs;

    const SAVER: &str = "/org/freedesktop/ScreenSaver";

    fn listed(ctx: &Context) -> String {
        fs::read_to_string(listing(ctx)).unwrap_or_default()
    }

    #[test]
    fn an_inhibit_is_listed_as_one_plain_line_until_the_app_that_asked_lets_go() {
        let Some(private) = PrivateBus::start() else {
            return;
        };
        let dir = scratch("idle");
        let ctx = context(&dir);
        // A file left by a run that ended holds nothing any more.
        fs::write(listing(&ctx), "Old\tleft over\n").unwrap();
        let _service = duty(&private.address, &ctx, serve);
        let app = Bus::connect(&private.address).unwrap();
        wait_until("the name", || app.name_owner(NAME).unwrap().is_some());
        assert_eq!(listed(&ctx), "");

        let answer = app
            .call(
                NAME,
                SAVER,
                NAME,
                "Inhibit",
                &[Value::str("Films"), Value::str("Playing\tvideo\n")],
            )
            .unwrap();
        let cookie = answer[0].clone();
        assert_eq!(listed(&ctx), "Films\tPlaying video\n");
        // Only the app that asked lets go of its own.
        let stranger = Bus::connect(&private.address).unwrap();
        stranger
            .call(
                NAME,
                "/ScreenSaver",
                NAME,
                "UnInhibit",
                std::slice::from_ref(&cookie),
            )
            .unwrap();
        assert_eq!(listed(&ctx), "Films\tPlaying video\n");
        app.call(NAME, SAVER, NAME, "UnInhibit", &[cookie]).unwrap();
        assert!(!listing(&ctx).exists());

        // The rest of the interface: nothing is ever active.
        assert_eq!(
            app.call(NAME, SAVER, NAME, "GetActive", &[]).unwrap(),
            vec![Value::Bool(false)]
        );
        assert_eq!(
            app.call(NAME, SAVER, NAME, "SetActive", &[Value::Bool(true)])
                .unwrap(),
            vec![Value::Bool(false)]
        );
        assert_eq!(
            app.call(NAME, SAVER, NAME, "GetSessionIdleTime", &[])
                .unwrap(),
            vec![Value::Uint32(0)]
        );
        let xml = app
            .call(
                NAME,
                SAVER,
                "org.freedesktop.DBus.Introspectable",
                "Introspect",
                &[],
            )
            .unwrap();
        assert!(xml[0]
            .as_str()
            .unwrap()
            .contains("<method name=\"Inhibit\">"));
    }

    #[test]
    fn an_app_that_asks_without_end_is_refused_past_its_share() {
        let Some(private) = PrivateBus::start() else {
            return;
        };
        let dir = scratch("idle-share");
        let ctx = context(&dir);
        let _service = duty(&private.address, &ctx, serve);
        let app = Bus::connect(&private.address).unwrap();
        wait_until("the name", || app.name_owner(NAME).unwrap().is_some());
        let ask = |bus: &Bus, who: &str| {
            bus.call(
                NAME,
                SAVER,
                NAME,
                "Inhibit",
                &[Value::str(who), Value::str("again")],
            )
        };
        for _ in 0..PER_APP {
            ask(&app, "Greedy").unwrap();
        }
        let refused = ask(&app, "Greedy").unwrap_err();
        assert!(
            matches!(&refused, nova_sd::Error::Bus { name, .. } if name == LIMITS),
            "{refused:?}"
        );
        assert_eq!(listed(&ctx), "Greedy\tagain\n");
        // A connection of its own for each request is the same app, this
        // process (R130-I): one connection had taken 16, 16 all 256.
        for _ in 0..PER_APP {
            let another = Bus::connect(&private.address).unwrap();
            let refused = ask(&another, "Greedy").unwrap_err();
            assert!(
                matches!(&refused, nova_sd::Error::Bus { name, .. } if name == LIMITS),
                "{refused:?}"
            );
        }
        // The portal, asking on apps' behalf, is held to no share.
        let portal = Bus::connect(&private.address).unwrap();
        ctx.on_behalf
            .lock()
            .unwrap()
            .push(portal.unique_name().unwrap());
        for i in 0..PER_APP + 4 {
            ask(&portal, &format!("App {i}")).unwrap();
        }
        assert_eq!(listed(&ctx).lines().count(), 1 + PER_APP + 4);
    }

    #[test]
    fn an_app_that_leaves_the_bus_lets_go_of_what_it_held() {
        let Some(private) = PrivateBus::start() else {
            return;
        };
        let dir = scratch("idle");
        let ctx = context(&dir);
        let _service = duty(&private.address, &ctx, serve);
        let stays = Bus::connect(&private.address).unwrap();
        wait_until("the name", || stays.name_owner(NAME).unwrap().is_some());
        stays
            .call(
                NAME,
                SAVER,
                NAME,
                "Inhibit",
                &[Value::str("Music"), Value::str("Playing")],
            )
            .unwrap();
        let call = Bus::connect(&private.address).unwrap();
        call.call(
            NAME,
            SAVER,
            NAME,
            "Inhibit",
            &[Value::str("Call"), Value::str("")],
        )
        .unwrap();
        call.call(
            NAME,
            SAVER,
            NAME,
            "Inhibit",
            &[Value::str("Call"), Value::str("video")],
        )
        .unwrap();
        assert_eq!(listed(&ctx), "Music\tPlaying\nCall\t\nCall\tvideo\n");
        drop(call);
        wait_until("the call's to go", || listed(&ctx) == "Music\tPlaying\n");
        drop(stays);
        wait_until("the listing to go", || !listing(&ctx).exists());
    }

    #[test]
    fn lock_locks_and_leaves_no_child_behind() {
        let Some(private) = PrivateBus::start() else {
            return;
        };
        let dir = scratch("idle");
        let ctx = context(&dir);
        stub(&dir, "nova-system-lock", "exit 0");
        let _service = duty(&private.address, &ctx, serve);
        let app = Bus::connect(&private.address).unwrap();
        wait_until("the name", || app.name_owner(NAME).unwrap().is_some());
        app.call(NAME, SAVER, NAME, "Lock", &[]).unwrap();
        wait_until("the lock", || calls(&dir) == vec!["nova-system-lock"]);
        wait_until("no zombie", || zombies() == 0);
    }

    /// Who has the name, then who waits for it, as the bus says.
    fn queued(bus: &Bus) -> Vec<String> {
        bus.call(
            "org.freedesktop.DBus",
            "/org/freedesktop/DBus",
            "org.freedesktop.DBus",
            "ListQueuedOwners",
            &[Value::str(NAME)],
        )
        .ok()
        .and_then(|answer| {
            answer[0].as_list().map(|names| {
                names
                    .iter()
                    .filter_map(|n| n.as_str().map(String::from))
                    .collect()
            })
        })
        .unwrap_or_default()
    }

    #[test]
    fn a_name_another_program_has_is_waited_for_and_served_the_moment_it_lets_go() {
        let Some(private) = PrivateBus::start() else {
            return;
        };
        let dir = scratch("idle");
        let ctx = context(&dir);
        let other = Bus::connect(&private.address).unwrap();
        assert!(other.request_name(NAME, 0).unwrap());
        let foreign = other.unique_name().unwrap();
        let service = duty(&private.address, &ctx, serve);
        let app = Bus::connect(&private.address).unwrap();
        // In the queue behind the other, not trying again on a clock.
        wait_until("the duty in the queue", || queued(&app).len() == 2);
        assert_eq!(queued(&app)[0], foreign);
        assert!(!service.is_finished());
        // The other goes: the name is the duty's at once, and served.
        drop(other);
        wait_until("the name", || {
            app.name_owner(NAME)
                .unwrap()
                .is_some_and(|owner| owner != foreign)
        });
        app.call(
            NAME,
            SAVER,
            NAME,
            "Inhibit",
            &[Value::str("Films"), Value::str("Playing")],
        )
        .unwrap();
        assert_eq!(listed(&ctx), "Films\tPlaying\n");
        assert!(!service.is_finished());
    }

    #[test]
    fn the_listing_goes_with_the_bus() {
        let Some(private) = PrivateBus::start() else {
            return;
        };
        let dir = scratch("idle");
        let ctx = context(&dir);
        let service = duty(&private.address, &ctx, serve);
        let app = Bus::connect(&private.address).unwrap();
        wait_until("the name", || app.name_owner(NAME).unwrap().is_some());
        app.call(
            NAME,
            SAVER,
            NAME,
            "Inhibit",
            &[Value::str("Films"), Value::str("")],
        )
        .unwrap();
        assert!(listing(&ctx).exists());
        drop(private);
        assert!(service.join().unwrap().is_err());
        assert!(!listing(&ctx).exists());
    }
}
