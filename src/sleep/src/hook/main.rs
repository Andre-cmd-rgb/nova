//! nova-sleep, installed at /usr/lib/systemd/system-sleep/nova-sleep.
//! systemd-sleep runs it as root just before each sleep (`pre`) and just
//! after the wake (`post`); its second argument is the sleep asked for, and
//! SYSTEMD_SLEEP_ACTION the half of it being done: a suspend-then-hibernate
//! runs it around its suspend, then again around its hibernate. On every
//! computer Nova runs on.
//!
//! - It writes down what `nova sleep report` reads, an entry in the journal
//!   before and after (SYSLOG_IDENTIFIER=nova-sleep, the NOVA_SLEEP_
//!   fields): the battery, the processor's deep-sleep counters, the
//!   firmware's interrupts, and after the wake what woke it.
//! - With the lid shut, a lid that wakes the computer, and no other display,
//!   the keyboard, the touchpad and USB devices cannot wake it: a key the
//!   panel presses in a bag, a mouse moved on the desk. Opening the lid, the
//!   power button and the timers still do. Each is put back after the wake.
//!   A USB network adapter keeps its wake: it has one only where its
//!   Wake-on-LAN was turned on, which is asked for on purpose.
//! - It has the kernel say more of the sleep: why it missed its deep sleep
//!   (Intel's warn_on_s0ix_failures, which names what kept the processor
//!   up) and, for the sleep alone, its own sleep messages
//!   (pm_debug_messages): the interrupt that woke it, where the suspend ends
//!   and the resume starts, and each time the firmware stirred it and it
//!   slept on.
//!
//! systemd-sleep waits for it before the sleep and again before it tells
//! the system it is awake (logind's PrepareForSleep(false), on which the
//! network and the fingerprint reader come back), so it is a program of its
//! own that starts nothing: it was a bash script that started some 450
//! processes a sleep on a /sys the size of the P1's, about 0.1 s each half,
//! where this takes 2 to 3 ms (docs/performance.md). Nothing of it is left
//! to run after it ends: systemd stops what is left of
//! systemd-suspend.service when the hook returns, so a log detached from it
//! would be killed, or waited for all the same.
//!
//! It talks to no service: it reads and writes files and sends one datagram
//! to the journal, each read that can wait on the firmware (the battery,
//! the lid, the charger) and the journal given a time limit, and it fails
//! nothing, as the sleep goes on whatever happens here: a value it cannot
//! read (a counter this computer lacks, a device gone) is left out of the
//! entry, never the rest of it. Missing, it leaves the sleep as systemd
//! does it, with no entry and every wake-up as it was.
//!
//! NOVA_SYS, NOVA_PROC, NOVA_RUN and NOVA_SLEEP_JOURNAL (a file the entry
//! goes to in place of the journal) are test seams (tests/unit/sleep/
//! hook.bats), read only when not root (`Places`, and its test here).

mod ac;
mod files;
mod journal;
mod label;

use std::env;
use std::os::unix::ffi::OsStringExt;
use std::process::ExitCode;
use std::sync::mpsc;
use std::time::Duration;

use files::{
    append_line, digits, exists, glob, is_link, join, last, link_name, mkdir_p, number, physical,
    read_all, read_file, read_slow, readable, remove, whole_lines, writable, write,
};
use label::label;

/// The kernel's switches on for the sleep alone: the name its value from
/// before is kept under in the run folder, and the file.
const SWITCHES: &[(&str, &str)] = &[
    ("pm-debug", "power/pm_debug_messages"),
    (
        "s0ix-warn",
        "module/intel_pmc_core/parameters/warn_on_s0ix_failures",
    ),
];

struct Hook {
    sys: Vec<u8>,
    proc: Vec<u8>,
    run: Vec<u8>,
    fields: Vec<(Vec<u8>, Vec<u8>)>,
}

/// <text> with a part of it, <needle>.
fn has(text: &[u8], needle: &[u8]) -> bool {
    text.windows(needle.len()).any(|w| w == needle)
}

/// The first `\[([a-z0-9]+)\]` of <text>: the bracketed one.
fn bracketed(text: &[u8]) -> Option<&[u8]> {
    (0..text.len()).find_map(|at| {
        let rest = text[at..].strip_prefix(b"[")?;
        let n = rest
            .iter()
            .take_while(|b| b.is_ascii_lowercase() || b.is_ascii_digit())
            .count();
        (n > 0 && rest.get(n) == Some(&b']')).then(|| &rest[..n])
    })
}

/// The words of a line as bash's `read -r first rest` splits it: the first,
/// and the rest without the blanks around it.
fn first_and_rest(line: &[u8]) -> (&[u8], &[u8]) {
    let blank = |b: &u8| *b == b' ' || *b == b'\t';
    let line = &line[line.iter().take_while(|b| blank(b)).count()..];
    let end = line.iter().position(blank).unwrap_or(line.len());
    let (first, rest) = line.split_at(end);
    let rest = &rest[rest.iter().take_while(|b| blank(b)).count()..];
    let keep = rest.len() - rest.iter().rev().take_while(|b| blank(b)).count();
    (first, &rest[..keep])
}

/// The name in /proc/interrupts of interrupt <irq>: the line's words after
/// the one that says how it fires (`1-edge`), or its last word.
fn irq_name(interrupts: &[u8], irq: &[u8]) -> Vec<u8> {
    let wanted = [irq, b":"].concat();
    for line in interrupts.split(|&b| b == b'\n') {
        let words: Vec<&[u8]> = line
            .split(|&b| b == b' ' || b == b'\t')
            .filter(|w| !w.is_empty())
            .collect();
        if words.first() != Some(&&wanted[..]) {
            continue;
        }
        let fires = |w: &&[u8]| {
            [&b"-edge"[..], b"-level", b"-fasteoi", b"-simple"]
                .iter()
                .any(|end| w.ends_with(end))
        };
        let start = words
            .iter()
            .skip(1)
            .position(fires)
            .map_or(words.len() - 1, |at| at + 2);
        return words.get(start..).unwrap_or_default().join(&b' ');
    }
    Vec::new()
}

/// The wake-ups <found> counted, "<events>|<name>|<what it is>", the most
/// first (as `sort -t'|' -k1,1nr`: a tie in C's order of the whole line),
/// four at most, ';' between.
fn most_first(mut found: Vec<(i64, Vec<u8>)>) -> Vec<u8> {
    found.sort_by(|a, b| b.0.cmp(&a.0).then_with(|| a.1.cmp(&b.1)));
    let shown: Vec<Vec<u8>> = found.into_iter().take(4).map(|(_, line)| line).collect();
    shown.join(&b';')
}

impl Hook {
    fn field(&mut self, name: &str, value: &[u8]) {
        let value = value
            .iter()
            .map(|&b| if b == b'\n' { b' ' } else { b })
            .collect();
        self.fields
            .push(([b"NOVA_SLEEP_", name.as_bytes()].concat(), value));
    }

    fn sys(&self, rel: &str) -> Vec<u8> {
        join(&self.sys, rel.as_bytes())
    }

    /// The suspend the kernel uses: the bracketed one of mem_sleep.
    fn mem_sleep(&mut self) {
        let offered = read_file(&self.sys("power/mem_sleep"));
        if let Some(mode) = bracketed(&offered) {
            let mode = mode.to_vec();
            self.field("MODE", &mode);
        }
    }

    /// Whether it runs on its charger, as systemd-ac-power says it: a
    /// second at most, as the supplies' files can wait on the firmware.
    fn ac(&mut self) {
        let sys = self.sys.clone();
        let (tx, rx) = mpsc::channel();
        let spawned = std::thread::Builder::new().spawn(move || {
            let _ = tx.send(ac::on_ac_power(&sys));
        });
        let on_ac = match spawned {
            Ok(_) => rx.recv_timeout(Duration::from_secs(1)).unwrap_or(false),
            Err(_) => ac::on_ac_power(&self.sys),
        };
        self.field("AC", if on_ac { &b"yes"[..] } else { &b"no"[..] });
    }

    /// Every battery of the computer's own (a mouse's says scope Device),
    /// added up, in µWh: energy where the battery gives it, charge times the
    /// design voltage where it gives that instead.
    fn battery(&mut self) {
        let (mut energy, mut capacity, mut found) = (0i64, 0i64, false);
        let mut percent = Vec::new();
        for supply in glob(&self.sys("class/power_supply"), |_| true) {
            let at = |name: &str| join(&supply, name.as_bytes());
            if read_file(&at("type")) != b"Battery" || read_file(&at("scope")) == b"Device" {
                continue;
            }
            let now = read_slow(&at("energy_now"));
            let full = read_slow(&at("energy_full"));
            let (now, full) = if digits(&now) && digits(&full) {
                (number(&now), number(&full))
            } else {
                let charge = read_slow(&at("charge_now"));
                let full = read_slow(&at("charge_full"));
                let volts = read_slow(&at("voltage_min_design"));
                if !(digits(&charge) && digits(&full) && digits(&volts)) {
                    continue;
                }
                let volts = number(&volts).wrapping_div(1000);
                (
                    number(&charge).wrapping_mul(volts).wrapping_div(1000),
                    number(&full).wrapping_mul(volts).wrapping_div(1000),
                )
            };
            energy = energy.wrapping_add(now);
            capacity = capacity.wrapping_add(full);
            found = true;
            if percent.is_empty() {
                percent = read_slow(&at("capacity"));
            }
        }
        if !found {
            return;
        }
        self.field("ENERGY", energy.to_string().as_bytes());
        self.field("ENERGY_FULL", capacity.to_string().as_bytes());
        if capacity != 0 {
            let share = energy
                .wrapping_mul(100)
                .wrapping_add(capacity.wrapping_div(2))
                .wrapping_div(capacity);
            percent = share.to_string().into_bytes();
        }
        self.field("PERCENT", &percent);
    }

    fn counters(&mut self) {
        // Intel's: how long the whole platform was in S0ix, and the
        // processor in its deepest package state, by the firmware's own
        // counters (LPIT).
        for (name, file) in [
            (
                "S0IX_US",
                "devices/system/cpu/cpuidle/low_power_idle_system_residency_us",
            ),
            (
                "PC10_US",
                "devices/system/cpu/cpuidle/low_power_idle_cpu_residency_us",
            ),
            // What the platform's driver (amd_pmc, intel_pmc_core) says the
            // hardware slept, in all: an AMD processor's way to say it.
            ("HW_SLEEP_TOTAL_US", "power/suspend_stats/total_hw_sleep"),
        ] {
            let value = read_file(&self.sys(file));
            if !value.is_empty() {
                self.field(name, &value);
            }
        }
        // The firmware's interrupts so far (ACPI's SCI): each one in a sleep
        // stirred the processor out of it, for the lid, the charger, the
        // battery's news or nothing at all.
        let sci = read_file(&self.sys("firmware/acpi/interrupts/sci"));
        let (count, _) = first_and_rest(&sci);
        if digits(count) {
            let count = count.to_vec();
            self.field("SCI", &count);
        }
    }

    fn lid(&self) -> Option<&'static [u8]> {
        for lid in glob(&join(&self.proc, b"acpi/button/lid"), |_| true) {
            let state = join(&lid, b"state");
            if !readable(&state) {
                continue;
            }
            let closed = has(&read_slow(&state), b"closed");
            return Some(if closed { &b"closed"[..] } else { &b"open"[..] });
        }
        None
    }

    /// The displays plugged in, counted as logind counts them for its docked
    /// check: a connector but the panel's own, enabled, and not said to be
    /// disconnected ("unknown" counts).
    fn external_displays(&self) -> usize {
        let connectors = glob(&self.sys("class/drm"), |n| {
            n.strip_prefix(b"card")
                .is_some_and(|rest| rest.contains(&b'-'))
        });
        connectors
            .iter()
            .filter(|c| {
                let name = last(c);
                if [&b"-eDP-"[..], b"-LVDS-", b"-DSI-"]
                    .iter()
                    .any(|panel| has(name, panel))
                {
                    return false;
                }
                let status = join(c, b"status");
                if !readable(&status) {
                    return false;
                }
                let enabled = read_file(&join(c, b"enabled"));
                (enabled.is_empty() || enabled == b"enabled")
                    && read_file(&status) != b"disconnected"
            })
            .count()
    }

    /// A discrete graphics card, and how it was: its driver and whether it
    /// slept, as the kernel has them (nothing here reads the card itself,
    /// which would wake it). For a card with NVIDIA's driver, whether that
    /// driver may let the processor reach S0ix
    /// (NVreg_EnableS0ixPowerManagement): with it off, a card on the bus
    /// keeps the platform out of it the whole night.
    fn discrete_gpu(&mut self) {
        let mut cards = Vec::new();
        for device in glob(&self.sys("bus/pci/devices"), |_| true) {
            let at = |name: &str| join(&device, name.as_bytes());
            if !read_file(&at("class")).starts_with(b"0x03") || read_file(&at("boot_vga")) == b"1" {
                continue;
            }
            let driver = if is_link(&at("driver")) {
                link_name(&at("driver"))
            } else {
                b"none".to_vec()
            };
            cards.push(
                [
                    last(&device),
                    b" ",
                    &driver,
                    b" ",
                    &read_file(&at("power/runtime_status")),
                ]
                .concat(),
            );
        }
        if cards.is_empty() {
            return;
        }
        self.field("DGPU", &cards.join(&b';'));
        let mut s0ix =
            read_file(&self.sys("module/nvidia/parameters/NVreg_EnableS0ixPowerManagement"));
        if s0ix.is_empty() {
            // `sed -n 's/^EnableS0ixPowerManagement: *//p'`, every such line.
            let params = read_all(&join(&self.proc, b"driver/nvidia/params")).unwrap_or_default();
            let said: Vec<&[u8]> = params
                .split(|&b| b == b'\n')
                .filter_map(|line| line.strip_prefix(b"EnableS0ixPowerManagement:"))
                .map(|value| &value[value.iter().take_while(|&&b| b == b' ').count()..])
                .collect();
            s0ix = said.join(&b'\n');
            while s0ix.last() == Some(&b'\n') {
                s0ix.pop();
            }
        }
        if !s0ix.is_empty() {
            self.field("NVIDIA_S0IX", &s0ix);
        }
    }

    /// The keyboard, touchpad and USB devices that may wake the computer, a
    /// path each: USB devices (a mouse, its receiver, a hub, a USB
    /// keyboard), the keyboard and TrackPoint on the i8042 (serio), and I2C
    /// touchpads.
    fn wakers_to_quiet(&self) -> Vec<Vec<u8>> {
        let mut wakers = Vec::new();
        for bus in ["bus/usb/devices", "bus/serio/devices", "bus/i2c/devices"] {
            for device in glob(&self.sys(bus), |_| true) {
                if read_file(&join(&device, b"power/wakeup")) != b"enabled" {
                    continue;
                }
                // A network adapter's wake is its Wake-on-LAN, on only when
                // asked for.
                if has(&device, b"/usb/devices/") && has_network(&device) {
                    continue;
                }
                if has(&device, b"/i2c/devices/") {
                    let driver = join(&device, b"driver");
                    let driver = if is_link(&driver) {
                        link_name(&driver)
                    } else {
                        Vec::new()
                    };
                    if !driver.starts_with(b"i2c_hid") {
                        continue;
                    }
                }
                wakers.push(device);
            }
        }
        wakers
    }

    /// Whether opening the lid wakes the computer: then nothing else need.
    fn lid_wakes(&self) -> bool {
        glob(&self.sys("class/input"), |n| n.starts_with(b"input"))
            .iter()
            .filter(|input| read_file(&join(input, b"name")) == b"Lid Switch")
            .any(|input| read_file(&join(input, b"device/power/wakeup")) == b"enabled")
    }

    /// The list of what it turned off is added to, never begun again: a
    /// sleep whose wake never came to put them back (a second "pre" with no
    /// "post" between) leaves its devices on it, to be put back at the next
    /// wake.
    fn quiet_wakers(&mut self, lid: Option<&[u8]>, displays: usize) {
        if lid != Some(&b"closed"[..]) || !self.lid_wakes() || displays != 0 || !mkdir_p(&self.run)
        {
            return;
        }
        let list = join(&self.run, b"wake-off");
        let mut quieted = Vec::new();
        for device in self.wakers_to_quiet() {
            if write(&join(&device, b"power/wakeup"), b"disabled\n") {
                append_line(&list, &device);
                quieted.push([last(&device), b"=", &label(&device)].concat());
            }
        }
        if !quieted.is_empty() {
            self.field("WAKE_OFF", &quieted.join(&b';'));
        }
    }

    fn restore_wakers(&self) {
        let list = join(&self.run, b"wake-off");
        if !readable(&list) {
            return;
        }
        let devices = read_all(&list).unwrap_or_default();
        for device in whole_lines(&devices) {
            let wakeup = join(device, b"power/wakeup");
            if exists(&wakeup) {
                write(&wakeup, b"enabled\n");
            }
        }
        remove(&list);
    }

    /// Each wakeup source's count of events, to tell after the wake which
    /// had some: "<name> <count>" a line.
    fn snapshot_wakeups(&self) {
        if !mkdir_p(&self.run) {
            return;
        }
        let mut snapshot = Vec::new();
        for source in glob(&self.sys("class/wakeup"), |n| n.starts_with(b"wakeup")) {
            let count = join(&source, b"event_count");
            if readable(&count) {
                snapshot
                    .extend_from_slice(&[last(&source), b" ", &read_file(&count), b"\n"].concat());
            }
        }
        write(&join(&self.run, b"wakeups"), &snapshot);
    }

    /// The wakeup sources with events since the snapshot, the most first,
    /// four at most: "<events>|<name>|<what it is>" each, ';' between.
    fn woken_by(&mut self) {
        let snapshot = join(&self.run, b"wakeups");
        if !readable(&snapshot) {
            return;
        }
        let text = read_all(&snapshot).unwrap_or_default();
        let mut found = Vec::new();
        for line in whole_lines(&text) {
            let (source, before) = first_and_rest(line);
            let dir = join(&self.sys("class/wakeup"), source);
            let count = read_file(&join(&dir, b"event_count"));
            if !digits(&count) || !digits(before) {
                continue;
            }
            let (count, before) = (number(&count), number(before));
            if count <= before {
                continue;
            }
            let name = read_file(&join(&dir, b"name"));
            let device = join(&dir, b"device");
            let device = if exists(&device) {
                label(&physical(&device).unwrap_or_default())
            } else {
                name.clone()
            };
            let name: Vec<u8> = name
                .iter()
                .map(|&b| if b == b';' || b == b'|' { b' ' } else { b })
                .collect();
            let events = count.wrapping_sub(before);
            found.push((
                events,
                [events.to_string().as_bytes(), b"|", &name, b"|", &device].concat(),
            ));
        }
        remove(&snapshot);
        if !found.is_empty() {
            self.field("WAKERS", &most_first(found));
        }
    }

    /// The interrupt that ended the sleep, as the kernel kept it, and its
    /// name in /proc/interrupts.
    fn wake_irq(&mut self) {
        let irq = read_file(&self.sys("power/pm_wakeup_irq"));
        if !digits(&irq) {
            return;
        }
        self.field("WAKE_IRQ", &irq);
        let interrupts = read_all(&join(&self.proc, b"interrupts")).unwrap_or_default();
        let name = irq_name(&interrupts, &irq);
        if !name.is_empty() {
            self.field("WAKE_IRQ_NAME", &name);
        }
    }

    /// Each switch on for the sleep alone: its value from before kept in the
    /// run folder, unless an earlier sleep's is kept still (one whose wake
    /// never came to put it back), and put back after the wake.
    fn kernel_says_more(&self) {
        if !mkdir_p(&self.run) {
            return;
        }
        for (kept, file) in SWITCHES {
            let file = self.sys(file);
            if !writable(&file) {
                continue;
            }
            let kept = join(&self.run, kept.as_bytes());
            if !exists(&kept) {
                write(&kept, &read_file(&file));
            }
            write(&file, b"1\n");
        }
    }

    fn kernel_says_as_before(&self) {
        for (kept, file) in SWITCHES {
            let kept = join(&self.run, kept.as_bytes());
            if !readable(&kept) {
                continue;
            }
            write(&self.sys(file), &read_all(&kept).unwrap_or_default());
            remove(&kept);
        }
    }
}

/// `compgen -G "$device/*/net/*"`: whether one of the device's interfaces
/// is a network adapter.
fn has_network(device: &[u8]) -> bool {
    glob(device, |_| true)
        .iter()
        .any(|interface| !glob(&join(interface, b"net"), |_| true).is_empty())
}

/// Where it reads and writes: /sys, /proc, its run folder, and a file its
/// entry goes to in place of the journal (none: the journal).
struct Places {
    sys: Vec<u8>,
    proc: Vec<u8>,
    run: Vec<u8>,
    journal: Vec<u8>,
}

impl Places {
    /// The real ones, or the test seams' that <var> gives (NOVA_SYS,
    /// NOVA_PROC, NOVA_RUN, NOVA_SLEEP_JOURNAL), never as root: a root shell
    /// with one left exported (`sudo -E`) would have the hook write where it
    /// names.
    fn new(var: impl Fn(&str) -> Option<std::ffi::OsString>, root: bool) -> Places {
        let seam = |name: &str, default: &[u8]| -> Vec<u8> {
            var(name)
                .filter(|v| !root && !v.is_empty())
                .map_or_else(|| default.to_vec(), |v| v.into_vec())
        };
        Places {
            sys: seam("NOVA_SYS", b"/sys"),
            proc: seam("NOVA_PROC", b"/proc"),
            run: seam("NOVA_RUN", b"/run/nova/sleep"),
            journal: seam("NOVA_SLEEP_JOURNAL", b""),
        }
    }
}

fn main() -> ExitCode {
    let args: Vec<Vec<u8>> = env::args_os().skip(1).map(|a| a.into_vec()).collect();
    let phase = args.first().cloned().unwrap_or_default();
    let operation = args.get(1).cloned().unwrap_or_default();
    let action = env::var_os("SYSTEMD_SLEEP_ACTION")
        .map(|a| a.into_vec())
        .filter(|a| !a.is_empty())
        .unwrap_or_else(|| operation.clone());
    let pre = match &phase[..] {
        b"pre" => true,
        b"post" => false,
        _ => return ExitCode::SUCCESS,
    };
    let places = Places::new(|name| env::var_os(name), files::root());
    let mut hook = Hook {
        sys: places.sys,
        proc: places.proc,
        run: places.run,
        fields: Vec::new(),
    };

    hook.field("PHASE", &phase);
    hook.field("OPERATION", &operation);
    hook.field("ACTION", &action);
    hook.mem_sleep();
    hook.ac();
    hook.battery();
    hook.counters();
    let lid = hook.lid();
    if let Some(lid) = lid {
        hook.field("LID", lid);
    }
    let displays = hook.external_displays();
    hook.field("DISPLAYS", displays.to_string().as_bytes());
    hook.discrete_gpu();

    let mut message;
    if pre {
        hook.quiet_wakers(lid, displays);
        hook.snapshot_wakeups();
        hook.kernel_says_more();
        message = b"Going to sleep (".to_vec();
    } else {
        hook.wake_irq();
        hook.woken_by();
        hook.restore_wakers();
        for (name, file) in [
            ("HW_SLEEP_US", "power/suspend_stats/last_hw_sleep"),
            ("FAILED", "power/suspend_stats/fail"),
        ] {
            let value = read_file(&hook.sys(file));
            if !value.is_empty() {
                hook.field(name, &value);
            }
        }
        hook.kernel_says_as_before();
        message = b"Woke from sleep (".to_vec();
    }
    message.extend_from_slice(&action);
    message.push(b')');
    for (name, value) in &hook.fields {
        if name == b"NOVA_SLEEP_PERCENT" && !value.is_empty() {
            message.extend_from_slice(&[b", battery ", &value[..], b"%"].concat());
        }
    }

    let mut entry = vec![
        (b"MESSAGE".to_vec(), message),
        (b"SYSLOG_IDENTIFIER".to_vec(), b"nova-sleep".to_vec()),
        (b"PRIORITY".to_vec(), b"6".to_vec()),
    ];
    entry.append(&mut hook.fields);
    if places.journal.is_empty() {
        let _ = journal::send(journal::SOCKET, &entry);
    } else {
        journal::append_to(&places.journal, &entry);
    }
    ExitCode::SUCCESS
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_test_seams_never_as_root() {
        let set = |name: &str| Some(std::ffi::OsString::from(format!("/scratch/{name}")));
        let user = Places::new(set, false);
        assert_eq!(user.sys, b"/scratch/NOVA_SYS");
        assert_eq!(user.proc, b"/scratch/NOVA_PROC");
        assert_eq!(user.run, b"/scratch/NOVA_RUN");
        assert_eq!(user.journal, b"/scratch/NOVA_SLEEP_JOURNAL");
        let root = Places::new(set, true);
        assert_eq!(root.sys, b"/sys");
        assert_eq!(root.proc, b"/proc");
        assert_eq!(root.run, b"/run/nova/sleep");
        assert_eq!(root.journal, b"");
        // Set but empty is not set.
        let empty = Places::new(|_| Some(std::ffi::OsString::new()), false);
        assert_eq!((empty.sys, empty.journal), (b"/sys".to_vec(), Vec::new()));
    }

    #[test]
    fn the_bracketed_sleep() {
        assert_eq!(bracketed(b"[s2idle] deep"), Some(&b"s2idle"[..]));
        assert_eq!(bracketed(b"s2idle [deep]"), Some(&b"deep"[..]));
        assert_eq!(bracketed(b"[] [Deep] [s2idle]"), Some(&b"s2idle"[..]));
        assert_eq!(bracketed(b"s2idle deep"), None);
    }

    #[test]
    fn words_as_read_splits_them() {
        assert_eq!(first_and_rest(b"    5000"), (&b"5000"[..], &b""[..]));
        assert_eq!(
            first_and_rest(b"5000  enabled "),
            (&b"5000"[..], &b"enabled"[..])
        );
        assert_eq!(
            first_and_rest(b"wakeup46 100"),
            (&b"wakeup46"[..], &b"100"[..])
        );
        assert_eq!(first_and_rest(b""), (&b""[..], &b""[..]));
    }

    #[test]
    fn an_interrupt_named_as_proc_says_it() {
        let interrupts = b"            CPU0       CPU1
   1:          0       1420  IR-IO-APIC    1-edge      i8042
   9:         12      90000  IR-IO-APIC    9-fasteoi   acpi
 156:          0          0  IR-PCI-MSI-0000:00:14.0    0-edge      xhci_hcd, other
 200:          0
 201:          0  odd";
        assert_eq!(irq_name(interrupts, b"1"), b"i8042");
        assert_eq!(irq_name(interrupts, b"156"), b"xhci_hcd, other");
        assert_eq!(irq_name(interrupts, b"201"), b"odd");
        assert_eq!(irq_name(interrupts, b"200"), b"0");
        assert_eq!(irq_name(interrupts, b"7"), b"");
    }

    #[test]
    fn the_most_events_first_and_a_tie_in_c_order() {
        let found = vec![
            (1, b"1|AC|AC".to_vec()),
            (3, b"3|serio0|keyboard".to_vec()),
            (1, b"1|AB|AB".to_vec()),
            (10, b"10|x|x".to_vec()),
            (2, b"2|y|y".to_vec()),
        ];
        assert_eq!(most_first(found), b"10|x|x;3|serio0|keyboard;2|y|y;1|AB|AB");
    }
}
