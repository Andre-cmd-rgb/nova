//! Whether the computer runs on its charger, decided as systemd-ac-power
//! decides it (systemd 262's on_ac_power(), src/shared/battery-util.c),
//! from the same files, without starting it: that program alone took about
//! 7 ms of each run of the hook, most of it loading systemd's own library.
//!
//! - Any supply that is no battery and reads online (1, 2, ...) means yes.
//!   A USB one counts only where one of its Type-C ports sinks power, or
//!   none says it sources: a laptop that powers a phone is not plugged in.
//! - Otherwise a battery of the computer's own discharging means no ("Full"
//!   or "Not charging" does not; one whose state it cannot read does).
//! - Otherwise yes: nothing says it runs from a battery.

use crate::files::{join, path, physical, read_all};

/// The value of a device's attribute, as systemd reads it: the file's text
/// without its trailing newlines; none for what is unreadable or a folder.
fn attribute(device: &[u8], name: &[u8]) -> Option<Vec<u8>> {
    let mut value = read_all(&join(device, name))?;
    while matches!(value.last(), Some(b'\n' | b'\r')) {
        value.pop();
    }
    Some(value)
}

/// The same as text, where it is text.
fn text(device: &[u8], name: &[u8]) -> Option<String> {
    String::from_utf8(attribute(device, name)?).ok()
}

/// The same, where systemd wants it "safe": valid UTF-8 and no control
/// character, or none.
fn safe(device: &[u8], name: &[u8]) -> Option<String> {
    let value = String::from_utf8(attribute(device, name)?).ok()?;
    (!value.chars().any(|c| (c as u32) < 0x20 || c == '\x7f')).then_some(value)
}

/// systemd's safe_atou(): a whole unsigned number that fits 32 bits, in
/// decimal, or in hex after 0x, or in octal after 0; leading blanks allowed.
fn unsigned(text: &str) -> Option<u32> {
    let text = text.trim_start_matches([' ', '\t', '\n', '\r', '\x0b', '\x0c']);
    let text = text.strip_prefix('+').unwrap_or(text);
    if let Some(hex) = text.strip_prefix("0x").or_else(|| text.strip_prefix("0X")) {
        return u32::from_str_radix(hex, 16).ok();
    }
    if text.len() > 1 && text.starts_with('0') {
        return u32::from_str_radix(&text[1..], 8).ok();
    }
    text.parse().ok()
}

/// systemd's parse_boolean().
fn boolean(text: &str) -> Option<bool> {
    match text.to_ascii_lowercase().as_str() {
        "1" | "yes" | "y" | "true" | "t" | "on" => Some(true),
        "0" | "no" | "n" | "false" | "f" | "off" => Some(false),
        _ => None,
    }
}

/// The device a supply belongs to: the nearest folder above it that is a
/// device (has a uevent file), within <sys>.
fn parent(sys: &[u8], device: &[u8]) -> Option<Vec<u8>> {
    let mut at = device.to_vec();
    loop {
        let cut = at.iter().rposition(|&b| b == b'/')?;
        at.truncate(cut);
        if at.len() <= sys.len() || !at.starts_with(sys) {
            return None;
        }
        if path(&join(&at, b"uevent")).exists() {
            return Some(at);
        }
    }
}

/// Whether a USB supply takes power in: one of the Type-C ports of its
/// device sinks it, or none says it sources it.
fn sinks(sys: &[u8], device: &[u8]) -> Option<bool> {
    let parent = parent(sys, device)?;
    let (mut source, mut sink) = (false, false);
    for port in crate::files::glob(&join(sys, b"class/typec"), |_| true) {
        let Some(port) = physical(&port) else {
            continue;
        };
        if port != parent && !port.starts_with(&join(&parent, b"")) {
            continue;
        }
        let Some(role) = safe(&port, b"power_role") else {
            continue;
        };
        if role.contains("[source]") {
            source = true;
        } else if role.contains("[sink]") {
            sink = true;
        }
    }
    Some(sink || !source)
}

/// battery_is_discharging(): a battery of the computer's own, there, and
/// discharging, or saying nothing of its state.
fn discharging(battery: &[u8]) -> bool {
    if attribute(battery, b"scope").as_deref() == Some(b"Device") {
        return false;
    }
    if text(battery, b"present").and_then(|p| boolean(&p)) == Some(false) {
        return false;
    }
    match safe(battery, b"status") {
        Some(status) => status == "Discharging",
        None => true,
    }
}

/// on_ac_power() over <sys>/class/power_supply.
pub fn on_ac_power(sys: &[u8]) -> bool {
    let sys = physical(sys).unwrap_or_else(|| sys.to_vec());
    let (mut online, mut on_battery) = (false, false);
    for supply in crate::files::glob(&join(&sys, b"class/power_supply"), |_| true) {
        let Some(device) = physical(&supply) else {
            continue;
        };
        let Some(kind) = safe(&device, b"type") else {
            continue;
        };
        if kind == "USB" && sinks(&sys, &device) != Some(true) {
            continue;
        }
        if kind == "Battery" {
            on_battery |= discharging(&device);
            continue;
        }
        if text(&device, b"online")
            .and_then(|o| unsigned(&o))
            .is_some_and(|o| o > 0)
        {
            online = true;
        }
    }
    online || !on_battery
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::fs;
    use std::os::unix::ffi::OsStrExt;

    struct Tree(std::path::PathBuf);

    impl Drop for Tree {
        fn drop(&mut self) {
            let _ = fs::remove_dir_all(&self.0);
        }
    }

    fn tree(name: &str) -> Tree {
        let dir = std::env::temp_dir().join(format!("nova-sleep-ac-{name}-{}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(dir.join("class/power_supply")).unwrap();
        fs::create_dir_all(dir.join("class/typec")).unwrap();
        Tree(dir)
    }

    impl Tree {
        fn sys(&self) -> Vec<u8> {
            self.0.as_os_str().as_bytes().to_vec()
        }

        /// A device at devices/<at>, its link in class/<class>/, and its
        /// attributes.
        fn device(&self, class: &str, at: &str, attributes: &[(&str, &str)]) {
            let dir = self.0.join("devices").join(at);
            fs::create_dir_all(&dir).unwrap();
            for (name, value) in attributes {
                fs::write(dir.join(name), format!("{value}\n")).unwrap();
            }
            let name = at.rsplit('/').next().unwrap();
            std::os::unix::fs::symlink(&dir, self.0.join("class").join(class).join(name)).unwrap();
        }
    }

    #[test]
    fn a_charger_online_is_ac() {
        let t = tree("charger");
        t.device(
            "power_supply",
            "acpi/AC",
            &[("type", "Mains"), ("online", "1")],
        );
        t.device(
            "power_supply",
            "acpi/BAT0",
            &[("type", "Battery"), ("status", "Discharging")],
        );
        assert!(on_ac_power(&t.sys()));
    }

    #[test]
    fn a_discharging_battery_with_the_charger_off_is_not() {
        let t = tree("battery");
        t.device(
            "power_supply",
            "acpi/AC",
            &[("type", "Mains"), ("online", "0")],
        );
        t.device(
            "power_supply",
            "acpi/BAT0",
            &[("type", "Battery"), ("status", "Discharging")],
        );
        assert!(!on_ac_power(&t.sys()));
    }

    #[test]
    fn a_full_battery_a_mouse_and_nothing_at_all_are_ac() {
        let t = tree("full");
        t.device(
            "power_supply",
            "acpi/BAT0",
            &[("type", "Battery"), ("status", "Full")],
        );
        t.device(
            "power_supply",
            "usb/mouse",
            &[
                ("type", "Battery"),
                ("scope", "Device"),
                ("status", "Discharging"),
            ],
        );
        assert!(on_ac_power(&t.sys()));
        assert!(on_ac_power(&tree("empty").sys()));
    }

    #[test]
    fn a_battery_that_says_nothing_or_is_absent() {
        // No status read: taken as discharging.
        let t = tree("silent");
        t.device("power_supply", "acpi/BAT0", &[("type", "Battery")]);
        assert!(!on_ac_power(&t.sys()));
        let t = tree("absent");
        t.device(
            "power_supply",
            "acpi/BAT1",
            &[
                ("type", "Battery"),
                ("present", "0"),
                ("status", "Discharging"),
            ],
        );
        assert!(on_ac_power(&t.sys()));
    }

    #[test]
    fn a_usb_c_supply_counts_only_where_a_port_sinks() {
        let t = tree("typec");
        fs::create_dir_all(t.0.join("devices/platform/USBC000:00")).unwrap();
        fs::write(t.0.join("devices/platform/USBC000:00/uevent"), "").unwrap();
        t.device(
            "power_supply",
            "platform/USBC000:00/power_supply/ucsi-1",
            &[("type", "USB"), ("online", "1")],
        );
        t.device(
            "power_supply",
            "acpi/BAT0",
            &[("type", "Battery"), ("status", "Discharging")],
        );
        t.device(
            "typec",
            "platform/USBC000:00/typec/port0",
            &[("power_role", "sink [source]")],
        );
        assert!(!on_ac_power(&t.sys()));
        fs::write(
            t.0.join("devices/platform/USBC000:00/typec/port0/power_role"),
            "[sink] source\n",
        )
        .unwrap();
        assert!(on_ac_power(&t.sys()));
        // A port of another device's says nothing of this one.
        let t = tree("typec-other");
        fs::create_dir_all(t.0.join("devices/platform/USBC000:00")).unwrap();
        fs::write(t.0.join("devices/platform/USBC000:00/uevent"), "").unwrap();
        t.device(
            "power_supply",
            "platform/USBC000:00/power_supply/ucsi-1",
            &[("type", "USB"), ("online", "1")],
        );
        t.device(
            "power_supply",
            "acpi/BAT0",
            &[("type", "Battery"), ("status", "Discharging")],
        );
        t.device(
            "typec",
            "platform/USBC001:00/typec/port0",
            &[("power_role", "sink [source]")],
        );
        assert!(on_ac_power(&t.sys()));
        // No device above it: the supply is left out.
        let t = tree("typec-orphan");
        t.device(
            "power_supply",
            "virtual/ucsi-2",
            &[("type", "USB"), ("online", "1")],
        );
        t.device(
            "power_supply",
            "acpi/BAT0",
            &[("type", "Battery"), ("status", "Discharging")],
        );
        assert!(!on_ac_power(&t.sys()));
    }

    #[test]
    fn numbers_and_booleans_as_systemd_reads_them() {
        assert_eq!(unsigned("2"), Some(2));
        assert_eq!(unsigned(" 0x10"), Some(16));
        assert_eq!(unsigned("010"), Some(8));
        assert_eq!(unsigned("1 "), None);
        assert_eq!(unsigned(""), None);
        assert_eq!(boolean("Yes"), Some(true));
        assert_eq!(boolean("2"), None);
    }
}
