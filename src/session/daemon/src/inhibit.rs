//! Apps holding off the end of the session and the screen's idle: the desktop
//! portal's Inhibit, answered on the portal's object (filechooser.rs). Files
//! copying, an editor with unsaved text, a film ask for it.
//!
//! What an app asks for is held until its request is closed, or until the
//! portal leaves the bus:
//!
//!   1 logout       logind's "shutdown" lock, block-weak: Nova's shut down,
//!                  restart and log out say who holds it, and offer to go on
//!                  anyway; one typed in a terminal goes past it
//!   2 user switch  listed only: nothing in Nova switches users
//!   4 suspend      listed only: a sleep here is the user's own wish
//!   8 idle         org.freedesktop.ScreenSaver's Inhibit (idle.rs)
//!
//! $XDG_RUNTIME_DIR/nova/session-inhibitors lists it, one
//! "what<TAB>app<TAB>reason" a line, and is gone while nothing is held.
//!
//! An app may watch too (CreateMonitor), which browsers and GTK's apps do: it
//! hears whether the screen is locked, at once and at each change. The end of
//! the session is not among it: an app with something to lose holds it off.

use std::cell::RefCell;
use std::collections::{BTreeMap, HashMap};
use std::os::fd::OwnedFd;
use std::path::PathBuf;
use std::rc::Rc;
use std::sync::Arc;
use std::time::Duration;

use nova_sd::{Bus, Error, Interface, Message, Slot, Value, ERROR_INVALID_ARGS};

use crate::common::{remove, write_atomically, Context};
use crate::filechooser::{DUTY, PATH};
use crate::idle::one_line;
use crate::{debug, say};

pub const INTERFACE: &str = "org.freedesktop.impl.portal.Inhibit";
/// The listing, in the runtime folder.
pub const LISTING: &str = "session-inhibitors";
const REQUEST: &str = "org.freedesktop.impl.portal.Request";
const SESSION: &str = "org.freedesktop.impl.portal.Session";
const FAILED: &str = "org.freedesktop.portal.Error.Failed";

/// The most requests held at once: each may be an open file here. And the
/// most apps that watch.
const MOST: usize = 64;

/// The state of a session that is not ending, as a monitor is told it.
const RUNNING: u32 = 1;

const LOGOUT: u32 = 1;
const IDLE: u32 = 8;
/// Each kind as the listing names it.
const KINDS: [(u32, &str); 4] = [
    (LOGOUT, "logout"),
    (2, "switch"),
    (4, "suspend"),
    (IDLE, "idle"),
];

const LOGIND: &str = "org.freedesktop.login1";
const LOGIND_PATH: &str = "/org/freedesktop/login1";
const MANAGER: &str = "org.freedesktop.login1.Manager";
const SAVER: &str = "org.freedesktop.ScreenSaver";
pub const SAVER_PATH: &str = "/org/freedesktop/ScreenSaver";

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
    app: String,
    reason: String,
    /// The portal's connection that asked, whose leaving ends it.
    caller: String,
    /// logind's lock, let go as it is dropped.
    lock: Option<Arc<OwnedFd>>,
    /// The ScreenSaver's cookie, for idle.
    cookie: Option<Value>,
    /// Its handle, and the object there, whose Close ends it.
    handle: String,
    _request: Slot,
}

/// An app that watches, until it closes its session.
struct Monitor {
    session: String,
    /// The portal's connection that asked, whose leaving ends it.
    caller: String,
    _object: Slot,
}

/// What comes in while the bus is dispatched, done after.
enum Event {
    Take(u64),
    Close(u64),
    Gone(String),
    Watch(u64),
    Unwatch(u64),
    Locked(bool),
}

pub struct Inhibitor {
    ctx: Context,
    listing: PathBuf,
    data_dirs: Vec<PathBuf>,
    holds: BTreeMap<u64, Hold>,
    monitors: BTreeMap<u64, Monitor>,
    /// The ScreenSaver's word of the lock, from the first monitor on.
    saver: Option<Slot>,
    callers: HashMap<String, Slot>,
    count: u64,
    events: Rc<RefCell<Vec<Event>>>,
}

impl Inhibitor {
    pub fn new(ctx: &Context, data_dirs: Vec<PathBuf>) -> Inhibitor {
        let listing = ctx.runtime.join(LISTING);
        // A listing left by a run that ended holds nothing any more.
        let _ = remove(&listing);
        Inhibitor {
            ctx: ctx.clone(),
            listing,
            data_dirs,
            holds: BTreeMap::new(),
            monitors: BTreeMap::new(),
            saver: None,
            callers: HashMap::new(),
            count: 0,
            events: Rc::default(),
        }
    }

    /// A call to the portal's Inhibit interface.
    pub fn call(
        &mut self,
        bus: &Bus,
        call: &Message,
        args: Vec<Value>,
    ) -> Result<Vec<Value>, Error> {
        match call.member() {
            Some("CreateMonitor") => self.monitor(bus, call, &args),
            // An answer to the session's end, which is never asked about.
            Some("QueryEndResponse") => Ok(vec![]),
            _ => self.inhibit(bus, call, &args),
        }
    }

    /// Puts an object at <path> whose Close is <event>.
    fn closable(
        &self,
        bus: &Bus,
        path: &str,
        interface: Interface,
        event: fn(u64) -> Event,
        id: u64,
    ) -> Result<Slot, Error> {
        let events = Rc::downgrade(&self.events);
        let close = move |_: &Message, _: Vec<Value>| {
            if let Some(events) = events.upgrade() {
                events.borrow_mut().push(event(id));
            }
            Ok(vec![])
        };
        bus.export(path, vec![interface.method("Close", "", "")], close)
            .map_err(|_| Error::bus(FAILED, "the request's handle cannot be used"))
    }

    /// An app that wants to hear of the lock.
    fn monitor(&mut self, bus: &Bus, call: &Message, args: &[Value]) -> Result<Vec<Value>, Error> {
        let session = args.get(1).and_then(Value::as_str).unwrap_or_default();
        if self.monitors.len() >= MOST {
            return Err(Error::bus(FAILED, "too many apps watch at once"));
        }
        let id = self.count + 1;
        let interface = Interface::new(SESSION).signal("Closed", "");
        let object = self.closable(bus, session, interface, Event::Unwatch, id)?;
        self.count = id;
        let caller = call.sender().unwrap_or_default().to_owned();
        self.watch(bus, &caller);
        let monitor = Monitor {
            session: session.to_owned(),
            caller,
            _object: object,
        };
        self.monitors.insert(id, monitor);
        self.events.borrow_mut().push(Event::Watch(id));
        Ok(vec![Value::Uint32(0)])
    }

    fn inhibit(&mut self, bus: &Bus, call: &Message, args: &[Value]) -> Result<Vec<Value>, Error> {
        let [handle, app_id, _window, flags, options] = args else {
            return Err(Error::bus(ERROR_INVALID_ARGS, "no such method"));
        };
        let handle = handle.as_str().unwrap_or_default();
        if self.holds.len() >= MOST {
            return Err(Error::bus(FAILED, "too many requests held at once"));
        }
        // A second object there would leave the first hold nothing to close
        // it by.
        if self.holds.values().any(|h| h.handle == handle) {
            return Err(Error::bus(FAILED, "the request's handle is in use"));
        }
        let id = self.count + 1;
        let request = self.closable(bus, handle, Interface::new(REQUEST), Event::Close, id)?;
        self.count = id;
        let caller = call.sender().unwrap_or_default().to_owned();
        self.watch(bus, &caller);
        let reason = options.get("reason").and_then(Value::as_str);
        let app = crate::apps::name(app_id.as_str().unwrap_or_default(), &self.data_dirs);
        let hold = Hold {
            what: flags.as_u64().unwrap_or(0) as u32,
            app: match one_line(&app, 120) {
                name if name.is_empty() => "An app".into(),
                name => name,
            },
            reason: one_line(reason.unwrap_or_default(), 120),
            caller,
            lock: None,
            cookie: None,
            handle: handle.to_owned(),
            _request: request,
        };
        self.holds.insert(id, hold);
        self.events.borrow_mut().push(Event::Take(id));
        Ok(vec![])
    }

    /// Does what came in while the bus was dispatched.
    pub fn settle(&mut self, bus: &Bus) {
        loop {
            let events = self.events.take();
            if events.is_empty() {
                return;
            }
            for event in events {
                match event {
                    Event::Take(id) => self.take(bus, id),
                    Event::Close(id) => self.let_go(bus, |at, _| at == id),
                    Event::Gone(caller) => {
                        self.let_go(bus, |_, hold| hold.caller == caller);
                        self.monitors.retain(|_, monitor| monitor.caller != caller);
                        self.callers.remove(&caller);
                    }
                    Event::Watch(id) => self.begin(bus, id),
                    Event::Unwatch(id) => drop(self.monitors.remove(&id)),
                    Event::Locked(locked) => {
                        for monitor in self.monitors.values() {
                            tell(bus, monitor, locked);
                        }
                    }
                }
            }
            self.publish();
        }
    }

    /// Watches <caller>, the portal, leave the bus: what it asked for goes.
    fn watch(&mut self, bus: &Bus, caller: &str) {
        if self.callers.contains_key(caller) {
            return;
        }
        let events = Rc::downgrade(&self.events);
        let who = caller.to_owned();
        let watched = bus.watch_name(caller, move |owner| {
            if let (None, Some(events)) = (owner, events.upgrade()) {
                events.borrow_mut().push(Event::Gone(who.clone()));
            }
        });
        match watched {
            Ok((slot, owner)) => {
                self.callers.insert(caller.to_owned(), slot);
                if owner.is_none() {
                    let gone = Event::Gone(caller.to_owned());
                    self.events.borrow_mut().push(gone);
                }
            }
            Err(e) => say!(DUTY, "could not watch {caller}: {e}"),
        }
    }

    /// Tells monitor <id> whether the screen is locked, and listens for what
    /// comes after.
    fn begin(&mut self, bus: &Bus, id: u64) {
        let yes = |args: &[Value]| args.first().and_then(Value::as_bool) == Some(true);
        if self.saver.is_none() {
            let events = Rc::downgrade(&self.events);
            let heard = move |m: &Message| {
                if let (Ok(args), Some(events)) = (m.args(), events.upgrade()) {
                    events.borrow_mut().push(Event::Locked(yes(&args)));
                }
            };
            let (from, at) = (Some(SAVER), Some(SAVER_PATH));
            match bus.match_signal(from, at, Some(SAVER), Some("ActiveChanged"), heard) {
                Ok(slot) => self.saver = Some(slot),
                Err(e) => say!(DUTY, "could not listen for the lock: {e}"),
            }
        }
        let patience = Some(PATIENCE);
        let now = bus.call_timeout(SAVER, SAVER_PATH, SAVER, "GetActive", &[], patience);
        if let Some(monitor) = self.monitors.get(&id) {
            tell(bus, monitor, now.is_ok_and(|answer| yes(&answer)));
        }
    }

    /// Takes what request <id> asked for.
    fn take(&mut self, bus: &Bus, id: u64) {
        let Some(hold) = self.holds.get_mut(&id) else {
            return;
        };
        let (app, reason) = (Value::str(&hold.app), Value::str(&hold.reason));
        if hold.what & LOGOUT != 0 {
            let why = match hold.reason.as_str() {
                "" => Value::str("Busy"),
                _ => reason.clone(),
            };
            let what = Value::str("shutdown");
            let words = [what, app.clone(), why, Value::str("block-weak")];
            let answer = self.ctx.system_bus().and_then(|logind| {
                let patience = Some(PATIENCE);
                logind.call_timeout(LOGIND, LOGIND_PATH, MANAGER, "Inhibit", &words, patience)
            });
            match answer {
                Ok(answer) => hold.lock = answer.first().and_then(Value::as_fd).cloned(),
                Err(e) => say!(DUTY, "logind gave no lock for {}: {e}", hold.app),
            }
        }
        if hold.what & IDLE != 0 {
            let words = [app, reason];
            let patience = Some(PATIENCE);
            match bus.call_timeout(SAVER, SAVER_PATH, SAVER, "Inhibit", &words, patience) {
                Ok(answer) => hold.cookie = answer.into_iter().next(),
                Err(e) => say!(DUTY, "the idle is not held for {}: {e}", hold.app),
            }
        }
        debug!(DUTY, "held {} for {}", hold.words().join(", "), hold.app);
    }

    /// Lets go the holds that <goes> says; logind's locks go with them.
    fn let_go(&mut self, bus: &Bus, goes: impl Fn(u64, &Hold) -> bool) {
        self.holds.retain(|id, hold| {
            if !goes(*id, hold) {
                return true;
            }
            if let Some(cookie) = hold.cookie.take() {
                let _ = bus.call_no_reply(SAVER, SAVER_PATH, SAVER, "UnInhibit", &[cookie]);
            }
            debug!(DUTY, "let go what {} held", hold.app);
            false
        });
    }

    /// Writes the listing, or takes it away while nothing is held.
    fn publish(&self) {
        let mut lines = String::new();
        for hold in self.holds.values() {
            for word in hold.words() {
                lines.push_str(&format!("{word}\t{}\t{}\n", hold.app, hold.reason));
            }
        }
        let written = if lines.is_empty() {
            remove(&self.listing)
        } else {
            write_atomically(&self.listing, &lines)
        };
        if let Err(e) = written {
            say!(DUTY, "could not write {}: {e}", self.listing.display());
        }
    }
}

fn tell(bus: &Bus, monitor: &Monitor, locked: bool) {
    let state = Value::options(vec![
        ("screensaver-active", Value::Bool(locked)),
        ("session-state", Value::Uint32(RUNNING)),
    ]);
    let words = [Value::path(&monitor.session), state];
    if let Err(e) = bus.emit_signal(PATH, INTERFACE, "StateChanged", &words) {
        say!(DUTY, "could not tell an app of the lock: {e}");
    }
}

impl Hold {
    fn words(&self) -> Vec<&'static str> {
        let held = KINDS.iter().filter(|(kind, _)| self.what & kind != 0);
        held.map(|(_, word)| *word).collect()
    }
}

impl Drop for Inhibitor {
    fn drop(&mut self) {
        let _ = remove(&self.listing);
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::filechooser::{serve, Setup};
    use crate::testing::{context, duty, lock_session, locked_session, wait_until, Service};
    use nova_sd::poll::{poll, PollFd, POLLOUT};
    use nova_sd::testing::{scratch, PrivateBus};
    use std::any::Any;
    use std::fs;
    use std::io::{pipe, PipeWriter};
    use std::os::fd::AsRawFd;
    use std::path::Path;
    use std::sync::atomic::AtomicBool;
    use std::sync::Mutex;
    use std::thread;

    const NAME: &str = "org.freedesktop.impl.portal.desktop.nova";

    /// The locks logind handed out, as "what who why mode", each with the
    /// write end of its pipe: one whose reader is closed everywhere has been
    /// let go.
    type Handed = Arc<Mutex<Vec<(String, PipeWriter)>>>;

    fn logind(address: &str, handed: Handed, locked: Arc<AtomicBool>) -> Service {
        Service::start(address, move |bus| {
            let manager = Interface::new(MANAGER)
                .method("Inhibit", "ssss", "h")
                .method("GetSession", "s", "o");
            let answer = move |call: &Message, args: Vec<Value>| {
                if call.member() == Some("GetSession") {
                    return Ok(vec![Value::path(crate::testing::SESSION_PATH)]);
                }
                let words: Vec<&str> = args.iter().filter_map(Value::as_str).collect();
                let (read, write) = pipe().unwrap();
                handed.lock().unwrap().push((words.join(" "), write));
                Ok(vec![Value::Fd(Arc::new(read.into()))])
            };
            let object = bus.export(LOGIND_PATH, vec![manager], answer).unwrap();
            let session = locked_session(bus, locked);
            assert!(bus.request_name(LOGIND, 0).unwrap());
            Box::new((object, session)) as Box<dyn Any>
        })
    }

    struct Portal {
        session: PrivateBus,
        _system: PrivateBus,
        logind: Service,
        handed: Handed,
        locked: Arc<AtomicBool>,
        ctx: Context,
    }

    /// The portal on a private session bus, with the ScreenSaver (idle.rs)
    /// and Files' desktop file, and logind on a private system bus.
    fn start(dir: &Path) -> Option<Portal> {
        let (session, system) = (PrivateBus::start()?, PrivateBus::start()?);
        let handed = Handed::default();
        let locked = Arc::<AtomicBool>::default();
        let logind = logind(&system.address, handed.clone(), locked.clone());
        let mut ctx = context(dir);
        ctx.system = Some(system.address.clone());
        let apps = dir.join("share/applications");
        fs::create_dir_all(&apps).unwrap();
        let files = "[Desktop Entry]\nType=Application\nName=Files\n";
        fs::write(apps.join("org.gnome.Nautilus.desktop"), files).unwrap();
        let home = dir.join("home");
        let setup = Setup {
            config: home.join(".config"),
            state: home.join(".local/state"),
            data_dirs: vec![dir.join("share")],
            user: "ann".into(),
            home,
            patience: Duration::from_millis(200),
            runtime: None,
        };
        duty(&session.address, &ctx, crate::idle::serve);
        let (address, portal_ctx) = (session.address.clone(), ctx.clone());
        thread::spawn(move || {
            let bus = Bus::connect(&address).unwrap();
            let _ = serve(&bus, &portal_ctx, setup);
        });
        let probe = Bus::connect(&session.address).unwrap();
        wait_until("the portal and the ScreenSaver", || {
            [NAME, SAVER].map(|n| probe.name_owner(n).unwrap().is_some()) == [true; 2]
        });
        Some(Portal {
            session,
            _system: system,
            logind,
            handed,
            locked,
            ctx,
        })
    }

    impl Portal {
        fn frontend(&self) -> Bus {
            Bus::connect(&self.session.address).unwrap()
        }

        /// The locks logind handed out that are held now.
        fn locks(&self) -> Vec<String> {
            let handed = self.handed.lock().unwrap();
            let held = handed.iter().filter(|(_, write)| {
                let mut fds = [PollFd::new(write.as_raw_fd(), POLLOUT)];
                poll(&mut fds, Some(Duration::ZERO)).unwrap();
                !fds[0].broken()
            });
            held.map(|(words, _)| words.clone()).collect()
        }

        fn listed(&self) -> String {
            fs::read_to_string(self.ctx.runtime.join(LISTING)).unwrap_or_default()
        }

        fn idle(&self) -> String {
            fs::read_to_string(crate::idle::listing(&self.ctx)).unwrap_or_default()
        }
    }

    fn handle(n: usize) -> String {
        format!("/org/freedesktop/portal/desktop/request/1_9/t{n}")
    }

    fn inhibit(
        bus: &Bus,
        n: usize,
        app_id: &str,
        flags: u32,
        reason: &str,
    ) -> nova_sd::Result<Vec<Value>> {
        let words = [
            Value::path(handle(n)),
            Value::str(app_id),
            Value::str(""),
            Value::Uint32(flags),
            Value::options(vec![("reason", Value::str(reason))]),
        ];
        bus.call(NAME, PATH, INTERFACE, "Inhibit", &words)
    }

    #[test]
    fn what_an_app_holds_is_held_until_its_request_closes() {
        let dir = scratch("inhibit-hold");
        let Some(portal) = start(&dir) else { return };
        let frontend = portal.frontend();
        let close = |n: usize| {
            frontend
                .call(NAME, &handle(n), REQUEST, "Close", &[])
                .unwrap()
        };
        inhibit(&frontend, 1, "org.gnome.Nautilus", 13, "Copying\tfiles").unwrap();
        let copying = "logout\tFiles\tCopying files\nsuspend\tFiles\tCopying files\nidle\tFiles\tCopying files\n";
        wait_until("the copy's holds", || portal.listed() == copying);
        assert_eq!(portal.locks(), ["shutdown Files Copying files block-weak"]);
        assert_eq!(portal.idle(), "Files\tCopying files\n");

        // A handle in use is refused: the second hold could never be closed.
        assert!(inhibit(&frontend, 1, "", LOGOUT, "").is_err());
        // Another, for a user switch alone: listed, nothing taken.
        inhibit(&frontend, 2, "", 2, "Unsaved text").unwrap();
        wait_until("the switch's hold", || {
            portal.listed() == format!("{copying}switch\tAn app\tUnsaved text\n")
        });
        assert_eq!(portal.locks().len(), 1);

        close(1);
        wait_until("the copy's holds let go", || {
            portal.listed() == "switch\tAn app\tUnsaved text\n"
                && portal.locks().is_empty()
                && portal.idle().is_empty()
        });
        close(2);
        wait_until("nothing listed", || {
            !portal.ctx.runtime.join(LISTING).exists()
        });
    }

    #[test]
    fn what_the_portal_asked_for_goes_when_it_leaves() {
        let dir = scratch("inhibit-gone");
        let Some(portal) = start(&dir) else { return };
        let frontend = portal.frontend();
        for n in 0..MOST {
            inhibit(&frontend, n, "", LOGOUT, "").unwrap();
        }
        wait_until("all held", || portal.locks().len() == MOST);
        assert_eq!(portal.locks()[0], "shutdown An app Busy block-weak");
        assert!(inhibit(&frontend, MOST, "", LOGOUT, "").is_err());
        drop(frontend);
        wait_until("let go", || {
            portal.listed().is_empty() && portal.locks().is_empty()
        });
    }

    #[test]
    fn an_app_that_watches_hears_of_the_lock_until_it_stops() {
        let dir = scratch("inhibit-monitor");
        let Some(portal) = start(&dir) else { return };
        let frontend = portal.frontend();
        let session = |n: usize| format!("/org/freedesktop/portal/desktop/session/1_9/t{n}");
        type Heard = Vec<(String, Option<Value>, Option<Value>)>;
        let heard: Rc<RefCell<Heard>> = Rc::default();
        let said = heard.clone();
        let listen = move |m: &Message| {
            let args = m.args().unwrap_or_default();
            let session = args.first().and_then(Value::as_str).unwrap_or_default();
            let state = |key: &str| args.get(1).and_then(|state| state.get(key)).cloned();
            let (locked, session_is) = (state("screensaver-active"), state("session-state"));
            said.borrow_mut()
                .push((session.to_owned(), locked, session_is));
        };
        let (from, at) = (Some(NAME), Some(PATH));
        let _signal = frontend
            .match_signal(from, at, Some(INTERFACE), Some("StateChanged"), listen)
            .unwrap();
        let watch = |n: usize| {
            let (handle, session) = (Value::path(handle(n)), Value::path(session(n)));
            let words = [handle, session, Value::str(""), Value::str("")];
            frontend
                .call(NAME, PATH, INTERFACE, "CreateMonitor", &words)
                .unwrap()
        };
        let hears = |what: &str, want: &[(usize, bool)]| {
            let told = |(n, locked): &(usize, bool)| {
                let (locked, running) = (Value::Bool(*locked), Value::Uint32(1));
                (session(*n), Some(locked), Some(running))
            };
            let want: Heard = want.iter().map(told).collect();
            wait_until(what, || {
                frontend.dispatch().unwrap();
                *heard.borrow() == want
            });
            heard.borrow_mut().clear();
        };
        assert_eq!(watch(1), [Value::Uint32(0)]);
        hears("open, as it starts to watch", &[(1, false)]);
        lock_session(&portal.logind, &portal.locked, true);
        hears("the lock", &[(1, true)]);
        let active = frontend.call(SAVER, SAVER_PATH, SAVER, "GetActive", &[]);
        assert_eq!(active.unwrap(), [Value::Bool(true)]);
        watch(2);
        hears("locked, for one that comes now", &[(2, true)]);
        let first = session(1);
        frontend.call(NAME, &first, SESSION, "Close", &[]).unwrap();
        lock_session(&portal.logind, &portal.locked, false);
        hears("the unlock, told to the other alone", &[(2, false)]);
    }
}
