//! Sharing the screen: the desktop portal's ScreenCast, in front of
//! xdg-desktop-portal-hyprland's (xdph), which makes the pictures. Each call
//! goes on to it and its answer back; on the way Nova knows what xdph tells
//! nobody:
//!
//! - which app asks, what it can take and whether it would like to ask once
//!   only, for the card (share.rs). xdph runs the card's program and waits for
//!   it, so one SelectSources at a time is let through, and the program that
//!   asks here (org.nova.Sharing) is that one's. An app that gives up takes
//!   its card away, and one that was told no three times in half a minute is
//!   refused without a card for as long: the card takes the keys;
//! - what an app was let share while it runs. Chromium, and what is built on
//!   it, shares twice: for the picture in a dialog of its own, then for the
//!   call. The second is given the same without a second card. xdph would do
//!   it by the window's class, and might take another window of that app;
//! - what is shared with whom, in $XDG_RUNTIME_DIR/nova/shares, for the light
//!   in the bar, whose click ends it (Stop);
//! - when it is over: the shared window closed, the screen unplugged, xdph
//!   gone. xdph only stops sending pictures then, and the others in the call
//!   look at the last one while the app believes that it shares; here the
//!   session is closed, which tells it;
//! - whether the screen is locked. Who is sent the screen sees the lock then,
//!   but Hyprland would go on sending a window as it is under it.
//!
//! A share outlives a restart of this daemon: the file says what to take up.

use std::cell::RefCell;
use std::collections::{BTreeMap, HashMap, VecDeque};
use std::ffi::c_int;
use std::fs;
use std::path::PathBuf;
use std::rc::Rc;
use std::time::{Duration, Instant};

use nova_sd::json::{self, quote, Json};
use nova_sd::poll::{poll, PollFd, POLLIN};
use nova_sd::{Bus, Deferred, Error, Handler, Interface, Message, Slot, Value};
use nova_sd::{ERROR_FAILED, ERROR_INVALID_ARGS, NAME_QUEUE};

use crate::common::{write_atomically, Context};
use crate::idle::one_line;
use crate::{apps, camera, hypr, idle, inhibit, say};

pub const DUTY: &str = "screen-sharing";

pub const NAME: &str = "org.freedesktop.impl.portal.desktop.nova.sharing";
pub const PATH: &str = "/org/freedesktop/portal/desktop";
/// What the card's program and the bar ask of Nova's own.
pub const OURS: &str = "org.nova.Sharing";
/// Who is sent what, in the runtime folder.
pub const LISTING: &str = "shares";

const CAST: &str = "org.freedesktop.impl.portal.ScreenCast";
const SESSION: &str = "org.freedesktop.impl.portal.Session";
const REQUEST: &str = "org.freedesktop.impl.portal.Request";
const XDPH: &str = "org.freedesktop.impl.portal.desktop.hyprland";
const ACCESS_DENIED: &str = "org.freedesktop.DBus.Error.AccessDenied";

/// What xdph says of itself: screens, windows and parts of a screen; the
/// pointer hidden or in the picture. Said here, as the desktop portal asks
/// while the session starts and waits for the answer.
const KINDS: u32 = 1 | 2 | 4;
const POINTERS: u32 = 1 | 2;
const VERSION: u32 = 6;

const SUCCESS: u32 = 0;
const CANCELLED: u32 = 1;
const ENDED: u32 = 2;

/// The card waits for its user as long as it takes.
const FOREVER: Duration = Duration::from_micros(u64::MAX);

/// An app that is told no this often, each within COOL of the one before, is
/// refused without a card until as long has gone by.
const NOES: u32 = 3;
const COOL: Duration = Duration::from_secs(30);

/// PersistMode: what was chosen holds while the app runs.
const WHILE_IT_RUNS: u64 = 1;
/// And how long after it ended a share may go on without a card. An app that
/// comes later than this is not going on with it.
const SOON: Duration = Duration::from_secs(30);
/// Who gave the data by which a share is known again.
const ISSUER: &str = "nova";

const SIGTERM: c_int = 15;
extern "C" {
    fn kill(pid: c_int, signal: c_int) -> c_int;
}

type Answer = Result<Vec<Value>, Error>;

/// An app's SelectSources: the question what to share.
struct Ask {
    id: u64,
    session: String,
    /// The app, by its name.
    name: String,
    args: Vec<Value>,
    answer: Deferred,
    /// xdph has it, and may run the card's program for it.
    sent: bool,
    /// The card's program, while it asks.
    picker: Option<c_int>,
    gave_up: bool,
    /// The request's object, whose Close says that the app gave up.
    _request: Option<Slot>,
}

/// A session of an app's, until it is closed.
struct Share {
    name: String,
    /// The app's desktop entry, or "".
    entry: String,
    /// Who asked: the desktop portal, whose leaving ends it.
    caller: String,
    /// "screen:<name>", "region:<name of its screen>@<x>,<y>,<w>,<h>",
    /// "window:<address>" ("window:" alone for one that cannot be told), or ""
    /// for not known.
    what: String,
    /// The app asked to share the same again while it runs.
    goes_on: bool,
    /// Its streams in PipeWire; none until it has started.
    nodes: Vec<u64>,
    _session: Option<Slot>,
}

/// What comes in while the bus is dispatched, done after.
enum Event {
    Created(String, Share, Deferred, Answer),
    Chosen(u64, Answer),
    Started(String, Deferred, Answer),
    /// The app no longer wants request <id>.
    GaveUp(u64),
    /// The app ended the session.
    Closed(String),
    /// A connection left the bus: a desktop portal's, or xdph's.
    Left(String),
    /// The screen was locked, or opened.
    Locked(bool),
}

struct Front {
    ctx: Context,
    bus: Bus,
    data_dirs: Vec<PathBuf>,
    asks: VecDeque<Ask>,
    shares: BTreeMap<String, Share>,
    callers: HashMap<String, Slot>,
    /// What an app that goes on with it shared in a session, and when it ended
    /// that.
    over: HashMap<String, (String, Instant)>,
    /// How often each app was told no, and when last.
    noes: HashMap<String, (u32, Instant)>,
    count: u64,
    locked: bool,
    events: Rc<RefCell<VecDeque<Event>>>,
}

/// The portal's object and Nova's own: both are the front's.
struct Portal(Rc<RefCell<Front>>);

impl Handler for Portal {
    fn call(&mut self, call: &Message, args: Vec<Value>) -> Answer {
        let mut front = self.0.borrow_mut();
        match call.member() {
            Some("CreateSession") => front.create(call, args),
            Some("SelectSources") => front.select(call, args),
            Some("Start") => front.start(call, args),
            Some("Asking") => front.asking(&args),
            Some("Chose") => front.chose(text(&args, 0)),
            Some("Stop") => front.stop(),
            _ => Err(Error::bus(ERROR_INVALID_ARGS, "no such method")),
        }
    }

    fn get(&mut self, _interface: &str, property: &str) -> Option<Value> {
        match property {
            "AvailableSourceTypes" => Some(Value::Uint32(KINDS)),
            "AvailableCursorModes" => Some(Value::Uint32(POINTERS)),
            "version" => Some(Value::Uint32(VERSION)),
            _ => None,
        }
    }
}

fn reply(answer: Deferred, code: u32) {
    let nothing = Value::options(Vec::<(&str, Value)>::new());
    let _ = answer.reply(Ok(vec![Value::Uint32(code), nothing]));
}

/// Gives the app what xdph said, or that it ended where xdph could not say.
fn pass_on(answer: Deferred, said: Answer) {
    match said {
        Ok(values) => drop(answer.reply(Ok(values))),
        Err(e) => {
            say!(DUTY, "the screen cannot be shared: {e}");
            reply(answer, ENDED);
        }
    }
}

fn succeeded(said: &Answer) -> bool {
    let code = said
        .as_ref()
        .ok()
        .and_then(|values| values.first()?.as_u64());
    code == Some(SUCCESS.into())
}

fn text(args: &[Value], at: usize) -> &str {
    args.get(at).and_then(Value::as_str).unwrap_or_default()
}

/// The connection a session's path is named for: ":1.42" in
/// /org/freedesktop/portal/desktop/session/1_42/<token>.
fn owner_of(session: &str) -> Option<String> {
    let owner = session.split_once("/session/")?.1.split('/').next()?;
    (!owner.is_empty()).then(|| format!(":{}", owner.replace('_', ".")))
}

/// The streams in PipeWire, in Start's answer.
fn nodes(results: &Value) -> Vec<u64> {
    let streams = results.get("streams").and_then(Value::as_list);
    let node = |stream: &Value| stream.as_list()?.first()?.as_u64();
    streams.unwrap_or(&[]).iter().filter_map(node).collect()
}

/// What xdph shares where no card said it, as the app was let share it again:
/// from the data it gives for the next time. <windows> gives the addresses of
/// a class's.
fn restored(results: &Value, windows: &dyn Fn(&str) -> Vec<String>) -> String {
    let data = results
        .get("restore_data")
        .and_then(|d| d.as_list()?.get(2));
    let said = |key: &str| data?.get(key)?.as_str().filter(|s| !s.is_empty());
    if let Some(class) = said("windowClass") {
        return match &windows(class)[..] {
            [one] => format!("window:{one}"),
            _ => "window:".into(),
        };
    }
    said("output").map_or_else(String::new, |output| format!("screen:{output}"))
}

/// The answer to Start with the data by which <session> is known again. The
/// desktop portal keeps it, and gives the app a token for it.
fn known_again(mut results: Vec<Value>, session: &str) -> Vec<Value> {
    if let Some(Value::Dict(_, _, entries)) = results.get_mut(1) {
        let data = Value::Struct(vec![
            Value::str(ISSUER),
            Value::Uint32(1),
            Value::variant(Value::str(session)),
        ]);
        let mut add = |key: &str, value| entries.push((Value::str(key), Value::variant(value)));
        add("restore_data", data);
        add("persist_mode", Value::Uint32(WHILE_IT_RUNS as u32));
    }
    results
}

/// The session an app goes on with, in its SelectSources.
fn goes_on_with(args: &[Value]) -> Option<&str> {
    let data = args.get(3)?.get("restore_data")?.as_list()?;
    let ours = data.first()?.as_str() == Some(ISSUER);
    data.get(2)?.as_str().filter(|_| ours)
}

/// The addresses of a class's windows, in Hyprland's j/clients.
fn windows_of(clients: &str, class: &str) -> Vec<String> {
    let list = json::parse(clients);
    let list = list.as_ref().and_then(Json::as_array).unwrap_or(&[]);
    list.iter()
        .filter(|w| w.get("class").and_then(Json::as_str) == Some(class))
        .filter_map(|w| w.get("address")?.as_str())
        .map(|address| address.trim_start_matches("0x").to_owned())
        .collect()
}

impl Front {
    fn new(bus: &Bus, ctx: &Context, data_dirs: Vec<PathBuf>) -> Front {
        Front {
            ctx: ctx.clone(),
            bus: bus.clone(),
            data_dirs,
            asks: VecDeque::new(),
            shares: BTreeMap::new(),
            callers: HashMap::new(),
            over: HashMap::new(),
            noes: HashMap::new(),
            count: 0,
            locked: false,
            events: Rc::default(),
        }
    }

    /// Hands a call on to xdph; <then> makes an event of its answer, or of
    /// its not being there.
    fn hand_on(&self, member: &str, args: &[Value], then: impl FnOnce(Answer) -> Event + 'static) {
        let then = Rc::new(RefCell::new(Some(then)));
        let (events, later) = (Rc::downgrade(&self.events), then.clone());
        let heard = move |said: Answer| {
            if let (Some(events), Some(then)) = (events.upgrade(), later.take()) {
                events.borrow_mut().push_back(then(said));
            }
        };
        let forever = Some(FOREVER);
        let sent = self
            .bus
            .call_async(XDPH, PATH, CAST, member, args, forever, heard);
        if let Err(e) = sent {
            let event = then.take().map(|then| then(Err(e)));
            self.events.borrow_mut().extend(event);
        }
    }

    /// An object at <path> with a Close, which is <event> when it comes from
    /// <caller>, who had the object made.
    fn closable(
        &self,
        path: &str,
        interface: Interface,
        caller: &str,
        event: impl Fn() -> Event + 'static,
    ) -> Result<Slot, Error> {
        let events = Rc::downgrade(&self.events);
        let caller = caller.to_owned();
        let close = move |call: &Message, _: Vec<Value>| {
            if call.sender() != Some(caller.as_str()) {
                return Err(Error::bus(ACCESS_DENIED, "only who asked for it closes it"));
            }
            if let Some(events) = events.upgrade() {
                events.borrow_mut().push_back(event());
            }
            Ok(vec![])
        };
        let object = vec![interface.method("Close", "", "")];
        self.bus.export(path, object, close)
    }

    fn session(&self, path: &str, caller: &str) -> Result<Slot, Error> {
        let interface = Interface::new(SESSION).signal("Closed", "");
        let session = path.to_owned();
        self.closable(path, interface, caller, move || {
            Event::Closed(session.clone())
        })
    }

    /// Watches <name> leave the bus. Whether it is there.
    fn watch(&mut self, name: &str) -> bool {
        if self.callers.contains_key(name) {
            return true;
        }
        let events = Rc::downgrade(&self.events);
        let who = name.to_owned();
        let watched = self.bus.watch_name(name, move |owner| {
            if let (None, Some(events)) = (owner, events.upgrade()) {
                events.borrow_mut().push_back(Event::Left(who.clone()));
            }
        });
        match watched {
            Ok((slot, owner)) => {
                self.callers.insert(name.to_owned(), slot);
                owner.is_some()
            }
            Err(e) => {
                say!(DUTY, "could not watch {name}: {e}");
                false
            }
        }
    }

    /// An app's name, and its desktop entry or "". One the portal has no id
    /// for, started in a terminal say, is known by its process.
    fn app(&self, id: &str, session: &str) -> (String, String) {
        let folders = apps::folders(&self.data_dirs);
        let entry = if id.is_empty() {
            owner_of(session)
                .and_then(|owner| self.process(&owner))
                .and_then(|pid| camera::entry_of_process(&self.ctx.proc, pid, &folders))
        } else {
            apps::entry_of_unit(id, &folders).map(|file| apps::id(&file))
        };
        let entry = entry.unwrap_or_default();
        let known = if entry.is_empty() { id } else { &entry };
        let name = one_line(&apps::name(known, &self.data_dirs), 60);
        (name, entry)
    }

    fn process(&self, connection: &str) -> Option<u32> {
        const BUS: &str = "org.freedesktop.DBus";
        let (path, member) = ("/org/freedesktop/DBus", "GetConnectionUnixProcessID");
        let who = [Value::str(connection)];
        let answer = self.bus.call(BUS, path, BUS, member, &who).ok()?;
        Some(answer.first()?.as_u64()? as u32)
    }

    // What the desktop portal asks.

    fn create(&mut self, call: &Message, args: Vec<Value>) -> Answer {
        let session = text(&args, 1).to_owned();
        let caller = call.sender().unwrap_or_default().to_owned();
        let (name, entry) = self.app(text(&args, 2), &session);
        self.watch(&caller);
        let answer = call.defer()?;
        let share = Share {
            name,
            entry,
            caller,
            what: String::new(),
            goes_on: false,
            nodes: Vec::new(),
            _session: None,
        };
        self.hand_on("CreateSession", &args, move |said| {
            Event::Created(session, share, answer, said)
        });
        Ok(vec![])
    }

    fn select(&mut self, call: &Message, args: Vec<Value>) -> Answer {
        let session = text(&args, 1).to_owned();
        let name = match self.shares.get(&session) {
            Some(share) => share.name.clone(),
            None => self.app(text(&args, 2), &session).0,
        };
        self.count += 1;
        let id = self.count;
        let caller = call.sender().unwrap_or_default();
        let request = self.closable(text(&args, 0), Interface::new(REQUEST), caller, move || {
            Event::GaveUp(id)
        });
        self.asks.push_back(Ask {
            id,
            session,
            name,
            args,
            answer: call.defer()?,
            sent: false,
            picker: None,
            gave_up: false,
            _request: request.ok(),
        });
        self.ask_next();
        Ok(vec![])
    }

    /// Lets the next question through to xdph, unless it has one.
    fn ask_next(&mut self) {
        let Some(ask) = self.asks.front_mut().filter(|ask| !ask.sent) else {
            return;
        };
        ask.sent = true;
        let (id, args) = (ask.id, ask.args.clone());
        self.hand_on("SelectSources", &args, move |said| Event::Chosen(id, said));
    }

    fn start(&mut self, call: &Message, args: Vec<Value>) -> Answer {
        let session = text(&args, 1).to_owned();
        let answer = call.defer()?;
        self.hand_on("Start", &args, move |said| {
            Event::Started(session, answer, said)
        });
        Ok(vec![])
    }

    // What the card's program and the bar ask.

    /// The card's program, process <args[0]>, leader of its group, is run for
    /// the question xdph has: which app's it is, the kinds it takes, whether
    /// it would share again without asking, whether not to ask at all, and
    /// what it goes on with sharing, or "".
    fn asking(&mut self, args: &[Value]) -> Answer {
        let pid = args.first().and_then(Value::as_u64).unwrap_or(0);
        let Some(ask) = self.asks.front_mut().filter(|ask| ask.sent) else {
            return Err(Error::bus(ERROR_FAILED, "no app asks"));
        };
        // 0 and 1 would be no process alone: kill() takes -1 for all there are.
        ask.picker = c_int::try_from(pid).ok().filter(|pid| *pid > 1);
        let option = |key: &str| ask.args.get(3)?.get(key)?.as_u64();
        let kinds = option("types").unwrap_or(KINDS.into()) as u32;
        let again = option("persist_mode").unwrap_or(0) > WHILE_IT_RUNS;
        let before = goes_on_with(&ask.args).and_then(|session| {
            let shared = self.shares.get(session).map(|share| &share.what);
            shared.or_else(|| {
                let (what, ended) = self.over.get(session)?;
                (ended.elapsed() < SOON).then_some(what)
            })
        });
        let refused = self
            .noes
            .get(&ask.name)
            .is_some_and(|(count, last)| *count >= NOES && last.elapsed() < COOL);
        Ok(vec![
            Value::str(&ask.name),
            Value::Uint32(kinds),
            Value::Bool(again),
            Value::Bool(refused || ask.gave_up),
            Value::str(before.map_or("", String::as_str)),
        ])
    }

    /// What was chosen on the card, or "" for a no.
    fn chose(&mut self, what: &str) -> Answer {
        let Some(ask) = self.asks.front_mut().filter(|ask| ask.sent) else {
            return Err(Error::bus(ERROR_FAILED, "no app asks"));
        };
        ask.picker = None;
        if what.is_empty() {
            let now = Instant::now();
            let (count, last) = self.noes.entry(ask.name.clone()).or_insert((0, now));
            *count = if last.elapsed() < COOL { *count + 1 } else { 1 };
            *last = now;
        } else {
            self.noes.remove(&ask.name);
            if let Some(share) = self.shares.get_mut(&ask.session) {
                let mode = ask.args.get(3).and_then(|o| o.get("persist_mode"));
                share.goes_on = mode.and_then(Value::as_u64) == Some(WHILE_IT_RUNS);
                share.what = what.to_owned();
            }
        }
        Ok(vec![])
    }

    /// The user ends what is shared.
    fn stop(&mut self) -> Answer {
        self.over.clear();
        self.end("the user stopped it", |share| !share.nodes.is_empty());
        Ok(vec![])
    }

    // What came of it.

    /// Does what came in while the bus was dispatched.
    fn settle(&mut self) {
        loop {
            let Some(event) = self.events.borrow_mut().pop_front() else {
                return;
            };
            match event {
                Event::Created(session, share, answer, said) => {
                    self.created(session, share, answer, said)
                }
                Event::Chosen(id, said) => self.chosen(id, said),
                Event::Started(session, answer, said) => {
                    self.started(&session, &said);
                    let share = self.shares.get(&session);
                    let goes_on = share.is_some_and(|s| s.goes_on && !s.nodes.is_empty());
                    let said = match said {
                        Ok(results) if goes_on => Ok(known_again(results, &session)),
                        said => said,
                    };
                    pass_on(answer, said);
                }
                Event::GaveUp(id) => self.give_up(|ask| ask.id == id),
                Event::Closed(session) => {
                    self.give_up(|ask| ask.session == session);
                    if let Some(share) = self.shares.remove(&session) {
                        self.close_xdphs(&session);
                        self.ended(&share, "the app stopped it");
                        if share.goes_on && !share.nodes.is_empty() {
                            self.over.insert(session, (share.what, Instant::now()));
                        }
                    }
                }
                Event::Left(name) if name == XDPH => {
                    self.end("Hyprland's portal went", |_| true);
                }
                Event::Left(name) => {
                    self.callers.remove(&name);
                    self.end("the desktop portal went", |share| share.caller == name);
                }
                Event::Locked(locked) => {
                    self.locked = locked;
                    for share in self.shares.values() {
                        self.hide(share, locked);
                    }
                }
            }
        }
    }

    fn created(&mut self, session: String, mut share: Share, answer: Deferred, said: Answer) {
        if succeeded(&said) {
            match self.session(&session, &share.caller) {
                Ok(object) => share._session = Some(object),
                Err(e) => {
                    self.close_xdphs(&session);
                    return pass_on(answer, Err(e));
                }
            }
            self.shares.insert(session, share);
        }
        pass_on(answer, said);
    }

    fn chosen(&mut self, id: u64, said: Answer) {
        if let Some(at) = self.asks.iter().position(|ask| ask.id == id) {
            if let Some(ask) = self.asks.remove(at) {
                if ask.gave_up {
                    reply(ask.answer, CANCELLED);
                } else {
                    pass_on(ask.answer, said);
                }
            }
        }
        self.ask_next();
    }

    fn started(&mut self, session: &str, said: &Answer) {
        let results = match said {
            Ok(values) if succeeded(said) => values.get(1),
            _ => None,
        };
        let (Some(results), Some(share)) = (results, self.shares.get_mut(session)) else {
            return;
        };
        share.nodes = nodes(results);
        if share.what.is_empty() {
            let hypr = self.ctx.hypr.as_deref();
            share.what = restored(results, &|class| {
                let clients = hypr.and_then(|hypr| hypr::request(hypr, "j/clients").ok());
                windows_of(&clients.unwrap_or_default(), class)
            });
        }
        say!(DUTY, "{} is sent a {}", share.who(), share.kind());
        if let Some(share) = self.shares.get(session).filter(|_| self.locked) {
            self.hide(share, true);
        }
        self.publish();
    }

    /// Keeps a shared window out of its pictures, where Hyprland puts words in
    /// its place, or shows it again.
    fn hide(&self, share: &Share, hidden: bool) {
        let (Some(hypr), Some(address)) = (&self.ctx.hypr, share.window()) else {
            return;
        };
        let value = if hidden { "1" } else { "unset" };
        let request = format!(
            r#"dispatch hl.dsp.window.set_prop({{ window = "address:0x{address}", prop = "no_screen_share", value = "{value}" }})"#
        );
        if let Err(e) = hypr::request(hypr, &request) {
            say!(DUTY, "could not say whether a window is shown: {e}");
        }
    }

    /// The questions <whose> says are no longer asked; a card is taken away.
    fn give_up(&mut self, whose: impl Fn(&Ask) -> bool) {
        for mut ask in std::mem::take(&mut self.asks) {
            if whose(&ask) {
                if !ask.sent {
                    reply(ask.answer, CANCELLED);
                    continue;
                }
                ask.gave_up = true;
                if let Some(picker) = ask.picker.take() {
                    // SAFETY: a plain system call, to a group of processes of
                    // this user's: the program and the slurp it may have run.
                    unsafe { kill(-picker, SIGTERM) };
                }
            }
            self.asks.push_back(ask);
        }
    }

    /// Ends the shares <which> says, and tells the apps.
    fn end(&mut self, why: &str, which: impl Fn(&Share) -> bool) {
        let over: Vec<String> = self
            .shares
            .iter()
            .filter(|(_, share)| which(share))
            .map(|(session, _)| session.clone())
            .collect();
        for session in over {
            if let Some(share) = self.shares.remove(&session) {
                let _ = self.bus.emit_signal(&session, SESSION, "Closed", &[]);
                self.close_xdphs(&session);
                self.ended(&share, why);
            }
        }
    }

    /// xdph's own session, whose end stops the pictures. One that is not
    /// there is not started for it.
    fn close_xdphs(&self, session: &str) {
        if matches!(self.bus.name_owner(XDPH), Ok(Some(_))) {
            let _ = self.bus.call_no_reply(XDPH, session, SESSION, "Close", &[]);
        }
    }

    fn ended(&self, share: &Share, why: &str) {
        if self.locked {
            self.hide(share, false);
        }
        if !share.nodes.is_empty() {
            let (who, kind) = (share.who(), share.kind());
            say!(DUTY, "{who} is sent no {kind} any more: {why}");
            self.publish();
        }
    }

    /// A line of Hyprland's: a shared window closed, or a screen went.
    fn happened(&mut self, line: &str) {
        match hypr::split(line) {
            ("closewindow", address) => {
                let gone = format!("window:{address}");
                self.over.retain(|_, (what, _)| *what != gone);
                self.end("its window closed", |share| share.what == gone);
            }
            ("monitorremoved", name) => {
                let (screen, part) = (format!("screen:{name}"), format!("region:{name}@"));
                let gone = |what: &str| what == screen || what.starts_with(&part);
                self.over.retain(|_, (what, _)| !gone(what));
                self.end("its screen went", |share| gone(&share.what));
            }
            _ => {}
        }
    }

    /// Whether Hyprland has something to say here: there is a session, or an
    /// app may go on with one.
    fn listens(&mut self) -> bool {
        self.over.retain(|_, (_, ended)| ended.elapsed() < SOON);
        !self.shares.is_empty() || !self.over.is_empty()
    }

    // The file.

    /// Writes who is sent what: the shell's light names the apps by it.
    fn publish(&self) {
        let shared = self.shares.iter().filter(|(_, s)| !s.nodes.is_empty());
        let rows: Vec<String> = shared
            .map(|(session, share)| {
                let nodes: Vec<String> = share.nodes.iter().map(u64::to_string).collect();
                format!(
                    r#"{{"name":{},"entry":{},"nodes":[{}],"what":{},"session":{},"caller":{}}}"#,
                    quote(&share.name),
                    quote(&share.entry),
                    nodes.join(","),
                    quote(&share.what),
                    quote(session),
                    quote(&share.caller)
                )
            })
            .collect();
        let path = self.ctx.runtime.join(LISTING);
        if let Err(e) = write_atomically(&path, &format!("[{}]\n", rows.join(","))) {
            say!(DUTY, "could not write {}: {e}", path.display());
        }
    }

    /// Takes up what the daemon before this one left shared.
    fn take_up(&mut self) {
        let xdph = self.watch(XDPH);
        let left = fs::read_to_string(self.ctx.runtime.join(LISTING)).unwrap_or_default();
        let left = json::parse(&left);
        for row in left.as_ref().and_then(Json::as_array).unwrap_or(&[]) {
            let of = |key: &str| row.get(key).and_then(Json::as_str).unwrap_or_default();
            let nodes = row.get("nodes").and_then(Json::as_array).unwrap_or(&[]);
            let (session, caller) = (of("session"), of("caller"));
            if caller.is_empty() || !self.watch(caller) {
                continue;
            }
            let share = Share {
                name: of("name").to_owned(),
                entry: of("entry").to_owned(),
                caller: caller.to_owned(),
                what: of("what").to_owned(),
                goes_on: false,
                nodes: nodes
                    .iter()
                    .filter_map(|n| Some(n.as_f64()? as u64))
                    .collect(),
                _session: self.session(session, caller).ok(),
            };
            self.shares.insert(session.to_owned(), share);
        }
        if !xdph {
            self.end("Hyprland's portal went", |_| true);
        }
        self.publish();
    }
}

impl Share {
    fn who(&self) -> &str {
        match self.name.as_str() {
            "" => "An app",
            name => name,
        }
    }

    /// The address of the window that is shared; the bus gave it, and it goes
    /// into Hyprland's Lua: nothing but an address does.
    fn window(&self) -> Option<&str> {
        let address = self.what.strip_prefix("window:")?;
        let hex = !address.is_empty() && address.bytes().all(|b| b.is_ascii_hexdigit());
        hex.then_some(address)
    }

    fn kind(&self) -> &str {
        self.what
            .split_once(':')
            .map_or("picture", |(kind, _)| kind)
    }
}

pub fn serve(bus: &Bus, ctx: &Context, data_dirs: Vec<PathBuf>) -> Result<(), String> {
    let front = Rc::new(RefCell::new(Front::new(bus, ctx, data_dirs)));
    let _object = bus
        .export(
            PATH,
            vec![
                Interface::new(CAST)
                    .method("CreateSession", "oosa{sv}", "ua{sv}")
                    .method("SelectSources", "oosa{sv}", "ua{sv}")
                    .method("Start", "oossa{sv}", "ua{sv}")
                    .property("AvailableSourceTypes", "u")
                    .property("AvailableCursorModes", "u")
                    .property("version", "u"),
                Interface::new(OURS)
                    .method("Asking", "u", "subbs")
                    .method("Chose", "s", "")
                    .method("Stop", "", ""),
            ],
            Portal(front.clone()),
        )
        .map_err(|e| format!("cannot put the portal for sharing on the bus: {e}"))?;
    let events = front.borrow().events.clone();
    let heard = move |signal: &Message| {
        let args = signal.args().unwrap_or_default();
        if let Some(locked) = args.first().and_then(Value::as_bool) {
            events.borrow_mut().push_back(Event::Locked(locked));
        }
    };
    let (saver, at) = (Some(idle::NAME), Some(inhibit::SAVER_PATH));
    let _lock = bus
        .match_signal(saver, at, saver, Some("ActiveChanged"), heard)
        .map_err(|e| format!("cannot listen for the lock: {e}"))?;
    front.borrow_mut().take_up();
    bus.request_name(NAME, NAME_QUEUE)
        .map_err(|e| format!("cannot ask for {NAME}: {e}"))?;
    // Heard while it matters only: Hyprland has something to say at every step
    // of the user's.
    let mut windows: Option<hypr::Events> = None;
    loop {
        if !front.borrow_mut().listens() {
            windows = None;
        } else if windows.is_none() {
            let hypr = ctx.hypr.as_deref();
            windows = hypr.and_then(|hypr| hypr::Events::connect(hypr).ok());
        }
        let mut fds = vec![bus.poll_fd()];
        fds.extend(windows.as_ref().map(|w| PollFd::new(w.fd(), POLLIN)));
        poll(&mut fds, bus.timeout()).map_err(|e| format!("could not wait: {e}"))?;
        bus.dispatch()
            .map_err(|e| format!("the session bus went: {e}"))?;
        front.borrow_mut().settle();
        if fds.get(1).is_some_and(PollFd::ready) {
            match windows.as_mut().and_then(|w| w.lines().ok().flatten()) {
                Some(lines) => {
                    for line in lines {
                        front.borrow_mut().happened(&line);
                    }
                }
                None => return Err("Hyprland's events ended".into()),
            }
        }
    }
}

pub fn run(ctx: &Context) -> Result<(), String> {
    let bus = Bus::user().map_err(|e| e.to_string())?;
    serve(&bus, ctx, apps::data_dirs())
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::testing::{context, wait_until, Service};
    use nova_sd::testing::{scratch, PrivateBus, Scratch};
    use std::any::Any;
    use std::io::{Read, Write};
    use std::os::unix::net::UnixListener;
    use std::os::unix::process::{CommandExt, ExitStatusExt};
    use std::process::Command;
    use std::sync::{mpsc, Arc, Mutex};
    use std::thread;

    /// xdph: says what it is asked, and answers SelectSources when told to.
    struct Xdph {
        service: Service,
        said: Arc<Mutex<Vec<String>>>,
    }

    type Kept = Rc<RefCell<VecDeque<Deferred>>>;

    impl Xdph {
        fn start(address: &str) -> Xdph {
            let said: Arc<Mutex<Vec<String>>> = Arc::default();
            let heard = said.clone();
            let service = Service::start(address, move |bus| {
                let kept = Kept::default();
                let asks = kept.clone();
                let on = bus.clone();
                let sessions: Rc<RefCell<Vec<Slot>>> = Rc::default();
                let all = sessions.clone();
                let cast = Interface::new(CAST)
                    .method("CreateSession", "oosa{sv}", "ua{sv}")
                    .method("SelectSources", "oosa{sv}", "ua{sv}")
                    .method("Start", "oossa{sv}", "ua{sv}");
                let call = move |call: &Message, args: Vec<Value>| {
                    let member = call.member().unwrap_or_default();
                    let session = text(&args, 1).to_owned();
                    let line = format!("{member} {}", session.rsplit('/').next().unwrap());
                    heard.lock().unwrap().push(line);
                    let nothing = Value::options(Vec::<(&str, Value)>::new());
                    match member {
                        "CreateSession" => {
                            let close = Interface::new(SESSION).method("Close", "", "");
                            let heard = heard.clone();
                            let path = session.clone();
                            let closed = move |_: &Message, _: Vec<Value>| {
                                let name = session.rsplit('/').next().unwrap();
                                heard.lock().unwrap().push(format!("Close {name}"));
                                Ok(vec![])
                            };
                            let object = on.export(&path, vec![close], closed).unwrap();
                            all.borrow_mut().push(object);
                            Ok(vec![Value::Uint32(0), nothing])
                        }
                        "SelectSources" => {
                            asks.borrow_mut().push_back(call.defer()?);
                            Ok(vec![])
                        }
                        _ => {
                            let about = Value::options(vec![("source_type", Value::Uint32(1))]);
                            let stream = Value::Struct(vec![Value::Uint32(55), about]);
                            let streams = Value::Array("(ua{sv})".into(), vec![stream]);
                            let results = Value::options(vec![("streams", streams)]);
                            Ok(vec![Value::Uint32(0), results])
                        }
                    }
                };
                let object = bus.export(PATH, vec![cast], call).unwrap();
                assert!(bus.request_name(XDPH, 0).unwrap());
                Box::new((object, sessions, kept)) as Box<dyn Any>
            });
            Xdph { service, said }
        }

        /// Its picker has ended, with this for the app.
        fn answers(&self, code: u32) {
            self.service.send(move |_, state| {
                type State = (Slot, Rc<RefCell<Vec<Slot>>>, Kept);
                let (_, _, kept) = state.downcast_ref::<State>().unwrap();
                reply(kept.borrow_mut().pop_front().unwrap(), code);
            });
        }

        fn was_told(&self, line: &str) {
            wait_until(line, || self.said.lock().unwrap().iter().any(|l| l == line));
        }
    }

    /// The desktop portal, for one app.
    struct Asker {
        bus: Bus,
        app: &'static str,
        said: Rc<RefCell<Vec<String>>>,
        /// By what it may go on with the last share it was given.
        token: Rc<RefCell<Option<Value>>>,
        _closed: Slot,
    }

    fn handle(kind: &str, name: &str) -> String {
        format!("{PATH}/{kind}/1_9/{name}")
    }

    impl Asker {
        fn new(address: &str, app: &'static str) -> Asker {
            let bus = Bus::connect(address).unwrap();
            let said: Rc<RefCell<Vec<String>>> = Rc::default();
            let heard = said.clone();
            let sender = Some(NAME);
            let closed = move |signal: &Message| {
                let session = signal.path().unwrap().rsplit('/').next().unwrap();
                heard.borrow_mut().push(format!("Closed {session}"));
            };
            let closed = bus
                .match_signal(sender, None, Some(SESSION), Some("Closed"), closed)
                .unwrap();
            Asker {
                bus,
                app,
                said,
                token: Rc::default(),
                _closed: closed,
            }
        }

        fn ask(&self, member: &'static str, session: &str, options: Vec<(&str, Value)>) {
            let mut args = vec![
                Value::path(handle("request", &format!("{member}_{session}"))),
                Value::path(handle("session", session)),
                Value::str(self.app),
            ];
            if member == "Start" {
                args.push(Value::str(""));
            }
            args.push(Value::options(options));
            let (said, token) = (self.said.clone(), self.token.clone());
            let line = format!("{member} {session}");
            let then = move |answer: Answer| {
                let answer = answer.unwrap();
                let code = answer[0].as_u64().unwrap();
                said.borrow_mut().push(format!("{line} {code}"));
                *token.borrow_mut() = answer[1].get("restore_data").cloned();
            };
            self.bus
                .call_async(NAME, PATH, CAST, member, &args, Some(FOREVER), then)
                .unwrap();
            self.bus.flush().unwrap();
        }

        fn close(&self, kind: &str, name: &str) {
            let interface = if kind == "request" { REQUEST } else { SESSION };
            self.bus
                .call(NAME, &handle(kind, name), interface, "Close", &[])
                .unwrap();
        }

        fn hears(&self, line: &str) {
            wait_until(line, || {
                self.bus.wait(Some(Duration::from_millis(5))).unwrap();
                self.bus.dispatch().unwrap();
                self.said.borrow().iter().any(|l| l == line)
            });
        }

        /// A session with its question at xdph.
        fn wants(&self, session: &str, options: Vec<(&str, Value)>) {
            self.ask("CreateSession", session, vec![]);
            self.hears(&format!("CreateSession {session} 0"));
            self.ask("SelectSources", session, options);
        }

        /// What the card's program and the bar say.
        fn ours(&self, member: &str, args: &[Value]) -> Answer {
            self.bus.call(NAME, PATH, OURS, member, args)
        }

        fn shares(&self, xdph: &Xdph, session: &str, what: &str) {
            self.shares_with(xdph, session, what, vec![]);
        }

        fn shares_with(
            &self,
            xdph: &Xdph,
            session: &str,
            what: &str,
            options: Vec<(&str, Value)>,
        ) {
            self.wants(session, options);
            xdph.was_told(&format!("SelectSources {session}"));
            self.ours("Asking", &[Value::Uint32(0)]).unwrap();
            self.ours("Chose", &[Value::str(what)]).unwrap();
            xdph.answers(0);
            self.hears(&format!("SelectSources {session} 0"));
            self.ask("Start", session, vec![]);
            self.hears(&format!("Start {session} 0"));
        }
    }

    struct Setup {
        _bus: PrivateBus,
        address: String,
        dir: Scratch,
        ctx: Context,
    }

    /// The portal in front of a fake xdph, with two apps installed.
    fn setup(what: &str) -> Option<Setup> {
        let bus = PrivateBus::start()?;
        let dir = scratch(what);
        let mut ctx = context(&dir);
        ctx.hypr = Some(dir.join("hypr"));
        fs::create_dir_all(dir.join("hypr")).unwrap();
        fs::create_dir_all(dir.join("data/applications")).unwrap();
        for app in ["Recorder", "Meeting"] {
            let entry = format!("[Desktop Entry]\nType=Application\nName={app}\nExec=true\n");
            let file = format!("data/applications/com.example.{app}.desktop");
            fs::write(dir.join(file), entry).unwrap();
        }
        let address = bus.address.clone();
        Some(Setup {
            _bus: bus,
            address,
            dir,
            ctx,
        })
    }

    impl Setup {
        fn portal(&self) {
            let (address, ctx) = (self.address.clone(), self.ctx.clone());
            let data = vec![self.dir.join("data")];
            thread::spawn(move || serve(&Bus::connect(&address).unwrap(), &ctx, data));
            let bus = Bus::connect(&self.address).unwrap();
            wait_until("the portal", || bus.name_owner(NAME).unwrap().is_some());
        }

        fn listing(&self) -> String {
            fs::read_to_string(self.ctx.runtime.join(LISTING)).unwrap_or_default()
        }

        fn lists(&self, words: &str) {
            wait_until(words, || self.listing().contains(words));
        }
    }

    #[test]
    fn a_sessions_path_says_whose_it_is() {
        let path = "/org/freedesktop/portal/desktop/session/1_42/webrtc_session7";
        assert_eq!(owner_of(path).as_deref(), Some(":1.42"));
        assert_eq!(owner_of("/org/freedesktop/portal/desktop"), None);
    }

    #[test]
    fn what_is_shared_again_is_known_by_what_xdph_keeps() {
        let keeps = |entries: Vec<(&str, Value)>| {
            let data = Value::Struct(vec![
                Value::str("hyprland"),
                Value::Uint32(3),
                Value::variant(Value::options(entries)),
            ]);
            Value::options(vec![("restore_data", data)])
        };
        let clients = r#"[{"address":"0xabc1","class":"foot"},{"address":"0xabc2","class":"firefox"},
            {"address":"0xabc3","class":"foot"}]"#;
        let what = |results: &Value| restored(results, &|class| windows_of(clients, class));
        let class = |name: &str| keeps(vec![("windowClass", Value::str(name))]);
        assert_eq!(what(&class("firefox")), "window:abc2");
        // Two of them, and none: which one cannot be told.
        assert_eq!(what(&class("foot")), "window:");
        assert_eq!(what(&class("gone")), "window:");
        let output = keeps(vec![("output", Value::str("DP-1"))]);
        assert_eq!(what(&output), "screen:DP-1");
        assert_eq!(what(&Value::options(Vec::<(&str, Value)>::new())), "");
    }

    #[test]
    fn the_card_is_told_who_asks_for_what_one_app_at_a_time() {
        let Some(setup) = setup("cast-asks") else {
            return;
        };
        let xdph = Xdph::start(&setup.address);
        setup.portal();
        let recorder = Asker::new(&setup.address, "com.example.Recorder");
        let meeting = Asker::new(&setup.address, "com.example.Meeting");
        // No app asks: the card is for nobody Nova knows.
        assert!(recorder.ours("Asking", &[Value::Uint32(0)]).is_err());

        let wishes = vec![
            ("types", Value::Uint32(2)),
            ("persist_mode", Value::Uint32(2)),
        ];
        recorder.wants("one", wishes);
        xdph.was_told("SelectSources one");
        meeting.wants("two", vec![("types", Value::Uint32(1))]);
        let told = |name: &str, kinds: u32, again: bool, refused: bool| {
            vec![
                Value::str(name),
                Value::Uint32(kinds),
                Value::Bool(again),
                Value::Bool(refused),
                Value::str(""),
            ]
        };
        let asking = || recorder.ours("Asking", &[Value::Uint32(0)]).unwrap();
        assert_eq!(asking(), told("Recorder", 2, true, false));
        // The second waits until the first has its answer.
        assert!(!xdph
            .said
            .lock()
            .unwrap()
            .contains(&"SelectSources two".into()));
        xdph.answers(0);
        recorder.hears("SelectSources one 0");
        xdph.was_told("SelectSources two");
        assert_eq!(asking(), told("Meeting", 1, false, false));
        xdph.answers(1);
        meeting.hears("SelectSources two 1");
    }

    #[test]
    fn a_third_no_in_a_row_refuses_that_app_alone() {
        let Some(setup) = setup("cast-noes") else {
            return;
        };
        let xdph = Xdph::start(&setup.address);
        setup.portal();
        let recorder = Asker::new(&setup.address, "com.example.Recorder");
        let meeting = Asker::new(&setup.address, "com.example.Meeting");
        let refused = |app: &Asker, session: &str| {
            app.wants(session, vec![]);
            xdph.was_told(&format!("SelectSources {session}"));
            let told = app.ours("Asking", &[Value::Uint32(0)]).unwrap();
            if told[3] == Value::Bool(false) {
                app.ours("Chose", &[Value::str("")]).unwrap();
            }
            xdph.answers(1);
            app.hears(&format!("SelectSources {session} 1"));
            told[3] == Value::Bool(true)
        };
        // A no by mistake is asked again at once.
        assert!(!refused(&recorder, "a"));
        assert!(!refused(&recorder, "b"));
        assert!(!refused(&recorder, "c"));
        assert!(refused(&recorder, "d"));
        assert!(!refused(&meeting, "e"));
    }

    #[test]
    fn an_app_that_gives_up_takes_its_card_away() {
        let Some(setup) = setup("cast-gives-up") else {
            return;
        };
        let xdph = Xdph::start(&setup.address);
        setup.portal();
        let recorder = Asker::new(&setup.address, "com.example.Recorder");
        let mut card = Command::new("sleep")
            .arg("60")
            .process_group(0)
            .spawn()
            .unwrap();
        recorder.wants("one", vec![]);
        recorder.wants("two", vec![]);
        xdph.was_told("SelectSources one");
        let pid = Value::Uint32(card.id());
        recorder.ours("Asking", &[pid]).unwrap();
        // The one behind it has not been asked yet: it is over at once.
        recorder.close("request", "SelectSources_two");
        recorder.hears("SelectSources two 1");
        assert!(card.try_wait().unwrap().is_none());
        recorder.close("request", "SelectSources_one");
        assert_eq!(card.wait().unwrap().signal(), Some(SIGTERM));
        // What xdph says then is no yes any more.
        xdph.answers(0);
        recorder.hears("SelectSources one 1");
    }

    #[test]
    fn a_share_is_listed_until_the_user_or_the_app_ends_it() {
        let Some(setup) = setup("cast-stops") else {
            return;
        };
        let xdph = Xdph::start(&setup.address);
        setup.portal();
        let recorder = Asker::new(&setup.address, "com.example.Recorder");
        setup.lists("[]");
        recorder.shares(&xdph, "one", "screen:DP-1");
        setup.lists(
            r#""name":"Recorder","entry":"com.example.Recorder","nodes":[55],"what":"screen:DP-1""#,
        );
        recorder.ours("Stop", &[]).unwrap();
        recorder.hears("Closed one");
        xdph.was_told("Close one");
        setup.lists("[]");

        recorder.shares(&xdph, "two", "screen:DP-1");
        setup.lists("DP-1");
        recorder.close("session", "two");
        xdph.was_told("Close two");
        setup.lists("[]");
        // Nobody else can end it by the portal's own way.
        recorder.shares(&xdph, "three", "screen:DP-1");
        let other = Bus::connect(&setup.address).unwrap();
        let path = handle("session", "three");
        assert!(other.call(NAME, &path, SESSION, "Close", &[]).is_err());
        setup.lists("DP-1");
    }

    #[test]
    fn a_share_ends_with_its_window_its_screen_and_xdph() {
        let Some(setup) = setup("cast-ends") else {
            return;
        };
        let hyprland = UnixListener::bind(setup.dir.join("hypr/.socket2.sock")).unwrap();
        let xdph = Xdph::start(&setup.address);
        setup.portal();
        let recorder = Asker::new(&setup.address, "com.example.Recorder");
        recorder.shares(&xdph, "window", "window:abc");
        let (mut says, _) = hyprland.accept().unwrap();
        recorder.shares(&xdph, "screen", "screen:DP-1");
        recorder.shares(&xdph, "part", "region:DP-2@1,2,3,4");
        recorder.shares(&xdph, "whole", "screen:DP-3");
        says.write_all(b"closewindow>>abcd\nmonitorremoved>>DP\nclosewindow>>abc\n")
            .unwrap();
        recorder.hears("Closed window");
        xdph.was_told("Close window");
        says.write_all(b"monitorremoved>>DP-1\nmonitorremoved>>DP-2\n")
            .unwrap();
        recorder.hears("Closed screen");
        recorder.hears("Closed part");
        assert!(!recorder.said.borrow().contains(&"Closed whole".into()));
        drop(xdph);
        recorder.hears("Closed whole");
        setup.lists("[]");
    }

    /// Chromium's: once for its own dialog, then for the call.
    #[test]
    fn an_app_goes_on_with_what_it_just_shared_and_with_nothing_else() {
        let Some(setup) = setup("cast-goes-on") else {
            return;
        };
        let hyprland = UnixListener::bind(setup.dir.join("hypr/.socket2.sock")).unwrap();
        let xdph = Xdph::start(&setup.address);
        setup.portal();
        let app = Asker::new(&setup.address, "com.example.Meeting");
        let mode = || ("persist_mode", Value::Uint32(1));
        let dialog = |session: &str, what: &str| {
            app.shares_with(&xdph, session, what, vec![mode()]);
            app.token.take().expect("something to go on by")
        };
        // What the card's program is told that the app goes on with; no
        // switch is on the card for it. The card is cancelled then.
        let goes_on = |session: &str, token: Value| {
            app.wants(session, vec![mode(), ("restore_data", token)]);
            xdph.was_told(&format!("SelectSources {session}"));
            let told = app.ours("Asking", &[Value::Uint32(0)]).unwrap();
            assert_eq!(told[2], Value::Bool(false));
            xdph.answers(1);
            app.hears(&format!("SelectSources {session} 1"));
            told[4].as_str().unwrap().to_owned()
        };
        let token = dialog("one", "window:abc1");
        let (mut says, _) = hyprland.accept().unwrap();
        // Before the dialog has ended its own, and after.
        assert_eq!(goes_on("two", token.clone()), "window:abc1");
        app.close("session", "one");
        xdph.was_told("Close one");
        assert_eq!(goes_on("three", token.clone()), "window:abc1");
        // Another window may come to the address of one that closed.
        app.shares(&xdph, "screen", "screen:DP-1");
        says.write_all(b"closewindow>>abc1\nmonitorremoved>>DP-1\n")
            .unwrap();
        app.hears("Closed screen");
        assert_eq!(goes_on("four", token), "");

        // What the user stopped is asked for anew.
        let token = dialog("five", "screen:DP-2");
        app.ours("Stop", &[]).unwrap();
        app.hears("Closed five");
        assert_eq!(goes_on("six", token), "");

        // And an app that does not ask to go on is given nothing to do it by.
        app.shares(&xdph, "seven", "screen:DP-2");
        assert!(app.token.take().is_none());
    }

    #[test]
    fn a_shared_window_is_not_seen_under_the_lock() {
        let Some(setup) = setup("cast-lock") else {
            return;
        };
        let hyprland = UnixListener::bind(setup.dir.join("hypr/.socket.sock")).unwrap();
        let (asked, requests) = mpsc::channel();
        thread::spawn(move || {
            for stream in hyprland.incoming() {
                let (mut stream, mut request) = (stream.unwrap(), [0; 1024]);
                let length = stream.read(&mut request).unwrap();
                let _ = stream.write_all(b"ok");
                let _ = asked.send(String::from_utf8_lossy(&request[..length]).into_owned());
            }
        });
        let xdph = Xdph::start(&setup.address);
        let saver = Bus::connect(&setup.address).unwrap();
        assert!(saver.request_name(idle::NAME, 0).unwrap());
        setup.portal();
        let locks = |now: bool| {
            let (path, name) = (inhibit::SAVER_PATH, idle::NAME);
            let words = [Value::Bool(now)];
            saver
                .emit_signal(path, name, "ActiveChanged", &words)
                .unwrap();
            saver.flush().unwrap();
        };
        let asks = |value: &str| {
            let request = requests.recv_timeout(Duration::from_secs(5)).unwrap();
            let prop = format!(r#"prop = "no_screen_share", value = "{value}""#);
            let set = r#"dispatch hl.dsp.window.set_prop({ window = "address:0xabc1", "#;
            assert_eq!(request, format!("{set}{prop} }})"));
        };
        let recorder = Asker::new(&setup.address, "com.example.Recorder");
        // Nobody's words but an address reach Hyprland, and a screen shows
        // the lock by itself.
        recorder.shares(&xdph, "odd", "window:1\" })");
        recorder.shares(&xdph, "screen", "screen:DP-1");
        recorder.shares(&xdph, "window", "window:abc1");
        locks(true);
        asks("1");
        locks(false);
        asks("unset");
        // One that ends under the lock is no longer hidden for the next.
        locks(true);
        asks("1");
        recorder.close("session", "window");
        asks("unset");
        // One let without a card starts hidden.
        recorder.shares(&xdph, "again", "window:abc1");
        asks("1");
        assert!(requests.try_recv().is_err());
    }

    #[test]
    fn a_share_is_taken_up_by_the_next_daemon() {
        let Some(setup) = setup("cast-again") else {
            return;
        };
        let xdph = Xdph::start(&setup.address);
        let recorder = Asker::new(&setup.address, "com.example.Recorder");
        // Its session at xdph, and what the daemon that ended had written.
        let create = [
            Value::path(handle("request", "one")),
            Value::path(handle("session", "one")),
            Value::str(""),
            Value::options(Vec::<(&str, Value)>::new()),
        ];
        recorder
            .bus
            .call(XDPH, PATH, CAST, "CreateSession", &create)
            .unwrap();
        let row = |session: &str, caller: &str| {
            let session = handle("session", session);
            format!(
                r#"{{"name":"Recorder","entry":"","nodes":[55],"what":"screen:DP-1","session":"{session}","caller":"{caller}"}}"#
            )
        };
        let left = [
            row("one", &recorder.bus.unique_name().unwrap()),
            row("gone", ":1.999"),
        ];
        let file = setup.ctx.runtime.join(LISTING);
        fs::write(&file, format!("[{}]", left.join(","))).unwrap();
        setup.portal();
        wait_until("the app that left to go", || {
            !setup.listing().contains("gone")
        });
        setup.lists("DP-1");
        recorder.close("session", "one");
        xdph.was_told("Close one");
        setup.lists("[]");
    }
}
