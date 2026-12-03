//! What the record says: discharge runs, the typical full charge, the days
//! and hours, and the draw now.
//!
//! A discharge run is an unbroken stretch of Discharging samples. Two clocks
//! are kept over it, and they answer different questions:
//!
//!   wall    end minus start. "The battery went from 09:00 to 19:30."
//!   awake   the sum of the gaps between samples, counting only gaps short
//!           enough to have been sampled through. A suspend adds to wall and
//!           not to awake, which is what makes "how long does it actually
//!           last" answerable rather than flattering.
//!
//! Energy consumed is summed the same way, so watts always divide energy
//! that was measured over time that was measured, never one over the other.
//!
//! Every figure is worked out as the Bash version's awk worked it, in the
//! same order, and handed on as awk printed it: what the panel shows and
//! what the tests hold are those bytes.

use std::collections::HashMap;

use crate::awk;
use crate::clock;
use crate::history::Row;

/// A charge in percent of the gauge on the scale that runs from where this
/// battery runs out (<empty>, 0 for the gauge's own zero) to full. Under a
/// charge limit (<limit>, 0 for none) the limit reads as itself, so that a
/// battery the limit holds at 80 % reads 80 %, as Settings and the battery
/// panel say it is held. Not rounded. The shell's ChargeRule and
/// nova-battery-info have the same.
pub fn shown(pct: f64, empty: f64, limit: f64) -> f64 {
    if empty <= 0.0 {
        return pct;
    }
    let top = if limit > empty && limit < 100.0 {
        limit
    } else {
        100.0
    };
    if pct >= top {
        return pct;
    }
    let pct = (pct - empty) / (top - empty) * top;
    if pct < 0.0 {
        0.0
    } else {
        pct
    }
}

/// A discharge run, its columns as written:
///   start_ts end_ts start_pct end_pct wall awake awake_uWh total_uWh
///   full_uWh samples active
/// The charges are as shown (shown), as the bar showed them.
#[derive(Clone, Debug, PartialEq)]
pub struct Run {
    pub cols: [String; 11],
}

impl Run {
    pub fn num(&self, i: usize) -> f64 {
        awk::num(&self.cols[i])
    }
    pub fn end(&self) -> f64 {
        self.num(1)
    }
    pub fn awake(&self) -> f64 {
        self.num(5)
    }
    pub fn drop(&self) -> f64 {
        self.num(6)
    }
    pub fn full(&self) -> f64 {
        self.num(8)
    }
    pub fn active(&self) -> bool {
        awk::strnum(&self.cols[10]).map_or(self.cols[10] == "1", |v| v == 1.0)
    }
}

#[derive(Default)]
struct Open {
    start_ts: f64,
    start_pct: f64,
    end_ts: f64,
    end_pct: f64,
    wall: f64,
    awake: f64,
    adrop: f64,
    tdrop: f64,
    full: f64,
    samples: f64,
    prev_ts: f64,
    prev_e: f64,
    prev_f: f64,
}

/// The discharge runs in <rows> (in time order), oldest first. <gap> is
/// GAP_SECONDS; <empty> and <limit> the learned scale.
pub fn runs(rows: &[Row], gap: f64, empty: f64, limit: f64) -> Vec<Run> {
    let as_shown = |pct: f64| awk::print((shown(pct, empty, limit) + 0.5).trunc());
    let mut out = Vec::new();
    let mut open: Option<Open> = None;
    let mut emit = |open: &mut Option<Open>, active: bool| {
        if let Some(o) = open.take() {
            out.push(Run {
                cols: [
                    awk::print(o.start_ts),
                    awk::print(o.end_ts),
                    as_shown(o.start_pct),
                    as_shown(o.end_pct),
                    awk::print(o.wall),
                    awk::print(o.awake),
                    awk::print(o.adrop),
                    awk::print(o.tdrop),
                    awk::print(o.full),
                    awk::print(o.samples),
                    (active as u8).to_string(),
                ],
            });
        }
    };
    let begin = |ts: f64, pct: f64, e: f64, f: f64| Open {
        start_ts: ts,
        start_pct: pct,
        end_ts: ts,
        end_pct: pct,
        full: f,
        samples: 1.0,
        prev_ts: ts,
        prev_e: e,
        prev_f: f,
        ..Open::default()
    };
    for row in rows {
        if row.state() != b"D" {
            emit(&mut open, false);
            continue;
        }
        let (ts, pct, e, f) = (row.ts(), awk::num(row.cols[2]), row.energy(), row.full());
        let Some(o) = open.as_mut() else {
            open = Some(begin(ts, pct, e, f));
            continue;
        };
        // Charge that appeared between two Discharging samples means the
        // machine was plugged in and unplugged again while nothing was
        // watching. The run ended back there.
        // A battery taken out or put in (a ThinkPad's that comes out,
        // swapped while the other runs it): the energy of the two together
        // moved by a whole battery, which is no energy used. The size moves
        // with it, and the run ends there.
        if e > o.prev_e + f * 0.01 || f < o.prev_f * 0.97 || f > o.prev_f * 1.03 {
            emit(&mut open, false);
            open = Some(begin(ts, pct, e, f));
            continue;
        }
        let dt = ts - o.prev_ts;
        let de = (o.prev_e - e).max(0.0);
        o.wall += dt;
        o.tdrop += de;
        if dt <= gap {
            o.awake += dt;
            o.adrop += de;
        }
        o.end_ts = ts;
        o.end_pct = pct;
        o.full = f;
        o.samples += 1.0;
        o.prev_ts = ts;
        o.prev_e = e;
        o.prev_f = f;
    }
    emit(&mut open, true);
    out
}

/// Two minutes of runtime is enough to count towards the typical figure,
/// though not enough to list as a run of its own: the projection has
/// something to say within minutes of a fresh start.
pub const TYPICAL_MIN: f64 = 120.0;

/// The projection everything else quotes: the recent runs pooled, the
/// energy they used divided by the time they were awake, and how long a
/// full battery lasts at that rate. Pooled rather than an average of
/// averages: five minutes at the coffee machine weigh less than a flight.
/// (watts, full-charge seconds, runs, awake seconds), as written.
pub fn typical(runs: &[Run], cutoff: f64) -> [String; 4] {
    let (mut awake, mut drop, mut full, mut count) = (0.0, 0.0, 0.0f64, 0u64);
    for run in runs {
        if run.end() < cutoff || run.awake() < TYPICAL_MIN {
            continue;
        }
        awake += run.awake();
        drop += run.drop();
        count += 1;
        if run.full() > full {
            full = run.full();
        }
    }
    if awake <= 0.0 || drop <= 0.0 || full <= 0.0 {
        return ["0".into(), "0".into(), "0".into(), "0".into()];
    }
    let rate = drop / awake;
    [
        awk::f(rate * 3600.0 / 1_000_000.0, 2),
        awk::d(full / rate),
        count.to_string(),
        awk::d(awake),
    ]
}

/// One row a day for the <span> days ending today, oldest first, whether
/// or not it saw any battery: date, day's name, awake seconds on battery,
/// µWh used, average watts. The walk is anchored at local noon and stepped
/// by whole days: stepping back from now would skip or repeat a day across
/// a daylight-saving change.
pub fn days(rows: &[Row], now: i64, span: i64, gap: f64) -> Vec<[String; 5]> {
    let mut secs: HashMap<String, f64> = HashMap::new();
    let mut drop: HashMap<String, f64> = HashMap::new();
    let mut prev: Option<(f64, f64)> = None;
    for row in rows {
        if row.state() != b"D" {
            prev = None;
            continue;
        }
        let (ts, e) = (row.ts(), row.energy());
        if let Some((pt, pe)) = prev {
            let dt = ts - pt;
            let de = (pe - e).max(0.0);
            if dt > 0.0 && dt <= gap {
                let day = clock::date(ts as i64);
                *secs.entry(day.clone()).or_default() += dt;
                *drop.entry(day).or_default() += de;
            }
        }
        prev = Some((ts, e));
    }
    let noon = clock::noon(now);
    (0..span.max(0))
        .rev()
        .map(|i| {
            let t = noon.saturating_sub(i.saturating_mul(86400));
            let day = clock::date(t);
            let s = secs.get(&day).copied().unwrap_or(0.0);
            let d = drop.get(&day).copied().unwrap_or(0.0);
            let watts = if s > 0.0 {
                d / s * 3600.0 / 1_000_000.0
            } else {
                0.0
            };
            [
                day,
                clock::format(t, "%a"),
                awk::d(s),
                awk::d(d),
                awk::f(watts, 2),
            ]
        })
        .collect()
}

/// Today, hour by hour: how long each hour ran on battery and what it
/// drew, from today's file as written. An hour plugged in, asleep or off
/// reads as empty rather than as zero watts. An interval counts in the hour
/// it ended in. (hour, awake seconds, µWh, watts)
pub fn hours(today: &[u8], gap: f64) -> Vec<[String; 4]> {
    let mut secs = [0.0f64; 24];
    let mut drop = [0.0f64; 24];
    let mut prev: Option<(f64, f64)> = None;
    for line in crate::learned::ended_lines(today) {
        let Some(cols) = crate::history::columns(line) else {
            prev = None;
            continue;
        };
        if cols[1] != b"D" {
            prev = None;
            continue;
        }
        let (ts, e) = (awk::num(cols[0]), awk::num(cols[3]));
        if let Some((pt, pe)) = prev {
            let dt = ts - pt;
            let de = (pe - e).max(0.0);
            if dt > 0.0 && dt <= gap {
                let h = clock::hour(ts as i64) as usize;
                secs[h] += dt;
                drop[h] += de;
            }
        }
        prev = Some((ts, e));
    }
    (0..24)
        .map(|h| {
            let watts = if secs[h] > 0.0 {
                drop[h] / secs[h] * 3600.0 / 1_000_000.0
            } else {
                0.0
            };
            [
                h.to_string(),
                awk::d(secs[h]),
                awk::d(drop[h]),
                awk::f(watts, 2),
            ]
        })
        .collect()
}

/// How far back the live estimate looks; anything older is weighted to
/// nothing by then anyway.
pub const RECENT_WINDOW: f64 = 1800.0;

/// The draw now, measured: every interval of the last half hour weighted by
/// its age, halving every <half> seconds (RESPONSE_SECONDS), so the last
/// five minutes decide the number and the half hour before them damps it.
/// Drain and fill from one walk, and the drain as the gauge's own power
/// readings give it, for the end of a charge. As written, "%.2f" each;
/// None where <half> is 0 (the Bash's awk stopped there, dividing by it).
///
/// Five minutes was chosen against 74 days of a P1's own record (12 017
/// moments in 81 runs, each estimate held against the draw that followed):
/// the most accurate of the half-lives tried (13.8 % median error against
/// 14.5 % for one minute), and three times steadier. Held again on
/// 2026-11-29 against 88 days, scored on the newest 40 %: 11.2 %, and
/// nothing did better. Battery Life's README has the rest.
pub fn recent(rows: &[Row], now: f64, half: f64, gap: f64) -> Option<[String; 3]> {
    const LN2: f64 = std::f64::consts::LN_2;
    let rate = |wd: f64, wt: f64| {
        if wt < 30.0 || wd <= 0.0 {
            0.0
        } else {
            wd / wt * 3600.0 / 1_000_000.0
        }
    };
    let (mut dd, mut dt_, mut cd, mut ct, mut gw, mut gt) = (0.0, 0.0, 0.0, 0.0, 0.0, 0.0);
    // The state of the row before, keyed so that a row either side of a
    // plug event never pairs up into an interval that spans both.
    let mut have: Option<(Vec<u8>, f64, f64, f64)> = None;
    for row in rows {
        // The Bash read these rows split on blanks, not tabs.
        let f: Vec<&[u8]> = awk::words(row.line).collect();
        let col = |i: usize| f.get(i).copied().unwrap_or(b"");
        let state = col(1);
        let ts_ok = awk::strnum(col(0)).is_some_and(|ts| ts >= now - RECENT_WINDOW);
        if !((state == b"D" || state == b"C") && ts_ok) {
            have = None;
            continue;
        }
        let (ts, e, p) = (awk::num(col(0)), awk::num(col(3)), awk::num(col(5)));
        if let Some((ref was, pt, pe, pp)) = have {
            if was.as_slice() == state {
                let dt = ts - pt;
                let charging = state == b"C";
                let mut de = (if charging { e - pe } else { pe - e }).max(0.0);
                // The gauge moved, not the machine, when the energy it
                // reports changed three times more or less than the power
                // readings either side allow: a worn battery's gauge drops a
                // fifth of its charge in two minutes when it corrects
                // itself, then holds still while it drains. The readings
                // stand in for that interval.
                let pde = (p + pp) / 2.0 * dt / 3600.0;
                if p > 0.0 && pp > 0.0 && (de > 3.0 * pde || 3.0 * de < pde) {
                    de = pde;
                }
                if dt > 0.0 && dt <= gap {
                    if half == 0.0 {
                        return None;
                    }
                    // Weighted at the middle of the interval, when the
                    // energy it accounts for was moved.
                    let age = (now - (ts + pt) / 2.0).max(0.0);
                    let w = (-LN2 * age / half).exp();
                    if charging {
                        cd += w * de;
                        ct += w * dt;
                    } else {
                        dd += w * de;
                        dt_ += w * dt;
                        if p > 0.0 && pp > 0.0 {
                            gw += w * dt * (p + pp) / 2.0;
                            gt += w * dt;
                        }
                    }
                }
            }
        }
        have = Some((state.to_vec(), ts, e, p));
    }
    let gauge = if gt < 30.0 || gw <= 0.0 {
        0.0
    } else {
        gw / gt / 1_000_000.0
    };
    Some([
        awk::f(rate(dd, dt_), 2),
        awk::f(rate(cd, ct), 2),
        awk::f(gauge, 2),
    ])
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::history::columns;

    fn rows(lines: &[String]) -> Vec<Row<'_>> {
        lines
            .iter()
            .map(|l| Row {
                line: l.as_bytes(),
                cols: columns(l.as_bytes()).unwrap(),
                date: "",
            })
            .collect()
    }

    /// A row at <ts>, <state>, <energy> µWh of 74.48 Wh, drawing <power> µW.
    fn row(ts: i64, state: &str, energy: i64, power: i64) -> String {
        format!(
            "{ts}\t{state}\t{}\t{energy}\t74480000\t{power}",
            energy * 100 / 74480000
        )
    }

    #[test]
    fn the_scale_runs_from_where_the_battery_runs_out() {
        assert_eq!(shown(50.0, 0.0, 0.0), 50.0);
        assert!((shown(50.0, 10.0, 0.0) - 44.444).abs() < 0.001);
        assert_eq!(shown(9.0, 11.18, 0.0), 0.0);
        // Held at its limit, it reads it; below, from the point to the limit.
        assert_eq!(shown(80.0, 11.18, 80.0), 80.0);
        assert!((shown(50.0, 11.18, 80.0) - 45.12).abs() < 0.01);
        assert_eq!(shown(90.0, 11.18, 80.0), 90.0);
    }

    #[test]
    fn an_hour_at_twenty_watts_is_one_run_of_an_hour() {
        let lines: Vec<String> = (0..=60)
            .map(|i| {
                row(
                    1_000_000 + i * 60,
                    "D",
                    60_000_000 - i * 333_333,
                    20_000_000,
                )
            })
            .collect();
        let runs = runs(&rows(&lines), 300.0, 0.0, 0.0);
        assert_eq!(runs.len(), 1);
        let r = &runs[0];
        assert_eq!(
            (r.cols[4].as_str(), r.cols[5].as_str(), r.cols[6].as_str()),
            ("3600", "3600", "19999980")
        );
        assert!(r.active());
        let t = typical(&runs, 0.0);
        assert_eq!(
            t,
            [
                "20.00".to_string(),
                "13406".into(),
                "1".into(),
                "3600".into()
            ]
        );
    }

    #[test]
    fn a_suspend_counts_against_the_charge_and_not_the_runtime() {
        let mut lines: Vec<String> = (0..=30)
            .map(|i| row(1_000_000 + i * 60, "D", 60_000_000 - i * 333_333, 1))
            .collect();
        lines.extend((0..=30).map(|i| row(1_009_000 + i * 60, "D", 50_000_000 - i * 333_333, 1)));
        let r = &runs(&rows(&lines), 300.0, 0.0, 0.0)[0];
        assert_eq!(r.cols[4], "10800", "wall spans the suspend");
        assert_eq!(r.cols[5], "3600", "awake does not");
    }

    #[test]
    fn a_charge_or_a_battery_swapped_in_the_middle_splits_the_run() {
        let mut lines: Vec<String> = (0..=10)
            .map(|i| row(1_000_000 + i * 60, "D", 60_000_000 - i * 300_000, 1))
            .collect();
        // Charged while nothing watched: more energy than before.
        lines.extend((0..=10).map(|i| row(1_001_000 + i * 60, "D", 70_000_000 - i * 300_000, 1)));
        assert_eq!(runs(&rows(&lines), 300.0, 0.0, 0.0).len(), 2);
        // The size moved by a battery: a swap, no energy used.
        let mut swapped: Vec<String> = (0..=10)
            .map(|i| row(1_000_000 + i * 60, "D", 60_000_000 - i * 300_000, 1))
            .collect();
        swapped.push("1001000\tD\t50\t30000000\t45000000\t1".to_string());
        let r = runs(&rows(&swapped), 300.0, 0.0, 0.0);
        assert_eq!(r.len(), 2);
        assert_eq!(r[1].cols[9], "1");
    }

    #[test]
    fn the_draw_now_follows_the_last_minutes() {
        let now = 2_000_000.0;
        // Half an hour at 20 W by energy, the gauge reading 15 W.
        let lines: Vec<String> = (0..=10)
            .map(|i| {
                row(
                    2_000_000 - 1800 + i * 180,
                    "D",
                    37_240_000 - i * 1_000_000,
                    15_000_000,
                )
            })
            .collect();
        let r = recent(&rows(&lines), now, 300.0, 300.0).unwrap();
        assert_eq!(r, ["20.00".to_string(), "0.00".into(), "15.00".into()]);
        // No half-life is no estimate, as the Bash's awk stopped there.
        assert!(recent(&rows(&lines), now, 0.0, 300.0).is_none());
        // A clock set back: rows from the future count as now, not as more.
        let ahead: Vec<String> = (0..=10)
            .map(|i| {
                row(
                    2_000_000 + i * 180,
                    "D",
                    37_240_000 - i * 1_000_000,
                    15_000_000,
                )
            })
            .collect();
        let r = recent(&rows(&ahead), now, 300.0, 300.0).unwrap();
        assert_eq!(r[0], "20.00");
    }
}
