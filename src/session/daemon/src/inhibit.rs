//! Apps holding off the end of the session, sleep and the screen's idle: the
//! desktop portal's Inhibit, answered on the portal's object (filechooser.rs)
//! as org.freedesktop.impl.portal.Inhibit. Files copying, an editor with
//! unsaved text, a download ask for it; before, GTK's portal answered, which
//! holds off nothing but idle ("Inhibiting other than idle not supported").
//!
//! An app asks with flags, a reason and a request's handle. What it asks for
//! is held until that request is closed (the app let go, or left the bus,
//! and the portal closed it then), or until the portal leaves the bus:
//!
//!   1 logout       listed, and logind's "shutdown" lock, block-weak: Nova's
//!                  shut down, restart and log out say who holds it and do
//!                  not go on (nova-system-shutdown, nova-system-logout),
//!                  but offer to "… Anyway". A block-weak lock, unlike an
//!                  update's, does not stop the user's own shutdown, so
//!                  that one can, and neither does it stop one typed in a
//!                  terminal (`systemctl poweroff`, `sudo reboot`), which
//!                  goes past it without a word, as on macOS and GNOME;
//!                  another user's shutdown it stops
//!   2 user switch  listed only: nothing in Nova switches users
//!   4 suspend      listed only. A sleep the user asks for (the menu's
//!                  Suspend, the power button, the lid) goes past it, as on
//!                  macOS: such a hold would stop only a sleep that idle
//!                  brings, and Nova has none. Not logind's "sleep" lock,
//!                  which would also stop UPower's hibernate at the
//!                  battery's last 2 % and the user's own sleep, unseen
//!   8 idle         org.freedesktop.ScreenSaver's Inhibit (idle.rs): the
//!                  shell's idle service counts no one away, as for a film
//!
//! An app holds `MOST` requests at once, and has `MOST` monitors: one more
//! is refused (org.freedesktop.portal.Error.Failed), as is one whose handle
//! is in use, which sd-bus would put over the first, leaving that one
//! nothing to close it by. A sandboxed app that asked a thousand times would
//! otherwise take a thousand of logind's locks, each an open file here,
//! until nova-sessiond had none left for its own lock before sleep.
//!
//! $XDG_RUNTIME_DIR/nova/session-inhibitors lists what is held, one
//! "what<TAB>app<TAB>reason" a line (logout, switch, suspend, idle), and is
//! gone while nothing is.
//!
//! CreateMonitor: an app hears of the session's state (StateChanged) until
//! its session is closed: screensaver-active while the screen is locked
//! (logind's LockedHint for this session, which the lock sets), and
//! session-state 1, running. Nova does not ask apps whether the session may
//! end (session-state 2, query-end, then 3, ending): its log out and shut
//! down look at what apps hold instead. A QueryEndResponse, which answers
//! that question, is taken and changes nothing.

use std::cell::RefCell;
use std::collections::HashMap;
use std::os::fd::OwnedFd;
use std::path::PathBuf;
use std::rc::Rc;
use std::sync::Arc;
use std::time::Duration;

use nova_sd::poll::PollFd;
use nova_sd::{Bus, Error, Interface, Message, Slot, Value, ERROR_INVALID_ARGS};

use crate::common::{remove, write_atomically, Context};
use crate::idle::one_line;
use crate::say;

pub const INTERFACE: &str = "org.freedesktop.impl.portal.Inhibit";
/// The listing, in the runtime folder.
pub const LISTING: &str = "session-inhibitors";

const PATH: &str = "/org/freedesktop/portal/desktop";
const REQUEST: &str = "org.freedesktop.impl.portal.Request";
const SESSION: &str = "org.freedesktop.impl.portal.Session";

/// The most requests an app holds at once, and the most monitors it has.
pub const MOST: usize = 16;
const FAILED: &str = "org.freedesktop.portal.Error.Failed";

const LOGOUT: u32 = 1;
const SWITCH: u32 = 2;
const SUSPEND: u32 = 4;
const IDLE: u32 = 8;
/// Each kind as the listing names it, and logind's lock for it.
const KINDS: [(u32, &str, Option<&str>); 4] = [
    (LOGOUT, "logout", Some("shutdown")),
    (SWITCH, "switch", None),
    (SUSPEND, "suspend", None),
    (IDLE, "idle", None),
];

const LOGIND: &str = "org.freedesktop.login1";
const LOGIND_PATH: &str = "/org/freedesktop/login1";
const MANAGER: &str = "org.freedesktop.login1.Manager";
const LOGIN_SESSION: &str = "org.freedesktop.login1.Session";
const PROPERTIES: &str = "org.freedesktop.DBus.Properties";
const SAVER: &str = "org.freedesktop.ScreenSaver";
const SAVER_PATH: &str = "/org/freedesktop/ScreenSaver";

/// How long logind and the ScreenSaver are waited for.
const PATIENCE: Duration = Duration::from_secs(5);

/// The portal's methods, for its object.
pub fn interface() -> Interface {
    Interface::new(INTERFACE)
        .method("Inhibit", "ossua{sv}", "")
        .method("CreateMonitor", "ooss", "u")
        .method("QueryEndResponse", "o", "")
        .signal("StateChanged", "oa{sv}")
}

/// What one request holds, until it is closed.
struct Hold {
    what: u32,
    /// The app's id, which `MOST` counts by ("" for one outside a sandbox).
    app_id: String,
    app: String,
    reason: String,
    /// The portal's connection that asked, whose leaving ends it.
    caller: String,
    /// logind's locks, let go as they are dropped.
    locks: Vec<Arc<OwnedFd>>,
    /// The ScreenSaver's cookie, for idle.
    cookie: Option<u32>,
    /// Its handle, and the object there, whose Close ends it.
    handle: String,
    _request: Slot,
}

/// An app's session hearing of the session's state.
struct Monitor {
    caller: String,
    app_id: String,
    _session: Slot,
}

/// What comes in while the buses are dispatched, done after.
enum Event {
    Take(u64),
    Close(u64),
    CloseSession(String),
    Tell(String),
    Locked(bool),
    Gone(String),
}

pub struct Inhibitor {
    listing: PathBuf,
    data_dirs: Vec<PathBuf>,
    /// The system bus's address, for the tests; none for the computer's.
    system: Option<String>,
    login: String,
    logind: Option<Bus>,
    lock_watch: Option<Slot>,
    locked: bool,
    holds: HashMap<u64, Hold>,
    monitors: HashMap<String, Monitor>,
    callers: HashMap<String, Slot>,
    count: u64,
    events: Rc<RefCell<Vec<Event>>>,
}

impl Inhibitor {
    pub fn new(ctx: &Context, data_dirs: Vec<PathBuf>, system: Option<String>) -> Inhibitor {
        let listing = ctx.runtime.join(LISTING);
        // A listing left by a run that ended holds nothing any more.
        let _ = remove(&listing);
        Inhibitor {
            listing,
            data_dirs,
            system,
            login: ctx.login.clone(),
            logind: None,
            lock_watch: None,
            locked: false,
            holds: HashMap::new(),
            monitors: HashMap::new(),
            callers: HashMap::new(),
            count: 0,
            events: Rc::default(),
        }
    }

    /// The system bus, for the portal's loop to poll while it is open.
    pub fn poll_fd(&self) -> Option<PollFd> {
        self.logind.as_ref().map(Bus::poll_fd)
    }

    pub fn timeout(&self) -> Option<Duration> {
        self.logind.as_ref().and_then(Bus::timeout)
    }

    /// Reads what the system bus has; a bus that went is opened again when
    /// next needed.
    pub fn dispatch(&mut self) {
        if let Some(system) = &self.logind {
            if let Err(e) = system.dispatch() {
                say!(crate::filechooser::DUTY, "the system bus went: {e}");
                self.logind = None;
                self.lock_watch = None;
            }
        }
    }

    /// A call to the portal's Inhibit interface.
    pub fn call(
        &mut self,
        bus: &Bus,
        call: &Message,
        args: Vec<Value>,
    ) -> Result<Vec<Value>, Error> {
        let caller = call.sender().unwrap_or_default().to_owned();
        let text = |at: usize| {
            args.get(at)
                .and_then(Value::as_str)
                .unwrap_or("")
                .to_owned()
        };
        match call.member().unwrap_or("") {
            "Inhibit" => {
                let what = args.get(3).and_then(Value::as_u64).unwrap_or(0) as u32
                    & (LOGOUT | SWITCH | SUSPEND | IDLE);
                let reason = args
                    .get(4)
                    .and_then(|o| o.get("reason"))
                    .and_then(Value::as_str)
                    .unwrap_or("");
                let app_id = text(1);
                if self.holds.values().filter(|h| h.app_id == app_id).count() >= MOST {
                    say!(
                        crate::filechooser::DUTY,
                        "{} holds {MOST} requests already: one more refused",
                        self.app(&app_id)
                    );
                    return Err(Error::bus(FAILED, "too many requests held at once"));
                }
                // A handle in use (asked for again) or none: sd-bus would put a
                // second object over the first, and the first hold could never
                // be closed.
                let handle = text(0);
                if self.holds.values().any(|h| h.handle == handle) {
                    return Err(Error::bus(FAILED, "the request's handle is in use"));
                }
                self.count += 1;
                let id = self.count;
                let Some(request) = self.object(bus, &handle, REQUEST, Event::Close(id)) else {
                    return Err(Error::bus(FAILED, "the request's handle cannot be used"));
                };
                self.watch(bus, &caller);
                self.holds.insert(
                    id,
                    Hold {
                        what,
                        app: self.app(&app_id),
                        app_id,
                        reason: one_line(reason, 120),
                        caller,
                        locks: Vec::new(),
                        cookie: None,
                        handle,
                        _request: request,
                    },
                );
                self.events.borrow_mut().push(Event::Take(id));
                Ok(vec![])
            }
            "CreateMonitor" => {
                let handle = text(1);
                if handle.is_empty() {
                    return Err(Error::bus(ERROR_INVALID_ARGS, "no session"));
                }
                let app_id = text(2);
                if self
                    .monitors
                    .values()
                    .filter(|m| m.app_id == app_id)
                    .count()
                    >= MOST
                {
                    return Err(Error::bus(FAILED, "too many monitors at once"));
                }
                if self.monitors.contains_key(&handle) {
                    return Err(Error::bus(FAILED, "the session's handle is in use"));
                }
                let Some(session) =
                    self.object(bus, &handle, SESSION, Event::CloseSession(handle.clone()))
                else {
                    return Err(Error::bus(FAILED, "the session's handle cannot be used"));
                };
                self.watch(bus, &caller);
                self.monitors.insert(
                    handle.clone(),
                    Monitor {
                        caller,
                        app_id,
                        _session: session,
                    },
                );
                self.watch_lock();
                // Its first state once the portal has its answer.
                self.events.borrow_mut().push(Event::Tell(handle));
                Ok(vec![Value::Uint32(0)])
            }
            // Nova asks no app whether the session may end.
            "QueryEndResponse" => Ok(vec![]),
            _ => Err(Error::bus(ERROR_INVALID_ARGS, "no such method")),
        }
    }

    /// Does what came in while the buses were dispatched.
    pub fn settle(&mut self, bus: &Bus) {
        loop {
            let events = std::mem::take(&mut *self.events.borrow_mut());
            if events.is_empty() {
                return;
            }
            for event in events {
                match event {
                    Event::Take(id) => self.take(bus, id),
                    Event::Close(id) => {
                        if let Some(hold) = self.holds.remove(&id) {
                            self.let_go(bus, hold);
                        }
                    }
                    Event::CloseSession(handle) => {
                        self.monitors.remove(&handle);
                    }
                    Event::Tell(handle) => {
                        if self.monitors.contains_key(&handle) {
                            self.tell(bus, &handle);
                        }
                    }
                    Event::Locked(locked) => {
                        if locked != self.locked {
                            self.locked = locked;
                            let handles: Vec<String> = self.monitors.keys().cloned().collect();
                            for handle in handles {
                                self.tell(bus, &handle);
                            }
                        }
                    }
                    Event::Gone(caller) => {
                        let ids: Vec<u64> = self
                            .holds
                            .iter()
                            .filter(|(_, h)| h.caller == caller)
                            .map(|(id, _)| *id)
                            .collect();
                        for id in ids {
                            if let Some(hold) = self.holds.remove(&id) {
                                self.let_go(bus, hold);
                            }
                        }
                        self.monitors.retain(|_, m| m.caller != caller);
                        self.callers.remove(&caller);
                    }
                }
            }
            self.publish();
        }
    }

    /// The object at <handle> with <interface>'s Close, which queues <closed>.
    fn object(&self, bus: &Bus, handle: &str, interface: &str, closed: Event) -> Option<Slot> {
        let events = Rc::downgrade(&self.events);
        let mut closed = Some(closed);
        let mut described = Interface::new(interface).method("Close", "", "");
        if interface == SESSION {
            described = described.signal("Closed", "");
        }
        bus.export(
            handle,
            vec![described],
            move |_: &Message, _: Vec<Value>| {
                if let (Some(events), Some(event)) = (events.upgrade(), closed.take()) {
                    events.borrow_mut().push(event);
                }
                Ok(vec![])
            },
        )
        .ok()
    }

    /// Watches <caller>, the portal, leave the bus: what it asked for goes.
    fn watch(&mut self, bus: &Bus, caller: &str) {
        if caller.is_empty() || self.callers.contains_key(caller) {
            return;
        }
        let events = Rc::downgrade(&self.events);
        let who = caller.to_owned();
        match bus.watch_name(caller, move |owner| {
            if let (None, Some(events)) = (owner, events.upgrade()) {
                events.borrow_mut().push(Event::Gone(who.clone()));
            }
        }) {
            Ok((slot, owner)) => {
                self.callers.insert(caller.to_owned(), slot);
                if owner.is_none() {
                    self.events
                        .borrow_mut()
                        .push(Event::Gone(caller.to_owned()));
                }
            }
            Err(e) => say!(crate::filechooser::DUTY, "could not watch {caller}: {e}"),
        }
    }

    /// The app's name, as its desktop file has it.
    fn app(&self, app_id: &str) -> String {
        let name = if app_id.is_empty() {
            String::new()
        } else {
            crate::share::app_name(app_id, &self.data_dirs)
        };
        Some(one_line(&name, 120))
            .filter(|n| !n.is_empty())
            .unwrap_or_else(|| "An app".into())
    }

    /// logind on the system bus, opened when first needed.
    fn logind(&mut self) -> Option<&Bus> {
        if self.logind.is_none() {
            let opened = match &self.system {
                Some(address) => Bus::connect(address),
                None => Bus::system(),
            };
            match opened {
                Ok(bus) => self.logind = Some(bus),
                Err(e) => say!(crate::filechooser::DUTY, "no system bus, so no logind: {e}"),
            }
        }
        self.logind.as_ref()
    }

    /// Takes what request <id> asked for.
    fn take(&mut self, bus: &Bus, id: u64) {
        let Some((what, app, reason)) = self
            .holds
            .get(&id)
            .map(|h| (h.what, h.app.clone(), h.reason.clone()))
        else {
            return;
        };
        let mut locks = Vec::new();
        for (kind, word, lock) in KINDS {
            let Some(lock) = lock.filter(|_| what & kind != 0) else {
                continue;
            };
            let Some(logind) = self.logind() else { break };
            match logind.call_timeout(
                LOGIND,
                LOGIND_PATH,
                MANAGER,
                "Inhibit",
                &[
                    Value::str(lock),
                    Value::str(&app),
                    Value::str(if reason.is_empty() { "Busy" } else { &reason }),
                    Value::str("block-weak"),
                ],
                Some(PATIENCE),
            ) {
                Ok(answer) => locks.extend(answer.first().and_then(Value::as_fd).cloned()),
                Err(e) => say!(
                    crate::filechooser::DUTY,
                    "logind gave no {word} lock for {app}: {e}"
                ),
            }
        }
        let cookie = if what & IDLE != 0 {
            match bus.call_timeout(
                SAVER,
                SAVER_PATH,
                SAVER,
                "Inhibit",
                &[Value::str(&app), Value::str(&reason)],
                Some(PATIENCE),
            ) {
                Ok(answer) => answer.first().and_then(Value::as_u64).map(|c| c as u32),
                Err(e) => {
                    say!(
                        crate::filechooser::DUTY,
                        "the screen's idle not held for {app}: {e}"
                    );
                    None
                }
            }
        } else {
            None
        };
        let words: Vec<&str> = KINDS
            .iter()
            .filter(|k| what & k.0 != 0)
            .map(|k| k.1)
            .collect();
        say!(
            crate::filechooser::DUTY,
            "held {} for {app}: {reason}",
            if words.is_empty() {
                "nothing".into()
            } else {
                words.join(", ")
            }
        );
        if let Some(hold) = self.holds.get_mut(&id) {
            hold.locks = locks;
            hold.cookie = cookie;
        }
    }

    fn let_go(&self, bus: &Bus, hold: Hold) {
        if let Some(cookie) = hold.cookie {
            let _ = bus.call_timeout(
                SAVER,
                SAVER_PATH,
                SAVER,
                "UnInhibit",
                &[Value::Uint32(cookie)],
                Some(PATIENCE),
            );
        }
        say!(crate::filechooser::DUTY, "let go what {} held", hold.app);
        // logind's locks go as the descriptors close, with the hold.
    }

    /// Watches logind's LockedHint for this session, once a monitor needs it.
    fn watch_lock(&mut self) {
        if self.lock_watch.is_some() {
            return;
        }
        let login = if self.login.is_empty() {
            "auto".to_owned()
        } else {
            self.login.clone()
        };
        let events = Rc::downgrade(&self.events);
        let Some(logind) = self.logind() else { return };
        let session = match logind.call_timeout(
            LOGIND,
            LOGIND_PATH,
            MANAGER,
            "GetSession",
            &[Value::str(&login)],
            Some(PATIENCE),
        ) {
            Ok(answer) => match answer.first().and_then(Value::as_str) {
                Some(path) => path.to_owned(),
                None => return,
            },
            Err(e) => {
                say!(
                    crate::filechooser::DUTY,
                    "logind knows no session \"{login}\": {e}"
                );
                return;
            }
        };
        let rule = nova_sd::rule(&[
            ("type", "signal"),
            ("sender", LOGIND),
            ("path", &session),
            ("interface", PROPERTIES),
            ("member", "PropertiesChanged"),
            ("arg0", LOGIN_SESSION),
        ]);
        let watched = rule.and_then(|rule| {
            logind.add_match(&rule, move |m| {
                let changed = m.args().ok().and_then(|a| {
                    a.get(1)
                        .and_then(|c| c.get("LockedHint"))
                        .and_then(Value::as_bool)
                });
                if let (Some(locked), Some(events)) = (changed, events.upgrade()) {
                    events.borrow_mut().push(Event::Locked(locked));
                }
            })
        });
        let now = logind
            .get_property(LOGIND, &session, LOGIN_SESSION, "LockedHint")
            .ok()
            .and_then(|v| v.as_bool());
        match watched {
            Ok(slot) => self.lock_watch = Some(slot),
            Err(e) => say!(
                crate::filechooser::DUTY,
                "the lock's state not watched: {e}"
            ),
        }
        if let Some(locked) = now {
            self.locked = locked;
        }
    }

    /// Tells the monitor at <handle> the session's state.
    fn tell(&self, bus: &Bus, handle: &str) {
        let state = Value::options(vec![
            ("screensaver-active", Value::Bool(self.locked)),
            ("session-state", Value::Uint32(1)),
        ]);
        if let Err(e) = bus.emit_signal(
            PATH,
            INTERFACE,
            "StateChanged",
            &[Value::path(handle), state],
        ) {
            say!(
                crate::filechooser::DUTY,
                "could not tell {handle} the session's state: {e}"
            );
        }
    }

    /// Writes the listing, or takes it away while nothing is held.
    fn publish(&self) {
        let mut held: Vec<(&u64, &Hold)> = self.holds.iter().collect();
        held.sort_by_key(|(id, _)| **id);
        let mut lines = String::new();
        for (_, hold) in held {
            for (kind, word, _) in KINDS {
                if hold.what & kind != 0 {
                    lines.push_str(&format!("{word}\t{}\t{}\n", hold.app, hold.reason));
                }
            }
        }
        let written = if lines.is_empty() {
            remove(&self.listing)
        } else {
            write_atomically(&self.listing, &lines)
        };
        if let Err(e) = written {
            say!(
                crate::filechooser::DUTY,
                "could not write {}: {e}",
                self.listing.display()
            );
        }
    }
}

impl Drop for Inhibitor {
    /// Ended, it holds nothing.
    fn drop(&mut self) {
        let _ = remove(&self.listing);
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::filechooser::{serve, Setup};
    use crate::testing::{context, duty, wait_until, Service};
    use nova_sd::poll::POLLOUT;
    use nova_sd::testing::{scratch, PrivateBus};
    use std::any::Any;
    use std::fs;
    use std::os::fd::{AsRawFd, FromRawFd};
    use std::path::Path;
    use std::sync::atomic::{AtomicBool, Ordering};
    use std::sync::Mutex;
    use std::thread;
    use std::time::Instant;

    extern "C" {
        fn pipe2(fds: *mut i32, flags: i32) -> i32;
    }

    const NAME: &str = "org.freedesktop.impl.portal.desktop.nova";
    const OWN: &str = "/org/freedesktop/login1/session/_32";

    /// The locks logind handed out, as "what who why mode", each with the
    /// write end of its pipe: one whose reader is closed everywhere has been
    /// let go.
    type Handed = Arc<Mutex<Vec<(String, OwnedFd)>>>;

    /// logind, as far as this needs it: Inhibit hands over the read end of a
    /// pipe, GetSession names OWN, whose LockedHint is <locked>.
    fn logind(address: &str, handed: Handed, locked: Arc<AtomicBool>) -> Service {
        Service::start(address, move |bus| {
            let manager = Interface::new(MANAGER)
                .method("Inhibit", "ssss", "h")
                .method("GetSession", "s", "o");
            let object = bus
                .export(
                    LOGIND_PATH,
                    vec![manager],
                    move |m: &Message, args: Vec<Value>| {
                        if m.member() == Some("GetSession") {
                            assert_eq!(args[0].as_str(), Some("auto"));
                            return Ok(vec![Value::path(OWN)]);
                        }
                        let words: Vec<&str> = args.iter().filter_map(Value::as_str).collect();
                        let mut fds = [0; 2];
                        // SAFETY: a valid array of two.
                        assert_eq!(unsafe { pipe2(fds.as_mut_ptr(), 0o2000000) }, 0);
                        // SAFETY: both just made, and ours.
                        let (read, write) =
                            unsafe { (OwnedFd::from_raw_fd(fds[0]), OwnedFd::from_raw_fd(fds[1])) };
                        handed.lock().unwrap().push((words.join(" "), write));
                        Ok(vec![Value::Fd(Arc::new(read))])
                    },
                )
                .unwrap();
            struct Hint(Arc<AtomicBool>);
            impl nova_sd::Handler for Hint {
                fn call(&mut self, _: &Message, _: Vec<Value>) -> nova_sd::Result<Vec<Value>> {
                    Ok(vec![])
                }
                fn get(&mut self, _: &str, property: &str) -> Option<Value> {
                    (property == "LockedHint").then(|| Value::Bool(self.0.load(Ordering::Relaxed)))
                }
            }
            let session = bus
                .export(
                    OWN,
                    vec![Interface::new(LOGIN_SESSION).property("LockedHint", "b")],
                    Hint(locked),
                )
                .unwrap();
            assert!(bus.request_name(LOGIND, 0).unwrap());
            Box::new((object, session)) as Box<dyn Any>
        })
    }

    /// The locks logind handed out that are held now.
    fn held(handed: &Handed) -> Vec<String> {
        handed
            .lock()
            .unwrap()
            .iter()
            .filter(|(_, w)| {
                let mut fds = [PollFd::new(w.as_raw_fd(), POLLOUT)];
                nova_sd::poll::poll(&mut fds, Some(Duration::ZERO)).unwrap();
                !fds[0].broken()
            })
            .map(|(words, _)| words.clone())
            .collect()
    }

    fn read(path: &Path) -> String {
        fs::read_to_string(path).unwrap_or_default()
    }

    struct Portal {
        session: PrivateBus,
        _system: PrivateBus,
        _logind: Service,
        handed: Handed,
        locked: Arc<AtomicBool>,
        ctx: Context,
    }

    /// The portal on a private session bus, with the ScreenSaver (idle.rs)
    /// and Files' desktop file, and logind on a private system bus.
    fn start(dir: &Path) -> Option<Portal> {
        let session = PrivateBus::start()?;
        let system = PrivateBus::start()?;
        let handed: Handed = Arc::default();
        let locked = Arc::new(AtomicBool::new(false));
        let logind = logind(&system.address, handed.clone(), locked.clone());
        let ctx = context(dir);
        let apps = dir.join("share/applications");
        fs::create_dir_all(&apps).unwrap();
        fs::write(
            apps.join("org.gnome.Nautilus.desktop"),
            "[Desktop Entry]\nType=Application\nName=Files\n",
        )
        .unwrap();
        let home = dir.join("home");
        let setup = Setup {
            config: home.join(".config"),
            state: home.join(".local/state"),
            data_dirs: vec![dir.join("share")],
            user: "ann".into(),
            home,
            patience: Duration::from_millis(200),
            system_bus: Some(system.address.clone()),
            runtime: None,
        };
        duty(&session.address, &ctx, crate::idle::serve);
        let (address, portal_ctx) = (session.address.clone(), ctx.clone());
        thread::spawn(move || {
            let bus = Bus::connect(&address).unwrap();
            let _ = serve(&bus, &portal_ctx, setup);
        });
        let probe = Bus::connect(&session.address).unwrap();
        wait_until("the portal and the ScreenSaver on the bus", || {
            probe.name_owner(NAME).unwrap().is_some() && probe.name_owner(SAVER).unwrap().is_some()
        });
        Some(Portal {
            session,
            _system: system,
            _logind: logind,
            handed,
            locked,
            ctx,
        })
    }

    fn inhibit(bus: &Bus, handle: &str, app_id: &str, flags: u32, reason: &str) {
        bus.call(
            NAME,
            PATH,
            INTERFACE,
            "Inhibit",
            &[
                Value::path(handle),
                Value::str(app_id),
                Value::str(""),
                Value::Uint32(flags),
                Value::options(vec![("reason", Value::str(reason))]),
            ],
        )
        .unwrap();
    }

    fn close(bus: &Bus, handle: &str, interface: &str) {
        bus.call(NAME, handle, interface, "Close", &[]).unwrap();
    }

    #[test]
    fn what_an_app_holds_is_held_until_its_request_closes() {
        let dir = scratch("inhibit-hold");
        let Some(portal) = start(&dir) else { return };
        let listing = portal.ctx.runtime.join(LISTING);
        let idle = crate::idle::listing(&portal.ctx);
        let frontend = Bus::connect(&portal.session.address).unwrap();

        let copying = "/org/freedesktop/portal/desktop/request/1_9/t1";
        inhibit(
            &frontend,
            copying,
            "org.gnome.Nautilus",
            LOGOUT | SUSPEND | IDLE,
            "Copying\tfiles",
        );
        wait_until("the copy's holds", || {
            read(&listing) == "logout\tFiles\tCopying files\nsuspend\tFiles\tCopying files\nidle\tFiles\tCopying files\n"
                && held(&portal.handed).len() == 1
                && read(&idle) == "Files\tCopying files\n"
        });
        assert_eq!(
            held(&portal.handed),
            ["shutdown Files Copying files block-weak"]
        );

        // Another, for a user switch alone: listed, nothing taken.
        let editing = "/org/freedesktop/portal/desktop/request/1_9/t2";
        inhibit(&frontend, editing, "", SWITCH, "Unsaved text");
        wait_until("the switch's hold listed", || {
            read(&listing).ends_with("switch\tAn app\tUnsaved text\n")
        });
        assert_eq!(held(&portal.handed).len(), 1);

        close(&frontend, copying, REQUEST);
        wait_until("the copy's holds let go", || {
            read(&listing) == "switch\tAn app\tUnsaved text\n"
                && held(&portal.handed).is_empty()
                && !idle.exists()
        });
        close(&frontend, editing, REQUEST);
        wait_until("nothing listed", || !listing.exists());
    }

    #[test]
    fn an_app_holds_sixteen_requests_at_once_and_no_more() {
        let dir = scratch("inhibit-most");
        let Some(portal) = start(&dir) else { return };
        let listing = portal.ctx.runtime.join(LISTING);
        let frontend = Bus::connect(&portal.session.address).unwrap();
        let ask = |n: usize, app_id: &str| {
            frontend.call(
                NAME,
                PATH,
                INTERFACE,
                "Inhibit",
                &[
                    Value::path(format!(
                        "/org/freedesktop/portal/desktop/request/1_9/{}{n}",
                        if app_id.contains("Greedy") { "g" } else { "f" }
                    )),
                    Value::str(app_id),
                    Value::str(""),
                    Value::Uint32(LOGOUT),
                    Value::options(vec![("reason", Value::str("Copying"))]),
                ],
            )
        };
        for n in 0..MOST {
            ask(n, "org.example.Greedy").unwrap();
        }
        wait_until("sixteen of logind's locks", || {
            held(&portal.handed).len() == MOST
        });
        // One more is refused, and takes no lock.
        let refused = ask(MOST, "org.example.Greedy").unwrap_err();
        assert!(
            refused.to_string().contains("too many requests"),
            "{refused}"
        );
        // Another app's is held.
        ask(0, "org.gnome.Nautilus").unwrap();
        wait_until("Files' lock too", || held(&portal.handed).len() == MOST + 1);
        // One let go makes room for one.
        close(
            &frontend,
            "/org/freedesktop/portal/desktop/request/1_9/g0",
            REQUEST,
        );
        wait_until("one let go", || held(&portal.handed).len() == MOST);
        ask(MOST, "org.example.Greedy").unwrap();
        // logind hands the lock over before the portal has it and lists
        // it: both are waited for, not the first alone.
        wait_until("held again, and listed", || {
            held(&portal.handed).len() == MOST + 1 && read(&listing).lines().count() == MOST + 1
        });

        // A handle asked for again is refused: the second hold could never
        // be closed, its handle the first's.
        let again = ask(0, "org.gnome.Nautilus").unwrap_err();
        assert!(again.to_string().contains("handle is in use"), "{again}");
        close(
            &frontend,
            "/org/freedesktop/portal/desktop/request/1_9/f0",
            REQUEST,
        );
        wait_until("Files' let go, none left of it", || {
            held(&portal.handed).len() == MOST && read(&listing).lines().count() == MOST
        });
    }

    #[test]
    fn what_the_portal_asked_for_goes_when_it_leaves() {
        let dir = scratch("inhibit-gone");
        let Some(portal) = start(&dir) else { return };
        let listing = portal.ctx.runtime.join(LISTING);
        let frontend = Bus::connect(&portal.session.address).unwrap();
        inhibit(
            &frontend,
            "/org/freedesktop/portal/desktop/request/1_9/t",
            "",
            LOGOUT,
            "",
        );
        wait_until("held", || {
            read(&listing) == "logout\tAn app\t\n" && held(&portal.handed).len() == 1
        });
        assert_eq!(held(&portal.handed), ["shutdown An app Busy block-weak"]);
        drop(frontend);
        wait_until("let go", || {
            !listing.exists() && held(&portal.handed).is_empty()
        });
    }

    /// StateChanged signals heard, as (session, locked, state).
    type Heard = Arc<Mutex<Vec<(String, bool, u32)>>>;

    /// The StateChanged signals heard on <bus>.
    fn hear(bus: &Bus) -> (Slot, Heard) {
        let heard: Heard = Arc::default();
        let put = heard.clone();
        let slot = bus
            .match_signal(
                None,
                Some(PATH),
                Some(INTERFACE),
                Some("StateChanged"),
                move |m| {
                    let args = m.args().unwrap();
                    let state = &args[1];
                    put.lock().unwrap().push((
                        args[0].as_str().unwrap().to_owned(),
                        state
                            .get("screensaver-active")
                            .and_then(Value::as_bool)
                            .unwrap(),
                        state.get("session-state").and_then(Value::as_u64).unwrap() as u32,
                    ));
                },
            )
            .unwrap();
        (slot, heard)
    }

    fn pump_until(bus: &Bus, what: &str, mut done: impl FnMut() -> bool) {
        let until = Instant::now() + Duration::from_secs(5);
        while !done() {
            assert!(Instant::now() < until, "waited five seconds for {what}");
            bus.wait(Some(Duration::from_millis(20))).unwrap();
            bus.dispatch().unwrap();
        }
    }

    #[test]
    fn a_monitor_hears_the_session_running_and_the_lock() {
        let dir = scratch("inhibit-monitor");
        let Some(portal) = start(&dir) else { return };
        let frontend = Bus::connect(&portal.session.address).unwrap();
        let (_slot, heard) = hear(&frontend);
        let session = "/org/freedesktop/portal/desktop/session/1_9/m";
        let answer = frontend
            .call(
                NAME,
                PATH,
                INTERFACE,
                "CreateMonitor",
                &[
                    Value::path("/org/freedesktop/portal/desktop/request/1_9/m"),
                    Value::path(session),
                    Value::str(""),
                    Value::str(""),
                ],
            )
            .unwrap();
        assert_eq!(answer, [Value::Uint32(0)]);
        pump_until(&frontend, "the first state", || {
            !heard.lock().unwrap().is_empty()
        });
        assert_eq!(heard.lock().unwrap()[0], (session.to_owned(), false, 1));

        // The screen locked: logind's LockedHint.
        portal.locked.store(true, Ordering::Relaxed);
        portal._logind.send(|bus, _| {
            bus.emit_properties_changed(OWN, LOGIN_SESSION, vec![("LockedHint", Value::Bool(true))])
                .unwrap()
        });
        pump_until(&frontend, "the lock heard", || {
            heard.lock().unwrap().len() == 2
        });
        assert_eq!(heard.lock().unwrap()[1], (session.to_owned(), true, 1));

        // An answer to a question Nova never asks changes nothing.
        frontend
            .call(
                NAME,
                PATH,
                INTERFACE,
                "QueryEndResponse",
                &[Value::path(session)],
            )
            .unwrap();

        // Closed, it hears no more.
        close(&frontend, session, SESSION);
        portal._logind.send(|bus, _| {
            bus.emit_properties_changed(
                OWN,
                LOGIN_SESSION,
                vec![("LockedHint", Value::Bool(false))],
            )
            .unwrap()
        });
        let until = Instant::now() + Duration::from_millis(300);
        while Instant::now() < until {
            frontend.wait(Some(Duration::from_millis(20))).unwrap();
            frontend.dispatch().unwrap();
        }
        assert_eq!(heard.lock().unwrap().len(), 2);
    }
}
