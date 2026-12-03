//! The computer's own batteries, read from /sys/class/power_supply.
//!
//! Found once, read as one: a ThinkPad with one inside and one that comes
//! out empties one and then the other, so the record takes their energy,
//! size and draw added up, as UPower's display device and the bar do. With
//! one alone, every reading is that battery's own.
//!
//! A value is read as Bash's `read -r` read it: the first line, blanks
//! trimmed, and only from a file that ends its line. These files are made
//! as they are opened, so a short read means the driver is busy, not zero.

use std::ffi::CString;
use std::fs;
use std::os::raw::{c_char, c_int};
use std::os::unix::ffi::OsStrExt;
use std::path::{Path, PathBuf};

use crate::awk;

extern "C" {
    fn access(path: *const c_char, mode: c_int) -> c_int;
}

/// Bash's `[[ -r path ]]`: there, and readable (a folder too).
pub fn readable(path: &Path) -> bool {
    let Ok(c) = CString::new(path.as_os_str().as_bytes()) else {
        return false;
    };
    // SAFETY: c is NUL-terminated and lives across the call. R_OK is 4.
    unsafe { access(c.as_ptr(), 4) == 0 }
}

/// The first line of a file, blanks trimmed at both ends, and whether the
/// line was ended. None where it cannot be read.
fn first_line(path: &Path) -> Option<(Vec<u8>, bool)> {
    let bytes = fs::read(path).ok()?;
    let (line, ended) = match bytes.iter().position(|&c| c == b'\n') {
        Some(end) => (&bytes[..end], true),
        None => (&bytes[..], false),
    };
    let blank = |c: &u8| *c == b' ' || *c == b'\t';
    let start = line.iter().position(|c| !blank(c)).unwrap_or(line.len());
    let end = line
        .iter()
        .rposition(|c| !blank(c))
        .map_or(start, |i| i + 1);
    Some((
        line[start..end]
            .iter()
            .copied()
            .filter(|&c| c != 0)
            .collect(),
        ended,
    ))
}

/// A value of one battery, or None: unreadable, empty, or a line not ended.
pub fn value(dir: &Path, name: &str) -> Option<Vec<u8>> {
    let path = dir.join(name);
    if !readable(&path) {
        return None;
    }
    let (line, ended) = first_line(&path)?;
    (ended && !line.is_empty()).then_some(line)
}

/// A value as a whole number, as Bash's arithmetic takes one.
fn parse_int(s: &[u8]) -> Option<i64> {
    std::str::from_utf8(s).ok()?.parse().ok()
}

/// A file's content as `$(<file)` gives it: whole, trailing newlines gone.
fn content(path: &Path) -> Option<Vec<u8>> {
    let mut bytes = fs::read(path).ok()?;
    while bytes.last() == Some(&b'\n') {
        bytes.pop();
    }
    bytes.retain(|&c| c != 0);
    Some(bytes)
}

/// The non-hidden entries of a folder, in byte order (the glob's order).
fn entries(dir: &Path) -> Vec<PathBuf> {
    let Ok(read) = fs::read_dir(dir) else {
        return Vec::new();
    };
    let mut names: Vec<_> = read
        .filter_map(|e| e.ok().map(|e| e.file_name()))
        .filter(|n| !n.as_bytes().starts_with(b"."))
        .collect();
    names.sort();
    names.into_iter().map(|n| dir.join(n)).collect()
}

/// The batteries, as nova-hw-battery lists them (for nova-battery-info): a
/// power supply of type Battery, not a device's (scope Device: a mouse's,
/// a headset's) and not one out of its bay (present 0).
pub fn hw_batteries(dir: &Path) -> Vec<PathBuf> {
    let is =
        |path: PathBuf, want: &[u8]| readable(&path) && content(&path).is_some_and(|c| c == want);
    entries(dir)
        .into_iter()
        .filter(|s| is(s.join("type"), b"Battery"))
        .filter(|s| !is(s.join("scope"), b"Device"))
        .filter(|s| !is(s.join("present"), b"0"))
        .collect()
}

/// The batteries Battery Life reads, together.
pub struct Pack {
    pub dirs: Vec<PathBuf>,
}

/// One battery's energy now, full and as designed, in µWh.
type Energy = (i64, i64, i64);

impl Pack {
    /// The computer's own batteries in <dir>, or None. Mice, headsets and
    /// controllers show up as batteries too: a real one is the one the
    /// kernel scopes to the power supply. One out of its bay that the
    /// driver keeps listed (a Surface Book's base) gives present 0.
    pub fn find(dir: &Path) -> Option<Pack> {
        let line = |path: PathBuf| readable(&path).then(|| first_line(&path)).flatten();
        let dirs: Vec<_> = entries(dir)
            .into_iter()
            .filter(|d| d.is_dir())
            .filter(|d| line(d.join("type")).is_some_and(|(t, ended)| ended && t == b"Battery"))
            .filter(|d| {
                ["present", "energy_full", "charge_full"]
                    .iter()
                    .any(|f| readable(&d.join(f)))
            })
            .filter(|d| !line(d.join("scope")).is_some_and(|(s, _)| s == b"Device"))
            .filter(|d| !line(d.join("present")).is_some_and(|(p, _)| p == b"0"))
            .collect();
        (!dirs.is_empty()).then_some(Pack { dirs })
    }

    pub fn count(&self) -> usize {
        self.dirs.len()
    }

    /// Energy in µWh, whichever pair of units the battery reports. A
    /// charge-reporting one gives µAh, which is energy once multiplied by
    /// the voltage.
    fn energy_of(dir: &Path) -> Option<Energy> {
        if let (Some(now), Some(full)) = (value(dir, "energy_now"), value(dir, "energy_full")) {
            let design = value(dir, "energy_full_design").map_or(Some(0), |d| parse_int(&d))?;
            return Some((parse_int(&now)?, parse_int(&full)?, design));
        }
        let now = value(dir, "charge_now")?;
        let full = value(dir, "charge_full")?;
        let design = value(dir, "charge_full_design").unwrap_or_else(|| b"0".to_vec());
        let volts = value(dir, "voltage_now").or_else(|| value(dir, "voltage_min_design"))?;
        let v = parse_int(&volts).filter(|&v| v > 0)? as f64;
        let wh = |s: &[u8]| awk::num(s) * v / 1_000_000.0;
        let int = |s: &[u8]| parse_int(awk::d(wh(s)).as_bytes());
        Some((int(&now)?, int(&full)?, int(&design)?))
    }

    /// Every battery's energy now, full and as designed, added up; None
    /// where one cannot be read.
    pub fn energy(&self) -> Option<Energy> {
        self.dirs
            .iter()
            .try_fold((0i64, 0i64, 0i64), |(n, f, d), dir| {
                let (now, full, design) = Self::energy_of(dir)?;
                Some((
                    n.wrapping_add(now),
                    f.wrapping_add(full),
                    d.wrapping_add(design),
                ))
            })
    }

    /// One battery's draw in µW, unsigned: some firmware reports a discharge
    /// as a negative number, and the direction is in `status`.
    fn power_of(dir: &Path) -> Option<i64> {
        if let Some(watts) = value(dir, "power_now") {
            return parse_int(watts.strip_prefix(b"-").unwrap_or(&watts));
        }
        let amps = value(dir, "current_now")?;
        let volts = value(dir, "voltage_now")?;
        let amps = amps.strip_prefix(b"-").unwrap_or(&amps);
        parse_int(awk::d(awk::num(amps) * awk::num(&volts) / 1_000_000.0).as_bytes())
    }

    /// Every battery's draw, added up: of two, the one being emptied draws
    /// and the other reads 0. None where one gives no reading.
    pub fn power(&self) -> Option<i64> {
        self.dirs.iter().try_fold(0i64, |sum, dir| {
            Some(sum.wrapping_add(Self::power_of(dir)?))
        })
    }

    /// One letter: Discharging, Charging, Full, Not charging, Unknown. Of
    /// two, as UPower's display device has them: charging while one
    /// charges, else discharging while one is emptied, full when both are,
    /// and otherwise not charging, or unknown.
    pub fn state(&self) -> char {
        let letters: Vec<char> = self
            .dirs
            .iter()
            .map(|d| match value(d, "status").as_deref() {
                Some(b"Discharging") => 'D',
                Some(b"Charging") => 'C',
                Some(b"Full") => 'F',
                Some(b"Not charging") => 'N',
                _ => 'U',
            })
            .collect();
        if letters.contains(&'C') {
            'C'
        } else if letters.contains(&'D') {
            'D'
        } else if letters.contains(&'N') {
            'N'
        } else if letters.contains(&'U') {
            'U'
        } else {
            'F'
        }
    }

    /// The charge in percent: one battery's own (its capacity, as written),
    /// or of two their energy together, as UPower's display device counts
    /// it: in whole percent for the record, and <exact>, to the hundredth,
    /// as UPower gives it to the bar.
    pub fn percent(&self, exact: bool) -> Option<String> {
        if self.dirs.len() == 1 {
            if let Some(capacity) = value(&self.dirs[0], "capacity") {
                return Some(String::from_utf8_lossy(&capacity).into_owned());
            }
        }
        let (now, full, _) = self.energy()?;
        if full <= 0 {
            return None;
        }
        let pct = now as f64 * 100.0 / full as f64;
        Some(if exact {
            awk::f(pct, 2)
        } else {
            awk::d(pct + 0.5)
        })
    }

    /// What identifies the batteries in the computer: each one's maker,
    /// model, serial and design size, joined with " + " for two, so that
    /// what was learned of one is not taken for another put in its place.
    pub fn id(&self) -> Vec<u8> {
        let mut id = Vec::new();
        for dir in &self.dirs {
            if !id.is_empty() {
                id.extend_from_slice(b" + ");
            }
            for (i, field) in ["manufacturer", "model_name", "serial_number"]
                .iter()
                .enumerate()
            {
                if i > 0 {
                    id.push(b' ');
                }
                let value = value(dir, field).unwrap_or_else(|| b"-".to_vec());
                id.extend(value.iter().map(|&c| {
                    if c.is_ascii_whitespace() || c == 0x0b {
                        b'_'
                    } else {
                        c
                    }
                }));
            }
            id.push(b' ');
            let design =
                value(dir, "energy_full_design").or_else(|| value(dir, "charge_full_design"));
            id.extend_from_slice(design.as_deref().unwrap_or(b"0"));
        }
        id
    }

    /// Each battery's cycle count, "551 and 120" for two; one that says
    /// none is left out, and 0 where none says one.
    pub fn cycles(&self) -> String {
        let counts: Vec<String> = self
            .dirs
            .iter()
            .filter_map(|d| value(d, "cycle_count"))
            .filter(|c| awk::digits(c))
            .map(|c| String::from_utf8_lossy(&c).into_owned())
            .collect();
        if counts.is_empty() {
            "0".into()
        } else {
            counts.join(" and ")
        }
    }
}

/// nova-battery-info's reading of one battery's draw in µW, unsigned:
/// power_now, or current_now times voltage_now; None where it gives no
/// reading, or refuses it for a moment (some do, as the charger changes).
pub fn drawn(dir: &Path) -> Option<i64> {
    let signed = |s: &[u8]| -> bool {
        let digits = s.strip_prefix(b"-").unwrap_or(s);
        awk::digits(digits)
    };
    let uw = if readable(&dir.join("power_now")) {
        content(&dir.join("power_now"))?
    } else if readable(&dir.join("current_now")) && readable(&dir.join("voltage_now")) {
        let ua = content(&dir.join("current_now"))?;
        let uv = content(&dir.join("voltage_now"))?;
        if !signed(&ua) || !awk::digits(&uv) {
            return None;
        }
        let ua: i64 = parse_int(ua.strip_prefix(b"-").unwrap_or(&ua))?;
        let uv: i64 = parse_int(&uv)?;
        ua.wrapping_mul(uv)
            .wrapping_div(1_000_000)
            .to_string()
            .into_bytes()
    } else {
        return None;
    };
    if !signed(&uw) {
        return None;
    }
    parse_int(uw.strip_prefix(b"-").unwrap_or(&uw))
}

/// A battery's cycle count as nova-battery-info reads it: the file whole,
/// unchecked; None where it cannot be read or says nothing.
pub fn cycle_count(dir: &Path) -> Option<String> {
    let path = dir.join("cycle_count");
    let c = content(&path)?;
    (!c.is_empty()).then(|| String::from_utf8_lossy(&c).into_owned())
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::testing::Scratch;

    fn battery(root: &Path, name: &str, files: &[(&str, &str)]) -> PathBuf {
        let dir = root.join(name);
        fs::create_dir_all(&dir).unwrap();
        fs::write(dir.join("type"), "Battery\n").unwrap();
        for (file, value) in files {
            fs::write(dir.join(file), format!("{value}\n")).unwrap();
        }
        dir
    }

    #[test]
    fn finds_the_computers_batteries_and_not_a_mouses() {
        let s = Scratch::new();
        let root = s.path();
        assert!(Pack::find(root).is_none(), "no battery: none");
        battery(
            root,
            "hidpp_battery_0",
            &[("present", "1"), ("scope", "Device")],
        );
        battery(root, "BAT2", &[("present", "0")]);
        assert!(
            Pack::find(root).is_none(),
            "a mouse's, and one out of its bay"
        );
        battery(root, "BAT0", &[("present", "1")]);
        let pack = Pack::find(root).unwrap();
        assert_eq!(pack.dirs, vec![root.join("BAT0")]);
        // A type with no end to its line is a busy driver: not read.
        fs::write(root.join("BAT0/type"), "Battery").unwrap();
        assert!(Pack::find(root).is_none());
    }

    #[test]
    fn energy_power_and_charge_of_one_and_of_two() {
        let s = Scratch::new();
        let root = s.path();
        battery(
            root,
            "BAT0",
            &[
                ("present", "1"),
                ("status", "Not charging"),
                ("energy_now", "20000000"),
                ("energy_full", "23000000"),
                ("energy_full_design", "90090000"),
                ("power_now", "0"),
                ("capacity", "87"),
                ("cycle_count", "551"),
                ("manufacturer", "Maker"),
                ("model_name", "Pack 1"),
                ("serial_number", "2895"),
            ],
        );
        let pack = Pack::find(root).unwrap();
        assert_eq!(
            pack.percent(false).as_deref(),
            Some("87"),
            "one battery: its own capacity"
        );
        battery(
            root,
            "BAT1",
            &[
                ("present", "1"),
                ("status", "Discharging"),
                ("energy_now", "30000000"),
                ("energy_full", "45000000"),
                ("energy_full_design", "48000000"),
                ("power_now", "-9000000"),
                ("cycle_count", "120"),
            ],
        );
        let pack = Pack::find(root).unwrap();
        assert_eq!(pack.energy(), Some((50000000, 68000000, 138090000)));
        assert_eq!(
            pack.power(),
            Some(9000000),
            "the one being emptied, unsigned"
        );
        assert_eq!(pack.state(), 'D');
        assert_eq!(pack.percent(false).as_deref(), Some("74"));
        assert_eq!(pack.percent(true).as_deref(), Some("73.53"));
        assert_eq!(pack.cycles(), "551 and 120");
        assert_eq!(
            pack.id(),
            b"Maker Pack_1 2895 90090000 + - - - 48000000".to_vec()
        );
    }

    #[test]
    fn a_charge_reporting_battery_counts_by_its_voltage() {
        let s = Scratch::new();
        battery(
            s.path(),
            "BAT0",
            &[
                ("present", "1"),
                ("charge_now", "3000000"),
                ("charge_full", "5000000"),
                ("current_now", "-1000000"),
                ("voltage_now", "15000000"),
            ],
        );
        let pack = Pack::find(s.path()).unwrap();
        assert_eq!(pack.energy(), Some((45000000, 75000000, 0)));
        assert_eq!(pack.power(), Some(15000000));
        assert_eq!(pack.state(), 'U');
    }
}
