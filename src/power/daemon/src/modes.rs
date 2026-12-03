// ---------------------------------------------------------------- modes

use std::fs;
use std::path::PathBuf;
use std::time::{Duration, Instant};

use crate::paths::BOOST;
use crate::sysfs::{read_trim, read_u64, Writer};

// The three power modes, as power-profiles-daemon sets them from the menu and
// Settings: the platform profile it writes, or, without one, the CPU's energy
// preference. Each power source has its own (nova-power-profile): plugged in
// performance unless another is chosen, on battery power-saver at every
// unplug; a USB-C charger under the battery's policy (USB_C_CHARGER=battery)
// has the battery's.
const PLATFORM_PROFILE: &str = "/sys/firmware/acpi/platform_profile";
const EPP: &str = "/sys/devices/system/cpu/cpu0/cpufreq/energy_performance_preference";

#[derive(Clone, Copy, PartialEq, Debug)]
pub(crate) enum Saving {
    Saver,
    Balanced,
    Performance,
}

impl Saving {
    pub(crate) fn read() -> Saving {
        Saving::from_profile(
            read_trim(PLATFORM_PROFILE)
                .or_else(|| read_trim(EPP))
                .as_deref(),
        )
    }

    fn from_profile(profile: Option<&str>) -> Saving {
        match profile {
            Some("low-power" | "quiet" | "cool" | "power") => Saving::Saver,
            Some("performance") => Saving::Performance,
            _ => Saving::Balanced,
        }
    }

    // The tiers the mode climbs between, of tiers 0 to top. Saver stays on the
    // lightest: battery first, and a boost for the job that needs more.
    // Performance starts a rung up and never drops below it.
    pub(crate) fn range(self, top: usize) -> (usize, usize) {
        match self {
            Saving::Saver => (0, 0),
            Saving::Balanced => (0, top),
            Saving::Performance => (1.min(top), top),
        }
    }

    // How long the first rung's load has to last; each rung after takes as
    // long again. Performance believes a load four times as soon.
    pub(crate) fn climb_after(self, base: Duration) -> Duration {
        match self {
            Saving::Performance => base / 4,
            _ => base,
        }
    }
}

// The integrated card's frequency knobs. cardN numbering is not stable across
// boots — the same reason the compositor is pinned through a udev symlink
// rather than a path — so the card is found by driver, not by number.
pub(crate) struct IGpu {
    pub(crate) max: PathBuf,
    pub(crate) boost: PathBuf,
    pub(crate) min_mhz: u64,
    pub(crate) hw_max_mhz: u64,
}

impl IGpu {
    pub(crate) fn find() -> Option<IGpu> {
        let dir = fs::read_dir("/sys/class/drm").ok()?;
        for e in dir.flatten() {
            let p = e.path();
            let name = p.file_name()?.to_string_lossy().to_string();
            // "card1", not "card1-eDP-1".
            if !name.starts_with("card") || name.contains('-') {
                continue;
            }
            let Ok(driver) = fs::read_link(p.join("device/driver")) else {
                continue;
            };
            let Some(driver) = driver.file_name() else {
                continue;
            };
            let driver = driver.to_string_lossy().to_string();
            if driver != "i915" && driver != "xe" {
                continue;
            }
            let max = p.join("gt_max_freq_mhz");
            if !max.exists() {
                continue;
            }
            return Some(IGpu {
                boost: p.join("gt_boost_freq_mhz"),
                min_mhz: read_u64(p.join("gt_RPn_freq_mhz")).unwrap_or(0),
                hw_max_mhz: read_u64(p.join("gt_RP0_freq_mhz")).unwrap_or(0),
                max,
            });
        }
        None
    }

    // Order matters when raising: the boost target cannot exceed the ceiling,
    // so the ceiling goes up first and comes down last.
    pub(crate) fn set(&self, w: &mut Writer, mhz: u64) {
        // Never below the hardware's floor. (A clamp to RP0 here panicked
        // when RP0 could not be read and a tier asked for less than RPn.)
        let want = mhz.max(self.min_mhz);
        let current = read_u64(&self.max).unwrap_or(0);
        if want >= current {
            w.write(&self.max, &want.to_string());
            w.write(&self.boost, &want.to_string());
        } else {
            w.write(&self.boost, &want.to_string());
            w.write(&self.max, &want.to_string());
        }
    }
}

// Whether a charger is in. Reading `online` asks the EC, two of its
// interrupts each time (fact 56), so it is not read every poll: the udev rule
// touches MAINS_MARKER at each plug and unplug, whose time is free to look at
// on tmpfs, and the charger is read when that moves, after a resume, and at
// least every MAINS_FALLBACK for an event that never came. A file rather than
// a signal: it needs no D-Bus call from a udev worker, nothing fails while
// the daemon is stopped, and a daemon started after an event still sees it.
// The supplies that are chargers are looked for again every minute, for one
// that appears later, and whenever there is none.
//
// A charger on USB-C also shows on its port's supply (type USB, UCSI's
// ucsi-source-psy-*), whose online is the state UCSI last reported and asks
// the EC nothing. With USB_C_CHARGER=battery such a charger is under the
// battery's limits and fans while it charges (fact 59); the udev rule
// touches the marker for those supplies too.
const MAINS_MARKER: &str = "/run/nova-powerd.mains";
const SUPPLIES: &str = "/sys/class/power_supply";
const MAINS_FALLBACK: Duration = Duration::from_secs(30);

fn mains_due(since_read: Option<Duration>, marker_moved: bool) -> bool {
    marker_moved || since_read.is_none_or(|d| d >= MAINS_FALLBACK)
}

pub(crate) struct Mains {
    supplies: PathBuf,
    online: Vec<PathBuf>,
    usb_c: Vec<PathBuf>,
    pub(crate) usb_c_battery: bool,
    found_at: Instant,
    ac: bool,
    read_at: Option<Instant>,
    marker_path: PathBuf,
    marker: Option<std::time::SystemTime>,
}

impl Mains {
    pub(crate) fn new(usb_c_battery: bool) -> Self {
        Self::at(
            PathBuf::from(SUPPLIES),
            PathBuf::from(MAINS_MARKER),
            usb_c_battery,
        )
    }

    fn at(supplies: PathBuf, marker_path: PathBuf, usb_c_battery: bool) -> Self {
        let (online, usb_c) = Self::find(&supplies);
        Mains {
            supplies,
            online,
            usb_c,
            usb_c_battery,
            found_at: Instant::now(),
            ac: true,
            read_at: None,
            marker_path,
            marker: None,
        }
    }

    // A resume: the charger may have come or gone while asleep.
    pub(crate) fn forget(&mut self) {
        self.read_at = None;
    }

    // The mains supplies' online files, and the USB-C ports'. A device's own
    // supply, a mouse's, is scope Device.
    fn find(supplies: &std::path::Path) -> (Vec<PathBuf>, Vec<PathBuf>) {
        let Ok(dir) = fs::read_dir(supplies) else {
            return (Vec::new(), Vec::new());
        };
        let (mut mains, mut usb_c) = (Vec::new(), Vec::new());
        for p in dir.flatten().map(|e| e.path()) {
            if read_trim(p.join("scope")).as_deref() == Some("Device") {
                continue;
            }
            match read_trim(p.join("type")).as_deref() {
                Some("Mains") => mains.push(p.join("online")),
                Some("USB") => usb_c.push(p.join("online")),
                _ => {}
            }
        }
        (mains, usb_c)
    }

    pub(crate) fn on_ac(&mut self, now: Instant) -> bool {
        let marker = fs::metadata(&self.marker_path)
            .and_then(|m| m.modified())
            .ok();
        let moved = marker != self.marker;
        self.marker = marker;
        if !mains_due(self.read_at.map(|t| now.duration_since(t)), moved) {
            return self.ac;
        }
        // A port UCSI registers after the start is found at its first event.
        if moved
            || self.online.is_empty()
            || now.duration_since(self.found_at) >= Duration::from_secs(60)
        {
            (self.online, self.usb_c) = Self::find(&self.supplies);
            self.found_at = now;
        }
        self.read_at = Some(now);
        let any_online = |supplies: &[PathBuf]| {
            supplies
                .iter()
                .any(|p| read_trim(p).as_deref() == Some("1"))
        };
        // A charger on USB-C under the battery's limits, beside the slim-tip
        // one too; without USB_C_CHARGER=battery the ports are not looked at.
        // No charger to ask is a desktop, and a desktop is on AC.
        self.ac = !(self.usb_c_battery && any_online(&self.usb_c))
            && (self.online.is_empty() || any_online(&self.online));
        self.ac
    }
}

/// A boost is on while its marker is there, until the time it holds: its
/// expiry timer may run a moment late after a sleep, and nothing past that time
/// is a boost any more.
pub(crate) fn boosting() -> bool {
    let now = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map_or(0, |since| since.as_secs());
    fs::read_to_string(BOOST).is_ok_and(|text| boost_live(&text, now))
}

fn boost_live(marker: &str, now: u64) -> bool {
    marker
        .trim()
        .parse::<u64>()
        .map_or(true, |until| now < until)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::tests::scratch;

    #[test]
    fn a_boost_ends_at_its_time_though_its_marker_is_still_there() {
        assert!(boost_live("1000\n", 999));
        assert!(!boost_live("1000\n", 1000));
        // A marker without a time, as an older nova-power wrote one, is a boost until it goes.
        assert!(boost_live("", u64::MAX));
    }

    #[test]
    fn the_profile_names_the_battery_mode() {
        assert_eq!(Saving::from_profile(Some("low-power")), Saving::Saver);
        assert_eq!(Saving::from_profile(Some("power")), Saving::Saver);
        assert_eq!(Saving::from_profile(Some("balanced")), Saving::Balanced);
        assert_eq!(
            Saving::from_profile(Some("balance_power")),
            Saving::Balanced
        );
        // Balanced's energy preference plugged in, where there is no
        // platform profile.
        assert_eq!(
            Saving::from_profile(Some("balance_performance")),
            Saving::Balanced
        );
        assert_eq!(
            Saving::from_profile(Some("performance")),
            Saving::Performance
        );
        assert_eq!(Saving::from_profile(None), Saving::Balanced);
    }

    #[test]
    fn the_charger_is_read_when_the_marker_moves_and_at_least_every_half_minute() {
        assert!(mains_due(None, false));
        assert!(!mains_due(Some(Duration::from_secs(5)), false));
        assert!(mains_due(Some(Duration::from_secs(5)), true));
        assert!(mains_due(Some(MAINS_FALLBACK), false));
    }

    // A supplies folder as sysfs has it: <name>/type, scope and online.
    fn supply(dir: &std::path::Path, name: &str, kind: &str, scope: &str, online: &str) -> PathBuf {
        let at = dir.join("supplies").join(name);
        fs::create_dir_all(&at).unwrap();
        fs::write(at.join("type"), format!("{kind}\n")).unwrap();
        if !scope.is_empty() {
            fs::write(at.join("scope"), format!("{scope}\n")).unwrap();
        }
        fs::write(at.join("online"), online).unwrap();
        at.join("online")
    }

    #[test]
    fn a_plug_event_is_seen_at_the_next_poll() {
        let dir = scratch("mains");
        let online = supply(&dir, "AC", "Mains", "", "1\n");
        let marker = dir.join("mains");
        let mut mains = Mains::at(dir.join("supplies"), marker.clone(), false);
        let now = Instant::now();
        let touch = |secs: u64| {
            fs::File::create(&marker)
                .unwrap()
                .set_modified(std::time::UNIX_EPOCH + Duration::from_secs(secs))
                .unwrap();
        };
        assert!(mains.on_ac(now));
        // Unplugged with no event: the reading stands until the fallback.
        fs::write(&online, "0\n").unwrap();
        assert!(mains.on_ac(now + Duration::from_secs(1)));
        assert!(!mains.on_ac(now + Duration::from_secs(31)));
        // Plugged in, and the udev rule touches the marker.
        fs::write(&online, "1\n").unwrap();
        touch(1000);
        assert!(mains.on_ac(now + Duration::from_secs(32)));
        fs::write(&online, "0\n").unwrap();
        touch(1001);
        assert!(!mains.on_ac(now + Duration::from_secs(33)));
        // Unmoved, it is not read again.
        fs::write(&online, "1\n").unwrap();
        assert!(!mains.on_ac(now + Duration::from_secs(34)));
        // A resume reads it at once.
        mains.forget();
        assert!(mains.on_ac(now + Duration::from_secs(35)));
        let _ = fs::remove_dir_all(dir);
    }
    #[test]
    fn a_usb_c_charger_is_the_battery_where_the_profile_says_so() {
        let dir = scratch("usb-c");
        let ac = supply(&dir, "AC", "Mains", "", "1\n");
        let port = supply(&dir, "ucsi-source-psy-USBC000:001", "USB", "System", "0\n");
        // A device's own supply is no charger of the computer's.
        supply(&dir, "a-device", "USB", "Device", "1\n");
        let mut mains = Mains::at(dir.join("supplies"), dir.join("mains"), true);
        let now = Instant::now();
        let mut at = 0;
        let mut read = |mains: &mut Mains, ac_on: &str, port_on: &str| {
            fs::write(&ac, ac_on).unwrap();
            fs::write(&port, port_on).unwrap();
            mains.forget();
            at += 1;
            mains.on_ac(now + Duration::from_secs(at))
        };
        // The slim-tip adapter: the mains supply alone.
        assert!(read(&mut mains, "1\n", "0\n"));
        // A USB-C charger: both, and the battery's limits.
        assert!(!read(&mut mains, "1\n", "1\n"));
        // A port that shows before the mains supply does is a charger all the same.
        assert!(!read(&mut mains, "0\n", "1\n"));
        assert!(!read(&mut mains, "0\n", "0\n"));
        // Without the profile's word the mains supply alone decides, as
        // before there was a choice: USB-C is plugged in through it.
        mains.usb_c_battery = false;
        assert!(read(&mut mains, "1\n", "1\n"));
        assert!(!read(&mut mains, "0\n", "1\n"));
        assert!(!read(&mut mains, "0\n", "0\n"));
        let _ = fs::remove_dir_all(dir);
    }

    #[test]
    fn a_port_that_comes_after_the_start_is_found_at_its_event() {
        let dir = scratch("late-port");
        supply(&dir, "AC", "Mains", "", "1\n");
        let marker = dir.join("mains");
        let mut mains = Mains::at(dir.join("supplies"), marker.clone(), true);
        let now = Instant::now();
        assert!(mains.on_ac(now));
        // UCSI registers its port, online, and the udev rule touches the marker.
        supply(&dir, "ucsi-source-psy-USBC000:001", "USB", "System", "1\n");
        fs::File::create(&marker)
            .unwrap()
            .set_modified(std::time::UNIX_EPOCH + Duration::from_secs(1000))
            .unwrap();
        assert!(!mains.on_ac(now + Duration::from_secs(2)));
        let _ = fs::remove_dir_all(dir);
    }
}
