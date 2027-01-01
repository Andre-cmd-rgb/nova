//! The sound comes back when what carries it crashed for good.
//!
//! PipeWire and WirePlumber start again after a crash, but systemd gives a
//! unit up that it started five times in ten seconds: a headset whose answers
//! make WirePlumber crash needs two seconds for that, and then there is no
//! sound until the next login, with the headset long gone. This hears from
//! the user's systemd that it gave one up, and starts it again: in 2 s, then
//! after a pause that grows to five minutes while it goes on crashing, and
//! from 2 s again once it ran for longer than that.

use std::cell::Cell;
use std::rc::Rc;
use std::time::{Duration, Instant};

use nova_sd::poll::{poll, sooner};
use nova_sd::{Bus, Value};

use crate::common::{Backoff, Context};
use crate::printing::{MANAGER, SYSTEMD, SYSTEMD_PATH};
use crate::say;
use crate::sleep::PROPERTIES;

pub const DUTY: &str = "sound-watch";

/// What carries the sound, with each one's object in systemd.
const UNITS: [(&str, &str); 3] = [
    (
        "pipewire.service",
        "/org/freedesktop/systemd1/unit/pipewire_2eservice",
    ),
    (
        "pipewire-pulse.service",
        "/org/freedesktop/systemd1/unit/pipewire_2dpulse_2eservice",
    ),
    (
        "wireplumber.service",
        "/org/freedesktop/systemd1/unit/wireplumber_2eservice",
    ),
];
const UNIT: &str = "org.freedesktop.systemd1.Unit";

/// The units systemd gave up. One that crashed and waits for its next start
/// is "activating", one that was stopped "inactive".
fn given_up(bus: &Bus) -> Vec<&'static str> {
    let failed = |path: &str| {
        let state = bus.get_property(SYSTEMD, path, UNIT, "ActiveState");
        state.is_ok_and(|state| state.as_str() == Some("failed"))
    };
    let units = UNITS.iter().filter(|(_, path)| failed(path));
    units.map(|(unit, _)| *unit).collect()
}

/// Starts <unit> with its crashes forgotten, so that systemd counts anew.
fn start(bus: &Bus, unit: &str) {
    let ask = |member: &str, args: &[Value]| bus.call(SYSTEMD, SYSTEMD_PATH, MANAGER, member, args);
    let started = ask("ResetFailedUnit", &[Value::str(unit)])
        .and_then(|_| ask("StartUnit", &[Value::str(unit), Value::str("replace")]));
    match started {
        Ok(_) => say!(DUTY, "{unit} had crashed for good, and is started again"),
        Err(e) => say!(DUTY, "{unit} crashed for good, and does not start: {e}"),
    }
}

/// Watches the units until the bus goes; the pauses go from <first> to <longest>.
fn serve(bus: &Bus, first: Duration, longest: Duration) -> Result<(), String> {
    // One may have been given up before the watch began.
    let changed = Rc::new(Cell::new(true));
    let mut _matches = Vec::new();
    for (_, path) in UNITS {
        let changed = changed.clone();
        let heard = bus.match_signal(
            Some(SYSTEMD),
            Some(path),
            Some(PROPERTIES),
            Some("PropertiesChanged"),
            move |_| changed.set(true),
        );
        _matches.push(heard.map_err(|e| e.to_string())?);
    }
    // systemd sends its units' changes to the ones that subscribed.
    bus.call_no_reply(SYSTEMD, SYSTEMD_PATH, MANAGER, "Subscribe", &[])
        .map_err(|e| format!("could not subscribe to systemd's units: {e}"))?;

    let mut pauses = Backoff::new(first, longest);
    let mut due: Option<Instant> = None;
    let mut started: Option<Instant> = None;
    loop {
        let now = Instant::now();
        if due.is_some_and(|at| at <= now) {
            due = None;
            for unit in given_up(bus) {
                start(bus, unit);
                started = Some(now);
            }
        }
        if changed.take() && due.is_none() && !given_up(bus).is_empty() {
            if started.is_some_and(|at| now.duration_since(at) > longest) {
                pauses = Backoff::new(first, longest);
            }
            due = Some(now + pauses.pause());
        }
        let until = due.map(|at| at.saturating_duration_since(Instant::now()));
        poll(&mut [bus.poll_fd()], sooner(bus.timeout(), until))
            .map_err(|e| format!("could not wait: {e}"))?;
        bus.dispatch().map_err(|e| format!("the bus went: {e}"))?;
    }
}

pub fn run(_ctx: &Context) -> Result<(), String> {
    let bus = Bus::user().map_err(|e| e.to_string())?;
    serve(&bus, Duration::from_secs(2), Duration::from_secs(300))
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::testing::{wait_until, Service};
    use nova_sd::testing::PrivateBus;
    use nova_sd::{Handler, Interface, Message};
    use std::any::Any;
    use std::sync::{Arc, Mutex};
    use std::thread;

    /// The user's systemd, with WirePlumber in the state it holds, and what
    /// was asked of it.
    #[derive(Clone)]
    struct Systemd {
        state: Arc<Mutex<&'static str>>,
        asked: Arc<Mutex<Vec<String>>>,
    }

    impl Handler for Systemd {
        fn call(&mut self, call: &Message, args: Vec<Value>) -> nova_sd::Result<Vec<Value>> {
            let unit = args.first().and_then(Value::as_str).unwrap_or_default();
            let said = format!("{} {unit}", call.member().unwrap_or_default());
            self.asked.lock().unwrap().push(said);
            Ok(match call.member() {
                Some("StartUnit") => vec![Value::path("/org/freedesktop/systemd1/job/1")],
                _ => vec![],
            })
        }

        fn get(&mut self, _: &str, _: &str) -> Option<Value> {
            Some(Value::str(*self.state.lock().unwrap()))
        }
    }

    #[test]
    fn a_unit_systemd_gave_up_is_started_again_and_one_that_was_stopped_is_not() {
        let Some(session) = PrivateBus::start() else {
            return;
        };
        let systemd = Systemd {
            state: Arc::new(Mutex::new("inactive")),
            asked: Arc::default(),
        };
        let (_, path) = UNITS[2];
        let exported = systemd.clone();
        let service = Service::start(&session.address, move |bus| {
            let manager = Interface::new(MANAGER)
                .method("Subscribe", "", "")
                .method("ResetFailedUnit", "s", "")
                .method("StartUnit", "ss", "o");
            let unit = Interface::new(UNIT).property("ActiveState", "s");
            let slots = (
                bus.export(SYSTEMD_PATH, vec![manager], exported.clone())
                    .unwrap(),
                bus.export(path, vec![unit], exported).unwrap(),
            );
            assert!(bus.request_name(SYSTEMD, 0).unwrap());
            Box::new(slots) as Box<dyn Any>
        });
        let address = session.address.clone();
        thread::spawn(move || {
            let bus = Bus::connect(&address).unwrap();
            serve(&bus, Duration::from_millis(50), Duration::from_secs(300))
        });
        let asked = || systemd.asked.lock().unwrap().clone();
        let goes = |state: &'static str| {
            *systemd.state.lock().unwrap() = state;
            service.send(move |bus, _| {
                let said = vec![("ActiveState", Value::str(state))];
                bus.emit_properties_changed(path, UNIT, said).unwrap()
            });
        };
        wait_until("the watch", || asked() == ["Subscribe "]);
        // Stopped, and crashed but about to start by itself: left alone.
        for state in ["inactive", "activating", "active"] {
            goes(state);
        }
        thread::sleep(Duration::from_millis(300));
        assert_eq!(asked().len(), 1);

        let again = [
            "ResetFailedUnit wireplumber.service",
            "StartUnit wireplumber.service",
        ];
        goes("failed");
        wait_until("the start", || asked()[1..] == again);
        goes("active");
        goes("failed");
        wait_until("the second", || asked()[3..] == again);
    }
}
