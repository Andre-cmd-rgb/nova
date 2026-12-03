//! Fixtures for the unit tests: a folder of their own, gone after.

use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicUsize, Ordering};

use crate::paths::Paths;

static NEXT: AtomicUsize = AtomicUsize::new(0);

pub struct Scratch(PathBuf);

impl Scratch {
    pub fn new() -> Scratch {
        let n = NEXT.fetch_add(1, Ordering::Relaxed);
        let dir =
            std::env::temp_dir().join(format!("nova-battery-test-{}-{n}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir).unwrap();
        Scratch(dir)
    }

    pub fn path(&self) -> &Path {
        &self.0
    }
}

impl Drop for Scratch {
    fn drop(&mut self) {
        let _ = std::fs::remove_dir_all(&self.0);
    }
}

/// Battery Life's files under <root>, as the environment would give them.
pub fn paths(root: &Path) -> Paths {
    let state_dir = root.join("state/nova-batterylife");
    let config_dir = root.join("config/nova-batterylife");
    Paths {
        config: config_dir.join("config"),
        config_dir,
        days_dir: state_dir.join("days"),
        deaths: state_dir.join("deaths.tsv"),
        empty: state_dir.join("empty"),
        start: state_dir.join("start"),
        state_dir,
        power_supply: root.join("power_supply"),
        upower_dir: root.join("upower"),
        boot_id: root.join("boot_id"),
        proc_stat: root.join("stat"),
    }
}
