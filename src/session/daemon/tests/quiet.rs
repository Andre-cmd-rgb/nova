//! At rest the daemon does nothing at all: with a session, a system bus and a
//! Hyprland to listen to, not one of its threads wakes up by itself.

use std::collections::BTreeMap;
use std::fs;
use std::io::{Read, Write};
use std::os::fd::OwnedFd;
use std::os::unix::net::UnixListener;
use std::path::Path;
use std::process::{Child, Command, Stdio};
use std::sync::Arc;
use std::thread;
use std::time::Duration;

use nova_sd::testing::{runnable, scratch, PrivateBus};
use nova_sd::{Bus, Handler, Interface, Message, Value};

/// logind and UPower, as far as the daemon asks of them: a session that is
/// the active one, on a laptop with its lid open.
struct Computer;

impl Handler for Computer {
    fn call(&mut self, call: &Message, _args: Vec<Value>) -> nova_sd::Result<Vec<Value>> {
        Ok(vec![match call.member() {
            Some("Inhibit") => {
                let lock: OwnedFd = fs::File::open("/dev/null").unwrap().into();
                Value::Fd(Arc::new(lock))
            }
            _ => Value::path("/org/freedesktop/login1/session/_31"),
        }])
    }

    fn get(&mut self, _interface: &str, property: &str) -> Option<Value> {
        let yes = matches!(property, "Active" | "LidIsPresent");
        Some(Value::Bool(yes))
    }
}

fn computer(address: &str) {
    let bus = Bus::connect(address).unwrap();
    let manager = Interface::new("org.freedesktop.login1.Manager")
        .method("Inhibit", "ssss", "h")
        .method("GetSession", "s", "o");
    let session = Interface::new("org.freedesktop.login1.Session").property("Active", "b");
    let power = Interface::new("org.freedesktop.UPower")
        .property("LidIsPresent", "b")
        .property("LidIsClosed", "b")
        .property("OnBattery", "b");
    let _objects = [
        ("/org/freedesktop/login1", manager),
        ("/org/freedesktop/login1/session/_31", session),
        ("/org/freedesktop/UPower", power),
    ]
    .map(|(path, is)| bus.export(path, vec![is], Computer).unwrap());
    for name in ["org.freedesktop.login1", "org.freedesktop.UPower"] {
        assert!(bus.request_name(name, 0).unwrap());
    }
    while bus.wait(None).and_then(|()| bus.dispatch()).is_ok() {}
}

/// Hyprland's events, none, and its answers, no window.
fn hyprland(dir: &Path) {
    fs::create_dir_all(dir).unwrap();
    let events = UnixListener::bind(dir.join(".socket2.sock")).unwrap();
    let requests = UnixListener::bind(dir.join(".socket.sock")).unwrap();
    thread::spawn(move || {
        let mut open = Vec::new();
        for listener in events.incoming() {
            open.push(listener);
        }
    });
    thread::spawn(move || {
        for mut asked in requests.incoming().flatten() {
            let _ = asked.read(&mut [0; 64]);
            let _ = asked.write_all(b"[]");
        }
    });
}

/// How often each thread of <pid> went to sleep and was woken, by its number
/// and name.
fn wakes(pid: u32) -> BTreeMap<String, u64> {
    let tasks = fs::read_dir(format!("/proc/{pid}/task")).expect("the daemon runs");
    tasks
        .flatten()
        .filter_map(|task| {
            let status = fs::read_to_string(task.path().join("status")).ok()?;
            let of = |key: &str| {
                let line = status.lines().find_map(|l| l.strip_prefix(key))?;
                Some(line.trim().to_owned())
            };
            let who = format!("{} {}", of("Pid:")?, of("Name:")?);
            Some((who, of("voluntary_ctxt_switches:")?.parse().ok()?))
        })
        .collect()
}

struct Daemon(Child);

impl Drop for Daemon {
    fn drop(&mut self) {
        let _ = self.0.kill();
        let _ = self.0.wait();
    }
}

#[test]
fn at_rest_no_thread_of_the_daemon_wakes_up() {
    let (Some(session), Some(system)) = (PrivateBus::start(), PrivateBus::start()) else {
        return;
    };
    let address = system.address.clone();
    thread::spawn(move || computer(&address));
    let dir = scratch("quiet");
    hyprland(&dir.join("run/hypr/test"));
    fs::create_dir_all(dir.join("bin")).unwrap();
    for (name, body) in [
        ("nova-hyprland-monitor-clamshell", "exit 0"),
        ("nova-hyprland-x11-scale", "exit 0"),
        ("nova-hyprland-monitor-modeless", "exit 1"),
        ("nova-system-lid", "exit 0"),
    ] {
        let text = format!("#!/bin/sh\n{body}\n");
        runnable(&dir.join("bin").join(name), &text);
    }
    let daemon = Command::new(env!("CARGO_BIN_EXE_nova-sessiond"))
        .env_clear()
        .env("PATH", dir.join("bin"))
        .env("HOME", dir.join("home"))
        .env("XDG_RUNTIME_DIR", dir.join("run"))
        .env("HYPRLAND_INSTANCE_SIGNATURE", "test")
        .env("DBUS_SESSION_BUS_ADDRESS", &session.address)
        .env("DBUS_SYSTEM_BUS_ADDRESS", &system.address)
        .stdin(Stdio::null())
        .spawn()
        .unwrap();
    let daemon = Daemon(daemon);
    // Its start, and the looks at the displays after it.
    thread::sleep(Duration::from_secs(10));
    let before = wakes(daemon.0.id());
    // Nobody reads its memory, and no core dump has it: passwords pass
    // through there. What the kernel then keeps from others is its environment too.
    assert!(fs::read(format!("/proc/{}/environ", daemon.0.id())).is_err());
    // Every duty is there, asleep.
    assert!(before.len() >= 13, "{before:?}");
    thread::sleep(Duration::from_secs(8));
    assert_eq!(wakes(daemon.0.id()), before);
}
