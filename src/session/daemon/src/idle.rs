//! Keeps the screen awake while an app asks to (org.freedesktop.ScreenSaver).
//!
//! Video players, calls, games and file transfers ask the desktop to keep the
//! screen on through org.freedesktop.ScreenSaver: directly, or through the
//! desktop portal's Inhibit, which xdg-desktop-portal-gtk passes on to it. The
//! shell's idle timers only see Wayland's own idle inhibitors, so without this
//! the requests failed, and the screensaver and the lock came up in the middle
//! of a film.
//!
//! This owns that name for the session and keeps the requests that are held:
//! each until it is let go, or until the app that asked leaves the bus,
//! however it ends. While any is held, the file
//! $XDG_RUNTIME_DIR/nova/idle-inhibitors lists them, one "app<TAB>reason" a
//! line, and the shell's idle service, which watches it, counts no one away.
//! Lock locks the screen, as the interface has it.
//!
//! The journal hears when an app starts keeping the screen awake and when it
//! stops, at debug priority, not each request: a browser takes and drops a
//! video's wake lock with every pause, often a new one before the last is
//! let go, a few hundred times a day, and the listing says what is held now.
//! An app is known by the name it gives, so one that asks over two
//! connections (its own, and the desktop portal's for it) is heard once.

use std::cell::{Cell, RefCell};
use std::collections::HashMap;
use std::path::PathBuf;
use std::rc::{Rc, Weak};

use nova_sd::poll::{poll, sooner};
use nova_sd::{Bus, Interface, Message, Slot, Value, NAME_QUEUE};

use crate::common::{remove, write_atomically, Context};
use crate::{debug, say};

pub const DUTY: &str = "idle-inhibitors";
pub const NAME: &str = "org.freedesktop.ScreenSaver";
const PATHS: [&str; 2] = ["/org/freedesktop/ScreenSaver", "/ScreenSaver"];

/// The file the shell's idle service watches.
pub fn listing(ctx: &Context) -> PathBuf {
    ctx.runtime.join("idle-inhibitors")
}

/// An app's words as one plain line: no tabs, newlines or control codes, at
/// most <limit> characters.
pub fn one_line(text: &str, limit: usize) -> String {
    let clean: String = text
        .chars()
        .map(|c| if printable(c) { c } else { ' ' })
        .collect();
    clean
        .split_whitespace()
        .collect::<Vec<_>>()
        .join(" ")
        .chars()
        .take(limit)
        .collect()
}

/// What Python's str.isprintable() lets through, near enough: no control
/// codes, no invisible formatting (direction marks, zero widths), nothing
/// private or unassigned that would show as a box, no separators but the space.
pub(crate) fn printable(c: char) -> bool {
    !(c.is_control()
        || (c.is_whitespace() && c != ' ')
        || matches!(c as u32,
            0xAD | 0x600..=0x605 | 0x61C | 0x6DD | 0x70F | 0x180E | 0x200B..=0x200F | 0x202A..=0x202E
            | 0x2060..=0x206F | 0xFEFF | 0xFFF9..=0xFFFB | 0xE000..=0xF8FF | 0xF0000..=0x10FFFF
            | 0xE0001 | 0xE0020..=0xE007F))
}

/// The requests held now, in the order they came: cookie, sender, app, reason.
pub struct Held {
    path: PathBuf,
    requests: Vec<(u32, String, String, String)>,
    watches: HashMap<String, Slot>,
    cookie: u32,
}

impl Held {
    pub fn new(path: PathBuf) -> Held {
        Held {
            path,
            requests: Vec::new(),
            watches: HashMap::new(),
            cookie: 0,
        }
    }

    /// A new request's cookie: the next after the last, from 1 to 2^32-1 and
    /// round again, skipping those still held.
    fn next_cookie(&mut self) -> u32 {
        loop {
            self.cookie = self.cookie % 0xFFFF_FFFF + 1;
            if !self.requests.iter().any(|r| r.0 == self.cookie) {
                return self.cookie;
            }
        }
    }

    /// A request of <sender>'s for <app>: its cookie, and the journal's line
    /// if the app had none held until now.
    pub fn add(&mut self, sender: &str, app: &str, reason: &str) -> (u32, Option<String>) {
        let cookie = self.next_cookie();
        let app = Some(one_line(app, 120))
            .filter(|a| !a.is_empty())
            .unwrap_or("an app".into());
        let reason = one_line(reason, 120);
        let line = (!self.holds(&app)).then(|| format!("{app} keeps the screen awake: {reason}"));
        self.requests.push((cookie, sender.into(), app, reason));
        self.publish();
        (cookie, line)
    }

    /// <sender> lets go of <cookie>: the journal's line if its app now
    /// holds none.
    pub fn remove(&mut self, cookie: u32, sender: &str) -> Option<String> {
        // Only the app that asked lets go of its own.
        let at = self
            .requests
            .iter()
            .position(|r| r.0 == cookie && r.1 == sender)?;
        let (_, _, app, _) = self.requests.remove(at);
        self.unwatch(sender);
        self.publish();
        (!self.holds(&app)).then(|| format!("{app} lets the screen sleep"))
    }

    /// The app that was <sender> has left the bus: what it held goes with it.
    /// The journal's lines, for each app that now holds none.
    pub fn gone(&mut self, sender: &str) -> Vec<String> {
        let before = self.requests.len();
        let mut apps: Vec<String> = Vec::new();
        for (_, holder, app, _) in &self.requests {
            if holder == sender && !apps.contains(app) {
                apps.push(app.clone());
            }
        }
        self.requests.retain(|(_, holder, _, _)| holder != sender);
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
        self.requests.iter().any(|r| r.2 == app)
    }

    fn unwatch(&mut self, sender: &str) {
        if !self.requests.iter().any(|r| r.1 == sender) {
            self.watches.remove(sender);
        }
    }

    pub fn clear(&mut self) {
        self.requests.clear();
        self.watches.clear();
        self.publish();
    }

    /// The listing, or no file while nothing is held.
    pub fn publish(&self) {
        let lines: String = self
            .lines()
            .iter()
            .map(|line| format!("{line}\n"))
            .collect();
        let written = if lines.is_empty() {
            remove(&self.path)
        } else {
            write_atomically(&self.path, &lines)
        };
        if let Err(e) = written {
            say!(DUTY, "could not write {}: {e}", self.path.display());
        }
    }

    pub fn lines(&self) -> Vec<String> {
        self.requests
            .iter()
            .map(|(_, _, app, reason)| format!("{app}\t{reason}"))
            .collect()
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
                    let (cookie, line) =
                        held.borrow_mut()
                            .add(&sender, app, reason.as_str().unwrap_or_default());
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
                // The rest of the interface, as a screensaver that is not
                // showing: input is the shell's to see, and only the shell
                // starts the screensaver.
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
        assert_eq!(one_line(&"é".repeat(200), 120).chars().count(), 120);
        assert_eq!(one_line("", 120), "");
    }

    #[test]
    fn the_journal_hears_each_app_start_and_stop_keeping_the_screen_awake_not_each_request() {
        let dir = nova_sd::testing::scratch("idle-changes");
        let mut held = Held::new(dir.join("idle-inhibitors"));
        let mut heard = Vec::new();
        let (chrome, line) = held.add(":1.7", "Chrome", "Video Wake Lock");
        heard.extend(line);
        let (_, line) = held.add(":1.9", "mpv", "Playing");
        heard.extend(line);
        // Chrome's next video before it lets go of the last, and over the
        // desktop portal's connection: Chrome holds one already.
        let (next, line) = held.add(":1.7", "Chrome", "Video Wake Lock");
        heard.extend(line);
        let (portal, line) = held.add(":1.30", "Chrome", "Video Wake Lock");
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
        assert_eq!(held.add(":1.1", "a", "").0, 0xFFFF_FFFF);
        assert_eq!(held.add(":1.1", "b", "").0, 1);
        held.cookie = 0xFFFF_FFFE;
        assert_eq!(held.add(":1.1", "", "r").0, 2);
        assert_eq!(held.lines(), vec!["a\t", "b\t", "an app\tr"]);
        let _ = std::fs::remove_dir_all(&dir);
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

        // The rest of the interface, as a screensaver that is not showing.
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
