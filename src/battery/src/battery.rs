//! The computer's own batteries, read from the kernel and taken as one.
//!
//! A laptop with two empties one and then the other, so their energy, size
//! and draw are added up, as UPower's display device and the bar have them.

use std::fs;
use std::path::{Path, PathBuf};

/// What the batteries do together.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum State {
    Discharging,
    Charging,
    Full,
    /// Plugged in and not charging: held at a limit, or too warm.
    Waiting,
}

impl State {
    pub fn letter(self) -> char {
        match self {
            State::Discharging => 'D',
            State::Charging => 'C',
            State::Full => 'F',
            State::Waiting => 'N',
        }
    }

    pub fn from_letter(letter: &str) -> Option<State> {
        Some(match letter {
            "D" => State::Discharging,
            "C" => State::Charging,
            "F" => State::Full,
            "N" => State::Waiting,
            _ => return None,
        })
    }

    /// UPower's word for it, which the shell knows.
    pub fn word(self) -> &'static str {
        match self {
            State::Discharging => "discharging",
            State::Charging => "charging",
            State::Full => "fully-charged",
            State::Waiting => "pending-charge",
        }
    }
}

/// Energies in µWh, the draw in µW.
#[derive(Debug, PartialEq)]
pub struct Battery {
    pub state: State,
    pub percent: i64,
    pub energy: i64,
    pub full: i64,
    pub design: i64,
    pub power: i64,
    /// Each battery's count, of those that keep one.
    pub cycles: Vec<i64>,
    /// Where charging starts again and where it stops, in percent.
    pub limit: Option<(i64, i64)>,
    /// A limit of the firmware's own is on, which says no percentage.
    pub long_life: bool,
    pub plugged: bool,
}

fn text(dir: &Path, name: &str) -> Option<String> {
    let text = fs::read_to_string(dir.join(name)).ok()?;
    Some(text.trim().to_string()).filter(|t| !t.is_empty())
}

fn number(dir: &Path, name: &str) -> Option<i64> {
    text(dir, name)?.parse().ok()
}

/// The voltage of a battery that counts charge: what it was made for, as
/// UPower has it. The one now falls as it empties and as the computer works,
/// and its size would with it.
const VOLTAGES: [&str; 3] = ["voltage_max_design", "voltage_min_design", "voltage_now"];

/// A figure in µWh or µW: the kernel's own, or for a battery that counts
/// charge, that by its voltage.
fn by_voltage(dir: &Path, energy: &str, charge: &str) -> Option<i64> {
    number(dir, energy).or_else(|| {
        let volts = VOLTAGES
            .iter()
            .filter_map(|name| number(dir, name))
            .find(|volts| *volts > 1_000_000)?;
        Some((number(dir, charge)? as i128 * volts as i128 / 1_000_000) as i64)
    })
}

/// The folders of the computer's own batteries: not a mouse's (scope
/// Device), nor one out of its bay (present 0).
fn batteries(supplies: &[PathBuf]) -> Vec<&PathBuf> {
    supplies
        .iter()
        .filter(|dir| text(dir, "type").as_deref() == Some("Battery"))
        .filter(|dir| text(dir, "scope").as_deref() != Some("Device"))
        .filter(|dir| number(dir, "present") != Some(0))
        .collect()
}

pub fn read(supply: &Path) -> Option<Battery> {
    let mut supplies: Vec<PathBuf> = fs::read_dir(supply)
        .ok()?
        .filter_map(|entry| Some(entry.ok()?.path()))
        .collect();
    supplies.sort();
    let own = batteries(&supplies);
    if own.is_empty() {
        return None;
    }

    let (mut energy, mut full, mut design, mut power) = (0, 0, 0, 0);
    let mut words = Vec::new();
    for dir in &own {
        energy += by_voltage(dir, "energy_now", "charge_now")?;
        full += by_voltage(dir, "energy_full", "charge_full")?;
        design += by_voltage(dir, "energy_full_design", "charge_full_design").unwrap_or(0);
        // Some firmware gives a discharge as a negative number.
        power += by_voltage(dir, "power_now", "current_now")
            .unwrap_or(0)
            .abs();
        words.push(text(dir, "status").unwrap_or_default());
    }
    if full <= 0 {
        return None;
    }
    let plugged = supplies.iter().any(|dir| {
        text(dir, "type").is_some_and(|t| t != "Battery")
            && text(dir, "scope").as_deref() != Some("Device")
            && number(dir, "online") == Some(1)
    });
    let any = |word: &str| words.iter().any(|w| w == word);
    let mut state = if any("Charging") {
        State::Charging
    } else if any("Discharging") || any("Unknown") && !plugged {
        // Some firmware has no word for a battery nearly empty.
        State::Discharging
    } else if words.iter().all(|w| w == "Full") {
        State::Full
    } else {
        State::Waiting
    };
    // The one of them that fills the most says where charging stops.
    let limit = own
        .iter()
        .filter_map(|dir| {
            // A Dell's holds only while it is the charge type in force.
            let types = text(dir, "charge_types").unwrap_or_default();
            if types.contains("Custom") && !types.contains("[Custom]") {
                return None;
            }
            let end = number(dir, "charge_control_end_threshold")?;
            let start = number(dir, "charge_control_start_threshold").unwrap_or(0);
            Some((start, end))
        })
        .max_by_key(|(_, end)| *end)
        .filter(|(_, end)| (1..100).contains(end));
    let long_life = own.iter().all(|dir| {
        let types = text(dir, "charge_types").unwrap_or_default();
        types.contains("[Long_Life]")
    });

    let gauge = match own[..] {
        [one] => number(one, "capacity"),
        _ => None,
    };
    let mut percent = gauge.unwrap_or((energy * 100 + full / 2) / full);
    // A charger fills a battery and lets it rest until it has lost a few
    // percent: full, to a person, as on the bar (ChargeRule.js). Some firmware
    // calls that rest "Not charging".
    let resting = matches!(state, State::Full | State::Waiting);
    if resting && plugged && limit.is_none() && !long_life && percent >= 95 {
        (state, percent) = (State::Full, 100);
    }
    Some(Battery {
        state,
        percent: percent.clamp(0, 100),
        energy,
        full,
        design,
        power,
        cycles: own
            .iter()
            .filter_map(|dir| number(dir, "cycle_count"))
            .filter(|n| *n > 0)
            .collect(),
        limit,
        long_life,
        plugged,
    })
}

impl Battery {
    /// Kept from charging by its limit. Firmware says so in three ways: not
    /// charging, full short of full, or charging with nothing flowing in.
    pub fn held(&self) -> bool {
        let end = match self.limit {
            Some((_, end)) => end,
            // The firmware's own stops between 55 and 80%.
            None if self.long_life => 55,
            None => return false,
        };
        self.plugged
            && match self.state {
                State::Waiting => true,
                State::Full => self.percent < 99,
                State::Charging => self.power <= 200_000 && self.percent >= end,
                State::Discharging => false,
            }
    }

    /// What it holds now of what it held new, in percent.
    pub fn health(&self) -> Option<i64> {
        (self.design > 0).then(|| (self.full * 100 / self.design).min(100))
    }
}

#[cfg(test)]
pub mod tests {
    use super::*;
    use nova_sd::testing::scratch;

    /// Writes one power supply, its values as "name=value" words.
    pub fn supply(root: &Path, name: &str, values: &str) {
        let dir = root.join(name);
        fs::create_dir_all(&dir).unwrap();
        for pair in values.split(',') {
            let (file, value) = pair.split_once('=').unwrap();
            fs::write(dir.join(file), format!("{value}\n")).unwrap();
        }
    }

    #[test]
    fn a_mouses_battery_and_one_out_of_its_bay_are_not_the_computers() {
        let root = scratch("battery");
        assert_eq!(read(&root), None);
        supply(
            &root,
            "hidpp_battery_0",
            "type=Battery,scope=Device,energy_now=1,energy_full=2",
        );
        supply(
            &root,
            "BAT1",
            "type=Battery,present=0,energy_now=1,energy_full=2",
        );
        assert_eq!(read(&root), None);
    }

    #[test]
    fn two_batteries_are_one() {
        let root = scratch("battery");
        supply(
            &root,
            "BAT0",
            "type=Battery,status=Not charging,energy_now=20000000,energy_full=23000000,energy_full_design=24000000,power_now=0,capacity=87,cycle_count=551",
        );
        supply(
            &root,
            "BAT1",
            "type=Battery,status=Discharging,energy_now=30000000,energy_full=45000000,energy_full_design=48000000,power_now=-9000000,capacity=66,cycle_count=0",
        );
        let b = read(&root).unwrap();
        assert_eq!(b.state, State::Discharging);
        assert_eq!(
            (b.energy, b.full, b.power),
            (50_000_000, 68_000_000, 9_000_000)
        );
        assert_eq!((b.percent, b.health()), (74, Some(94)));
        assert_eq!(b.cycles, [551], "a count of 0 is a battery that keeps none");
    }

    #[test]
    fn a_battery_that_counts_charge_is_counted_by_its_voltage() {
        let root = scratch("battery");
        supply(
            &root,
            "BATT",
            "type=Battery,status=Discharging,charge_now=3000000,charge_full=5000000,current_now=1000000,voltage_now=15000000",
        );
        let b = read(&root).unwrap();
        assert_eq!(
            (b.energy, b.full, b.power),
            (45_000_000, 75_000_000, 15_000_000)
        );
        assert_eq!((b.percent, b.health()), (60, None));
    }

    #[test]
    fn a_battery_that_counts_charge_keeps_its_size_as_its_voltage_falls() {
        let root = scratch("battery");
        let charge = "type=Battery,status=Discharging,charge_now=2000000,charge_full=3572000,current_now=500000,voltage_min_design=15400000";
        supply(&root, "BAT1", charge);
        supply(&root, "BAT1", "voltage_now=17200000");
        let before = read(&root).unwrap();
        supply(&root, "BAT1", "voltage_now=15100000");
        assert_eq!(read(&root).unwrap(), before);
        assert_eq!(before.energy, 30_800_000);
    }

    #[test]
    fn a_battery_of_which_nothing_is_known_drains_without_a_charger() {
        let root = scratch("battery");
        supply(&root, "AC", "type=Mains,online=0");
        supply(
            &root,
            "BAT0",
            "type=Battery,status=Unknown,energy_now=1000000,energy_full=40000000,capacity=3",
        );
        assert_eq!(read(&root).unwrap().state, State::Discharging);
        supply(&root, "AC", "online=1");
        assert_eq!(read(&root).unwrap().state, State::Waiting);
    }

    #[test]
    fn a_rested_battery_is_full_and_one_at_its_limit_is_held() {
        let root = scratch("battery");
        supply(&root, "AC", "type=Mains,online=1");
        supply(
            &root,
            "BAT0",
            "type=Battery,status=Full,energy_now=39000000,energy_full=40000000,capacity=97,charge_control_end_threshold=100",
        );
        let b = read(&root).unwrap();
        assert_eq!((b.percent, b.limit, b.held()), (100, None, false));
        supply(&root, "BAT0", "status=Not charging");
        let b = read(&root).unwrap();
        assert_eq!((b.state, b.percent, b.held()), (State::Full, 100, false));
        supply(
            &root,
            "BAT0",
            "status=Not charging,capacity=80,charge_control_end_threshold=80,charge_control_start_threshold=75",
        );
        let b = read(&root).unwrap();
        assert_eq!((b.percent, b.limit, b.held()), (80, Some((75, 80)), true));
    }

    #[test]
    fn an_ideapads_own_limit_holds_it_too() {
        let root = scratch("battery");
        supply(&root, "ADP1", "type=Mains,online=1");
        supply(
            &root,
            "BAT0",
            "type=Battery,status=Not charging,energy_now=32000000,energy_full=40000000,capacity=80,charge_types=Standard [Long_Life]",
        );
        assert!(read(&root).unwrap().held());
        supply(&root, "BAT0", "charge_types=[Standard] Long_Life");
        assert!(!read(&root).unwrap().held());
    }
}
