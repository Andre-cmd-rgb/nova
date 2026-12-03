//! Right now: a key and its value a line, worked out in one place, so that
//! `status`, `time`, `json` and the panel can never disagree about what a
//! watt is.
//!
//! Keys that have no honest answer are absent rather than zero: there is no
//! time-to-full for a battery that is not charging, and no projection at
//! all until something has been measured. Every reader takes a missing key
//! as "unknown" and says so.

use crate::ctx::Ctx;
use crate::history::Row;
use crate::record::{self, Run};
use crate::{awk, clock};

/// Below this many percent of the gauge, the gauge's own power readings
/// predict the rest better than its energy steps do: on a P1's record the
/// error in the last quarter of a charge went from 14 % to 11 % (median).
/// A gauge counts the last few watt-hours coarsely and corrects them as it
/// goes; the readings are watts as they are drawn.
const GAUGE_BELOW: i64 = 15;

pub struct Snapshot {
    pub pairs: Vec<(&'static str, String)>,
}

impl Snapshot {
    /// A key's value, or None where there was nothing to say.
    pub fn get(&self, key: &str) -> Option<&str> {
        self.pairs
            .iter()
            .find(|(k, _)| *k == key)
            .map(|(_, v)| v.as_str())
    }

    /// The pairs as written, a line each.
    pub fn text(&self) -> String {
        self.pairs
            .iter()
            .map(|(k, v)| format!("{k}\t{v}\n"))
            .collect()
    }

    fn put(&mut self, key: &'static str, value: impl Into<String>) {
        self.pairs.push((key, value.into()));
    }
}

/// "0", "0.00" and "" all mean no rate.
fn positive(s: &str) -> bool {
    !matches!(s, "" | "0" | "0.0" | "0.00")
}

/// `((${pct%.*} <= 15))`: the whole part of a percent, at most GAUGE_BELOW.
fn near_the_end(pct: &str) -> bool {
    let whole = pct.rfind('.').map_or(pct, |dot| &pct[..dot]);
    whole.parse::<i64>().is_ok_and(|p| p <= GAUGE_BELOW)
}

/// Right now, from <runs> (the record's last 90 days) and <recent> (its
/// last two).
pub fn snapshot(ctx: &Ctx, runs: &[Run], recent: &[Row]) -> Snapshot {
    let mut s = Snapshot { pairs: Vec::new() };
    let Some((pack, (energy, full, design))) = ctx.pack().and_then(|p| Some((p, p.energy()?)))
    else {
        s.put("present", "0");
        return s;
    };
    // The gauge's percent, and the charge shown: on the scale from where
    // this battery runs out, where that has been learned.
    let gauge_pct = pack.percent(true).unwrap_or_else(|| "0".into());
    let pct = ctx.shown_percent(&gauge_pct);
    let state = pack.state();
    let power = pack
        .power()
        .map_or_else(|| "0".to_string(), |p| p.to_string());

    let gap = ctx.gap();
    let half = ctx.config.number("RESPONSE_SECONDS") as f64;
    let [recent, charge_rate, gauge] = record::recent(recent, ctx.now as f64, half, gap)
        .unwrap_or_else(|| [String::new(), String::new(), String::new()]);
    let cutoff = ctx.now - ctx.config.number("TYPICAL_DAYS").saturating_mul(86400);
    let [typ_w, typ_full, typ_runs, _] = record::typical(runs, cutoff as f64);
    let (rp, rs) = ctx.reserve();
    // What a full charge gives on the record's average, to the reserve too.
    let t = awk::num(&typ_full) * (1.0 - awk::num(&rp) / 100.0) - awk::num(&rs);
    let typ_full = awk::d(if t > 0.0 { t } else { 0.0 });

    // What the drain estimate divides by: what has just been measured (near
    // the end, as the gauge reads it), or failing that what recent runs
    // averaged.
    let mut rate = recent.clone();
    if positive(&gauge) && near_the_end(&gauge_pct) {
        rate = gauge.clone();
    }
    if !positive(&rate) {
        rate = typ_w.clone();
    }

    s.put("present", "1");
    s.put("state", state.to_string());
    s.put("percent", pct);
    s.put("gaugePercent", awk::d(awk::num(&gauge_pct) + 0.5));
    let empty = &ctx.learned().empty;
    if !empty.is_empty() {
        s.put("empty", empty.clone());
    }
    s.put("energy", energy.to_string());
    s.put("full", full.to_string());
    s.put("design", design.to_string());
    s.put("power", power.clone());
    s.put("recentWatts", recent);
    s.put("typicalWatts", typ_w);
    s.put("typicalSeconds", typ_full);
    s.put("typicalRuns", typ_runs);
    s.put("cycles", pack.cycles());

    let (e, f) = (energy as f64, full as f64);
    let watts = awk::num(&power) / 1_000_000.0;
    let (d, c) = (state == 'D', state == 'C');
    // The instantaneous reading stands in only while nothing has been
    // measured yet: on the first sample there is no interval to weigh.
    // displayLive says the figure shown is that reading, which the bar then
    // takes from UPower as it changes, rather than from the record.
    let live = (!d && !c) || (d && awk::num(&rate) <= 0.0) || (c && awk::num(&charge_rate) <= 0.0);
    // A rate as awk holds it: its text and whether it is above 0 (a number
    // as one, text that is no number as text).
    let (rate_v, rate_pos) = if awk::num(&rate) <= 0.0 && d {
        (watts, watts > 0.0)
    } else {
        (awk::num(&rate), awk::above_zero(rate.as_bytes()))
    };
    let (crate_v, crate_pos) = if awk::num(&charge_rate) <= 0.0 && c {
        (watts, watts > 0.0)
    } else {
        (
            awk::num(&charge_rate),
            awk::above_zero(charge_rate.as_bytes()),
        )
    };
    s.put("watts", awk::f(watts, 2));
    s.put("rateWatts", awk::f(rate_v, 2));
    s.put("chargeWatts", awk::f(crate_v, 2));
    // What to put in front of a person: the measured drain while draining,
    // the measured fill while filling, and the reading otherwise; never a
    // discharge average quoted at a charging battery.
    s.put(
        "displayWatts",
        awk::f(
            if d {
                rate_v
            } else if c {
                crate_v
            } else {
                watts
            },
            2,
        ),
    );
    s.put("displayLive", (live as u8).to_string());

    // To the reserve the computer hibernates at, not to empty; absent once
    // it is there, as there is nothing honest left to say.
    let reserved = f * awk::num(&rp) / 100.0;
    let rs = awk::num(&rs);
    if d && rate_pos {
        let t = (e - reserved) / 1_000_000.0 / rate_v * 3600.0 - rs;
        if t > 0.0 {
            s.put("timeLeft", awk::d(t));
        }
    }
    if c && crate_pos && f > e {
        s.put(
            "timeToFull",
            awk::d((f - e) / 1_000_000.0 / crate_v * 3600.0),
        );
    }
    // What a full charge would give at the drain in force right now. Absent
    // while charging: how long this battery lasts is not something a
    // charging curve can answer.
    if f > 0.0 && rate_pos && !c {
        let t = (f - reserved) / 1_000_000.0 / rate_v * 3600.0 - rs;
        if t > 0.0 {
            s.put("atRateSeconds", awk::d(t));
        }
    }

    // The run in progress.
    if let Some(run) = runs.last().filter(|r| r.active()) {
        s.put("runStart", awk::d(run.num(0)));
        s.put("runStartPct", awk::d(run.num(2)));
        s.put("runWall", awk::d(run.num(4)));
        s.put("runAwake", awk::d(run.num(5)));
        s.put("runEnergy", awk::d(run.num(6)));
        let watts = if awk::above_zero(run.cols[5].as_bytes()) {
            run.num(6) / run.num(5) * 3600.0 / 1_000_000.0
        } else {
            0.0
        };
        s.put("runWatts", awk::f(watts, 2));
    }
    s
}

/// A number of seconds as a person reads it: "4h 05m", "12m", "40s".
pub fn duration(total: &str) -> String {
    let total = if total.is_empty() { "0" } else { total };
    let mut t = (awk::num(total) + 0.5).trunc();
    if t < 0.0 {
        t = 0.0;
    }
    let h = (t / 3600.0).trunc();
    let m = ((t % 3600.0) / 60.0).trunc();
    if h > 0.0 {
        format!("{}h {:0>2}m", awk::d(h), awk::d(m))
    } else if m > 0.0 {
        format!("{}m", awk::d(m))
    } else {
        format!("{}s", awk::d(t))
    }
}

/// The date of a run's start as `sessions` lists it, in the user's
/// language: "Tue 03 Dec 14:05".
pub fn started(start: &str) -> String {
    clock::format(awk::num(start) as i64, "%a %d %b %H:%M")
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn durations_as_a_person_reads_them() {
        assert_eq!(duration("14700"), "4h 05m");
        assert_eq!(duration("720"), "12m");
        assert_eq!(duration("40"), "40s");
        assert_eq!(duration(""), "0s");
        assert_eq!(duration("-5"), "0s");
        assert_eq!(duration("3599.6"), "1h 00m");
    }

    #[test]
    fn a_rate_is_one_that_is_not_zero() {
        assert!(!positive("") && !positive("0") && !positive("0.00") && positive("0.01"));
        assert!(
            near_the_end("14.99")
                && near_the_end("15")
                && !near_the_end("16.00")
                && !near_the_end("abc")
        );
    }
}
