//! One run's view of the machine: where things are, the settings, the time,
//! the batteries, and what is learned of them, each read once and only
//! where a command asks.

use std::cell::OnceCell;

use crate::config::Config;
use crate::learned::{self, Learned};
use crate::paths::Paths;
use crate::record;
use crate::supply::Pack;
use crate::upower::{self, Policy};
use crate::{awk, clock};

pub struct Ctx {
    pub paths: Paths,
    pub config: Config,
    /// The time of the run, in seconds since 1970.
    pub now: i64,
    pack: OnceCell<Option<Pack>>,
    learned: OnceCell<Learned>,
    limit: OnceCell<f64>,
    policy: OnceCell<Policy>,
}

impl Ctx {
    pub fn new(paths: Paths) -> Ctx {
        let config = Config::load(&paths.config);
        Ctx {
            paths,
            config,
            now: clock::now(),
            pack: OnceCell::new(),
            learned: OnceCell::new(),
            limit: OnceCell::new(),
            policy: OnceCell::new(),
        }
    }

    /// The computer's own batteries, or None.
    pub fn pack(&self) -> Option<&Pack> {
        self.pack
            .get_or_init(|| Pack::find(&self.paths.power_supply))
            .as_ref()
    }

    /// What is learned of the batteries in now (see learned.rs).
    pub fn learned(&self) -> &Learned {
        self.learned.get_or_init(|| learned::read(self))
    }

    /// The charge limit's stop, in percent of the gauge, where one holds the
    /// battery to a number and an empty point is learned; 0 otherwise.
    pub fn limit(&self) -> f64 {
        *self.limit.get_or_init(|| learned::limit(self))
    }

    /// The charge limit from <out>, what `nova battery limit --json` printed
    /// for a caller that has asked already (nova-battery-info), so that it
    /// is not asked twice.
    pub fn limit_from(&self, out: &[u8]) {
        let limit = if self.learned().empty.is_empty() {
            0.0
        } else {
            learned::limit_of(out)
        };
        let _ = self.limit.set(limit);
    }

    pub fn policy(&self) -> &Policy {
        self.policy
            .get_or_init(|| upower::policy(&self.paths.upower_dir))
    }

    /// GAP_SECONDS, as a number.
    pub fn gap(&self) -> f64 {
        self.config.number("GAP_SECONDS") as f64
    }

    /// What the computer keeps back before it hibernates, as a percent of
    /// the gauge or in seconds (one of them 0), as written: where Nova
    /// hibernates (learned), or else UPower's policy.
    pub fn reserve(&self) -> (String, String) {
        let learned = self.learned();
        if !learned.hibernate.is_empty() || !learned.empty.is_empty() {
            let at = if learned.hibernate.is_empty() {
                &learned.empty
            } else {
                &learned.hibernate
            };
            return (at.clone(), "0".into());
        }
        let policy = self.policy();
        if policy.ignore {
            ("0".into(), "0".into())
        } else if policy.by_percent {
            (policy.percent.clone(), "0".into())
        } else {
            ("0".into(), policy.seconds.clone())
        }
    }

    /// A charge in percent of the gauge as shown, in whole percent: on the
    /// scale from where the battery runs out, to 100 at most.
    pub fn shown_percent(&self, gauge: &str) -> String {
        let empty = awk::num(&self.learned().empty);
        let pct = record::shown(awk::num(gauge), empty, self.limit());
        let pct = if pct > 100.0 { 100.0 } else { pct };
        awk::d(pct + 0.5)
    }
}
