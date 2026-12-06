//! Watches Hyprland's displays come and go, and keeps the laptop's panel
//! and the X11 scale right as they do.
//!
//! A display plugged in or taken away runs a clamshell pass at once
//! (nova-hyprland-monitor-clamshell turns the laptop's panel off with the lid
//! shut on a dock, or in Settings' Monitor only for a monitor that lights, and
//! brings it back), and one more shortly after a burst of them, should the
//! burst have brought a display the first pass did not see. X11 apps are then
//! told the scale of the displays the pass left on (nova-hyprland-x11-scale),
//! and Nova's wallpaper, when it is the background, is drawn again at their
//! size (`nova-theme sharpen`, which draws in the background and returns at
//! once): once for each change of the displays, not once for each pass. The
//! panel itself coming or going is a pass someone else has just made (the
//! lid's binding, a key, the bar), so it is only fitted to. A reload of
//! Hyprland's (monitors.lua changed, a change in Settings → Displays put
//! back) fits too. A display with no mode has Hyprland reload until it has
//! one. Docked, the lid moving as logind says, and the seconds after any of
//! these, are a look: Hyprland asked over its socket, the lid and the
//! kernel's connectors read, and a pass only where those changed since the
//! last pass that did its work (one that failed is passed again), or where
//! no display is lit.

use std::cell::RefCell;
use std::fs;
use std::io::{Read, Write};
use std::os::unix::io::AsRawFd;
use std::os::unix::net::UnixStream;
use std::path::{Path, PathBuf};
use std::rc::Rc;
use std::sync::{Arc, Condvar, Mutex};
use std::thread;
use std::time::{Duration, Instant};

use nova_sd::json::{self, Json};
use nova_sd::poll::{poll, sooner, PollFd, POLLIN};
use nova_sd::{Bus, Slot, Value};

use crate::common::{Context, FileLock};
use crate::hypr::{self, Events};
use crate::say;

pub const DUTY: &str = "display-watch";

/// How long things wait, and where logind, the lid and the kernel's
/// connectors are; tests make the waits short and the rest theirs.
#[derive(Clone)]
pub struct Setup {
    /// An event this soon after another is part of its burst.
    pub burst: Duration,
    /// How long a burst that brought another display stays quiet before
    /// the pass after it.
    pub debounce: Duration,
    /// The pauses before each of the looks that follow a burst.
    pub follow_ups: [Duration; 3],
    /// The pause after the first reload for a display with no mode; it
    /// doubles while under `double_below`, then is `longest`.
    pub first_reload: Duration,
    pub double_below: Duration,
    pub longest: Duration,
    /// Hyprland not answering this many times in a row has gone.
    pub silent_limit: u32,
    /// Docked, a look after this long without a word from logind.
    pub lid_quiet: Duration,
    /// A system bus that went is listened to again after this.
    pub lid_retry: Duration,
    /// How the reload loop waits.
    pub sleep: Arc<dyn Fn(Duration) + Send + Sync>,
    /// The bus logind is on.
    pub system_bus: Arc<dyn Fn() -> nova_sd::Result<Bus> + Send + Sync>,
    /// The lid's state files (<lid>/*/state), as nova-hw-laptop-closed reads them.
    pub lid: PathBuf,
    /// The kernel's connectors, as nova-hw-external-monitors reads them.
    pub drm: PathBuf,
}

impl Default for Setup {
    fn default() -> Setup {
        let s = Duration::from_secs;
        Setup {
            burst: Duration::from_millis(500),
            debounce: Duration::from_millis(75),
            follow_ups: [s(1), s(3), s(7)],
            first_reload: s(3),
            double_below: s(30),
            longest: s(60),
            silent_limit: 20,
            lid_quiet: s(300),
            lid_retry: s(5),
            sleep: Arc::new(thread::sleep),
            system_bus: Arc::new(Bus::system),
            lid: PathBuf::from("/proc/acpi/button/lid"),
            drm: PathBuf::from("/sys/class/drm"),
        }
    }
}

fn internal(name: &str) -> bool {
    ["eDP-", "LVDS-", "DSI-"]
        .iter()
        .any(|p| name.starts_with(p))
}

/// What the clamshell's pass decides from, read without starting a program:
/// Hyprland's displays (each one's name, whether it is on, its size, scale
/// and mirror), the lid, and the kernel's connectors. None where Hyprland
/// does not answer, which is never taken for nothing changed.
struct Look {
    key: String,
    /// A display other than the laptop's panel is on.
    other_on: bool,
    /// Displays on that show something (not Hyprland's stand-in).
    lit: usize,
}

impl Look {
    fn now(hypr: &Path, setup: &Setup) -> Option<Look> {
        let answer = hypr::request(hypr, "j/monitors all").ok()?;
        let doc = json::parse(&answer)?;
        let mut rows = Vec::new();
        let (mut other_on, mut lit) = (false, 0);
        for display in doc.as_array()? {
            let Some(name) = display.get("name").and_then(Json::as_str) else {
                continue;
            };
            let on = !matches!(display.get("disabled"), Some(Json::Bool(true)));
            let number = |key: &str| display.get(key).and_then(Json::as_f64).unwrap_or(0.0);
            let mirror = display.get("mirrorOf").and_then(Json::as_str).unwrap_or("");
            if on && !internal(name) {
                other_on = true;
            }
            if on && !name.starts_with("FALLBACK") {
                lit += 1;
            }
            rows.push(format!(
                "{name} {on} {}x{} {} {mirror}",
                number("width"),
                number("height"),
                number("scale")
            ));
        }
        rows.sort();
        let lid = sorted_entries(&setup.lid)
            .iter()
            .map(|dir| read(&dir.join("state")))
            .collect::<Vec<_>>()
            .join(",");
        let connectors = sorted_entries(&setup.drm)
            .iter()
            .filter(|dir| dir.join("status").exists())
            .map(|dir| {
                let name = dir.file_name().unwrap_or_default().to_string_lossy();
                format!(
                    "{name}={}/{}",
                    read(&dir.join("status")),
                    read(&dir.join("enabled"))
                )
            })
            .collect::<Vec<_>>()
            .join(",");
        Some(Look {
            key: format!("{}|lid {lid}|{connectors}", rows.join(";")),
            other_on,
            lit,
        })
    }
}

fn sorted_entries(dir: &Path) -> Vec<PathBuf> {
    let mut entries: Vec<PathBuf> = fs::read_dir(dir)
        .map(|list| list.flatten().map(|e| e.path()).collect())
        .unwrap_or_default();
    entries.sort();
    entries
}

fn read(path: &Path) -> String {
    fs::read_to_string(path)
        .map(|text| text.split_whitespace().collect::<Vec<_>>().join(" "))
        .unwrap_or_default()
}

/// What the worker is asked for. Asked again before it gets to it, it is
/// the same ask; it takes all of them at once.
#[derive(Default)]
struct Asked {
    /// A pass, whatever the look.
    pass: bool,
    /// A pass where the look changed since the last pass that did its
    /// work, or finds no display lit.
    check: bool,
    /// The panel switched by a pass of someone else's: fitted to, and the
    /// look taken as decided. With no display lit, a pass all the same.
    fit: bool,
    /// A reload: fitted to, changed or not.
    scale: bool,
    ended: bool,
}

/// Runs passes and fits one at a time, on a thread of its own, so that the
/// events keep being read meanwhile, and nothing that starts a program runs
/// on the watch's own loop. Docked or not, as the worker last saw it, comes
/// back to the loop as a byte on `told`.
struct Worker {
    asked: Arc<(Mutex<Asked>, Condvar)>,
    docked: Arc<Mutex<bool>>,
    told: UnixStream,
}

impl Worker {
    fn start(ctx: Context, hypr: PathBuf, setup: Setup) -> Result<Worker, String> {
        let (told, tell) = UnixStream::pair().map_err(|e| e.to_string())?;
        told.set_nonblocking(true).map_err(|e| e.to_string())?;
        let asked = Arc::new((Mutex::new(Asked::default()), Condvar::new()));
        let docked = Arc::new(Mutex::new(false));
        let mut passes = Passes::new(ctx, hypr, setup, docked.clone(), tell);
        let inbox = asked.clone();
        thread::Builder::new()
            .name("display-passes".into())
            .spawn(move || passes.serve(&inbox))
            .map_err(|e| format!("could not start the passes' thread: {e}"))?;
        Ok(Worker {
            asked,
            docked,
            told,
        })
    }

    fn ask(&self, what: impl FnOnce(&mut Asked)) {
        let (lock, wake) = &*self.asked;
        if let Ok(mut asked) = lock.lock() {
            what(&mut asked);
            wake.notify_one();
        }
    }

    fn pass(&self) {
        self.ask(|a| a.pass = true);
    }

    fn check(&self) {
        self.ask(|a| a.check = true);
    }

    fn fit(&self) {
        self.ask(|a| a.fit = true);
    }

    fn scale(&self) {
        self.ask(|a| a.scale = true);
    }

    /// Docked as last told, the bytes saying so read.
    fn docked(&mut self) -> bool {
        let mut bytes = [0u8; 16];
        while matches!(self.told.read(&mut bytes), Ok(n) if n > 0) {}
        self.docked.lock().map(|d| *d).unwrap_or(false)
    }
}

impl Drop for Worker {
    fn drop(&mut self) {
        self.ask(|a| a.ended = true);
    }
}

/// The worker's side.
struct Passes {
    ctx: Context,
    hypr: PathBuf,
    setup: Setup,
    /// The look after the last pass that did its work (None after one that
    /// failed), and the one X11 and the wallpaper were last fitted to.
    decided: Option<String>,
    fitted: Option<String>,
    /// A laptop, as nova-hw-laptop answered once: that does not change.
    laptop: Option<bool>,
    docked: bool,
    shared: Arc<Mutex<bool>>,
    tell: UnixStream,
}

impl Passes {
    fn new(
        ctx: Context,
        hypr: PathBuf,
        setup: Setup,
        shared: Arc<Mutex<bool>>,
        tell: UnixStream,
    ) -> Passes {
        Passes {
            ctx,
            hypr,
            setup,
            decided: None,
            fitted: None,
            laptop: None,
            docked: false,
            shared,
            tell,
        }
    }

    fn serve(&mut self, inbox: &(Mutex<Asked>, Condvar)) {
        let (lock, wake) = inbox;
        loop {
            let asked = {
                let Ok(mut asked) = lock.lock() else { return };
                while !(asked.pass || asked.check || asked.fit || asked.scale || asked.ended) {
                    asked = match wake.wait(asked) {
                        Ok(asked) => asked,
                        Err(_) => return,
                    };
                }
                std::mem::take(&mut *asked)
            };
            if asked.ended {
                return;
            }
            self.serve_one(&asked);
        }
    }

    fn serve_one(&mut self, asked: &Asked) {
        let mut look = Look::now(&self.hypr, &self.setup);
        let key = look.as_ref().map(|l| l.key.clone());
        // Never no screen: a look or a fit that finds none lit is a pass,
        // whatever the last one decided.
        let dark = look.as_ref().is_none_or(|l| l.lit == 0);
        let pass =
            asked.pass || (asked.check && (dark || key != self.decided)) || (asked.fit && dark);
        if pass {
            match clamshell_pass(&self.ctx) {
                // Decided only where the pass did its work: one that failed
                // (Hyprland not answering it, a panel that did not come)
                // is passed again at the next look, as the old follow-ups
                // and the drift check were whole passes.
                Pass::Ran(succeeded) => {
                    look = Look::now(&self.hypr, &self.setup);
                    self.decided = look.as_ref().filter(|_| succeeded).map(|l| l.key.clone());
                }
                // Another pass under way read the displays before this
                // change, perhaps: it is not taken as decided, so the next
                // look passes for it.
                Pass::Skipped => {}
            }
        } else if asked.fit {
            self.decided = key;
        }
        let key = look.as_ref().map(|l| l.key.clone());
        if asked.scale || key.is_none() || key != self.fitted {
            fit_to_displays(&self.ctx);
            self.fitted = key;
        }
        if let Some(look) = look {
            // Kept once it has answered: one that could not start, or was
            // killed, is asked again at the next look, so that a fork that
            // failed once does not leave the lid unwatched all session.
            if self.laptop.is_none() {
                self.laptop = self.ctx.run(&["nova-hw-laptop"]).map(|code| code == 0);
            }
            let docked = self.laptop == Some(true) && look.other_on;
            if docked != self.docked {
                self.docked = docked;
                if let Ok(mut shared) = self.shared.lock() {
                    *shared = docked;
                }
                let _ = self.tell.write_all(&[1]);
            }
        }
    }
}

/// A clamshell pass: whether it succeeded, or skipped.
enum Pass {
    Ran(bool),
    Skipped,
}

/// One clamshell pass, unless another is under way (here or in another
/// watcher: the lock is the file the old one took). A pass that fails
/// leaves the watch running, as nothing would start it again; the looks
/// after it try again.
fn clamshell_pass(ctx: &Context) -> Pass {
    let lock = ctx
        .runtime_dir()
        .ok()
        .and_then(|dir| FileLock::try_take(&dir.join("monitor-clamshell.lock")));
    if lock.is_none() {
        return Pass::Skipped;
    }
    Pass::Ran(ctx.run(&["nova-hyprland-monitor-clamshell"]) == Some(0))
}

/// X11 apps told the scale of the displays as they are, and Nova's
/// wallpaper, when it is the background, drawn for their size: after a
/// pass that changed them, and after a reload, which may bring other
/// scales, modes or turns.
fn fit_to_displays(ctx: &Context) {
    ctx.run(&["nova-hyprland-x11-scale"]);
    ctx.run_for(&["nova-theme", "sharpen"], None, Duration::from_secs(10));
}

/// The loop that reloads Hyprland while a display has no mode.
///
/// A display powered on after it was found fires no hotplug, and asking the
/// kernel to probe it again takes root: only a reload reads its EDID again,
/// and only the reload shows whether that worked. The machine can sit like
/// this all night, so the reloads back off, from 3 seconds to a minute. One
/// loop runs at a time; one asked for while it runs is run again after it,
/// so that the last event always has a look of its own.
#[derive(Clone)]
struct Modeless {
    state: Arc<Mutex<(bool, bool)>>,
}

impl Modeless {
    fn new() -> Modeless {
        Modeless {
            state: Arc::new(Mutex::new((false, false))),
        }
    }

    fn ask(&self, ctx: &Context, setup: &Setup) {
        {
            let Ok(mut state) = self.state.lock() else {
                return;
            };
            if state.0 {
                state.1 = true;
                return;
            }
            *state = (true, false);
        }
        let (me, ctx, setup) = (self.clone(), ctx.clone(), setup.clone());
        let started = thread::Builder::new()
            .name("display-modes".into())
            .spawn(move || loop {
                reload_while_modeless(&ctx, &setup);
                let Ok(mut state) = me.state.lock() else {
                    return;
                };
                if state.1 {
                    state.1 = false;
                } else {
                    state.0 = false;
                    return;
                }
            });
        if let Err(e) = started {
            say!(DUTY, "could not start the reload loop: {e}");
            if let Ok(mut state) = self.state.lock() {
                state.0 = false;
            }
        }
    }
}

fn reload_while_modeless(ctx: &Context, setup: &Setup) {
    // One loop at a time, as the old watcher held this file: a display duty
    // started again while its old loop still runs leaves that loop the work.
    let Some(_lock) = ctx
        .runtime_dir()
        .ok()
        .and_then(|dir| FileLock::try_take(&dir.join("monitor-modeless.lock")))
    else {
        return;
    };
    let mut pause = setup.first_reload;
    let mut silent = 0;
    loop {
        // Every display has a mode (1): done. Hyprland not saying (2) is no
        // answer, and nothing else will ask again; but one that stays silent
        // has gone, and the session, and the reason for this loop, with it.
        let answer = ctx.run(&["nova-hyprland-monitor-modeless"]).unwrap_or(2);
        match answer {
            1 => return,
            2 => silent += 1,
            _ => silent = 0,
        }
        if silent > setup.silent_limit {
            return;
        }
        // No reload into an update's half-replaced files, which the reload
        // guard holds back: only a reload counts towards the backing off.
        if answer == 0 && ctx.run(&["nova-hyprland-reload-guard", "paused"]) != Some(0) {
            ctx.run(&["hyprctl", "reload"]);
            (setup.sleep)(pause);
            pause = if pause < setup.double_below {
                pause * 2
            } else {
                setup.longest
            };
        } else {
            (setup.sleep)(pause);
        }
    }
}

/// logind on the system bus, listened to while docked: the lid moving (its
/// LidClosed changes) is a look.
struct Lid {
    bus: Bus,
    _match: Slot,
    words: Rc<RefCell<Vec<bool>>>,
    last_word: Instant,
}

impl Lid {
    fn listen(setup: &Setup) -> Result<Lid, String> {
        let bus = (setup.system_bus)().map_err(|e| e.to_string())?;
        let words = Rc::new(RefCell::new(Vec::new()));
        let heard = words.clone();
        let slot = bus
            .match_signal(
                Some("org.freedesktop.login1"),
                Some("/org/freedesktop/login1"),
                None,
                None,
                move |m| {
                    heard
                        .borrow_mut()
                        .push(lid_moved(&m.args().unwrap_or_default()));
                },
            )
            .map_err(|e| e.to_string())?;
        Ok(Lid {
            bus,
            _match: slot,
            words,
            last_word: Instant::now(),
        })
    }
}

/// Whether a PropertiesChanged's arguments name LidClosed, changed or invalidated.
fn lid_moved(args: &[Value]) -> bool {
    let changed = args.get(1).and_then(Value::as_dict).unwrap_or_default();
    let invalidated = args.get(2).and_then(Value::as_list).unwrap_or_default();
    changed.iter().any(|(k, _)| k.as_str() == Some("LidClosed"))
        || invalidated.iter().any(|v| v.as_str() == Some("LidClosed"))
}

/// A display event's name: "monitoraddedv2>>2,DP-2,Dell" names DP-2.
fn display_named(data: &str, v2: bool) -> &str {
    if v2 {
        data.split(',').nth(1).unwrap_or("")
    } else {
        data
    }
}

struct Watch<'a> {
    ctx: &'a Context,
    setup: Setup,
    worker: Worker,
    modeless: Modeless,
    last_event: Option<Instant>,
    /// The displays come or gone in this burst ("added DP-2"), and whether
    /// it has had its pass at once.
    burst: Vec<String>,
    passed: bool,
    /// The pass after a burst that brought another display, once it is quiet.
    trailing: Option<Instant>,
    follow_ups: Vec<Instant>,
    docked: bool,
    lid: Option<Lid>,
    lid_retry: Option<Instant>,
}

impl Watch<'_> {
    /// Hyprland announces each display twice (v1 and v2), and a dock brings
    /// several at once. The first display plugged in or taken away in a
    /// burst runs a pass at once. Another display in the same burst runs one
    /// more once the burst has been quiet for a moment (`debounce`); the
    /// same display announced again does not. The laptop's panel coming or
    /// going is a pass someone else made, which is fitted to. Looks follow
    /// 1, 4 and 11 seconds after the newest event (pauses of 1, 3 and 7),
    /// for a display slow to come up; each is a pass only where something
    /// changed since the last pass that succeeded, or where no display is
    /// lit.
    fn display_event(&mut self, change: &str, name: &str) {
        let now = Instant::now();
        if self
            .last_event
            .is_none_or(|last| now.duration_since(last) >= self.setup.burst)
        {
            self.burst.clear();
            self.passed = false;
        }
        self.last_event = Some(now);
        let seen = format!("{change} {name}");
        if internal(name) {
            self.worker.fit();
        } else if !self.passed {
            self.passed = true;
            self.worker.pass();
        } else if !self.burst.contains(&seen) || self.trailing.is_some() {
            self.trailing = Some(now + self.setup.debounce);
        }
        if !self.burst.contains(&seen) {
            self.burst.push(seen);
        }
        self.look_after(now);
        self.modeless.ask(self.ctx, &self.setup);
    }

    fn look_after(&mut self, now: Instant) {
        let mut at = now;
        self.follow_ups = self
            .setup
            .follow_ups
            .iter()
            .map(|pause| {
                at += *pause;
                at
            })
            .collect();
    }

    /// The panel goes off only on a laptop with another display on, so only
    /// then is there anything for the lid's watch to catch. Hyprland's lid
    /// switch binds handle the lid itself (nova caffeine, which runs the
    /// pass); the watch catches what they miss, across a sleep and a wake.
    /// The worker says which, after each pass or look.
    fn watch_lid_while_docked(&mut self) {
        self.docked = self.worker.docked();
        if !self.docked {
            self.lid = None;
            self.lid_retry = None;
        } else if self.lid.is_none() && self.lid_retry.is_none() {
            self.listen_to_lid();
        }
    }

    fn listen_to_lid(&mut self) {
        match Lid::listen(&self.setup) {
            Ok(lid) => {
                self.lid = Some(lid);
                self.lid_retry = None;
            }
            Err(e) => {
                say!(DUTY, "cannot listen to the lid: {e}");
                self.lid_retry = Some(Instant::now() + self.setup.lid_retry);
            }
        }
    }

    fn next_deadline(&self) -> Option<Instant> {
        let quiet = self
            .lid
            .as_ref()
            .map(|lid| lid.last_word + self.setup.lid_quiet);
        [
            self.trailing,
            self.follow_ups.first().copied(),
            quiet,
            self.lid_retry,
        ]
        .into_iter()
        .flatten()
        .min()
    }

    /// The passes, looks and lid checks whose time has come.
    fn on_time(&mut self, now: Instant) {
        if self.trailing.is_some_and(|at| at <= now) {
            self.trailing = None;
            self.worker.pass();
        }
        while self.follow_ups.first().is_some_and(|at| *at <= now) {
            self.follow_ups.remove(0);
            self.worker.check();
        }
        // After five minutes without a word, for drift the lid does not show.
        if let Some(lid) = &mut self.lid {
            if now.duration_since(lid.last_word) >= self.setup.lid_quiet {
                lid.last_word = now;
                self.worker.check();
            }
        }
        if self.lid_retry.is_some_and(|at| at <= now) {
            self.lid_retry = None;
            if self.docked {
                self.listen_to_lid();
            }
        }
    }

    /// The lid moved as logind says. Hyprland's lid binding has run the pass
    /// for it already, and the panel it switched is fitted to as it comes or
    /// goes; so this is the looks after it, a pass only where the binding
    /// missed it (a lid opened in sleep).
    fn on_lid(&mut self) {
        let Some(lid) = &mut self.lid else { return };
        if let Err(e) = lid.bus.dispatch() {
            // A bus that goes away is listened to again after a pause.
            say!(DUTY, "the system bus went: {e}");
            self.lid = None;
            self.lid_retry = Some(Instant::now() + self.setup.lid_retry);
            return;
        }
        let words: Vec<bool> = lid.words.borrow_mut().drain(..).collect();
        if !words.is_empty() {
            lid.last_word = Instant::now();
        }
        if words.into_iter().any(|moved| moved) {
            self.look_after(Instant::now());
        }
    }

    fn on_event(&mut self, line: &str) {
        match hypr::split(line) {
            ("monitoradded", name) => self.display_event("added", display_named(name, false)),
            ("monitoraddedv2", data) => self.display_event("added", display_named(data, true)),
            ("monitorremoved", name) => self.display_event("removed", display_named(name, false)),
            ("monitorremovedv2", data) => self.display_event("removed", display_named(data, true)),
            // A reload may bring other scales, modes or turns (monitors.lua,
            // Settings putting one back).
            ("configreloaded", _) => {
                self.modeless.ask(self.ctx, &self.setup);
                self.worker.scale();
            }
            _ => {}
        }
    }
}

/// Watches the displays of the Hyprland at <hypr> until it ends.
pub fn watch(ctx: &Context, hypr: &Path, setup: Setup) -> Result<(), String> {
    let mut events = Events::connect(hypr).map_err(|e| format!("Hyprland's events: {e}"))?;
    let mut watch = Watch {
        ctx,
        worker: Worker::start(ctx.clone(), hypr.to_path_buf(), setup.clone())?,
        modeless: Modeless::new(),
        setup,
        last_event: None,
        burst: Vec::new(),
        passed: false,
        trailing: None,
        follow_ups: Vec::new(),
        docked: false,
        lid: None,
        lid_retry: None,
    };
    // The start may follow a change this did not see: a pass, and the looks
    // after it.
    watch.worker.pass();
    watch.look_after(Instant::now());
    watch.modeless.ask(ctx, &watch.setup);
    loop {
        let mut fds = vec![
            PollFd::new(events.fd(), POLLIN),
            PollFd::new(watch.worker.told.as_raw_fd(), POLLIN),
        ];
        if let Some(lid) = &watch.lid {
            fds.push(lid.bus.poll_fd());
        }
        let deadline = watch
            .next_deadline()
            .map(|at| at.saturating_duration_since(Instant::now()));
        let bus_timeout = watch.lid.as_ref().and_then(|lid| lid.bus.timeout());
        poll(&mut fds, sooner(deadline, bus_timeout))
            .map_err(|e| format!("could not wait: {e}"))?;
        if fds[0].ready() {
            let Some(lines) = events
                .lines()
                .map_err(|e| format!("Hyprland's events: {e}"))?
            else {
                return Err("Hyprland's events ended".into());
            };
            for line in lines {
                watch.on_event(&line);
            }
        }
        let lid_ready = fds.get(2).is_some_and(PollFd::ready);
        if fds[1].ready() {
            watch.watch_lid_while_docked();
        }
        if lid_ready || bus_timeout.is_some_and(|t| t.is_zero()) {
            watch.on_lid();
        }
        watch.on_time(Instant::now());
    }
}

pub fn run(ctx: &Context) -> Result<(), String> {
    let Some(hypr) = ctx.hypr.clone() else {
        say!(DUTY, "not running inside a Hyprland session");
        return Ok(());
    };
    watch(ctx, &hypr, Setup::default())
}

#[cfg(test)]
mod tests {
    use super::*;
    use nova_sd::testing::scratch;
    use std::fs;
    use std::io::Write;
    use std::os::unix::net::UnixListener;
    use std::path::PathBuf;

    /// A folder of stub helpers that log their calls to <dir>/calls, and a context that runs them.
    fn stubs(dir: &Path, bodies: &[(&str, &str)]) -> Context {
        crate::testing::no_real_buses();
        let bin = dir.join("bin");
        fs::create_dir_all(&bin).unwrap();
        let calls = dir.join("calls");
        for name in [
            "nova-hyprland-monitor-clamshell",
            "nova-hyprland-x11-scale",
            "nova-hyprland-monitor-modeless",
            "nova-hyprland-reload-guard",
            "nova-hw-laptop",
            "nova-theme",
            "hyprctl",
        ] {
            let body = bodies
                .iter()
                .find(|(n, _)| *n == name)
                .map(|(_, b)| *b)
                .unwrap_or("exit 0");
            let file = bin.join(name);
            nova_sd::testing::runnable(
                &file,
                &format!(
                    "#!/bin/bash\necho \"{name} $*\" >>'{}'\n{body}\n",
                    calls.display()
                ),
            );
        }
        Context {
            runtime: dir.join("run"),
            hypr: Some(dir.join("hypr")),
            session: String::new(),
            login: String::new(),
            bin: Some(bin),
            proc: PathBuf::from("/proc"),
            on_behalf: Default::default(),
        }
    }

    fn calls(dir: &Path) -> Vec<String> {
        fs::read_to_string(dir.join("calls"))
            .unwrap_or_default()
            .lines()
            .map(str::to_owned)
            .collect()
    }

    fn count(dir: &Path, name: &str) -> usize {
        calls(dir)
            .iter()
            .filter(|c| c.split(' ').next() == Some(name))
            .count()
    }

    fn quick(dir: &Path, pauses: Arc<Mutex<Vec<Duration>>>) -> Setup {
        let ms = Duration::from_millis;
        Setup {
            burst: ms(150),
            debounce: ms(20),
            follow_ups: [ms(100), ms(100), ms(100)],
            first_reload: ms(3),
            double_below: ms(30),
            longest: ms(60),
            silent_limit: 20,
            lid_quiet: Duration::from_secs(300),
            lid_retry: Duration::from_secs(5),
            sleep: Arc::new(move |pause| {
                pauses.lock().unwrap().push(pause);
                thread::sleep(Duration::from_millis(1));
            }),
            system_bus: Arc::new(|| {
                Err(nova_sd::Error::bus(
                    "org.nova.Test",
                    "no system bus in tests",
                ))
            }),
            lid: dir.join("lid"),
            drm: dir.join("drm"),
        }
    }

    /// A Hyprland that answers `j/monitors all` on its request socket with
    /// what <displays> holds then, or <dir>/displays.json where a stub has
    /// written one (a pass that lit the panel).
    fn hyprland_answers(dir: &Path, displays: &str) -> Arc<Mutex<String>> {
        let hypr = dir.join("hypr");
        fs::create_dir_all(&hypr).unwrap();
        let listener = UnixListener::bind(hypr.join(".socket.sock")).unwrap();
        let answer = Arc::new(Mutex::new(displays.to_owned()));
        let given = answer.clone();
        let written = dir.join("displays.json");
        thread::spawn(move || {
            for mut asked in listener.incoming().flatten() {
                let mut request = [0u8; 64];
                let n = std::io::Read::read(&mut asked, &mut request).unwrap_or(0);
                let reply = if &request[..n] == b"j/monitors all" {
                    fs::read_to_string(&written).unwrap_or_else(|_| given.lock().unwrap().clone())
                } else {
                    "unknown request".to_owned()
                };
                let _ = asked.write_all(reply.as_bytes());
            }
        });
        answer
    }

    const PANEL_ONLY: &str =
        r#"[{"name":"eDP-1","disabled":false,"width":2880,"height":1800,"scale":2}]"#;
    /// Monitor only, the monitor unplugged: the panel still off, nothing lit.
    const PANEL_OFF: &str = r#"[{"name":"eDP-1","disabled":true}]"#;
    const DOCKED: &str = r#"[{"name":"eDP-1","disabled":false,"width":2880,"height":1800,"scale":2},{"name":"DP-2","disabled":false,"width":2560,"height":1440,"scale":1}]"#;

    /// Runs the watch against a Hyprland that sends <events>, until <done>
    /// holds (five seconds at most: on a busy machine the stubs are slow to
    /// start, so no test counts on how long they take), and a moment more,
    /// for anything that should not have come to come; then ends.
    fn run_watch(
        dir: &Path,
        ctx: &Context,
        setup: Setup,
        events: &[&str],
        done: impl Fn() -> bool,
    ) {
        let hypr = dir.join("hypr");
        fs::create_dir_all(&hypr).unwrap();
        let listener = UnixListener::bind(hypr.join(".socket2.sock")).unwrap();
        let ctx2 = ctx.clone();
        let hypr2 = hypr.clone();
        let watcher = thread::spawn(move || watch(&ctx2, &hypr2, setup));
        let (mut hyprland, _) = listener.accept().unwrap();
        for event in events {
            hyprland.write_all(format!("{event}\n").as_bytes()).unwrap();
        }
        settled(done);
        drop(hyprland);
        let ended = watcher.join().unwrap();
        assert_eq!(ended.unwrap_err(), "Hyprland's events ended");
    }

    /// Waits until <done> holds, five seconds at most, then 150 ms more.
    fn settled(done: impl Fn() -> bool) {
        let deadline = std::time::Instant::now() + Duration::from_secs(5);
        while !done() && std::time::Instant::now() < deadline {
            thread::sleep(Duration::from_millis(10));
        }
        thread::sleep(Duration::from_millis(150));
    }

    #[test]
    fn a_display_plugged_in_is_one_pass_at_once_and_another_in_its_burst_one_more_after_it() {
        let dir = scratch("displays");
        let ctx = stubs(
            &dir,
            &[
                ("nova-hw-laptop", "exit 1"),
                ("nova-hyprland-monitor-modeless", "exit 1"),
            ],
        );
        let displays = hyprland_answers(&dir, PANEL_ONLY);
        // A burst as long as the test, and the looks after it later still.
        let mut setup = quick(&dir, Arc::new(Mutex::new(Vec::new())));
        setup.burst = Duration::from_secs(10);
        setup.follow_ups = [Duration::from_secs(60); 3];
        let hypr = dir.join("hypr");
        let listener = UnixListener::bind(hypr.join(".socket2.sock")).unwrap();
        let (ctx2, hypr2) = (ctx.clone(), hypr.clone());
        let watcher = thread::spawn(move || watch(&ctx2, &hypr2, setup));
        let (mut hyprland, _) = listener.accept().unwrap();
        // The start: one pass, X11 apps told the scale after it, Nova's
        // wallpaper drawn for the displays, and a look for displays with no
        // mode.
        crate::testing::wait_until("the start's look", || {
            count(&dir, "nova-hyprland-monitor-modeless") == 1
                && count(&dir, "nova-hyprland-x11-scale") == 1
                && count(&dir, "nova-theme") == 1
        });
        // A display plugged in, announced twice: one pass, at once.
        *displays.lock().unwrap() = DOCKED.to_owned();
        for event in [
            "monitoradded>>DP-2",
            "monitoraddedv2>>2,DP-2,Dell",
            "workspace>>3",
        ] {
            hyprland.write_all(format!("{event}\n").as_bytes()).unwrap();
        }
        crate::testing::wait_until("the display's pass and its fit", || {
            count(&dir, "nova-hyprland-monitor-clamshell") == 2
                && count(&dir, "nova-hyprland-x11-scale") == 2
        });
        thread::sleep(Duration::from_millis(150));
        assert_eq!(count(&dir, "nova-hyprland-monitor-clamshell"), 2);
        // Another display in the same burst: one more pass once it is quiet.
        hyprland
            .write_all(b"monitoradded>>DP-3\nmonitoraddedv2>>3,DP-3,LG\n")
            .unwrap();
        settled(|| count(&dir, "nova-hyprland-monitor-clamshell") >= 3);
        drop(hyprland);
        assert_eq!(
            watcher.join().unwrap().unwrap_err(),
            "Hyprland's events ended"
        );
        assert_eq!(count(&dir, "nova-hyprland-monitor-clamshell"), 3);
        // Fitted once for each change of the displays: the start, DP-2. The
        // last pass found them as they were.
        assert_eq!(count(&dir, "nova-hyprland-x11-scale"), 2);
        assert_eq!(
            calls(&dir)
                .iter()
                .filter(|c| *c == "nova-theme sharpen")
                .count(),
            2
        );
    }

    #[test]
    fn the_looks_after_a_burst_pass_only_where_something_changed_and_a_reload_fits_the_displays() {
        let dir = scratch("displays");
        let ctx = stubs(
            &dir,
            &[
                ("nova-hw-laptop", "exit 1"),
                ("nova-hyprland-monitor-modeless", "exit 1"),
            ],
        );
        hyprland_answers(&dir, DOCKED);
        let mut setup = quick(&dir, Arc::new(Mutex::new(Vec::new())));
        setup.follow_ups = [Duration::from_millis(30); 3];
        let hypr = dir.join("hypr");
        let listener = UnixListener::bind(hypr.join(".socket2.sock")).unwrap();
        let (ctx2, hypr2) = (ctx.clone(), hypr.clone());
        let watcher = thread::spawn(move || watch(&ctx2, &hypr2, setup));
        let (mut hyprland, _) = listener.accept().unwrap();
        // The reload once the start is fitted to: one asked for before the
        // worker has taken the start's pass is the same ask, one fit after
        // both, which is all a reload then needs.
        crate::testing::wait_until("the start's fit", || {
            count(&dir, "nova-hyprland-x11-scale") == 1 && count(&dir, "nova-theme") == 1
        });
        let started = Instant::now();
        hyprland.write_all(b"configreloaded>>\n").unwrap();
        settled(|| {
            count(&dir, "nova-hyprland-x11-scale") >= 2
                && started.elapsed() > Duration::from_millis(300)
        });
        drop(hyprland);
        assert_eq!(
            watcher.join().unwrap().unwrap_err(),
            "Hyprland's events ended"
        );
        // The start's pass; the three looks after it found nothing changed.
        // The reload is fitted to all the same (a mode or turn put back by
        // Settings comes with one).
        assert_eq!(count(&dir, "nova-hyprland-monitor-clamshell"), 1);
        assert_eq!(count(&dir, "nova-hyprland-x11-scale"), 2);
        assert_eq!(count(&dir, "nova-theme"), 2);
        assert!(calls(&dir)
            .iter()
            .all(|c| c.split(' ').next() != Some("nova-theme") || c == "nova-theme sharpen"));
    }

    /// The worker's side alone, asked as the watch asks it (a pass for an
    /// event, a look after it). Each ask is done when it returns, so these
    /// tests wait for nothing and count on no timing.
    fn worker_side(dir: &Path, ctx: &Context) -> (Passes, UnixStream) {
        let (told, tell) = UnixStream::pair().unwrap();
        let setup = quick(dir, Arc::new(Mutex::new(Vec::new())));
        let shared = Arc::new(Mutex::new(false));
        let passes = Passes::new(ctx.clone(), dir.join("hypr"), setup, shared, tell);
        (passes, told)
    }

    fn a_pass() -> Asked {
        Asked {
            pass: true,
            ..Asked::default()
        }
    }

    fn a_look() -> Asked {
        Asked {
            check: true,
            ..Asked::default()
        }
    }

    /// A clamshell pass that fails its first time (Hyprland's IPC stalled
    /// in a modeset), and does <then> after.
    fn fails_once(dir: &Path, then: &str) -> String {
        format!(
            "[[ -e '{0}/failed' ]] || {{ : >'{0}/failed'; exit 1; }}\n{then}",
            dir.display()
        )
    }

    #[test]
    fn a_look_that_finds_the_lid_moved_is_a_pass() {
        let dir = scratch("displays");
        let ctx = stubs(&dir, &[("nova-hw-laptop", "exit 1")]);
        hyprland_answers(&dir, DOCKED);
        let state = dir.join("lid/LID0/state");
        fs::create_dir_all(state.parent().unwrap()).unwrap();
        fs::write(&state, "state:      open\n").unwrap();
        let (mut passes, _told) = worker_side(&dir, &ctx);
        passes.serve_one(&a_pass());
        passes.serve_one(&a_look());
        assert_eq!(count(&dir, "nova-hyprland-monitor-clamshell"), 1);
        // Shut after the pass, where the lid's binding missed it.
        fs::write(&state, "state:      closed\n").unwrap();
        passes.serve_one(&a_look());
        passes.serve_one(&a_look());
        assert_eq!(count(&dir, "nova-hyprland-monitor-clamshell"), 2);
    }

    #[test]
    fn monitor_only_unplugged_a_pass_that_fails_has_the_panel_lit_by_the_look_after_it() {
        let dir = scratch("displays");
        let lights = format!(
            "printf '%s' '{PANEL_ONLY}' >'{}/displays.json'",
            dir.display()
        );
        let ctx = stubs(
            &dir,
            &[
                ("nova-hw-laptop", "exit 0"),
                (
                    "nova-hyprland-monitor-clamshell",
                    &fails_once(&dir, &lights),
                ),
            ],
        );
        hyprland_answers(&dir, PANEL_OFF);
        let (mut passes, _told) = worker_side(&dir, &ctx);
        // The unplug's pass fails, and leaves the panel off: no screen.
        passes.serve_one(&a_pass());
        assert!(!dir.join("displays.json").exists());
        // The look after it passes again, and the panel is lit.
        passes.serve_one(&a_look());
        assert_eq!(
            fs::read_to_string(dir.join("displays.json")).unwrap(),
            PANEL_ONLY
        );
        passes.serve_one(&a_look());
        assert_eq!(count(&dir, "nova-hyprland-monitor-clamshell"), 2);
    }

    #[test]
    fn a_pass_that_failed_is_passed_again_at_the_next_look_where_nothing_else_changed() {
        let dir = scratch("displays");
        let ctx = stubs(
            &dir,
            &[
                ("nova-hw-laptop", "exit 0"),
                (
                    "nova-hyprland-monitor-clamshell",
                    &fails_once(&dir, "exit 0"),
                ),
            ],
        );
        hyprland_answers(&dir, DOCKED);
        let (mut passes, _told) = worker_side(&dir, &ctx);
        passes.serve_one(&a_pass());
        passes.serve_one(&a_look());
        assert_eq!(count(&dir, "nova-hyprland-monitor-clamshell"), 2);
        // That one did its work: the looks after it find nothing to do.
        passes.serve_one(&a_look());
        assert_eq!(count(&dir, "nova-hyprland-monitor-clamshell"), 2);
    }

    #[test]
    fn a_pass_left_to_one_under_way_is_not_taken_as_done() {
        let dir = scratch("displays");
        let ctx = stubs(&dir, &[("nova-hw-laptop", "exit 0")]);
        hyprland_answers(&dir, DOCKED);
        let (mut passes, _told) = worker_side(&dir, &ctx);
        // Another watcher's pass holds the lock, and may have read the
        // displays before this change.
        let held = FileLock::try_take(&ctx.runtime_dir().unwrap().join("monitor-clamshell.lock"));
        assert!(held.is_some());
        passes.serve_one(&a_pass());
        assert_eq!(count(&dir, "nova-hyprland-monitor-clamshell"), 0);
        drop(held);
        passes.serve_one(&a_look());
        passes.serve_one(&a_look());
        assert_eq!(count(&dir, "nova-hyprland-monitor-clamshell"), 1);
    }

    #[test]
    fn a_look_that_finds_no_display_lit_is_a_pass_every_time() {
        let dir = scratch("displays");
        let ctx = stubs(&dir, &[("nova-hw-laptop", "exit 0")]);
        hyprland_answers(&dir, PANEL_OFF);
        let (mut passes, _told) = worker_side(&dir, &ctx);
        passes.serve_one(&a_pass());
        passes.serve_one(&a_look());
        passes.serve_one(&a_look());
        assert_eq!(count(&dir, "nova-hyprland-monitor-clamshell"), 3);
    }

    #[test]
    fn whether_this_is_a_laptop_is_asked_again_after_an_answer_that_never_came() {
        let dir = scratch("displays");
        // Killed the first time (no exit status), a laptop after.
        let laptop = format!(
            "[[ -e '{0}/asked' ]] || {{ : >'{0}/asked'; kill -9 $$; }}\nexit 0",
            dir.display()
        );
        let ctx = stubs(&dir, &[("nova-hw-laptop", &laptop)]);
        hyprland_answers(&dir, DOCKED);
        let (mut passes, _told) = worker_side(&dir, &ctx);
        passes.serve_one(&a_pass());
        assert!(!passes.docked);
        passes.serve_one(&a_look());
        assert!(passes.docked);
        passes.serve_one(&a_look());
        assert_eq!(count(&dir, "nova-hw-laptop"), 2);
    }

    #[test]
    fn the_panel_coming_or_going_is_fitted_to_and_no_pass_unless_no_display_is_lit() {
        let dir = scratch("displays");
        let ctx = stubs(
            &dir,
            &[
                ("nova-hw-laptop", "exit 1"),
                ("nova-hyprland-monitor-modeless", "exit 1"),
            ],
        );
        let displays = hyprland_answers(&dir, DOCKED);
        let mut setup = quick(&dir, Arc::new(Mutex::new(Vec::new())));
        setup.follow_ups = [Duration::from_secs(60); 3];
        let hypr = dir.join("hypr");
        let listener = UnixListener::bind(hypr.join(".socket2.sock")).unwrap();
        let (ctx2, hypr2) = (ctx.clone(), hypr.clone());
        let watcher = thread::spawn(move || watch(&ctx2, &hypr2, setup));
        let (mut hyprland, _) = listener.accept().unwrap();
        crate::testing::wait_until("the start's pass", || {
            count(&dir, "nova-hyprland-x11-scale") == 1
        });
        // The lid's binding turned the panel off: fitted to, no pass.
        *displays.lock().unwrap() = r#"[{"name":"eDP-1","disabled":true},{"name":"DP-2","disabled":false,"width":2560,"height":1440,"scale":1}]"#.to_owned();
        hyprland
            .write_all(b"monitorremoved>>eDP-1\nmonitorremovedv2>>1,eDP-1,Panel\n")
            .unwrap();
        crate::testing::wait_until("the fit", || count(&dir, "nova-hyprland-x11-scale") == 2);
        thread::sleep(Duration::from_millis(150));
        assert_eq!(count(&dir, "nova-hyprland-monitor-clamshell"), 1);
        // The panel gone with nothing else lit: never no screen, a pass.
        *displays.lock().unwrap() =
            r#"[{"name":"eDP-1","disabled":true},{"name":"DP-2","disabled":true}]"#.to_owned();
        hyprland.write_all(b"monitorremoved>>eDP-1\n").unwrap();
        settled(|| count(&dir, "nova-hyprland-monitor-clamshell") >= 2);
        drop(hyprland);
        assert!(watcher.join().unwrap().is_err());
        assert_eq!(count(&dir, "nova-hyprland-monitor-clamshell"), 2);
    }
    #[test]
    fn a_display_with_no_mode_has_hyprland_reloaded_less_often_each_time_until_it_has_one() {
        let dir = scratch("displays");
        fs::write(dir.join("modes"), "0\n0\n0\n0\n0\n0\n1\n").unwrap();
        let modeless = format!(
            "answer=$(head -n 1 '{0}/modes' 2>/dev/null); sed -i 1d '{0}/modes' 2>/dev/null; exit \"${{answer:-1}}\"",
            dir.display()
        );
        let ctx = stubs(
            &dir,
            &[
                ("nova-hw-laptop", "exit 1"),
                ("nova-hyprland-monitor-modeless", &modeless),
                ("nova-hyprland-reload-guard", "exit 1"),
            ],
        );
        let pauses = Arc::new(Mutex::new(Vec::new()));
        run_watch(&dir, &ctx, quick(&dir, pauses.clone()), &[], || {
            count(&dir, "hyprctl") >= 6 && pauses.lock().unwrap().len() >= 6
        });
        assert_eq!(count(&dir, "hyprctl"), 6);
        let ms: Vec<u128> = pauses
            .lock()
            .unwrap()
            .iter()
            .map(|p| p.as_millis())
            .collect();
        // 3, 6, 12, 24, 48 and then at most a "minute".
        assert_eq!(ms, vec![3, 6, 12, 24, 48, 60]);
    }

    #[test]
    fn no_reload_while_an_update_holds_reloads_back_nor_while_hyprland_does_not_answer() {
        let dir = scratch("displays");
        fs::write(dir.join("modes"), "0\n0\n2\n1\n").unwrap();
        let modeless = format!(
            "answer=$(head -n 1 '{0}/modes' 2>/dev/null); sed -i 1d '{0}/modes' 2>/dev/null; exit \"${{answer:-1}}\"",
            dir.display()
        );
        let ctx = stubs(
            &dir,
            &[
                ("nova-hw-laptop", "exit 1"),
                ("nova-hyprland-monitor-modeless", &modeless),
                ("nova-hyprland-reload-guard", "[[ $1 == paused ]]"),
            ],
        );
        let pauses = Arc::new(Mutex::new(Vec::new()));
        run_watch(&dir, &ctx, quick(&dir, pauses.clone()), &[], || {
            pauses.lock().unwrap().len() >= 3
        });
        assert_eq!(count(&dir, "hyprctl"), 0);
        assert_eq!(pauses.lock().unwrap().len(), 3);
        assert!(pauses
            .lock()
            .unwrap()
            .iter()
            .all(|p| *p == Duration::from_millis(3)));
    }

    #[test]
    fn a_hyprland_that_stays_silent_is_given_up_on_after_21_asks() {
        let dir = scratch("displays");
        let ctx = stubs(
            &dir,
            &[
                ("nova-hw-laptop", "exit 1"),
                ("nova-hyprland-monitor-modeless", "exit 2"),
            ],
        );
        let pauses = Arc::new(Mutex::new(Vec::new()));
        run_watch(&dir, &ctx, quick(&dir, pauses), &[], || {
            count(&dir, "nova-hyprland-monitor-modeless") >= 21
        });
        assert_eq!(count(&dir, "nova-hyprland-monitor-modeless"), 21);
        assert_eq!(count(&dir, "hyprctl"), 0);
    }

    #[test]
    fn a_change_asked_for_while_the_reload_loop_runs_is_looked_at_after_it() {
        let dir = scratch("displays");
        let ctx = stubs(
            &dir,
            &[("nova-hyprland-monitor-modeless", "sleep 0.5; exit 1")],
        );
        let setup = quick(&dir, Arc::new(Mutex::new(Vec::new())));
        let modeless = Modeless::new();
        modeless.ask(&ctx, &setup);
        // The others once the first loop is under way: asked before it
        // starts, they are all its, and one loop is right.
        crate::testing::wait_until("the first loop", || {
            count(&dir, "nova-hyprland-monitor-modeless") >= 1
        });
        modeless.ask(&ctx, &setup);
        modeless.ask(&ctx, &setup);
        settled(|| count(&dir, "nova-hyprland-monitor-modeless") >= 2);
        thread::sleep(Duration::from_millis(300));
        // The first loop, and one more for the asks it was busy through.
        assert_eq!(count(&dir, "nova-hyprland-monitor-modeless"), 2);
    }

    #[test]
    fn docked_the_lid_moving_as_logind_says_is_a_look_and_the_lids_watch_ends_with_the_watch() {
        let Some(private) = nova_sd::testing::PrivateBus::start() else {
            return;
        };
        let dir = scratch("displays");
        let ctx = stubs(&dir, &[("nova-hyprland-monitor-modeless", "exit 1")]);
        let logind = crate::testing::Service::start(&private.address, |bus| {
            assert!(bus.request_name("org.freedesktop.login1", 0).unwrap());
            Box::new(())
        });
        // Docked: a laptop (nova-hw-laptop says so) with a monitor on.
        hyprland_answers(&dir, DOCKED);
        let state = dir.join("lid/LID0/state");
        fs::create_dir_all(state.parent().unwrap()).unwrap();
        fs::write(&state, "state:      open\n").unwrap();
        let mut setup = quick(&dir, Arc::new(Mutex::new(Vec::new())));
        setup.follow_ups = [Duration::from_millis(50); 3];
        let address = private.address.clone();
        setup.system_bus = Arc::new(move || Bus::connect(&address));
        let hypr = dir.join("hypr");
        let listener = UnixListener::bind(hypr.join(".socket2.sock")).unwrap();
        let (ctx2, hypr2) = (ctx.clone(), hypr.clone());
        let watcher = thread::spawn(move || watch(&ctx2, &hypr2, setup));
        let (hyprland, _) = listener.accept().unwrap();
        let watching = Bus::connect(&private.address).unwrap();
        crate::testing::wait_until("the lid's watch", || {
            let owners = watching
                .call(
                    "org.freedesktop.DBus",
                    "/org/freedesktop/DBus",
                    "org.freedesktop.DBus",
                    "ListNames",
                    &[],
                )
                .unwrap();
            owners[0].as_list().unwrap().len() >= 5
        });
        let changed = |key: &'static str| {
            move |bus: &Bus, _: &mut Box<dyn std::any::Any>| {
                bus.emit_properties_changed(
                    "/org/freedesktop/login1",
                    "org.freedesktop.login1.Manager",
                    vec![(key, Value::Bool(true))],
                )
                .unwrap()
            }
        };
        // The start's pass, then a change that is not the lid, then the lid
        // shut where the binding missed it: the looks after it find it moved.
        crate::testing::wait_until("the start's pass", || {
            count(&dir, "nova-hyprland-monitor-clamshell") == 1
        });
        logind.send(changed("IdleHint"));
        thread::sleep(Duration::from_millis(300));
        assert_eq!(count(&dir, "nova-hyprland-monitor-clamshell"), 1);
        fs::write(&state, "state:      closed\n").unwrap();
        // Said again until it is heard: the watch is on the bus before its
        // match is, and a word said in between reaches nobody.
        let mut said: Option<std::time::Instant> = None;
        crate::testing::wait_until("the lid's pass", || {
            if count(&dir, "nova-hyprland-monitor-clamshell") >= 2 {
                return true;
            }
            if said.is_none_or(|at| at.elapsed() > Duration::from_millis(500)) {
                logind.send(changed("LidClosed"));
                said = Some(std::time::Instant::now());
            }
            false
        });
        drop(hyprland);
        assert!(watcher.join().unwrap().is_err());
        // Nothing is left listening: the watch's connection went with it.
        crate::testing::wait_until("the lid's watch to go", || {
            let owners = watching
                .call(
                    "org.freedesktop.DBus",
                    "/org/freedesktop/DBus",
                    "org.freedesktop.DBus",
                    "ListNames",
                    &[],
                )
                .unwrap();
            owners[0].as_list().unwrap().len() == 4
        });
    }

    #[test]
    fn the_lid_moving_is_a_pass_and_other_changes_are_not() {
        let props = |key: &str| {
            vec![
                Value::str("org.freedesktop.login1.Manager"),
                Value::options(vec![(key, Value::Bool(true))]),
                Value::Array("s".into(), vec![]),
            ]
        };
        assert!(lid_moved(&props("LidClosed")));
        assert!(!lid_moved(&props("IdleHint")));
        assert!(lid_moved(&[
            Value::str("org.freedesktop.login1.Manager"),
            Value::Dict("s".into(), "v".into(), vec![]),
            Value::strings(&["LidClosed"]),
        ]));
        assert!(!lid_moved(&[Value::Bool(true)]));
    }
}
