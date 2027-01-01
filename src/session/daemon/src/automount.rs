//! Mounts removable drives as they are plugged in, through udisks2, while
//! somebody has unlocked the session.
//!
//! Mounting a drive has the kernel read whatever file system is on it, so a
//! drive plugged into a locked computer waits for an unlock. The lock screen
//! runs `nova-automount on` once somebody has unlocked and `off` while it is
//! locked; that writes and removes $XDG_RUNTIME_DIR/nova/automount, which
//! holds the session it was written in, so that one left by an earlier
//! session never counts.
//!
//! The first time it is on in a session, every removable drive there is is
//! mounted; after that only those that come, or came while it was off: a
//! drive unmounted on purpose stays so. That the first sweep is done is kept
//! in $XDG_RUNTIME_DIR/nova/automount-swept, for the daemon started again.
//!
//! Which drives: those udisks gives a desktop to mount on its own (HintAuto,
//! and not HintSystem), and not one marked to be left alone (HintIgnore). An
//! encrypted one is asked for its passphrase, on the shell's card. One that
//! came by itself is told, with a way in and one out; those that were there at
//! the login are not.

use std::cell::RefCell;
use std::collections::{BTreeMap, HashMap};
use std::fs;
use std::path::PathBuf;
use std::rc::Rc;
use std::sync::{Arc, Mutex};
use std::thread;
use std::time::Duration;

use nova_sd::json::quote;
use nova_sd::poll::{poll, PollFd, POLLIN};
use nova_sd::{Bus, Value};

use crate::common::{
    retry_busy, write_atomically, Context, FolderWatch, IN_CLOSE_WRITE, IN_CREATE, IN_DELETE,
    IN_MOVED_FROM, IN_MOVED_TO,
};
use crate::idle::one_line;
use crate::prompt::{Ask, Dialog, Field, Glyph, Hold, SHELL_STARTS};
use crate::say;

pub const DUTY: &str = "automount";
const UDISKS: &str = "org.freedesktop.UDisks2";
const ROOT: &str = "/org/freedesktop/UDisks2";
const OBJECT_MANAGER: &str = "org.freedesktop.DBus.ObjectManager";
pub const BLOCK: &str = "org.freedesktop.UDisks2.Block";
pub const FILESYSTEM: &str = "org.freedesktop.UDisks2.Filesystem";
pub const ENCRYPTED: &str = "org.freedesktop.UDisks2.Encrypted";
pub const PARTITION: &str = "org.freedesktop.UDisks2.Partition";
pub const DRIVE: &str = "org.freedesktop.UDisks2.Drive";
/// The drive's sign, as on the card that asks for a passphrase.
const GLYPH: &str = "\u{f02ca}";
/// The passphrases a card takes before it goes.
const TRIES: u32 = 3;
/// How long udisks may take to mount a drive or to open it.
const PATIENCE: Option<Duration> = Some(Duration::from_secs(120));

/// udisks's objects: by path, each interface's properties (a{sv}).
pub type Objects = BTreeMap<String, BTreeMap<String, Value>>;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Action {
    Mount,
    Unlock,
    Nothing,
}

fn props<'a>(objects: &'a Objects, path: &str, interface: &str) -> Option<&'a Value> {
    objects.get(path)?.get(interface)
}

fn prop<'a>(objects: &'a Objects, path: &str, interface: &str, name: &str) -> Option<&'a Value> {
    props(objects, path, interface)?.get(name)
}

fn flag(objects: &Objects, path: &str, name: &str) -> bool {
    prop(objects, path, BLOCK, name)
        .and_then(Value::as_bool)
        .unwrap_or(false)
}

/// Another object a property points at; "/" is none.
fn link(objects: &Objects, path: &str, interface: &str, name: &str) -> Option<String> {
    prop(objects, path, interface, name)
        .and_then(Value::as_str)
        .filter(|p| *p != "/")
        .map(str::to_owned)
}

/// Whether the block at <path> is one to mount by itself: neither it nor
/// what it is on is to be left alone, and the drive under it all is one
/// udisks gives a desktop to mount (an unlocked encrypted drive's hints are
/// device-mapper's, which say nothing about the drive, so its own are
/// looked through).
pub fn handled(objects: &Objects, path: &str) -> bool {
    let mut current = path.to_owned();
    // Partition, table, the device an encrypted one opened from: a few steps at most.
    for _ in 0..8 {
        if props(objects, &current, BLOCK).is_none() || flag(objects, &current, "HintIgnore") {
            return false;
        }
        if let Some(backing) = link(objects, &current, BLOCK, "CryptoBackingDevice") {
            current = backing;
            continue;
        }
        if flag(objects, &current, "HintSystem") || !flag(objects, &current, "HintAuto") {
            return false;
        }
        match link(objects, &current, PARTITION, "Table") {
            Some(table) => current = table,
            None => return true,
        }
    }
    false
}

/// What to do with the block at <path>.
pub fn decide(objects: &Objects, path: &str) -> Action {
    if !handled(objects, path) {
        return Action::Nothing;
    }
    if props(objects, path, FILESYSTEM).is_some() {
        let points = prop(objects, path, FILESYSTEM, "MountPoints").and_then(Value::as_list);
        return match points {
            Some([_, ..]) => Action::Nothing,
            _ => Action::Mount,
        };
    }
    let opened = link(objects, path, ENCRYPTED, "CleartextDevice").is_some();
    match props(objects, path, ENCRYPTED) {
        Some(_) if !opened => Action::Unlock,
        _ => Action::Nothing,
    }
}

/// The device's name, for the journal: /dev/sdb1.
fn device(objects: &Objects, path: &str) -> String {
    ["PreferredDevice", "Device"]
        .iter()
        .find_map(|name| prop(objects, path, BLOCK, name).and_then(Value::as_bytes))
        .map(|bytes| {
            String::from_utf8_lossy(bytes.split(|b| *b == 0).next().unwrap_or_default())
                .into_owned()
        })
        .filter(|d| !d.is_empty())
        .unwrap_or_else(|| path.rsplit('/').next().unwrap_or(path).to_owned())
}

/// What a person calls the drive: its label, else its make and model, else its
/// device. Each but the last is the drive's own word: one plain line of it.
pub fn label(objects: &Objects, path: &str) -> String {
    let shown = |value: &Value| {
        let text = one_line(value.as_str()?, 80);
        (!text.is_empty()).then_some(text)
    };
    if let Some(label) = prop(objects, path, BLOCK, "IdLabel").and_then(shown) {
        return label;
    }
    let drive = link(objects, path, BLOCK, "Drive").or_else(|| {
        link(objects, path, PARTITION, "Table").and_then(|t| link(objects, &t, BLOCK, "Drive"))
    });
    if let Some(drive) = drive {
        let words: Vec<String> = ["Vendor", "Model"]
            .iter()
            .filter_map(|n| prop(objects, &drive, DRIVE, n).and_then(shown))
            .collect();
        if !words.is_empty() {
            return words.join(" ");
        }
    }
    device(objects, path)
}

/// Every object udisks has, with its interfaces' properties.
pub fn managed_objects(bus: &Bus) -> Result<Objects, String> {
    let answer = bus
        .call(UDISKS, ROOT, OBJECT_MANAGER, "GetManagedObjects", &[])
        .map_err(|e| format!("udisks did not answer: {e}"))?;
    let mut objects = Objects::new();
    for (path, interfaces) in answer.first().and_then(Value::as_dict).unwrap_or_default() {
        let Some(path) = path.as_str() else { continue };
        let entry = objects.entry(path.to_owned()).or_default();
        for (name, properties) in interfaces.as_dict().unwrap_or_default() {
            if let Some(name) = name.as_str() {
                entry.insert(name.to_owned(), properties.clone());
            }
        }
    }
    Ok(objects)
}

fn no_interaction() -> Value {
    // Plugging a drive in never asks for an administrator's password.
    Value::options(vec![("auth.no_user_interaction", Value::Bool(true))])
}

/// Mounts the drive at <path>, and gives the folder it is in now.
fn mount(bus: &Bus, objects: &Objects, path: &str) -> Option<String> {
    let name = device(objects, path);
    let mounted = || {
        bus.call_timeout(
            UDISKS,
            path,
            FILESYSTEM,
            "Mount",
            &[no_interaction()],
            PATIENCE,
        )
    };
    // What an encrypted drive opens to can need a moment before it mounts.
    let done = mounted().or_else(|e| {
        if !matches!(e.name(), Some(name) if name.ends_with(".Failed")) {
            return Err(e);
        }
        thread::sleep(Duration::from_millis(1500));
        mounted()
    });
    match done {
        Ok(answer) => {
            say!(DUTY, "mounted {name}");
            return answer.first().and_then(Value::as_str).map(str::to_owned);
        }
        // Files was quicker.
        Err(e) if e.name().is_some_and(|n| n.ends_with(".AlreadyMounted")) => {}
        Err(e) => say!(DUTY, "could not mount {name}: {e}"),
    }
    None
}

/// The notifications of drives, by the drive's path: one goes with its drive.
/// Without an ID while it is being sent.
type Notices = Arc<Mutex<HashMap<String, Option<String>>>>;

/// Says that <label> came and is in <folder>, as nothing on the screen would,
/// on a thread of its own, so that the duty goes on meanwhile.
fn tell(ctx: &Context, notices: &Notices, path: &str, label: &str, folder: &str) {
    notices.lock().unwrap().insert(path.to_owned(), None);
    let at = quote(folder);
    let buttons = format!(
        r#"[{{"says":"Open","argv":["nova-launch-nautilus",{at}],"main":true}},{{"says":"Eject","argv":["nova-automount","eject",{at}]}}]"#
    );
    let headline = format!("“{label}” is plugged in");
    let mut command = ctx.command("nova-notification-send");
    command.args(["-p", "-u", "normal", "-g", GLYPH, "--"]);
    command.args([&headline, "Eject it before you pull it out."]);
    command.args(["--buttons", &buttons]);
    command.args(["--exec", "nova-launch-nautilus", folder]);
    let (ctx, notices, path) = (ctx.clone(), notices.clone(), path.to_owned());
    let started = thread::Builder::new()
        .name("automount-say".into())
        .stack_size(128 * 1024)
        .spawn(move || {
            let id = match retry_busy(|| command.output()) {
                Ok(said) => String::from_utf8_lossy(&said.stdout).trim().to_owned(),
                Err(e) => return say!(DUTY, "could not run nova-notification-send: {e}"),
            };
            match notices.lock().unwrap().get_mut(&path) {
                Some(known) => *known = Some(id),
                // Pulled out meanwhile.
                None => take_back(&ctx, &id),
            }
        });
    if let Err(e) = started {
        say!(DUTY, "could not tell of a drive: {e}");
    }
}

/// Closes a notification: what it offers is gone.
fn take_back(ctx: &Context, id: &str) {
    if id.is_empty() {
        return;
    }
    let server = "org.freedesktop.Notifications";
    let object = "/org/freedesktop/Notifications";
    let call = ["busctl", "--user", "call", server, object, server];
    ctx.spawn(&[&call[..], &["CloseNotification", "u", id]].concat(), true);
}

/// The cards up, by their drive's path: one goes as the lock comes, or the
/// drive goes.
type Cards = Arc<Mutex<HashMap<String, Arc<Hold>>>>;

fn call_off(cards: &Cards, path: &str) {
    if let Some(card) = cards.lock().unwrap().remove(path) {
        card.end();
    }
}

/// Opens an encrypted drive, asking for its passphrase, on a thread of its
/// own, so that the duty goes on meanwhile. What it opens to comes as a new
/// block, which is mounted as any other.
fn unlock(ctx: &Context, cards: &Cards, path: &str, label: String) {
    let card = Arc::new(Hold::default());
    {
        let mut all = cards.lock().unwrap();
        if all.contains_key(path) {
            return;
        }
        all.insert(path.to_owned(), card.clone());
    }
    let (ctx, cards, path) = (ctx.clone(), cards.clone(), path.to_owned());
    let started = thread::Builder::new()
        .name("automount-ask".into())
        .spawn(move || {
            if let Err(e) = ask(&ctx, &card, &path, &label) {
                say!(DUTY, "could not open {label}: {e}");
            }
            // Called off, the drive may have another card by now.
            let mine = |other: &Arc<Hold>| Arc::ptr_eq(other, &card);
            cards.lock().unwrap().retain(|_, other| !mine(other));
        });
    if let Err(e) = started {
        say!(DUTY, "could not ask for a passphrase: {e}");
    }
}

/// Asks for the passphrase of the drive at <path> on the shell's card, and
/// opens the drive with it. A wrong one shakes the card, and it asks again.
fn ask(ctx: &Context, card: &Hold, path: &str, label: &str) -> Result<(), String> {
    let mut question = Ask::new(Glyph::Drive, &format!("“{label}” is encrypted"));
    let passphrase = Field::secret("passphrase", "Enter passphrase");
    question.fields.push(passphrase);
    question.accept = "Unlock".into();
    let opened = Dialog::open_held(ctx, &question, card, SHELL_STARTS)
        .map_err(|e| format!("no card to ask on ({e}); Files asks as the drive is opened"))?;
    let Some(mut dialog) = opened else {
        return Ok(());
    };
    for _ in 0..TRIES {
        // Called off while the last answer was tried.
        if card.ended(Some(&dialog)) {
            return Ok(());
        }
        // As it is typed: a passphrase may begin or end in a space.
        let typed = dialog.answer().and_then(|mut v| v.remove("passphrase"));
        let Some(passphrase) = typed.filter(|p| !p.is_empty()) else {
            return Ok(());
        };
        let words = [Value::Str(passphrase), no_interaction()];
        let opened = ctx
            .system_bus()
            .and_then(|bus| bus.call_timeout(UDISKS, path, ENCRYPTED, "Unlock", &words, PATIENCE));
        match opened {
            Err(e) if e.name().is_some_and(|n| n.ends_with(".Error.Failed")) => {
                let _ = dialog.wrong(&format!("That passphrase did not open “{label}”."));
            }
            opened => {
                dialog.done();
                return opened.map(drop).map_err(|e| e.to_string());
            }
        }
    }
    dialog.done();
    Ok(())
}

/// What a change on the bus was.
#[derive(Debug)]
enum Change {
    Added(String, Vec<String>),
    Removed(String, Vec<String>),
}

struct Automount<'a> {
    ctx: &'a Context,
    bus: &'a Bus,
    on: bool,
    /// Drives that came while it was off, to look at once it is on.
    pending: Vec<String>,
    cards: Cards,
    notices: Notices,
}

impl Automount<'_> {
    fn switch(&self) -> PathBuf {
        self.ctx.runtime.join("automount")
    }

    fn swept_marker(&self) -> PathBuf {
        self.ctx.runtime.join("automount-swept")
    }

    /// Whether this session's lock screen has said on.
    fn switched_on(&self) -> bool {
        fs::read_to_string(self.switch()).is_ok_and(|s| s.trim() == self.ctx.session)
    }

    fn swept(&self) -> bool {
        fs::read_to_string(self.swept_marker()).is_ok_and(|s| s.trim() == self.ctx.session)
    }

    /// Mounts the drive at <path>, or asks for its passphrase. Gives its name
    /// and its folder if it is mounted by this.
    fn act(&self, objects: &Objects, path: &str) -> Option<(String, String)> {
        match decide(objects, path) {
            Action::Mount => {
                return mount(self.bus, objects, path).map(|folder| (label(objects, path), folder))
            }
            Action::Unlock => unlock(self.ctx, &self.cards, path, label(objects, path)),
            Action::Nothing => {}
        }
        None
    }

    /// The first time on in a session: every drive there is.
    fn sweep(&mut self) {
        let objects = match managed_objects(self.bus) {
            Ok(objects) => objects,
            Err(e) => return say!(DUTY, "{e}"),
        };
        for path in objects.keys() {
            self.act(&objects, path);
        }
        self.pending.clear();
        if let Err(e) = write_atomically(&self.swept_marker(), &format!("{}\n", self.ctx.session)) {
            say!(DUTY, "could not keep that the drives were mounted: {e}");
        }
    }

    fn look_at(&self, paths: &[String]) {
        if paths.is_empty() {
            return;
        }
        match managed_objects(self.bus) {
            Ok(objects) => {
                for path in paths {
                    if let Some((label, folder)) = self.act(&objects, path) {
                        tell(self.ctx, &self.notices, path, &label, &folder);
                    }
                }
            }
            Err(e) => say!(DUTY, "{e}"),
        }
    }

    fn turn(&mut self, on: bool) {
        if on == self.on {
            return;
        }
        self.on = on;
        if on {
            if self.swept() {
                let pending = std::mem::take(&mut self.pending);
                self.look_at(&pending);
            } else {
                self.sweep();
            }
        } else {
            // A passphrase asked for under the lock would be asked behind it:
            // the drive waits for the unlock, and is asked for then.
            let asked: Vec<String> = self.cards.lock().unwrap().keys().cloned().collect();
            for path in asked {
                call_off(&self.cards, &path);
                self.wait_for_unlock(path);
            }
        }
    }

    /// Keeps a drive for when it is on again.
    fn wait_for_unlock(&mut self, path: String) {
        if !self.pending.contains(&path) {
            self.pending.push(path);
        }
    }

    fn changed(&mut self, change: Change) {
        match change {
            Change::Added(path, interfaces) => {
                if !interfaces.iter().any(|i| i == FILESYSTEM || i == ENCRYPTED) {
                    return;
                }
                if self.on {
                    self.look_at(&[path]);
                } else {
                    self.wait_for_unlock(path);
                }
            }
            Change::Removed(path, interfaces) => {
                if interfaces
                    .iter()
                    .any(|i| i == BLOCK || i == FILESYSTEM || i == ENCRYPTED)
                {
                    self.pending.retain(|p| *p != path);
                    call_off(&self.cards, &path);
                    let notice = self.notices.lock().unwrap().remove(&path);
                    if let Some(Some(id)) = notice {
                        take_back(self.ctx, &id);
                    }
                }
            }
        }
    }
}

/// Mounts drives through udisks on <bus> until the bus goes.
pub fn serve(bus: &Bus, ctx: &Context) -> Result<(), String> {
    let runtime = ctx
        .runtime_dir()
        .map_err(|e| format!("no runtime folder: {e}"))?
        .to_owned();
    let changes = Rc::new(RefCell::new(Vec::new()));
    let heard = changes.clone();
    let _changes = bus
        .match_signal(
            Some(UDISKS),
            Some(ROOT),
            Some(OBJECT_MANAGER),
            None,
            move |m| {
                let args = m.args().unwrap_or_default();
                let [Value::Path(path), what, ..] = &args[..] else {
                    return;
                };
                let name = |v: &Value| v.as_str().unwrap_or_default().to_owned();
                let change = match (what.as_dict(), what.as_list()) {
                    (Some(added), _) => {
                        Change::Added(path.clone(), added.iter().map(|(k, _)| name(k)).collect())
                    }
                    (_, gone) => {
                        let gone = gone.unwrap_or_default().iter().map(name);
                        Change::Removed(path.clone(), gone.collect())
                    }
                };
                heard.borrow_mut().push(change);
            },
        )
        .map_err(|e| e.to_string())?;
    let switch = FolderWatch::new(
        &runtime,
        IN_CLOSE_WRITE | IN_MOVED_TO | IN_MOVED_FROM | IN_CREATE | IN_DELETE,
    )
    .map_err(|e| format!("cannot watch {}: {e}", runtime.display()))?;
    let mut automount = Automount {
        ctx,
        bus,
        on: false,
        pending: Vec::new(),
        cards: Cards::default(),
        notices: Notices::default(),
    };
    let on = automount.switched_on();
    automount.turn(on);
    let ended = loop {
        let mut fds = [bus.poll_fd(), PollFd::new(switch.fd(), POLLIN)];
        if let Err(e) = poll(&mut fds, bus.timeout()) {
            break format!("could not wait: {e}");
        }
        if fds[1].ready() && switch.names().iter().any(|n| n == "automount") {
            let on = automount.switched_on();
            automount.turn(on);
        }
        if let Err(e) = bus.dispatch() {
            break format!("the system bus went: {e}");
        }
        let waiting: Vec<Change> = changes.borrow_mut().drain(..).collect();
        for change in waiting {
            automount.changed(change);
        }
    };
    automount.turn(false);
    Err(ended)
}

pub fn run(ctx: &Context) -> Result<(), String> {
    // The switch names the session it is for; with no Hyprland instance to
    // name, no switch can be this session's, and nothing would ever mount.
    if ctx.session.is_empty() {
        say!(DUTY, "not in a Hyprland session: no drives mounted");
        return Ok(());
    }
    let bus = ctx.system_bus().map_err(|e| e.to_string())?;
    serve(&bus, ctx)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::prompt::fake::Card as Shell;
    use crate::testing::{calls, context, duty, stub, wait_until, Service};
    use nova_sd::testing::{scratch, PrivateBus};
    use nova_sd::{Interface, Message, Slot};
    use std::any::Any;
    use std::path::Path;

    const DEV: &str = "/org/freedesktop/UDisks2/block_devices/";

    type Interfaces = BTreeMap<String, Value>;

    fn at(name: &str) -> String {
        format!("{DEV}{name}")
    }

    fn bytes(text: &str) -> Value {
        let bytes = text.bytes().chain([0]).map(Value::Byte).collect();
        Value::Array("y".into(), bytes)
    }

    /// A block: <hints> is "system", "auto" or "ignored" words; <on> the disk
    /// it is a partition of, or the drive a dm device was opened from.
    fn block(name: &str, hints: &str, on: &str) -> (String, Interfaces) {
        let on = match on {
            "" => Value::path("/"),
            on => Value::path(at(on)),
        };
        let opened = name.starts_with("dm");
        let backing = if opened { on.clone() } else { Value::path("/") };
        let properties = Value::options(vec![
            ("Device", bytes(&format!("/dev/{name}"))),
            ("HintSystem", Value::Bool(hints.contains("system"))),
            ("HintAuto", Value::Bool(hints.contains("auto"))),
            ("HintIgnore", Value::Bool(hints.contains("ignored"))),
            (
                "IdLabel",
                Value::str(if name == "sde1" {
                    "Back\u{202e}\nup"
                } else {
                    ""
                }),
            ),
            ("CryptoBackingDevice", backing),
            ("Drive", Value::path("/")),
        ]);
        let mut interfaces = Interfaces::from([(BLOCK.to_owned(), properties)]);
        if !opened && on != Value::path("/") {
            interfaces.insert(PARTITION.to_owned(), Value::options(vec![("Table", on)]));
        }
        (at(name), interfaces)
    }

    fn filesystem(name: &str, hints: &str, on: &str, mounted: bool) -> (String, Interfaces) {
        let (path, mut interfaces) = block(name, hints, on);
        let points = mounted.then(|| bytes("/run/media/x")).into_iter().collect();
        let points = vec![("MountPoints", Value::Array("ay".into(), points))];
        interfaces.insert(FILESYSTEM.to_owned(), Value::options(points));
        (path, interfaces)
    }

    fn encrypted(name: &str, hints: &str, on: &str, opened: &str) -> (String, Interfaces) {
        let (path, mut interfaces) = block(name, hints, on);
        let opened = match opened {
            "" => Value::path("/"),
            opened => Value::path(at(opened)),
        };
        let opened = vec![("CleartextDevice", opened)];
        interfaces.insert(ENCRYPTED.to_owned(), Value::options(opened));
        (path, interfaces)
    }

    fn stick() -> Objects {
        Objects::from([
            block("sdb", "auto", ""),
            filesystem("sdb1", "auto", "sdb", false),
            block("nvme0n1", "system", ""),
            filesystem("nvme0n1p2", "system", "nvme0n1", false),
        ])
    }

    fn safe() -> Objects {
        Objects::from([
            block("sde", "auto", ""),
            encrypted("sde1", "auto", "sde", ""),
        ])
    }

    #[test]
    fn a_removable_drive_is_mounted_or_asked_for_and_the_computers_own_are_not() {
        let mut objects = stick();
        objects.extend([
            filesystem("sdc1", "auto", "", true),
            // One udisks leaves to the user (UDISKS_AUTO=0).
            filesystem("sdc2", "", "", false),
            // A stick being written, say: udev marks the whole disk.
            block("sdd", "auto ignored", ""),
            filesystem("sdd1", "auto", "sdd", false),
            encrypted("sdd2", "auto", "sdd", ""),
            // Encrypted, before and after it was opened: what it opened to
            // has device-mapper's hints, and is the drive's.
            block("sde", "auto", ""),
            encrypted("sde1", "auto", "sde", ""),
            encrypted("sdf1", "auto", "", "dm-0"),
            filesystem("dm-0", "system", "sdf1", false),
            // The computer's own, opened at boot.
            encrypted("nvme0n1p3", "system", "nvme0n1", "dm-9"),
            filesystem("dm-9", "system", "nvme0n1p3", false),
        ]);
        for (name, action) in [
            ("sdb", Action::Nothing),
            ("sdb1", Action::Mount),
            ("nvme0n1p2", Action::Nothing),
            ("gone", Action::Nothing),
            ("sdc1", Action::Nothing),
            ("sdc2", Action::Nothing),
            ("sdd1", Action::Nothing),
            ("sdd2", Action::Nothing),
            ("sde1", Action::Unlock),
            ("sdf1", Action::Nothing),
            ("dm-0", Action::Mount),
            ("dm-9", Action::Nothing),
        ] {
            assert_eq!(decide(&objects, &at(name)), action, "{name}");
        }
        assert_eq!(label(&objects, &at("sde1")), "Back up");
        assert_eq!(label(&objects, &at("dm-9")), "/dev/dm-9");
    }

    /// udisks as far as this needs it: its objects, Mount, and Unlock with
    /// "right" as the passphrase.
    #[derive(Clone, Default)]
    struct Udisks {
        objects: Rc<RefCell<Objects>>,
        slots: Rc<RefCell<Vec<Slot>>>,
        /// The drives mounted, and the passphrases tried.
        mounted: Arc<Mutex<Vec<String>>>,
        tried: Arc<Mutex<Vec<String>>>,
    }

    impl Udisks {
        fn export(&self, bus: &Bus, path: &str) {
            let interfaces = self.objects.borrow()[path]
                .keys()
                .map(|name| match name.as_str() {
                    FILESYSTEM => Interface::new(FILESYSTEM).method("Mount", "a{sv}", "s"),
                    ENCRYPTED => Interface::new(ENCRYPTED).method("Unlock", "sa{sv}", "o"),
                    other => Interface::new(other),
                })
                .collect();
            let (udisks, name) = (self.clone(), path[DEV.len()..].to_owned());
            let answer = move |call: &Message, args: Vec<Value>| {
                let quiet = args.last().unwrap().get("auth.no_user_interaction");
                assert_eq!(quiet.and_then(Value::as_bool), Some(true));
                if call.member() == Some("Mount") {
                    udisks.mounted.lock().unwrap().push(name.clone());
                    udisks.set_mounted(&name, true);
                    return Ok(vec![Value::str("/run/media/x")]);
                }
                let passphrase = args[0].as_str().unwrap().to_owned();
                udisks.tried.lock().unwrap().push(passphrase.clone());
                if passphrase != "right" {
                    let wrong = "org.freedesktop.UDisks2.Error.Failed";
                    return Err(nova_sd::Error::bus(wrong, "wrong passphrase"));
                }
                let (path, opened) = encrypted(&name, "auto", "sde", "dm_2d0");
                udisks.objects.borrow_mut().insert(path, opened);
                udisks.plug(&call.bus(), filesystem("dm_2d0", "system", &name, false));
                Ok(vec![Value::path(at("dm_2d0"))])
            };
            let slot = bus.export(path, interfaces, answer).unwrap();
            self.slots.borrow_mut().push(slot);
        }

        fn set_mounted(&self, name: &str, mounted: bool) {
            let (_, mut interfaces) = filesystem(name, "", "", mounted);
            let mut objects = self.objects.borrow_mut();
            let properties = interfaces.remove(FILESYSTEM).unwrap();
            let object = objects.get_mut(&at(name)).unwrap();
            object.insert(FILESYSTEM.into(), properties);
        }

        /// Puts a block on the bus and says so, as when a drive comes.
        fn plug(&self, bus: &Bus, (path, interfaces): (String, Interfaces)) {
            let words = interfaces.iter().map(|(k, v)| (Value::str(k), v.clone()));
            let added = Value::Dict("s".into(), "a{sv}".into(), words.collect());
            self.objects.borrow_mut().insert(path.clone(), interfaces);
            self.export(bus, &path);
            let words = [Value::path(path), added];
            bus.emit_signal(ROOT, OBJECT_MANAGER, "InterfacesAdded", &words)
                .unwrap();
        }

        fn managed(&self) -> Value {
            let objects = self.objects.borrow();
            let all = objects.iter().map(|(path, interfaces)| {
                let words = interfaces.iter().map(|(k, v)| (Value::str(k), v.clone()));
                let words = Value::Dict("s".into(), "a{sv}".into(), words.collect());
                (Value::path(path), words)
            });
            Value::Dict("o".into(), "a{sa{sv}}".into(), all.collect())
        }
    }

    /// The duty and udisks on a private bus.
    struct Computer {
        _bus: PrivateBus,
        service: Service,
        mounted: Arc<Mutex<Vec<String>>>,
        tried: Arc<Mutex<Vec<String>>>,
    }

    impl Computer {
        fn start(ctx: &mut Context, objects: Objects) -> Option<Computer> {
            let bus = PrivateBus::start()?;
            ctx.system = Some(bus.address.clone());
            let (mounted, tried) = (Arc::default(), Arc::default());
            let logs = (Arc::clone(&mounted), Arc::clone(&tried));
            let service = Service::start(&bus.address, move |bus| {
                let udisks = Udisks {
                    objects: Rc::new(RefCell::new(objects)),
                    slots: Rc::default(),
                    mounted: logs.0,
                    tried: logs.1,
                };
                let manager =
                    Interface::new(OBJECT_MANAGER).method("GetManagedObjects", "", "a{oa{sa{sv}}}");
                let all = udisks.clone();
                let slot = bus.export(ROOT, vec![manager], move |_: &Message, _: Vec<Value>| {
                    Ok(vec![all.managed()])
                });
                udisks.slots.borrow_mut().push(slot.unwrap());
                let paths: Vec<String> = udisks.objects.borrow().keys().cloned().collect();
                for path in paths {
                    udisks.export(bus, &path);
                }
                assert!(bus.request_name(UDISKS, 0).unwrap());
                Box::new(udisks) as Box<dyn Any>
            });
            duty(&bus.address, ctx, serve);
            Some(Computer {
                _bus: bus,
                service,
                mounted,
                tried,
            })
        }

        /// Runs <errand> as udisks.
        fn with(&self, errand: impl FnOnce(&Bus, &Udisks) + Send + 'static) {
            self.service
                .send(move |bus, udisks| errand(bus, udisks.downcast_ref().unwrap()));
        }

        fn plug(&self, blocks: Vec<(String, Interfaces)>) {
            self.with(move |bus, udisks| blocks.into_iter().for_each(|b| udisks.plug(bus, b)));
        }

        fn mounted(&self) -> Vec<String> {
            self.mounted.lock().unwrap().clone()
        }

        fn tried(&self) -> Vec<String> {
            self.tried.lock().unwrap().clone()
        }
    }

    /// As the lock screen does: `nova-automount` itself, so that what it
    /// writes and what the duty reads cannot drift apart.
    fn switch(ctx: &Context, to: &str) {
        let helper = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../cli/bin/nova-automount");
        let status = std::process::Command::new(helper)
            .arg(to)
            .env("XDG_RUNTIME_DIR", ctx.runtime.parent().unwrap())
            .env("HYPRLAND_INSTANCE_SIGNATURE", &ctx.session)
            .status();
        assert!(status.unwrap().success());
    }

    fn settle() {
        thread::sleep(Duration::from_millis(150));
    }

    #[test]
    fn drives_mount_only_while_unlocked_and_one_unmounted_on_purpose_stays_so() {
        let dir = scratch("automount");
        let mut ctx = context(&dir);
        let Some(computer) = Computer::start(&mut ctx, stick()) else {
            return;
        };
        settle();
        // Under the lock, before the first unlock: nothing.
        assert!(computer.mounted().is_empty());
        switch(&ctx, "on");
        wait_until("the stick", || computer.mounted() == ["sdb1"]);
        wait_until("the sweep kept", || {
            ctx.runtime.join("automount-swept").exists()
        });

        computer.with(|_, udisks| udisks.set_mounted("sdb1", false));
        switch(&ctx, "off");
        settle();
        switch(&ctx, "on");
        settle();
        assert_eq!(computer.mounted(), ["sdb1"]);

        // Plugged in under the lock, it waits for the unlock.
        switch(&ctx, "off");
        settle();
        computer.plug(vec![
            block("sdc", "auto", ""),
            filesystem("sdc1", "auto", "sdc", false),
        ]);
        settle();
        assert_eq!(computer.mounted(), ["sdb1"]);
        switch(&ctx, "on");
        wait_until("the drive that waited", || {
            computer.mounted() == ["sdb1", "sdc1"]
        });
    }

    #[test]
    fn a_drive_that_comes_is_told_and_its_notification_goes_with_it() {
        let dir = scratch("automount");
        let mut ctx = context(&dir);
        stub(&dir, "nova-notification-send", "echo 7");
        stub(&dir, "busctl", "");
        switch(&ctx, "on");
        let Some(computer) = Computer::start(&mut ctx, stick()) else {
            return;
        };
        wait_until("the stick", || computer.mounted() == ["sdb1"]);
        settle();
        assert!(calls(&dir).is_empty(), "one that was there is not told");

        computer.plug(vec![filesystem("sde1", "auto", "", false)]);
        wait_until("the notification", || calls(&dir).len() == 1);
        let told = calls(&dir).remove(0);
        for words in [
            "“Back up” is plugged in Eject it",
            r#""argv":["nova-automount","eject","/run/media/x"]"#,
            "--exec nova-launch-nautilus /run/media/x",
        ] {
            assert!(told.contains(words), "{words} is not in {told}");
        }
        settle();
        computer.with(|bus, _| {
            let gone = Value::Array("s".into(), vec![Value::str(BLOCK)]);
            let words = [Value::path(at("sde1")), gone];
            bus.emit_signal(ROOT, OBJECT_MANAGER, "InterfacesRemoved", &words)
                .unwrap();
        });
        wait_until("its end", || calls(&dir).len() == 2);
        assert!(calls(&dir)[1].ends_with("CloseNotification u 7"));
    }

    #[test]
    fn an_encrypted_drive_is_asked_for_until_it_opens_and_then_mounted() {
        let dir = scratch("automount");
        let mut ctx = context(&dir);
        let answers = [r#"{"passphrase":"wrong"}"#, r#"{"passphrase":"right"}"#];
        let card = Shell::listen(&ctx.runtime, &answers.map(Some));
        switch(&ctx, "on");
        let Some(computer) = Computer::start(&mut ctx, safe()) else {
            return;
        };
        wait_until("what it opened to", || computer.mounted() == ["dm_2d0"]);
        assert_eq!(computer.tried(), ["wrong", "right"]);
        let heard = card.lines_when_done();
        assert!(heard.iter().all(|(n, _)| *n == 0), "one card: {heard:?}");
        assert!(
            heard[0].1.contains(r#""title":"“Back up” is encrypted""#),
            "{heard:?}"
        );
        assert!(heard[1].1.contains("did not open “Back up”"), "{heard:?}");
    }

    #[test]
    fn a_third_wrong_passphrase_shakes_the_card_and_it_goes() {
        let dir = scratch("automount");
        let mut ctx = context(&dir);
        let card = Shell::listen(&ctx.runtime, &[Some(r#"{"passphrase":"a"}"#); 4]);
        switch(&ctx, "on");
        let Some(computer) = Computer::start(&mut ctx, safe()) else {
            return;
        };
        let heard = card.lines_when_done();
        let wrong = heard.iter().filter(|(_, l)| l.contains(r#""wrong""#));
        assert_eq!(wrong.count(), 3, "{heard:?}");
        settle();
        assert_eq!(computer.tried().len(), 3);
    }

    #[test]
    fn with_no_card_to_ask_on_the_other_drives_still_mount() {
        let dir = scratch("automount");
        let mut ctx = context(&dir);
        switch(&ctx, "on");
        let mut objects = safe();
        objects.extend([filesystem("sdz1", "auto", "", false)]);
        let Some(computer) = Computer::start(&mut ctx, objects) else {
            return;
        };
        wait_until("the other drive", || computer.mounted() == ["sdz1"]);
        assert!(computer.tried().is_empty());
        // The shell is back: the drive is asked for.
        let card = Shell::listen(&ctx.runtime, &[None]);
        wait_until("the question", || card.lines().len() == 1);
    }

    #[test]
    fn a_passphrase_asked_for_as_the_lock_comes_is_asked_again_after_the_unlock() {
        let dir = scratch("automount");
        let mut ctx = context(&dir);
        let card = Shell::listen(&ctx.runtime, &[None, None]);
        switch(&ctx, "on");
        let Some(_computer) = Computer::start(&mut ctx, safe()) else {
            return;
        };
        wait_until("the question", || card.lines().len() == 1);
        switch(&ctx, "off");
        wait_until("the card's end", || card.ended() == [0]);
        switch(&ctx, "on");
        wait_until("the question again", || card.lines().len() == 2);
        assert_eq!(card.lines()[1].0, 1, "on a card of its own");
    }

    #[test]
    fn a_sweep_is_one_a_session() {
        let dir = scratch("automount");
        let mut ctx = context(&dir);
        let swept = ctx.runtime.join("automount-swept");
        // The daemon started again in the same session.
        switch(&ctx, "on");
        write_atomically(&swept, &ctx.session).unwrap();
        let Some(computer) = Computer::start(&mut ctx, stick()) else {
            return;
        };
        settle();
        assert!(computer.mounted().is_empty());
        // Another session: what this one left counts for nothing.
        ctx.session = "another-session".into();
        let Some(computer) = Computer::start(&mut ctx, stick()) else {
            return;
        };
        settle();
        assert!(computer.mounted().is_empty());
        switch(&ctx, "on");
        wait_until("the stick", || computer.mounted() == ["sdb1"]);
    }
}
