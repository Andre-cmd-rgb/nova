//! Sleep, the lid and the power button, while the session is in use.
//!
//! Before a sleep logind waits, a few seconds at most, for who holds a delay
//! lock: this does while the machine is awake, and lets go once the screen is
//! locked (nova-system-sleep-lock). What Nova puts to sleep itself is locked
//! before logind is asked (nova-system-sleep).
//!
//! While Nova's session is the active one, this holds logind off the lid and
//! the power button, and acts on them: the button is Hyprland's bind
//! (nova-power-button), the lid nova-system-lid, told by UPower. The locks are
//! descriptors of this process's: another session in front, the end of this
//! one or a crash, and logind has both back, as it was set up to treat them.
//! Without UPower to hear the lid from, logind keeps the lid.
//!
//! logind's Lock for this session (`loginctl lock-session`) locks it. Its
//! Unlock is not followed: any program may ask for one.

use std::cell::RefCell;
use std::collections::VecDeque;
use std::os::fd::OwnedFd;
use std::rc::Rc;
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::Arc;
use std::time::{Duration, Instant};

use nova_sd::poll::{poll, sooner};
use nova_sd::{Bus, Message, Slot, Value};

use crate::clock;
use crate::common::{write_atomically, Context};
use crate::say;

pub const DUTY: &str = "sleep-lock";
pub const LOGIND: &str = "org.freedesktop.login1";
const PATH: &str = "/org/freedesktop/login1";
const MANAGER: &str = "org.freedesktop.login1.Manager";
pub const SESSION: &str = "org.freedesktop.login1.Session";
const UPOWER: &str = "org.freedesktop.UPower";
const UPOWER_PATH: &str = "/org/freedesktop/UPower";
pub const PROPERTIES: &str = "org.freedesktop.DBus.Properties";

/// The file the shell watches to hear of a new logind, which knows nothing of
/// the lock's hint (LockedHint.qml).
pub const NEW_LOGIND: &str = "logind";

/// The file that says a sleep began before the lock was up
/// (nova-system-sleep-lock).
const UNSECURED: &str = "sleep-unsecured";

/// A lid still shut this long after a wake puts the computer back to sleep:
/// time enough to plug a display in, or to open it.
const WOKEN_SHUT: Duration = Duration::from_secs(20);
/// And this long after a program let go of a lock in logind.
const LET_GO: Duration = Duration::from_secs(1);

#[derive(Debug, Clone, PartialEq)]
enum Event {
    /// logind has an owner again.
    Logind,
    /// PrepareForSleep: true before the sleep, false after the wake.
    Sleep(bool),
    /// A session's Lock, by its object path.
    Lock(String),
    /// Something of this session changed: whether it is the active one.
    Session,
    /// What programs hold in logind changed.
    Held,
    /// The lid or the charger moved, or UPower came (true) or went.
    Power(bool),
}

type Queue = Rc<RefCell<VecDeque<Event>>>;
type Lock = Option<Arc<OwnedFd>>;

/// The lid and the charger, as UPower has them.
#[derive(Debug, Clone, Copy, PartialEq)]
struct Lid {
    shut: bool,
    on_battery: bool,
}

struct Watch<'a> {
    bus: &'a Bus,
    ctx: &'a Context,
    events: Queue,
    /// logind's path for the session this runs for, and the watch of it.
    session: Option<(String, Option<Slot>)>,
    active: bool,
    /// None without a lid, or without UPower.
    lid: Option<Lid>,
    sleep: Lock,
    button: Lock,
    switch: Lock,
    /// When a shut lid is looked at again.
    again: Option<Instant>,
}

impl Watch<'_> {
    /// One of logind's locks; none, said why, where logind gives none.
    fn inhibit(&self, what: &str, why: &str, mode: &str) -> Lock {
        let words = [what, "Nova", why, mode].map(Value::str);
        match self.bus.call(LOGIND, PATH, MANAGER, "Inhibit", &words) {
            Ok(answer) => answer.first().and_then(Value::as_fd).cloned(),
            Err(e) => {
                say!(DUTY, "logind gave no lock on {what}: {e}");
                None
            }
        }
    }

    /// A logind, the first or one started again: its locks taken anew.
    fn meet_logind(&mut self) {
        (self.sleep, self.button, self.switch) = (None, None, None);
        // On its way to sleep already, it says so no more, and gives no lock.
        let going = self
            .bus
            .get_property(LOGIND, PATH, MANAGER, "PreparingForSleep");
        if going.ok().and_then(|going| going.as_bool()) == Some(true) {
            self.lock_for_sleep();
        } else {
            self.sleep = self.inhibit("sleep", "Locking the screen first", "delay");
        }
        self.find_session();
    }

    /// The screen locked as logind is about to sleep. What did not lock it in
    /// time leaves the marker for the wake; a helper that was ended or could
    /// not start has it left for it.
    fn lock_for_sleep(&self) {
        if self.ctx.run(&["nova-system-sleep-lock"]).is_none() {
            let marked = self
                .ctx
                .runtime_dir()
                .and_then(|dir| std::fs::write(dir.join(UNSECURED), ""));
            if let Err(e) = marked {
                say!(DUTY, "could not leave word for the wake: {e}");
            }
        }
    }

    fn find_session(&mut self) {
        let path = own_session(self.bus, self.ctx).inspect_err(|e| say!(DUTY, "{e}"));
        self.session = path.ok().map(|path| {
            let watch = self.signal(LOGIND, Some(&path), PROPERTIES, "PropertiesChanged", |_| {
                Some(Event::Session)
            });
            (path, watch.ok())
        });
        self.look_at_session();
    }

    fn look_at_session(&mut self) {
        let active = self.session.as_ref().and_then(|(path, _)| {
            let active = self.bus.get_property(LOGIND, path, SESSION, "Active");
            active.ok()?.as_bool()
        });
        self.active = active == Some(true);
        self.settle();
    }

    /// The lid and the button held while the session is the active one.
    fn settle(&mut self) {
        if !self.active {
            self.button = None;
        } else if self.button.is_none() {
            self.button = self.inhibit("handle-power-key", "Nova's own power button", "block");
        }
        if !self.active || self.lid.is_none() {
            self.switch = None;
        } else if self.switch.is_none() {
            self.switch = self.inhibit("handle-lid-switch", "Nova's own lid", "block");
        }
    }

    /// Asks UPower of the lid, starting it if it must; <there>: it has not gone.
    fn look_at_power(&mut self, there: bool) {
        let said = there.then(|| {
            let asked = [Value::str(UPOWER)];
            let limit = Some(Duration::from_secs(3));
            self.bus
                .call_timeout(UPOWER, UPOWER_PATH, PROPERTIES, "GetAll", &asked, limit)
        });
        let said = said.and_then(Result::ok).unwrap_or_default();
        let is = |name: &str| {
            let value = said.first().and_then(|all| all.get(name));
            value.and_then(Value::as_bool) == Some(true)
        };
        let now = is("LidIsPresent").then(|| Lid {
            shut: is("LidIsClosed"),
            on_battery: is("OnBattery"),
        });
        let before = std::mem::replace(&mut self.lid, now);
        self.settle();
        match (before, now) {
            (Some(was), Some(is)) if was.shut && !is.shut => self.lid_moved("opened"),
            (Some(was), Some(is)) if is.shut && !was.shut => self.lid_moved("shut"),
            // Unplugged with the lid shut, it runs on no longer.
            (Some(was), Some(is)) if is.shut && is.on_battery && !was.on_battery => {
                self.lid_moved("check")
            }
            // Shut before this looked.
            (None, Some(is)) if is.shut => self.look_again(WOKEN_SHUT),
            _ => {}
        }
    }

    fn lid_moved(&mut self, how: &str) {
        self.again = None;
        if self.active {
            self.ctx.spawn(&["nova-system-lid", how], false);
        }
    }

    /// Looks at a lid that is still shut in a while, unless it will already.
    fn look_again(&mut self, after: Duration) {
        if self.again.is_none() && self.lid.is_some_and(|lid| lid.shut) {
            self.again = Some(Instant::now() + after);
        }
    }

    /// Woken from a sleep the lock was late for: the screens stay off until
    /// it is up.
    fn relock(&self) {
        if self.ctx.runtime.join(UNSECURED).exists() {
            self.ctx
                .spawn(&["nova-system-sleep-lock", "--resumed"], true);
        }
    }

    fn handle(&mut self, event: Event) {
        match event {
            Event::Logind => {
                self.meet_logind();
                new_logind(self.ctx);
            }
            Event::Session => self.look_at_session(),
            Event::Held => self.look_again(LET_GO),
            Event::Power(there) => self.look_at_power(there),
            Event::Lock(path) => {
                if self.session.is_none() {
                    self.find_session();
                }
                if self.session.as_ref().is_some_and(|(own, _)| *own == path) {
                    say!(DUTY, "logind asked for the lock");
                    self.ctx.spawn(&["nova-system-lock"], true);
                    // And again until it is up: the shell may be starting.
                    self.ctx.spawn(&["nova-system-sleep-lock", "30"], true);
                }
            }
            Event::Sleep(true) => {
                self.lock_for_sleep();
                self.sleep = None;
                self.again = None;
            }
            Event::Sleep(false) => {
                self.relock();
                clock::moved(self.ctx, "woke");
                self.sleep = self.inhibit("sleep", "Locking the screen first", "delay");
                self.look_again(WOKEN_SHUT);
            }
        }
    }

    /// Queues what <event> makes of each of these signals.
    fn signal(
        &self,
        sender: &str,
        path: Option<&str>,
        interface: &str,
        member: &str,
        event: impl Fn(&Message) -> Option<Event> + 'static,
    ) -> Result<Slot, String> {
        let queue = self.events.clone();
        let heard = move |m: &Message| queue.borrow_mut().extend(event(m));
        self.bus
            .match_signal(Some(sender), path, Some(interface), Some(member), heard)
            .map_err(|e| e.to_string())
    }
}

/// Tells the shell a logind came: a line that is new each time.
fn new_logind(ctx: &Context) {
    static STAMPS: AtomicU64 = AtomicU64::new(0);
    let count = STAMPS.fetch_add(1, Ordering::Relaxed);
    let line = format!("{} {count}\n", clock::seconds());
    let written = ctx
        .runtime_dir()
        .and_then(|dir| write_atomically(&dir.join(NEW_LOGIND), &line));
    if let Err(e) = written {
        say!(DUTY, "could not tell the shell of a new logind: {e}");
    }
}

/// logind's path for the session this runs for: the one Hyprland was started
/// in, which its start hands to the user manager, or else logind's "auto".
pub fn own_session(logind: &Bus, ctx: &Context) -> Result<String, String> {
    let name = match ctx.login.as_str() {
        "" => "auto",
        login => login,
    };
    let unknown = |why: &str| format!("logind knows no session \"{name}\": {why}");
    let asked = [Value::str(name)];
    let answer = logind
        .call(LOGIND, PATH, MANAGER, "GetSession", &asked)
        .map_err(|e| unknown(&e.to_string()))?;
    let path = answer.first().and_then(Value::as_str);
    path.map(str::to_owned).ok_or_else(|| unknown("no path"))
}

/// Whether a PropertiesChanged names <property> among what changed.
pub fn names(message: &Message, property: &str) -> bool {
    let args = message.args().unwrap_or_default();
    let changed = args.get(1).is_some_and(|c| c.get(property).is_some());
    let invalidated = args.get(2).and_then(Value::as_list).unwrap_or_default();
    changed || invalidated.iter().any(|v| v.as_str() == Some(property))
}

/// Watches logind and UPower on <bus> until the bus goes.
pub fn serve(bus: &Bus, ctx: &Context) -> Result<(), String> {
    let mut watch = Watch {
        bus,
        ctx,
        events: Queue::default(),
        session: None,
        active: false,
        lid: None,
        sleep: None,
        button: None,
        switch: None,
        again: None,
    };
    watch.relock();
    let _sleep = watch.signal(LOGIND, Some(PATH), MANAGER, "PrepareForSleep", |m| {
        let going = m.args().ok()?.first()?.as_bool()?;
        Some(Event::Sleep(going))
    })?;
    // Every session's Lock: which one is this one's is asked of each logind.
    let _lock = watch.signal(LOGIND, None, SESSION, "Lock", |m| {
        Some(Event::Lock(m.path()?.to_owned()))
    })?;
    let _held = watch.signal(LOGIND, Some(PATH), PROPERTIES, "PropertiesChanged", |m| {
        names(m, "BlockInhibited").then_some(Event::Held)
    })?;
    let _power = watch.signal(
        UPOWER,
        Some(UPOWER_PATH),
        PROPERTIES,
        "PropertiesChanged",
        |_| Some(Event::Power(true)),
    )?;
    // Each name is asked for once its signals are watched, so that nothing
    // it says is missed.
    let queue = watch.events.clone();
    let (_logind, now) = bus
        .watch_name(LOGIND, move |owner| {
            queue.borrow_mut().extend(owner.map(|_| Event::Logind));
        })
        .map_err(|e| e.to_string())?;
    if now.is_some() {
        watch.meet_logind();
    }
    let queue = watch.events.clone();
    let _upower = bus
        .watch_name(UPOWER, move |owner| {
            let event = Event::Power(owner.is_some());
            queue.borrow_mut().push_back(event);
        })
        .map_err(|e| e.to_string())?;
    watch.look_at_power(true);
    loop {
        let next = watch.events.borrow_mut().pop_front();
        if let Some(event) = next {
            watch.handle(event);
            continue;
        }
        if watch.again.is_some_and(|at| at <= Instant::now()) {
            watch.lid_moved("check");
        }
        let left = watch
            .again
            .map(|at| at.saturating_duration_since(Instant::now()));
        let mut fds = [bus.poll_fd()];
        poll(&mut fds, sooner(bus.timeout(), left)).map_err(|e| format!("could not wait: {e}"))?;
        bus.dispatch()
            .map_err(|e| format!("the system bus went, and with it the lock before sleep: {e}"))?;
    }
}

pub fn run(ctx: &Context) -> Result<(), String> {
    let bus = ctx.system_bus().map_err(|e| e.to_string())?;
    serve(&bus, ctx)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::testing::{calls, context, duty, stub, wait_until, Service};
    use nova_sd::poll::{PollFd, POLLOUT};
    use nova_sd::testing::{scratch, PrivateBus};
    use nova_sd::{Handler, Interface};
    use std::any::Any;
    use std::os::fd::{AsRawFd, FromRawFd};
    use std::path::Path;
    use std::sync::Mutex;
    use std::thread;

    extern "C" {
        fn pipe2(fds: *mut i32, flags: i32) -> i32;
    }

    /// This user's display session, logind's "auto", and another, "c1".
    const OWN: &str = "/org/freedesktop/login1/session/_32";
    const OTHER: &str = "/org/freedesktop/login1/session/c1";

    /// The computer behind the stand-ins for logind and UPower.
    #[derive(Default)]
    struct Machine {
        /// Each lock handed out: what on, and the write end of its pipe,
        /// broken once the lock is let go.
        locks: Vec<(String, OwnedFd)>,
        /// How many GetSession calls fail first, as they do while logind has
        /// not taken the session in yet.
        refusals: usize,
        inactive: bool,
        /// About to sleep already as the daemon comes: no lock is given.
        going: bool,
        /// Shut, and on battery.
        lid: Option<(bool, bool)>,
    }

    type Shared = Arc<Mutex<Machine>>;

    struct Stand(Shared);

    impl Handler for Stand {
        fn call(&mut self, call: &Message, args: Vec<Value>) -> nova_sd::Result<Vec<Value>> {
            let mut machine = self.0.lock().unwrap();
            if call.member() == Some("Inhibit") {
                if machine.going && args[0].as_str() == Some("sleep") {
                    let name = "org.freedesktop.login1.OperationInProgress";
                    return Err(nova_sd::Error::bus(name, "already running"));
                }
                let mut fds = [0; 2];
                // SAFETY: a valid array of two.
                assert_eq!(unsafe { pipe2(fds.as_mut_ptr(), 0o2000000) }, 0);
                // SAFETY: both just made, and ours.
                let [read, write] = fds.map(|fd| unsafe { OwnedFd::from_raw_fd(fd) });
                let what = args[0].as_str().unwrap().to_owned();
                let mode = if what == "sleep" { "delay" } else { "block" };
                assert_eq!(args[3].as_str(), Some(mode));
                machine.locks.push((what, write));
                return Ok(vec![Value::Fd(Arc::new(read))]);
            }
            let path = match args.first().and_then(Value::as_str) {
                _ if machine.refusals > 0 => None,
                Some("auto") => Some(OWN),
                Some("c1") => Some(OTHER),
                _ => None,
            };
            machine.refusals = machine.refusals.saturating_sub(1);
            let none = || nova_sd::Error::bus("org.freedesktop.login1.NoSuchSession", "none");
            path.map(|p| vec![Value::path(p)]).ok_or_else(none)
        }

        fn get(&mut self, _interface: &str, property: &str) -> Option<Value> {
            let machine = self.0.lock().unwrap();
            let value = match property {
                "Active" => !machine.inactive,
                "PreparingForSleep" => machine.going,
                "LidIsPresent" => machine.lid.is_some(),
                "LidIsClosed" => machine.lid?.0,
                _ => machine.lid?.1,
            };
            Some(Value::Bool(value))
        }
    }

    fn logind(address: &str, machine: &Shared) -> Service {
        let machine = machine.clone();
        Service::start(address, move |bus| {
            let manager = Interface::new(MANAGER)
                .method("Inhibit", "ssss", "h")
                .method("GetSession", "s", "o")
                .signal("PrepareForSleep", "b")
                .property("PreparingForSleep", "b");
            let session = Interface::new(SESSION)
                .signal("Lock", "")
                .signal("Unlock", "")
                .property("Active", "b");
            let objects = [
                (PATH, manager),
                (OWN, session.clone()),
                (OTHER, session.clone()),
            ]
            .map(|(path, is)| bus.export(path, vec![is], Stand(machine.clone())).unwrap());
            assert!(bus.request_name(LOGIND, 0).unwrap());
            Box::new(objects) as Box<dyn Any>
        })
    }

    fn upower(address: &str, machine: &Shared) -> Service {
        let machine = machine.clone();
        Service::start(address, move |bus| {
            let is = Interface::new(UPOWER)
                .property("LidIsPresent", "b")
                .property("LidIsClosed", "b")
                .property("OnBattery", "b");
            let object = bus.export(UPOWER_PATH, vec![is], Stand(machine)).unwrap();
            assert!(bus.request_name(UPOWER, 0).unwrap());
            Box::new(object) as Box<dyn Any>
        })
    }

    fn session_signal(logind: &Service, path: &'static str, member: &'static str) {
        logind.send(move |bus, _| bus.emit_signal(path, SESSION, member, &[]).unwrap());
    }

    fn sleep_signal(logind: &Service, going: bool) {
        logind.send(move |bus, _| {
            bus.emit_signal(PATH, MANAGER, "PrepareForSleep", &[Value::Bool(going)])
                .unwrap()
        });
    }

    fn changed(
        service: &Service,
        path: &'static str,
        interface: &'static str,
        property: &'static str,
    ) {
        service.send(move |bus, _| {
            // What it changed to is asked for, not read from here.
            let said = vec![(property, Value::Bool(true))];
            bus.emit_properties_changed(path, interface, said).unwrap()
        });
    }

    /// The locks on <what>: how many were handed out, and are held now.
    fn locks(machine: &Shared, what: &str) -> (usize, usize) {
        let machine = machine.lock().unwrap();
        let of: Vec<_> = machine.locks.iter().filter(|(w, _)| w == what).collect();
        let held = of.iter().filter(|(_, pipe)| {
            let mut fds = [PollFd::new(pipe.as_raw_fd(), POLLOUT)];
            poll(&mut fds, Some(Duration::ZERO)).unwrap();
            !fds[0].broken()
        });
        (of.len(), held.count())
    }

    /// A lock that takes a moment, and leaves the marker when <dir>/unsecured
    /// is there, as the real one does when it is late.
    fn lock_stub(dir: &Path) {
        stub(
            dir,
            "nova-system-sleep-lock",
            &format!(
                "marker='{0}/run/nova/sleep-unsecured'
if [[ ${{1:-}} == --resumed ]]; then rm -f \"$marker\"; exit 0; fi
for fd in /proc/$$/fd/*; do echo \"${{fd##*/}}=$(readlink $fd)\"; done >'{0}/fds'
sleep 0.2
if [[ -e '{0}/unsecured' ]]; then : >\"$marker\"; exit 1; fi",
                dir.display()
            ),
        );
    }

    #[test]
    fn a_sleep_locks_first_then_lets_go_and_holds_the_next_one_off_from_the_wake() {
        let Some(private) = PrivateBus::start() else {
            return;
        };
        let dir = scratch("sleep");
        let ctx = context(&dir);
        lock_stub(&dir);
        let machine = Shared::default();
        let logind = logind(&private.address, &machine);
        let _duty = duty(&private.address, &ctx, serve);
        wait_until("a lock", || locks(&machine, "sleep") == (1, 1));
        sleep_signal(&logind, true);
        wait_until("the screen", || {
            calls(&dir) == vec!["nova-system-sleep-lock"]
        });
        // Held while the lock comes up, and let go once it is.
        assert_eq!(locks(&machine, "sleep"), (1, 1));
        wait_until("it let go", || locks(&machine, "sleep") == (1, 0));
        assert!(!ctx.runtime.join(clock::STAMP).exists());
        sleep_signal(&logind, false);
        wait_until("a new lock", || locks(&machine, "sleep") == (2, 1));
        // The shell is told of the wake.
        let stamp = std::fs::read_to_string(ctx.runtime.join(clock::STAMP)).unwrap();
        assert!(stamp.starts_with("woke "), "{stamp}");
        // A lock that was up in time is not asked for again.
        assert_eq!(calls(&dir), vec!["nova-system-sleep-lock"]);
        // The helper had none of logind's locks open: it would have held the
        // sleep off for as long as it ran.
        let fds = std::fs::read_to_string(dir.join("fds")).unwrap();
        for (_, pipe) in &machine.lock().unwrap().locks {
            let pipe = format!("/proc/self/fd/{}", pipe.as_raw_fd());
            let pipe = std::fs::read_link(pipe).unwrap();
            assert!(!fds.contains(&*pipe.to_string_lossy()), "{fds}");
        }
    }

    #[test]
    fn a_sleep_the_lock_was_late_for_asks_for_it_again_on_the_wake_or_at_the_next_start() {
        let Some(private) = PrivateBus::start() else {
            return;
        };
        let dir = scratch("sleep");
        let ctx = context(&dir);
        lock_stub(&dir);
        std::fs::write(dir.join("unsecured"), "").unwrap();
        let marker = ctx.runtime.join("sleep-unsecured");
        std::fs::write(&marker, "").unwrap();
        let machine = Shared::default();
        let logind = logind(&private.address, &machine);
        let _duty = duty(&private.address, &ctx, serve);
        wait_until("the lock at the start", || !marker.exists());
        wait_until("a lock", || locks(&machine, "sleep") == (1, 1));
        sleep_signal(&logind, true);
        wait_until("it let go", || locks(&machine, "sleep") == (1, 0));
        assert!(marker.exists());
        sleep_signal(&logind, false);
        wait_until("the lock after the wake", || !marker.exists());
    }

    #[test]
    fn a_daemon_that_comes_as_the_computer_goes_to_sleep_locks_it_all_the_same() {
        let Some(private) = PrivateBus::start() else {
            return;
        };
        let dir = scratch("sleep");
        let ctx = context(&dir);
        lock_stub(&dir);
        let machine = Shared::default();
        machine.lock().unwrap().going = true;
        let logind = logind(&private.address, &machine);
        let _duty = duty(&private.address, &ctx, serve);
        wait_until("the screen", || {
            calls(&dir) == vec!["nova-system-sleep-lock"]
        });
        // Too late for that sleep's own lock, in time for the next.
        machine.lock().unwrap().going = false;
        sleep_signal(&logind, false);
        wait_until("a lock", || locks(&machine, "sleep") == (1, 1));
    }

    #[test]
    fn a_lock_helper_that_is_ended_has_the_wake_lock_the_screen() {
        let Some(private) = PrivateBus::start() else {
            return;
        };
        let dir = scratch("sleep");
        let ctx = context(&dir);
        stub(
            &dir,
            "nova-system-sleep-lock",
            "[[ ${1:-} == --resumed ]] || kill -KILL $$",
        );
        let machine = Shared::default();
        let logind = logind(&private.address, &machine);
        let _duty = duty(&private.address, &ctx, serve);
        wait_until("a lock", || locks(&machine, "sleep") == (1, 1));
        sleep_signal(&logind, true);
        wait_until("it let go", || locks(&machine, "sleep") == (1, 0));
        sleep_signal(&logind, false);
        wait_until("the lock after the wake", || {
            calls(&dir).ends_with(&["nova-system-sleep-lock --resumed".into()])
        });
    }

    #[test]
    fn logind_s_lock_for_this_session_locks_it_and_its_unlock_opens_nothing() {
        // The session is logind's "auto", or the one the start handed on.
        for (login, own, other) in [("", OWN, OTHER), ("c1", OTHER, OWN)] {
            let Some(private) = PrivateBus::start() else {
                return;
            };
            let dir = scratch("sleep");
            let mut ctx = context(&dir);
            ctx.login = login.into();
            stub(&dir, "nova-system-lock", "exit 0");
            stub(&dir, "nova-system-sleep-lock", "exit 0");
            // Not known at the first asking: asked again at a Lock.
            let machine = Shared::default();
            machine.lock().unwrap().refusals = 1;
            let logind = logind(&private.address, &machine);
            let _duty = duty(&private.address, &ctx, serve);
            wait_until("a lock", || locks(&machine, "sleep") == (1, 1));
            session_signal(&logind, other, "Lock");
            session_signal(&logind, own, "Unlock");
            session_signal(&logind, own, "Lock");
            let asked = || {
                let mut asked = calls(&dir);
                asked.sort();
                asked == ["nova-system-lock", "nova-system-sleep-lock 30"]
            };
            wait_until("the screen", asked);
            thread::sleep(Duration::from_millis(200));
            assert!(asked(), "{:?}", calls(&dir));
        }
    }

    #[test]
    fn a_logind_that_comes_late_or_again_is_asked_for_locks_and_a_bus_that_goes_ends_the_duty() {
        let Some(private) = PrivateBus::start() else {
            return;
        };
        let dir = scratch("sleep");
        let ctx = context(&dir);
        let duty = duty(&private.address, &ctx, serve);
        thread::sleep(Duration::from_millis(100));
        let machine = Shared::default();
        let first = logind(&private.address, &machine);
        wait_until("the button", || {
            locks(&machine, "handle-power-key") == (1, 1)
        });
        // The shell is told, to say the lock's hint again.
        wait_until("the shell told", || ctx.runtime.join(NEW_LOGIND).exists());
        drop(first);
        let probe = Bus::connect(&private.address).unwrap();
        wait_until("the old name let go", || {
            probe.name_owner(LOGIND).is_ok_and(|owner| owner.is_none())
        });
        let _second = logind(&private.address, &machine);
        wait_until("the new one's lock", || locks(&machine, "sleep") == (2, 1));
        wait_until("and button", || {
            locks(&machine, "handle-power-key") == (2, 1)
        });
        // Ended, as it is by a crash, it holds nothing.
        drop(private);
        let ended = duty.join().unwrap().unwrap_err();
        assert!(ended.contains("the system bus went"), "{ended}");
        assert_eq!(locks(&machine, "sleep"), (2, 0));
        assert_eq!(locks(&machine, "handle-power-key"), (2, 0));
    }

    #[test]
    fn the_lid_and_the_button_are_held_only_while_this_session_is_the_active_one() {
        let Some(private) = PrivateBus::start() else {
            return;
        };
        let dir = scratch("sleep");
        let ctx = context(&dir);
        let machine = Shared::default();
        machine.lock().unwrap().lid = Some((false, false));
        let logind = logind(&private.address, &machine);
        let power = upower(&private.address, &machine);
        let _duty = duty(&private.address, &ctx, serve);
        let held = |button: (usize, usize), lid: (usize, usize)| {
            let now = || {
                let button = locks(&machine, "handle-power-key");
                (button, locks(&machine, "handle-lid-switch"))
            };
            wait_until(&format!("{button:?} {lid:?}"), || now() == (button, lid));
        };
        held((1, 1), (1, 1));
        // Another session in front: logind has both back.
        machine.lock().unwrap().inactive = true;
        changed(&logind, OWN, SESSION, "Active");
        held((1, 0), (1, 0));
        machine.lock().unwrap().inactive = false;
        changed(&logind, OWN, SESSION, "Active");
        held((2, 1), (2, 1));
        // The sleep's lock stays through it all.
        assert_eq!(locks(&machine, "sleep"), (1, 1));
        // With nobody to tell of the lid, it is logind's.
        drop(power);
        held((2, 1), (2, 0));
        // A computer without a lid holds none.
        machine.lock().unwrap().lid = None;
        let _power = upower(&private.address, &machine);
        thread::sleep(Duration::from_millis(200));
        held((2, 1), (2, 0));
    }

    #[test]
    fn a_lid_that_moves_is_acted_on_while_the_session_is_the_active_one() {
        let Some(private) = PrivateBus::start() else {
            return;
        };
        let dir = scratch("sleep");
        let ctx = context(&dir);
        stub(&dir, "nova-system-lid", "exit 0");
        let machine = Shared::default();
        machine.lock().unwrap().lid = Some((false, false));
        let logind = logind(&private.address, &machine);
        let power = upower(&private.address, &machine);
        let _duty = duty(&private.address, &ctx, serve);
        wait_until("the lid", || locks(&machine, "handle-lid-switch") == (1, 1));
        let mut said: Vec<&str> = Vec::new();
        let mut moves = |lid: (bool, bool), does: Option<&'static str>| {
            machine.lock().unwrap().lid = Some(lid);
            changed(&power, UPOWER_PATH, UPOWER, "LidIsClosed");
            said.extend(does);
            wait_until(&format!("{lid:?}: {does:?}"), || calls(&dir) == said);
        };
        moves((true, false), Some("nova-system-lid shut"));
        // Unplugged in the bag.
        moves((true, true), Some("nova-system-lid check"));
        moves((true, false), None);
        // A program let go of a lock in logind: the update is done.
        changed(&logind, PATH, MANAGER, "BlockInhibited");
        moves((true, false), Some("nova-system-lid check"));
        moves((false, false), Some("nova-system-lid opened"));
        // Open, neither of them is anything to act on.
        changed(&logind, PATH, MANAGER, "BlockInhibited");
        moves((false, true), None);
        thread::sleep(LET_GO + Duration::from_millis(200));
        moves((false, true), None);
        // Another session's lid is logind's.
        machine.lock().unwrap().inactive = true;
        changed(&logind, OWN, SESSION, "Active");
        wait_until("let go", || locks(&machine, "handle-lid-switch") == (1, 0));
        moves((true, true), None);
        thread::sleep(Duration::from_millis(200));
        moves((true, true), None);
    }
}
