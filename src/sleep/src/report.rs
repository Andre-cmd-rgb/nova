//! A sleep in plain words: when and how long, how deep, what it cost the
//! battery, what woke it and how fast, and, where it cost much, the likely
//! why.

use crate::sleeps::{Cause, Lock, Part, Sleep, Snapshot};
use crate::time::{clock, day_and_time, length, Local, HOUR};

/// Battery use an hour asleep above which a sleep is called high: a
/// computer in S0ix or S3 uses well under 1% of its battery an hour.
pub const HIGH_PERCENT_AN_HOUR: f64 = 1.5;
/// Deep sleep for less of a suspend than this, and it is said why.
const DEEP_ENOUGH: f64 = 0.8;

/// How deep a suspend went.
#[derive(Debug, Clone, Copy, PartialEq)]
pub enum Depth {
    /// S3, the firmware's own sleep: the processor off.
    S3,
    /// S0ix (or AMD's s0i3), this share of the time.
    Deep(f64),
    /// Nothing says.
    Unknown,
}

/// How deep <part>, a suspend, went: Intel's LPIT counter (the platform in
/// S0ix), else what the platform driver counted (amd_pmc). A sleep the
/// kernel said missed it is none at all, whatever the counters.
pub fn depth(part: &Part) -> Depth {
    let (Some(after), Some(slept)) = (part.after.as_ref(), part.length()) else {
        return Depth::Unknown;
    };
    let mode = part
        .kernel
        .mode
        .as_deref()
        .or(part.before.text("MODE"))
        .unwrap_or("");
    if mode == "deep" {
        return Depth::S3;
    }
    if slept == 0 {
        return Depth::Unknown;
    }
    let share = |us: u64| (us as f64 / slept as f64).min(1.0);
    let delta = |name: &str| after.number(name)?.checked_sub(part.before.number(name)?);
    let counted = delta("S0IX_US")
        .or_else(|| delta("HW_SLEEP_TOTAL_US").filter(|&d| d > 0))
        .or_else(|| after.number("HW_SLEEP_US").filter(|&d| d > 0));
    match counted {
        _ if part
            .kernel
            .missed
            .iter()
            .any(|m| m.contains("did not enter") || m.contains("didn't reach")) =>
        {
            Depth::Deep(counted.map_or(0.0, share))
        }
        Some(us) => Depth::Deep(share(us)),
        None => Depth::Unknown,
    }
}

/// What a sleep cost the battery.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct Drain {
    /// The whole sleep's, from its first half's before to its last half's
    /// after.
    pub from_percent: f64,
    pub to_percent: f64,
    /// The rate while suspended: over the suspend halves alone, as a
    /// hibernate draws next to nothing and would thin it out (2 h suspended
    /// at 1.26 W, then 6 h hibernated, is not 0.3 W). A sleep with no
    /// suspend half read, over the whole of it.
    pub percent_an_hour: f64,
    pub watts: f64,
    /// The rate leaves out a hibernate half.
    pub suspended_only: bool,
}

/// What <sleep> cost the battery, when on battery all along; none plugged
/// in, or unread.
pub fn drain(sleep: &Sleep) -> Option<Drain> {
    let first = &sleep.parts.first()?.before;
    let last = sleep.parts.last()?.after.as_ref()?;
    if plugged_in(sleep) != Some(false) {
        return None;
    }
    let full = first.number("ENERGY_FULL").filter(|&f| f > 0)? as f64;
    let (from, to) = (
        first.number("ENERGY")? as f64,
        last.number("ENERGY")? as f64,
    );
    // Energy used and time taken, µWh and µs.
    let used = |before: &Snapshot, after: &Snapshot| -> Option<(f64, u64)> {
        let spent = before.number("ENERGY")? as f64 - after.number("ENERGY")? as f64;
        Some((spent.max(0.0), after.at.saturating_sub(before.at)))
    };
    let suspended = sleep
        .parts
        .iter()
        .filter(|p| p.action != "hibernate")
        .filter_map(|p| used(&p.before, p.after.as_ref()?))
        .fold((0.0, 0), |(e, t), (de, dt)| (e + de, t + dt));
    let hibernated = sleep.parts.iter().any(|p| p.action == "hibernate");
    let (spent, took, suspended_only) = if hibernated && suspended.1 > 0 {
        (suspended.0, suspended.1, true)
    } else {
        (
            (from - to).max(0.0),
            last.at.saturating_sub(first.at),
            false,
        )
    };
    let hours = took as f64 / HOUR as f64;
    if hours <= 0.0 {
        return None;
    }
    Some(Drain {
        from_percent: from * 100.0 / full,
        to_percent: to * 100.0 / full,
        percent_an_hour: spent * 100.0 / full / hours,
        watts: spent / 1e6 / hours,
        suspended_only,
    })
}

/// Plugged in at any point: true; on battery all along: false; none unread.
pub fn plugged_in(sleep: &Sleep) -> Option<bool> {
    let mut seen = None;
    for part in &sleep.parts {
        for snapshot in std::iter::once(&part.before).chain(part.after.as_ref()) {
            match snapshot.plugged_in() {
                Some(true) => return Some(true),
                Some(false) => seen = Some(false),
                None => {}
            }
        }
    }
    seen
}

/// A device name as nova-sleep wrote it, as a person calls it.
fn device(name: &str, label: &str) -> String {
    // A USB device names itself: words alone reach the terminal.
    let label: String = label.chars().filter(|c| !c.is_control()).collect();
    let label = label.trim();
    let lower = label.to_lowercase();
    if name.starts_with("serio") && lower.contains("keyboard") {
        "the keyboard".to_owned()
    } else if lower.contains("trackpoint") {
        "the TrackPoint".to_owned()
    } else if name.starts_with("serio") {
        format!("the keyboard or TrackPoint ({name})")
    } else if lower.contains("touchpad") {
        "the touchpad".to_owned()
    } else if lower == "lid switch" {
        "the lid".to_owned()
    } else if lower == "power button" {
        "the power button".to_owned()
    } else if lower == "sleep button" {
        "the sleep key".to_owned()
    } else if matches!(label, "AC" | "ACAD" | "ADP0" | "ADP1") || name.starts_with("ACPI0003") {
        "the charger".to_owned()
    } else if name.starts_with("alarmtimer") || name.starts_with("rtc") {
        "a timer".to_owned()
    } else if label.is_empty() {
        name.to_owned()
    } else {
        label.to_owned()
    }
}

/// The interrupt that woke it, by the name the kernel gave it.
fn interrupt(irq: Option<&str>, name: Option<&str>) -> Option<String> {
    let name = name.unwrap_or("");
    let what = match name {
        "acpi" => {
            "the firmware (ACPI: the lid, the power button, the charger, the battery or a timer)"
        }
        "i8042" if irq == Some("12") => "the TrackPoint",
        "i8042" => "the keyboard",
        n if n.contains("xhci") => "a USB device",
        n if n.contains("iwlwifi")
            || n.contains("ath11k")
            || n.contains("ath12k")
            || n.contains("mt79") =>
        {
            "the Wi-Fi"
        }
        n if n.contains("thunderbolt") => "Thunderbolt",
        n if n.contains("rtc") => "a timer",
        n if n.contains("i2c") || n.contains("ELAN") || n.contains("SYNA") => "the touchpad",
        n if n.contains("amd_gpio") || n.contains("pinctrl") => {
            "a GPIO line (the touchpad, the keyboard or the lid)"
        }
        "" => return irq.map(|i| format!("interrupt {i}")),
        n => return Some(format!("{n} (interrupt {})", irq.unwrap_or("?"))),
    };
    Some(what.to_owned())
}

/// The wakeup sources with events across the sleep, the most first.
fn wakers(after: &Snapshot) -> Vec<(u64, String)> {
    after
        .text("WAKERS")
        .unwrap_or("")
        .split(';')
        .filter_map(|w| {
            let mut parts = w.splitn(3, '|');
            let count = parts.next()?.parse().ok()?;
            let name = parts.next()?;
            Some((count, device(name, parts.next().unwrap_or(""))))
        })
        .collect()
}

/// What woke the computer, in words.
pub fn woken_by(sleep: &Sleep) -> String {
    let Some(last) = sleep.parts.last() else {
        return "nothing known".to_owned();
    };
    let Some(after) = last.after.as_ref() else {
        return "nothing known".to_owned();
    };
    if sleep.lid_opened.is_some() {
        return "the lid opening".to_owned();
    }
    if sleep.power_key.is_some() {
        return "the power button".to_owned();
    }
    let plugged = |s: &Snapshot| s.plugged_in();
    if let (Some(a), Some(b)) = (plugged(&last.before), plugged(after)) {
        if a != b {
            return if b {
                "the charger, plugged in"
            } else {
                "the charger, unplugged"
            }
            .to_owned();
        }
    }
    let irq = after
        .text("WAKE_IRQ")
        .map(str::to_owned)
        .or(last.kernel.wake_irq.map(|i| i.to_string()));
    let mut said = interrupt(irq.as_deref(), after.text("WAKE_IRQ_NAME")).unwrap_or_default();
    if let Some((count, what)) = wakers(after).into_iter().next() {
        let events = if count == 1 { "event" } else { "events" };
        if said.is_empty() {
            said = format!("likely {what} ({count} {events})");
        } else {
            said += &format!("; the most events: {what} ({count})");
        }
    }
    if said.is_empty() {
        "nothing it said".to_owned()
    } else {
        said
    }
}

/// Why a suspend on battery used much, or missed its deep sleep, as far as
/// what was written says: a line each, the likeliest first.
pub fn likely_why(sleep: &Sleep) -> Vec<String> {
    let mut why = Vec::new();
    if plugged_in(sleep) != Some(false) {
        return why;
    }
    let high = drain(sleep).is_some_and(|d| d.percent_an_hour > HIGH_PERCENT_AN_HOUR);
    for part in sleep.parts.iter().filter(|p| p.action == "suspend") {
        let depth = depth(part);
        let shallow = matches!(depth, Depth::Deep(d) if d < DEEP_ENOUGH);
        if !shallow && !high {
            continue;
        }
        let before = &part.before;
        if let Some(line) = part.kernel.missed.first() {
            let said = line.split_once(": ").map_or(line.as_str(), |(_, m)| m);
            why.push(format!("The kernel said: {said}"));
            for blocker in part.kernel.missed.iter().skip(1).take(4) {
                why.push(format!(
                    "  {}",
                    blocker
                        .split_once(": ")
                        .map_or(blocker.as_str(), |(_, m)| m)
                ));
            }
        }
        for card in before
            .text("DGPU")
            .unwrap_or("")
            .split(';')
            .filter(|c| !c.is_empty())
        {
            let mut words = card.split_whitespace();
            let (address, driver, state) = (
                words.next().unwrap_or("?"),
                words.next().unwrap_or("none"),
                words.next().unwrap_or(""),
            );
            if driver == "nvidia" && before.text("NVIDIA_S0IX") != Some("1") {
                why.push(format!(
                    "The NVIDIA card ({address}) was on the bus with its driver's S0ix support off, which keeps the processor out of deep sleep: NVreg_EnableS0ixPowerManagement=1 lets it (or the card off the bus on battery, nova power gpu)."
                ));
            } else if state == "active" {
                why.push(format!("The discrete graphics card ({address}, driver {driver}) was awake as the computer slept."));
            }
        }
        if let (Some(slept), Some(after)) = (part.length(), part.after.as_ref()) {
            let hours = slept as f64 / HOUR as f64;
            let sci = after
                .number("SCI")
                .zip(before.number("SCI"))
                .map(|(a, b)| a.saturating_sub(b));
            if let Some(sci) = sci {
                if hours > 0.0 && sci as f64 / hours > 30.0 {
                    why.push(format!(
                        "The firmware stirred it {sci} times ({:.0} an hour): the battery's news, the embedded controller, or a device's wake.",
                        sci as f64 / hours
                    ));
                }
            }
        }
        if why.is_empty() {
            if shallow {
                why.push("Nothing written says what kept it out of deep sleep: sudo nova power doctor, run soon after such a sleep, looks at the devices.".to_owned());
            } else if depth == Depth::Unknown {
                why.push("Nothing written says how deep it slept, nor where the battery went: sudo nova power doctor, run soon after such a sleep, looks at the devices.".to_owned());
            } else {
                why.push("It slept deeply, so the battery went to something outside the processor: a USB device kept powered, or the battery itself (an old one loses charge faster).".to_owned());
            }
        }
    }
    why.dedup();
    why
}

fn percent(p: f64) -> String {
    format!("{}%", p.round() as i64)
}

/// The report of one sleep, a few lines, given the local clock.
pub fn describe(sleep: &Sleep, local: &dyn Fn(u64) -> Local) -> String {
    let mut out = String::new();
    let start = sleep.start();
    let end = sleep.woke();
    let started = local(start);
    let heading = match (end, sleep.restarted) {
        (Some(end), _) => {
            let ended = local(end);
            let same_day =
                (started.year, started.month, started.day) == (ended.year, ended.month, ended.day);
            let to = if same_day {
                clock(ended)
            } else {
                day_and_time(ended)
            };
            let power = match plugged_in(sleep) {
                Some(true) => ", plugged in",
                Some(false) => ", on battery",
                None => "",
            };
            format!(
                "{} to {}, {}{power}",
                day_and_time(started),
                to,
                length(end.saturating_sub(start))
            )
        }
        (None, Some(at)) => format!(
            "{}: it never woke; the computer started afresh at {}",
            day_and_time(started),
            day_and_time(local(at))
        ),
        (None, None) => format!("{}: no wake written", day_and_time(started)),
    };
    out += &heading;
    out.push('\n');
    let mut line = |label: &str, text: String| {
        out += &format!("  {label:<14} {text}\n");
    };

    // Going to sleep.
    let first = &sleep.parts[0];
    let mut went = match &sleep.cause {
        Some((cause, at)) => {
            let what = match cause {
                Cause::Lid => "the lid shut".to_owned(),
                Cause::SuspendKey => "the sleep key".to_owned(),
                Cause::PowerKey => "the power button".to_owned(),
                Cause::Logind(said) => format!("logind's \"{said}\""),
            };
            let mut text = format!(
                "{} after {what}",
                length(first.before.at.saturating_sub(*at))
            );
            match sleep.lock {
                Lock::Secured(t) => {
                    text += &format!("; locked {} after it", length(t.saturating_sub(*at)))
                }
                Lock::Already => text += "; locked already",
                _ => {}
            }
            text
        }
        None => match sleep.lock {
            Lock::Secured(_) | Lock::Already => "locked".to_owned(),
            _ => String::new(),
        },
    };
    if matches!(sleep.lock, Lock::Not) {
        went += if went.is_empty() { "" } else { "; " };
        went += "NOT locked: the screen lock was not up in time";
    }
    if sleep.logind_went_ahead {
        went += "; logind stopped waiting for the lock";
    }
    if !went.is_empty() {
        line("went to sleep", went);
    }

    // Asleep.
    let mut halves = Vec::new();
    for part in &sleep.parts {
        let long = part.length().map(length);
        let text = match part.action.as_str() {
            "suspend" | "suspend-after-failed-hibernate" => {
                let how = match depth(part) {
                    Depth::S3 => ", in S3".to_owned(),
                    Depth::Deep(share) if share >= 0.995 => {
                        ", in deep sleep (S0ix) all of it".to_owned()
                    }
                    Depth::Deep(share) if share < 0.005 => {
                        ", never in deep sleep (S0ix)".to_owned()
                    }
                    Depth::Deep(share) => {
                        format!(", in deep sleep (S0ix) {} of it", percent(share * 100.0))
                    }
                    Depth::Unknown => String::new(),
                };
                let failed = if part.action == "suspend-after-failed-hibernate" {
                    " (the hibernate failed)"
                } else {
                    ""
                };
                format!(
                    "{} suspended{how}{failed}",
                    long.unwrap_or_else(|| "so far".to_owned())
                )
            }
            "hibernate" => format!("{} hibernated", long.unwrap_or_default()),
            other => format!("{} {other}", long.unwrap_or_default()),
        };
        halves.push(text.trim().to_owned());
        if let Some(failed) = &part.failed {
            halves.push(format!("it failed: {failed}"));
        }
    }
    line("asleep", halves.join("; then "));

    // The battery.
    if let Some(d) = drain(sleep) {
        let high = if d.percent_an_hour > HIGH_PERCENT_AN_HOUR {
            ", high"
        } else {
            ""
        };
        let while_ = if d.suspended_only {
            "; while suspended"
        } else {
            ":"
        };
        line(
            "battery",
            format!(
                "{} to {}{while_} {:.1}% an hour ({:.2} W){high}",
                percent(d.from_percent),
                percent(d.to_percent),
                d.percent_an_hour,
                d.watts
            ),
        );
    }

    // The wake.
    if sleep.woke().is_some() {
        let last = sleep.parts.last().unwrap();
        let mut text = woken_by(sleep);
        let suspend = sleep.parts.iter().rev().find(|p| p.action != "hibernate");
        if let Some(k) = suspend
            .map(|p| &p.kernel)
            .filter(|_| last.action != "hibernate")
        {
            if let (Some(from), Some(to)) = (k.resuming, k.exited) {
                text += &format!(
                    "; the devices were back in {}",
                    length(to.saturating_sub(from))
                );
            }
        }
        if let (Some(fingerprint), Some(woke)) = (sleep.fingerprint, sleep.woke()) {
            text += &format!(
                "; the fingerprint reader listened {} after",
                length(fingerprint.saturating_sub(woke))
            );
        }
        line("woke", text);
        // The suspend half of a suspend-then-hibernate ended for its timer.
        if sleep.parts.len() > 1 && sleep.parts[0].action == "suspend" {
            if let Some(len) = sleep.parts[0].length() {
                line(
                    "hibernated",
                    format!("by its timer, after {} suspended on battery", length(len)),
                );
            }
        }
    }
    let off = first.before.text("WAKE_OFF").unwrap_or("");
    let quieted: Vec<String> = off
        .split(';')
        .filter_map(|w| {
            w.split_once('=')
                .map(|(n, l)| device(n, l))
                .or((!w.is_empty()).then(|| w.to_owned()))
        })
        .collect();
    if !quieted.is_empty() {
        line(
            "could not wake",
            format!("{} (the lid was shut)", quieted.join(", ")),
        );
    }
    let problems: Vec<&String> = sleep
        .parts
        .iter()
        .flat_map(|p| &p.kernel.problems)
        .collect();
    for problem in problems.iter().take(3) {
        line("kernel error", problem.to_string());
    }
    for (n, why) in likely_why(sleep).into_iter().enumerate() {
        line(if n == 0 { "likely why" } else { "" }, why);
    }
    out
}

/// What the computer's sleep is, from /sys/power/mem_sleep: "s2idle (the
/// firmware offers no S3)", "deep (S3), of s2idle and deep".
pub fn sleep_kind(mem_sleep: &str) -> Option<String> {
    let offered: Vec<&str> = mem_sleep
        .split_whitespace()
        .map(|w| w.trim_matches(|c| c == '[' || c == ']'))
        .collect();
    let chosen = mem_sleep
        .split_whitespace()
        .find(|w| w.starts_with('['))
        .map(|w| w.trim_matches(|c| c == '[' || c == ']'))
        .or(offered.first().copied())?;
    let name = |m: &str| match m {
        "s2idle" => "s2idle (S0ix)".to_owned(),
        "deep" => "deep (S3)".to_owned(),
        other => other.to_owned(),
    };
    let mut text = name(chosen);
    if !offered.contains(&"deep") {
        text += ", the only one: the firmware offers no S3";
    } else if offered.len() > 1 {
        text += &format!(", of {}", offered.join(" and "));
    }
    Some(text)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::sleeps::sleeps;
    use crate::sleeps::tests::{night, Script, NIGHT};
    use crate::time::{utc, SECOND};

    #[test]
    fn a_good_night_in_plain_words() {
        let sleep = &sleeps(&night().entries)[0];
        let text = describe(sleep, &utc);
        let expected = "\
Wed 2 Dec 23:00 to Thu 3 Dec 07:00, 8 h 0 min, on battery
  went to sleep  0.90 s after the lid shut; locked 0.30 s after it
  asleep         2 h 0 min suspended, in deep sleep (S0ix) 97% of it; then 6 h 0 min hibernated
  battery        89% to 88%; while suspended 0.3% an hour (0.30 W)
  woke           the lid opening; the fingerprint reader listened 1.4 s after
  hibernated     by its timer, after 2 h 0 min suspended on battery
  could not wake the keyboard, USB Receiver (the lid was shut)
";
        assert_eq!(text, expected, "\n{text}");
    }

    #[test]
    fn a_night_out_of_deep_sleep_with_the_nvidia_card_says_why() {
        let mut s = Script::new();
        let t = NIGHT;
        let morning = t + 8 * HOUR;
        s.logind(t, "Lid closed.")
            .lock(t + 200_000, "secure=true")
            .hook(
                t + SECOND,
                &[
                    ("PHASE", "pre"),
                    ("ACTION", "suspend"),
                    ("MODE", "s2idle"),
                    ("AC", "no"),
                    ("ENERGY", "80000000"),
                    ("ENERGY_FULL", "90000000"),
                    ("S0IX_US", "0"),
                    ("SCI", "100"),
                    ("DGPU", "0000:01:00.0 nvidia suspended"),
                    ("NVIDIA_S0IX", "0"),
                ],
            )
            .kernel(morning, 0, "PM: suspend entry (s2idle)")
            .kernel(
                morning,
                1,
                "intel_pmc_core INT33A1:00: CPU did not enter SLP_S0!!! (S0ix cnt=0)",
            )
            .kernel(
                morning,
                1,
                "intel_pmc_core INT33A1:00: SLP_S0_DBG: PCIe link not in L1",
            )
            .hook(
                morning + SECOND,
                &[
                    ("PHASE", "post"),
                    ("ACTION", "suspend"),
                    ("AC", "no"),
                    ("ENERGY", "50000000"),
                    ("ENERGY_FULL", "90000000"),
                    ("S0IX_US", "0"),
                    ("SCI", "400"),
                    ("WAKE_IRQ", "1"),
                    ("WAKE_IRQ_NAME", "i8042"),
                    ("WAKERS", "3|serio0|AT Translated Set 2 keyboard;1|AC|AC"),
                ],
            );
        let sleep = &sleeps(&s.entries)[0];
        assert_eq!(depth(&sleep.parts[0]), Depth::Deep(0.0));
        let d = drain(sleep).unwrap();
        assert!((d.percent_an_hour - 4.17).abs() < 0.01, "{d:?}");
        assert!((d.watts - 3.75).abs() < 0.01, "{d:?}");
        let text = describe(sleep, &utc);
        assert!(
            text.contains("8 h 0 min suspended, never in deep sleep (S0ix)"),
            "{text}"
        );
        assert!(
            text.contains("89% to 56%: 4.2% an hour (3.75 W), high"),
            "{text}"
        );
        assert!(
            text.contains("woke           the keyboard; the most events: the keyboard (3)"),
            "{text}"
        );
        assert!(
            text.contains(
                "likely why     The kernel said: CPU did not enter SLP_S0!!! (S0ix cnt=0)"
            ),
            "{text}"
        );
        assert!(text.contains("SLP_S0_DBG: PCIe link not in L1"), "{text}");
        assert!(text.contains("NVreg_EnableS0ixPowerManagement=1"), "{text}");
        // 300 in 8 h is 37.5 an hour.
        assert!(text.contains("stirred it 300 times (38 an hour)"), "{text}");
    }

    // A suspend-then-hibernate night: 2 h suspended at 3 W, then 6 h
    // hibernated at next to nothing. Over the whole 8 h that is under 1% an
    // hour; the suspend's own rate is high, and is what is said and judged.
    #[test]
    fn a_hibernate_does_not_thin_out_the_rate_while_suspended() {
        let mut s = Script::new();
        let t = NIGHT;
        // 97% of the 2 h in S0ix: deep, so only the rate is wrong.
        let half = |phase: &'static str, action: &'static str, energy: &'static str| {
            [
                ("PHASE", phase),
                ("ACTION", action),
                ("MODE", "s2idle"),
                ("AC", "no"),
                ("ENERGY", energy),
                ("ENERGY_FULL", "90000000"),
                ("S0IX_US", if phase == "pre" { "0" } else { "6984000000" }),
            ]
        };
        s.hook(t, &half("pre", "suspend", "80000000"))
            .hook(t + 2 * HOUR, &half("post", "suspend", "74000000"))
            .hook(t + 2 * HOUR + SECOND, &half("pre", "hibernate", "74000000"))
            .hook(t + 8 * HOUR, &half("post", "hibernate", "73700000"));
        let sleep = &sleeps(&s.entries)[0];
        assert_eq!(sleep.parts.len(), 2);
        let d = drain(sleep).unwrap();
        assert!(d.suspended_only, "{d:?}");
        assert!((d.watts - 3.0).abs() < 0.01, "{d:?}");
        assert!((d.percent_an_hour - 3.33).abs() < 0.01, "{d:?}");
        let text = describe(sleep, &utc);
        assert!(
            text.contains("battery        89% to 82%; while suspended 3.3% an hour (3.00 W), high"),
            "{text}"
        );
        assert!(
            text.contains("likely why     It slept deeply, so the battery went to something outside the processor"),
            "{text}"
        );
    }

    #[test]
    fn plugged_in_counts_no_drain_and_names_no_culprit() {
        let mut s = Script::new();
        let t = NIGHT;
        s.hook(
            t,
            &[
                ("PHASE", "pre"),
                ("ACTION", "suspend"),
                ("AC", "yes"),
                ("ENERGY", "80000000"),
                ("ENERGY_FULL", "90000000"),
                ("S0IX_US", "0"),
            ],
        )
        .hook(
            t + HOUR,
            &[
                ("PHASE", "post"),
                ("ACTION", "suspend"),
                ("AC", "yes"),
                ("ENERGY", "90000000"),
                ("ENERGY_FULL", "90000000"),
                ("S0IX_US", "0"),
            ],
        );
        let sleep = &sleeps(&s.entries)[0];
        assert_eq!(drain(sleep), None);
        assert!(likely_why(sleep).is_empty());
        assert!(describe(sleep, &utc)
            .starts_with("Wed 2 Dec 23:00 to Thu 3 Dec 00:00, 1 h 0 min, plugged in\n"));
    }

    #[test]
    fn a_sleep_that_never_woke_says_when_the_computer_started_again() {
        let mut s = Script::new();
        s.hook(NIGHT, &[("PHASE", "pre"), ("ACTION", "hibernate")])
            .new_boot(NIGHT + 9 * HOUR);
        let text = describe(&sleeps(&s.entries)[0], &utc);
        assert!(
            text.starts_with(
                "Wed 2 Dec 23:00: it never woke; the computer started afresh at Thu 3 Dec 08:00"
            ),
            "{text}"
        );
    }

    #[test]
    fn s3_and_amd_counters_are_deep_sleep_too() {
        let mut s = Script::new();
        s.hook(
            NIGHT,
            &[("PHASE", "pre"), ("ACTION", "suspend"), ("MODE", "deep")],
        )
        .hook(NIGHT + HOUR, &[("PHASE", "post"), ("ACTION", "suspend")])
        .hook(
            NIGHT + 2 * HOUR,
            &[
                ("PHASE", "pre"),
                ("ACTION", "suspend"),
                ("MODE", "s2idle"),
                ("HW_SLEEP_TOTAL_US", "100"),
            ],
        )
        .hook(
            NIGHT + 3 * HOUR,
            &[
                ("PHASE", "post"),
                ("ACTION", "suspend"),
                ("HW_SLEEP_TOTAL_US", &(100 + HOUR / 2).to_string()),
            ],
        );
        let found = sleeps(&s.entries);
        assert_eq!(depth(&found[0].parts[0]), Depth::S3);
        assert_eq!(depth(&found[1].parts[0]), Depth::Deep(0.5));
    }

    #[test]
    fn a_device_is_named_as_a_person_knows_it_and_in_words_alone() {
        assert_eq!(
            device("serio0", "AT Translated Set 2 keyboard"),
            "the keyboard"
        );
        assert_eq!(device("serio1", "TPPS/2 Elan TrackPoint"), "the TrackPoint");
        assert_eq!(device("serio0", ""), "the keyboard or TrackPoint (serio0)");
        assert_eq!(
            device("i2c-ELAN067A:00", "ELAN067A:00 04F3:3197 Touchpad"),
            "the touchpad"
        );
        assert_eq!(device("3-1", "USB\x1b[2J Receiver\r"), "USB[2J Receiver");
        assert_eq!(device("3-1", ""), "3-1");
    }

    #[test]
    fn the_sleep_the_firmware_offers_in_words() {
        assert_eq!(
            sleep_kind("[s2idle]").unwrap(),
            "s2idle (S0ix), the only one: the firmware offers no S3"
        );
        assert_eq!(
            sleep_kind("s2idle [deep]").unwrap(),
            "deep (S3), of s2idle and deep"
        );
        assert_eq!(
            sleep_kind("[s2idle] deep").unwrap(),
            "s2idle (S0ix), of s2idle and deep"
        );
        assert_eq!(sleep_kind(""), None);
    }

    #[test]
    fn a_lock_that_was_not_up_is_said_loudly() {
        let mut s = Script::new();
        s.logind(NIGHT, "Lid closed.")
            .session(NIGHT + 36 * SECOND)
            .hook(
                NIGHT + 37 * SECOND,
                &[("PHASE", "pre"), ("ACTION", "suspend")],
            )
            .hook(NIGHT + HOUR, &[("PHASE", "post"), ("ACTION", "suspend")]);
        let text = describe(&sleeps(&s.entries)[0], &utc);
        assert!(
            text.contains("37 s after the lid shut; NOT locked"),
            "{text}"
        );
    }
}
