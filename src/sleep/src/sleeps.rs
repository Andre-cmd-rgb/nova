//! The journal's entries made into sleeps: from what set one off (the lid,
//! a key) to the wake, with what nova-sleep wrote before and after each half
//! of it, the kernel's words between, and what the lock did around it.

use std::collections::BTreeMap;

use crate::journal::{Entry, Source};
use crate::time::{parse_iso, SECOND};

/// How long before a sleep its cause may be: the lid shut, then logind
/// waiting for the lock (Nova gives it 45 s at most).
const CAUSE_WINDOW: u64 = 90 * SECOND;
/// How soon after a suspend's wake its hibernate may start, for the two to
/// be halves of one suspend-then-hibernate.
const HALVES_WINDOW: u64 = 120 * SECOND;
/// How long after the wake the lid's opening, a key, the kernel's words and
/// the fingerprint reader count as the wake's.
const WAKE_WINDOW: u64 = 60 * SECOND;

/// What nova-sleep wrote before or after a half of a sleep.
#[derive(Debug, Clone, Default, PartialEq)]
pub struct Snapshot {
    pub at: u64,
    pub fields: BTreeMap<String, String>,
}

impl Snapshot {
    pub fn text(&self, name: &str) -> Option<&str> {
        self.fields
            .get(name)
            .map(String::as_str)
            .filter(|v| !v.is_empty())
    }

    pub fn number(&self, name: &str) -> Option<u64> {
        self.text(name)?.trim().parse().ok()
    }

    /// The AC field: plugged in, or not.
    pub fn plugged_in(&self) -> Option<bool> {
        match self.text("AC")? {
            "yes" => Some(true),
            "no" => Some(false),
            _ => None,
        }
    }
}

/// What set a sleep off.
#[derive(Debug, Clone, PartialEq)]
pub enum Cause {
    Lid,
    SuspendKey,
    PowerKey,
    /// logind did it, for a reason of its own it named.
    Logind(String),
}

/// How the lock stood as the computer went to sleep.
#[derive(Debug, Clone, Copy, PartialEq)]
pub enum Lock {
    /// Locked before what set the sleep off.
    Already,
    /// Secure at this time, after what set it off.
    Secured(u64),
    /// Not secure when it slept.
    Not,
    /// Nothing said.
    Unknown,
}

/// What the kernel said of one half of a sleep.
#[derive(Debug, Clone, Default, PartialEq)]
pub struct Kernel {
    /// "s2idle" or "deep", from "PM: suspend entry (...)"; "hibernate".
    pub mode: Option<String>,
    /// The kernel's clock, µs, at its steps: where the suspend side ends and
    /// the resume side starts are said only with pm_debug_messages, which
    /// nova-sleep turns on for the sleep.
    pub entered: Option<u64>,
    pub resuming: Option<u64>,
    pub exited: Option<u64>,
    /// The interrupt it said woke it.
    pub wake_irq: Option<u32>,
    /// How often the firmware stirred it and it slept on.
    pub stirred: u32,
    /// Why it missed its deep sleep, as the PMC driver said.
    pub missed: Vec<String>,
    /// Errors in the kernel's log while it went down and came back.
    pub problems: Vec<String>,
}

/// One half of a sleep: a suspend, or a hibernate.
#[derive(Debug, Clone, PartialEq)]
pub struct Part {
    /// "suspend", "hibernate", "hybrid-sleep", "suspend-after-failed-hibernate".
    pub action: String,
    pub before: Snapshot,
    pub after: Option<Snapshot>,
    pub kernel: Kernel,
    /// systemd-sleep's words when the sleep failed.
    pub failed: Option<String>,
}

impl Part {
    /// How long from before to after, µs.
    pub fn length(&self) -> Option<u64> {
        Some(self.after.as_ref()?.at.saturating_sub(self.before.at))
    }
}

/// One sleep, its halves and its wake.
#[derive(Debug, Clone, PartialEq)]
pub struct Sleep {
    pub boot: String,
    pub cause: Option<(Cause, u64)>,
    pub lock: Lock,
    /// nova-system-sleep-lock gave up on the lock before the sleep.
    pub lock_gave_up: bool,
    /// logind slept before the lock let it (its delay ran out).
    pub logind_went_ahead: bool,
    pub parts: Vec<Part>,
    pub lid_opened: Option<u64>,
    pub power_key: Option<u64>,
    /// When the fingerprint reader listened again after the wake.
    pub fingerprint: Option<u64>,
    /// It never woke: the computer started again at this time.
    pub restarted: Option<u64>,
}

impl Sleep {
    pub fn start(&self) -> u64 {
        self.parts.first().map_or(0, |p| p.before.at)
    }

    /// When it woke, from its last half: none while it has not.
    pub fn woke(&self) -> Option<u64> {
        Some(self.parts.last()?.after.as_ref()?.at)
    }

    fn open(&self) -> bool {
        self.parts.last().is_some_and(|p| p.after.is_none())
    }

    /// Whether <at> is in the time its wake's news may come.
    fn in_wake(&self, at: u64) -> bool {
        match self.parts.last() {
            Some(part) if at >= part.before.at => match &part.after {
                None => true,
                Some(after) => at <= after.at + WAKE_WINDOW,
            },
            _ => false,
        }
    }
}

/// What came before a sleep, kept until it starts.
#[derive(Default)]
struct Before {
    cause: Option<(Cause, u64)>,
    /// The lock's state as last noted, and when it was last made secure.
    secure: Option<bool>,
    secured_at: Option<u64>,
    lock_gave_up: Option<u64>,
    logind_went_ahead: Option<u64>,
}

/// The sleeps in <entries>, oldest first.
pub fn sleeps(entries: &[Entry]) -> Vec<Sleep> {
    let mut done = Vec::new();
    let mut current: Option<Sleep> = None;
    let mut before = Before::default();
    let mut boot: Option<&str> = None;

    for entry in entries {
        if boot != Some(entry.boot.as_str()) {
            if let Some(mut sleep) = current.take() {
                if sleep.open() && boot.is_some() {
                    sleep.restarted = Some(entry.realtime);
                }
                done.push(sleep);
            }
            before = Before::default();
            boot = Some(entry.boot.as_str());
        }
        let at = entry.realtime;
        match entry.source {
            Source::Hook => {
                let snapshot = Snapshot {
                    at,
                    fields: entry.fields.clone(),
                };
                match snapshot.text("PHASE") {
                    Some("pre") => {
                        let action = snapshot
                            .text("ACTION")
                            .or(snapshot.text("OPERATION"))
                            .unwrap_or("suspend")
                            .to_owned();
                        let part = Part {
                            action,
                            before: snapshot,
                            after: None,
                            kernel: Kernel::default(),
                            failed: None,
                        };
                        // The hibernate after a suspend-then-hibernate's
                        // suspend: the same sleep.
                        if let Some(sleep) = current.as_mut() {
                            let last = sleep.parts.last();
                            let halves = part.action == "hibernate"
                                && last.is_some_and(|p| {
                                    p.action == "suspend"
                                        && p.after.as_ref().is_some_and(|a| {
                                            at.saturating_sub(a.at) <= HALVES_WINDOW
                                        })
                                });
                            if halves {
                                sleep.parts.push(part);
                                continue;
                            }
                        }
                        done.extend(current.take());
                        current = Some(begin(entry, part, &mut before));
                    }
                    Some("post") => {
                        if let Some(part) = current.as_mut().and_then(|s| s.parts.last_mut()) {
                            if part.after.is_none() {
                                part.after = Some(snapshot);
                            }
                        }
                    }
                    _ => {}
                }
            }
            Source::Kernel => {
                if let Some(sleep) = current.as_mut() {
                    if sleep.in_wake(at) {
                        if let Some(part) = sleep.parts.last_mut() {
                            heard(&mut part.kernel, entry);
                        }
                    }
                }
            }
            Source::Logind => {
                let message = entry.message.as_str();
                let waking = current.as_ref().is_some_and(|s| s.in_wake(at));
                match message {
                    "Lid closed." => before.cause = Some((Cause::Lid, at)),
                    "Suspend key pressed short." => before.cause = Some((Cause::SuspendKey, at)),
                    "Lid opened." if waking => {
                        if let Some(sleep) = current.as_mut() {
                            sleep.lid_opened.get_or_insert(at);
                        }
                    }
                    "Power key pressed short." if waking => {
                        if let Some(sleep) = current.as_mut() {
                            sleep.power_key.get_or_insert(at);
                        }
                    }
                    "Power key pressed short." => before.cause = Some((Cause::PowerKey, at)),
                    "Lid opened." => {}
                    m if m.starts_with("Delay lock is active") => {
                        before.logind_went_ahead = Some(at)
                    }
                    // logind acting on what came just before (the lid, a key)
                    // names nothing new; alone it is the cause.
                    m => {
                        let recent = before
                            .cause
                            .as_ref()
                            .is_some_and(|(_, t)| at.saturating_sub(*t) <= 5 * SECOND);
                        if !recent {
                            before.cause = Some((Cause::Logind(m.to_owned()), at));
                        }
                    }
                }
            }
            Source::SystemdSleep => {
                if entry.message.starts_with("Failed to put system to sleep") {
                    if let Some(part) = current.as_mut().and_then(|s| s.parts.last_mut()) {
                        part.failed.get_or_insert_with(|| entry.message.clone());
                    }
                }
            }
            Source::Lock => {
                let mut words = entry.message.split_whitespace().skip(2);
                let when = words.next().and_then(parse_iso).unwrap_or(at);
                let event = words.collect::<Vec<_>>().join(" ");
                match event.as_str() {
                    "secure=true" => {
                        before.secure = Some(true);
                        before.secured_at = Some(when);
                    }
                    "secure=false" | "unlocked" => before.secure = Some(false),
                    e if e.starts_with("lock-lost") => before.secure = Some(false),
                    "fingerprint-listening" => {
                        if let Some(sleep) = current.as_mut() {
                            if sleep.woke().is_some() && sleep.in_wake(when) {
                                sleep.fingerprint.get_or_insert(when);
                            }
                        }
                    }
                    _ => {}
                }
            }
            Source::Session => before.lock_gave_up = Some(at),
        }
    }
    done.extend(current);
    done
}

/// A sleep starting with <part>, written at <entry>: its cause and how the
/// lock stood, from what came before.
fn begin(entry: &Entry, part: Part, before: &mut Before) -> Sleep {
    let at = part.before.at;
    let near = |t: &u64| *t <= at && at - *t <= CAUSE_WINDOW;
    let cause = before.cause.take().filter(|(_, t)| near(t));
    let from = cause
        .as_ref()
        .map_or(at.saturating_sub(CAUSE_WINDOW), |(_, t)| *t);
    let lock_gave_up = before.lock_gave_up.take().is_some_and(|t| near(&t));
    let lock = match (before.secure, before.secured_at) {
        _ if lock_gave_up => Lock::Not,
        (Some(true), Some(t)) if t >= from && t <= at => Lock::Secured(t),
        (Some(true), _) => Lock::Already,
        (Some(false), _) => Lock::Not,
        (None, _) => Lock::Unknown,
    };
    Sleep {
        boot: entry.boot.clone(),
        cause,
        lock,
        lock_gave_up,
        logind_went_ahead: before.logind_went_ahead.take().is_some_and(|t| near(&t)),
        parts: vec![part],
        lid_opened: None,
        power_key: None,
        fingerprint: None,
        restarted: None,
    }
}

/// A kernel message during a half of a sleep.
fn heard(kernel: &mut Kernel, entry: &Entry) {
    let message = entry.message.as_str();
    let at = entry.kernel_us;
    if let Some(mode) = message
        .strip_prefix("PM: suspend entry (")
        .and_then(|m| m.strip_suffix(')'))
    {
        kernel.mode = Some(mode.to_owned());
        kernel.entered = at;
    } else if message == "PM: hibernation: hibernation entry" {
        kernel.mode = Some("hibernate".to_owned());
        kernel.entered = at;
    } else if message == "PM: resume from suspend-to-idle" {
        kernel.resuming = at;
    } else if message == "PM: suspend exit" || message == "PM: hibernation: hibernation exit" {
        kernel.exited = at;
    } else if let Some(irq) = message.strip_prefix("PM: Triggering wakeup from IRQ ") {
        kernel.wake_irq = kernel.wake_irq.or(irq.trim().parse().ok());
    } else if message.contains("Rearming ACPI SCI for wakeup") {
        kernel.stirred += 1;
    } else if message.contains("did not enter") || message.contains("didn't reach deepest state") {
        kernel.missed.push(message.to_owned());
    } else if message.starts_with("intel_pmc_core ") && !kernel.missed.is_empty() {
        if kernel.missed.len() < 16 {
            kernel.missed.push(message.to_owned());
        }
    } else if entry.priority <= 3
        && kernel.problems.len() < 5
        && !kernel.problems.iter().any(|p| p == message)
    {
        kernel.problems.push(message.to_owned());
    }
}

#[cfg(test)]
pub mod tests {
    use super::*;
    use crate::time::{HOUR, MINUTE};

    /// Entries made by hand, as the journal would hold them.
    pub struct Script {
        pub entries: Vec<Entry>,
        pub boot: String,
        pub kernel: u64,
    }

    impl Script {
        pub fn new() -> Script {
            Script {
                entries: Vec::new(),
                boot: "boot-1".to_owned(),
                kernel: 1_000 * SECOND,
            }
        }

        fn push(
            &mut self,
            at: u64,
            source: Source,
            message: &str,
            fields: &[(&str, &str)],
        ) -> &mut Script {
            self.entries.push(Entry {
                boot: self.boot.clone(),
                realtime: at,
                kernel_us: (source == Source::Kernel).then_some(self.kernel),
                priority: 6,
                source,
                message: message.to_owned(),
                fields: fields
                    .iter()
                    .map(|(k, v)| (k.to_string(), v.to_string()))
                    .collect(),
            });
            self
        }

        pub fn logind(&mut self, at: u64, message: &str) -> &mut Script {
            self.push(at, Source::Logind, message, &[])
        }

        pub fn kernel(&mut self, at: u64, after_ms: u64, message: &str) -> &mut Script {
            self.kernel += after_ms * 1000;
            self.push(at, Source::Kernel, message, &[])
        }

        pub fn kernel_error(&mut self, at: u64, message: &str) -> &mut Script {
            self.push(at, Source::Kernel, message, &[]);
            self.entries.last_mut().unwrap().priority = 3;
            self
        }

        pub fn lock(&mut self, at: u64, event: &str) -> &mut Script {
            let when = crate::time::utc(at);
            let iso = format!(
                "{:04}-{:02}-{:02}T{:02}:{:02}:{:02}.{:03}Z",
                when.year,
                when.month,
                when.day,
                when.hour,
                when.minute,
                at / SECOND % 60,
                at / 1000 % 1000
            );
            self.push(at, Source::Lock, &format!("nova lock {iso} {event}"), &[])
        }

        pub fn hook(&mut self, at: u64, fields: &[(&str, &str)]) -> &mut Script {
            self.push(at, Source::Hook, "nova-sleep", fields)
        }

        pub fn sleep_failed(&mut self, at: u64) -> &mut Script {
            self.push(
                at,
                Source::SystemdSleep,
                "Failed to put system to sleep. System resumed again: Device or resource busy",
                &[],
            )
        }

        pub fn session(&mut self, at: u64) -> &mut Script {
            self.push(
                at,
                Source::Session,
                "nova-system-sleep-lock: suspending without a secure lock (x)",
                &[],
            )
        }

        pub fn new_boot(&mut self, at: u64) -> &mut Script {
            self.boot = format!("{}+", self.boot);
            self.push(
                at,
                Source::Kernel,
                "PM: hibernation: Registered nosave memory",
                &[],
            )
        }
    }

    /// 2026-12-02 23:00 UTC.
    pub const NIGHT: u64 = 1_796_252_400 * SECOND;

    /// A night on battery: the lid shut at 23:00, locked in 0.3 s, asleep
    /// 0.9 s after; two hours suspended with S0ix most of it, then the
    /// timer's hibernate until the lid opened at 07:00.
    pub fn night() -> Script {
        let mut s = Script::new();
        let t = NIGHT;
        let wake = t + 2 * HOUR;
        let morning = t + 8 * HOUR;
        s.logind(t, "Lid closed.")
            .lock(t + 100_000, "lock-requested")
            .lock(t + 300_000, "secure=true")
            .hook(
                t + 900_000,
                &[
                    ("PHASE", "pre"),
                    ("OPERATION", "suspend-then-hibernate"),
                    ("ACTION", "suspend"),
                    ("MODE", "s2idle"),
                    ("AC", "no"),
                    ("ENERGY", "80000000"),
                    ("ENERGY_FULL", "90000000"),
                    ("PERCENT", "89"),
                    ("S0IX_US", "1000000"),
                    ("SCI", "5000"),
                    ("LID", "closed"),
                    (
                        "WAKE_OFF",
                        "serio0=AT Translated Set 2 keyboard;3-1=USB Receiver",
                    ),
                ],
            )
            .kernel(wake, 10, "PM: suspend entry (s2idle)")
            .kernel(wake, 400, "PM: suspend-to-idle")
            .kernel(wake, 1, "ACPI: PM: Rearming ACPI SCI for wakeup")
            .kernel(wake, 1, "PM: resume from suspend-to-idle")
            .kernel(wake, 620, "PM: suspend exit")
            .hook(
                wake + 1_000_000,
                &[
                    ("PHASE", "post"),
                    ("OPERATION", "suspend-then-hibernate"),
                    ("ACTION", "suspend"),
                    ("AC", "no"),
                    ("ENERGY", "79400000"),
                    ("ENERGY_FULL", "90000000"),
                    ("PERCENT", "88"),
                    ("S0IX_US", &(1_000_000 + 2 * HOUR * 97 / 100).to_string()),
                    ("SCI", "5030"),
                    ("WAKE_IRQ", "9"),
                    ("WAKE_IRQ_NAME", "acpi"),
                ],
            )
            .hook(
                wake + 3_000_000,
                &[
                    ("PHASE", "pre"),
                    ("OPERATION", "suspend-then-hibernate"),
                    ("ACTION", "hibernate"),
                    ("AC", "no"),
                    ("ENERGY", "79400000"),
                    ("ENERGY_FULL", "90000000"),
                    ("PERCENT", "88"),
                ],
            )
            .kernel(morning, 5, "PM: hibernation: hibernation entry")
            .kernel(morning, 9000, "PM: hibernation: hibernation exit")
            .logind(morning + 500_000, "Lid opened.")
            .hook(
                morning + 1_000_000,
                &[
                    ("PHASE", "post"),
                    ("OPERATION", "suspend-then-hibernate"),
                    ("ACTION", "hibernate"),
                    ("AC", "no"),
                    ("ENERGY", "79000000"),
                    ("ENERGY_FULL", "90000000"),
                    ("PERCENT", "88"),
                ],
            )
            .lock(morning + 2_400_000, "fingerprint-listening");
        s
    }

    #[test]
    fn a_night_is_one_sleep_of_two_halves_with_its_cause_lock_and_wake() {
        let found = sleeps(&night().entries);
        assert_eq!(found.len(), 1);
        let sleep = &found[0];
        assert_eq!(sleep.cause, Some((Cause::Lid, NIGHT)));
        assert_eq!(sleep.lock, Lock::Secured(NIGHT + 300_000));
        assert_eq!(sleep.parts.len(), 2);
        assert_eq!(sleep.parts[0].action, "suspend");
        assert_eq!(sleep.parts[1].action, "hibernate");
        let kernel = &sleep.parts[0].kernel;
        assert_eq!(kernel.mode.as_deref(), Some("s2idle"));
        assert_eq!(kernel.stirred, 1);
        assert_eq!(kernel.exited.unwrap() - kernel.resuming.unwrap(), 620_000);
        assert_eq!(sleep.parts[1].kernel.mode.as_deref(), Some("hibernate"));
        assert_eq!(sleep.lid_opened, Some(NIGHT + 8 * HOUR + 500_000));
        assert_eq!(sleep.fingerprint, Some(NIGHT + 8 * HOUR + 2_400_000));
        assert_eq!(sleep.restarted, None);
    }

    #[test]
    fn a_sleep_already_locked_and_one_not_locked() {
        let mut s = Script::new();
        let t = NIGHT;
        s.lock(t - 30 * MINUTE, "secure=true")
            .logind(t, "Lid closed.")
            .hook(t + SECOND, &[("PHASE", "pre"), ("ACTION", "suspend")])
            .hook(t + HOUR, &[("PHASE", "post"), ("ACTION", "suspend")])
            .lock(t + HOUR + 5 * SECOND, "unlocked")
            .logind(t + 2 * HOUR, "Suspend key pressed short.")
            .session(t + 2 * HOUR + 30 * SECOND)
            .hook(
                t + 2 * HOUR + 36 * SECOND,
                &[("PHASE", "pre"), ("ACTION", "suspend")],
            )
            .hook(t + 3 * HOUR, &[("PHASE", "post"), ("ACTION", "suspend")]);
        let found = sleeps(&s.entries);
        assert_eq!(found.len(), 2);
        assert_eq!(found[0].lock, Lock::Already);
        assert_eq!(found[1].cause, Some((Cause::SuspendKey, t + 2 * HOUR)));
        assert_eq!(found[1].lock, Lock::Not);
        assert!(found[1].lock_gave_up);
    }

    #[test]
    fn a_sleep_with_no_wake_ended_in_a_new_start() {
        let mut s = Script::new();
        let t = NIGHT;
        s.hook(t, &[("PHASE", "pre"), ("ACTION", "suspend")])
            .kernel(t + SECOND, 0, "PM: suspend entry (s2idle)")
            .new_boot(t + 6 * HOUR);
        let found = sleeps(&s.entries);
        assert_eq!(found.len(), 1);
        assert_eq!(found[0].woke(), None);
        assert_eq!(found[0].restarted, Some(t + 6 * HOUR));
    }

    #[test]
    fn a_failed_sleep_and_the_kernel_errors_are_its_own() {
        let mut s = Script::new();
        let t = NIGHT;
        s.kernel_error(t - HOUR, "an error long before")
            .hook(t, &[("PHASE", "pre"), ("ACTION", "suspend")])
            .kernel_error(
                t + SECOND,
                "PM: Some devices failed to suspend, or early wake event detected",
            )
            .sleep_failed(t + 2 * SECOND)
            .hook(t + 2 * SECOND, &[("PHASE", "post"), ("ACTION", "suspend")])
            .kernel_error(t + 2 * HOUR, "an error long after");
        let found = sleeps(&s.entries);
        assert_eq!(found.len(), 1);
        let part = &found[0].parts[0];
        assert!(part.failed.is_some());
        assert_eq!(
            part.kernel.problems,
            vec!["PM: Some devices failed to suspend, or early wake event detected"]
        );
    }

    #[test]
    fn a_cause_long_before_is_none_of_the_sleeps() {
        let mut s = Script::new();
        let t = NIGHT;
        s.logind(t, "Lid closed.")
            .hook(t + 10 * MINUTE, &[("PHASE", "pre"), ("ACTION", "suspend")])
            .hook(t + HOUR, &[("PHASE", "post"), ("ACTION", "suspend")]);
        assert_eq!(sleeps(&s.entries)[0].cause, None);
    }

    #[test]
    fn two_suspends_are_two_sleeps_and_a_late_hibernate_is_its_own() {
        let mut s = Script::new();
        let t = NIGHT;
        s.hook(t, &[("PHASE", "pre"), ("ACTION", "suspend")])
            .hook(t + HOUR, &[("PHASE", "post"), ("ACTION", "suspend")])
            .hook(
                t + HOUR + 10 * MINUTE,
                &[("PHASE", "pre"), ("ACTION", "hibernate")],
            )
            .hook(t + 2 * HOUR, &[("PHASE", "post"), ("ACTION", "hibernate")]);
        let found = sleeps(&s.entries);
        assert_eq!(found.len(), 2);
        assert_eq!(found[1].parts[0].action, "hibernate");
    }
}
