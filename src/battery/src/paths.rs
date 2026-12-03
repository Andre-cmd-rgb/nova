//! Where Battery Life keeps what it knows, and where it reads the machine.
//!
//! Settings in `~/.config/nova-batterylife/config`, the record and what is
//! learned from it in `~/.local/state/nova-batterylife/`. The machine's own
//! files can be pointed at a fixture (BATTERYLIFE_*), which is how the tests
//! give it a battery at 3 % and charging, or a journal that ends in a power
//! cut.

use std::env;
use std::ffi::OsString;
use std::path::PathBuf;

pub struct Paths {
    pub config_dir: PathBuf,
    pub config: PathBuf,
    pub state_dir: PathBuf,
    pub days_dir: PathBuf,
    /// When the battery ran out, the gauge's percent, energy and size then,
    /// the kind, and the battery.
    pub deaths: PathBuf,
    /// What is learned from them, for the batteries in now.
    pub empty: PathBuf,
    /// The start the last sample was of, and the batteries then.
    pub start: PathBuf,
    pub power_supply: PathBuf,
    pub upower_dir: PathBuf,
    pub boot_id: PathBuf,
    pub proc_stat: PathBuf,
}

/// A variable set to something, or None (unset and empty alike, as
/// `${VAR:-default}` has them).
fn set(name: &str) -> Option<OsString> {
    env::var_os(name).filter(|v| !v.is_empty())
}

impl Paths {
    /// From the environment; None where a folder would come from HOME and
    /// there is none.
    pub fn from_env() -> Option<Paths> {
        // "$HOME/.config", as the shell joins them: an empty HOME is "/".
        let home = |under: &str| {
            let mut path = env::var_os("HOME")?;
            path.push(under);
            Some(PathBuf::from(path))
        };
        let config_dir = set("XDG_CONFIG_HOME")
            .map(PathBuf::from)
            .or_else(|| home("/.config"))?;
        let state_home = set("XDG_STATE_HOME")
            .map(PathBuf::from)
            .or_else(|| home("/.local/state"))?;
        let config_dir = config_dir.join("nova-batterylife");
        let state_dir = state_home.join("nova-batterylife");
        let or = |name: &str, default: &str| {
            set(name).map_or_else(|| PathBuf::from(default), PathBuf::from)
        };
        Some(Paths {
            config: config_dir.join("config"),
            config_dir,
            days_dir: state_dir.join("days"),
            deaths: state_dir.join("deaths.tsv"),
            empty: state_dir.join("empty"),
            start: state_dir.join("start"),
            state_dir,
            power_supply: or("BATTERYLIFE_POWER_SUPPLY_DIR", "/sys/class/power_supply"),
            upower_dir: or("BATTERYLIFE_UPOWER_DIR", "/etc/UPower"),
            boot_id: or("BATTERYLIFE_BOOT_ID", "/proc/sys/kernel/random/boot_id"),
            proc_stat: or("BATTERYLIFE_PROC_STAT", "/proc/stat"),
        })
    }

    pub fn day_file(&self, day: &str) -> PathBuf {
        self.days_dir.join(format!("{day}.tsv"))
    }
}
