//! What the record says: the time left, how long a charge lasts, each hour
//! and day on battery, and what used it.

use std::collections::BTreeMap;

use crate::apps;
use crate::battery::{Battery, State};
use crate::clock;
use crate::record::{self, Row, Use};

/// Where Nova sleeps or hibernates, in percent: the time left is to there.
/// The battery service's `actAt` (services/battery) is the same.
pub const RESERVE: i64 = 3;
/// How many days the usual draw is taken over.
pub const USUAL_DAYS: i32 = 14;

/// Whether <to> was noted with the computer on since <from>. One between them
/// may be lost (a line cut off), or they are days apart (a time zone further
/// west goes on in yesterday's file).
fn follows(from: &Row, to: &Row) -> bool {
    to.awake > 0 && (to.time - from.time - to.awake).abs() <= record::DRIFT
}

/// More charge than before: it was plugged in while nobody looked.
fn charged(from: &Row, to: &Row) -> bool {
    to.energy > from.energy + from.full / 100
}

/// Two readings on battery, one after the other: the seconds awake between
/// them, 0 where the computer slept or was off, and the µWh that went.
fn drains(rows: &[Row]) -> impl Iterator<Item = (&Row, i64, i64)> {
    rows.windows(2)
        .filter(|pair| pair.iter().all(|row| row.state == State::Discharging))
        .filter(|pair| pair[1].awake == 0 || follows(&pair[0], &pair[1]))
        // Another battery put in, or its gauge set right: no energy went.
        .filter(|pair| (pair[0].full - pair[1].full).abs() <= pair[0].full / 33)
        .filter(|pair| !charged(&pair[0], &pair[1]))
        .map(|pair| {
            let gone = (pair[0].energy - pair[1].energy).max(0);
            (&pair[1], pair[1].awake, gone)
        })
}

/// Watts, from µWh over seconds.
fn watts(energy: i64, seconds: i64) -> f64 {
    energy as f64 * 3600.0 / 1e6 / seconds.max(1) as f64
}

/// The draw or the charge going on, in watts. None until there is half a
/// minute of it.
///
/// A minute of ordinary use draws a quarter more or less than the next, which
/// says nothing of the hours to come: a long average holds the time left
/// still. What differs from that by more is a change (a game, a film ended),
/// and the last minutes have it.
pub fn rate(rows: &[Row], state: State, dark: bool, usual: Option<f64>, now: i64) -> Option<f64> {
    let lately = |half| average(rows, state, dark, usual, now, half);
    let (long, last) = (lately(1200.0)?, lately(300.0)?);
    let change = (last / long - 1.0).abs();
    Some(long + (last - long) * ((change - 0.15) / 0.1).clamp(0.0, 1.0))
}

/// The same over the last hour, what is <half> seconds old counting half. Of
/// a drain only the time with the screens on or off (<dark>) as they are now.
///
/// The first minutes after the charger went out, or after a sleep, say little
/// of the hours to come: they count as if five at the <usual> draw had gone
/// before them, so that the time left does not halve and double.
fn average(
    rows: &[Row],
    state: State,
    dark: bool,
    usual: Option<f64>,
    now: i64,
    half: f64,
) -> Option<f64> {
    let (mut energy, mut time, mut began) = (0.0, 0.0, now);
    for pair in rows.windows(2) {
        let (from, to) = (&pair[0], &pair[1]);
        let alike = |row: &Row| row.state == state && row.dark == dark;
        if !alike(from) || !alike(to) || !follows(from, to) || to.time < now - 3600 {
            continue;
        }
        began = began.min(from.time);
        let seconds = to.awake as f64;
        let moved = (to.energy - from.energy) as f64;
        let mut moved = match state {
            State::Charging => moved.max(0.0),
            _ => (-moved).max(0.0),
        };
        // A gauge that jumps or stands still is setting itself right: then
        // the power it read says more than the energy it counted.
        let read = (from.power + to.power) as f64 / 2.0 * seconds / 3600.0;
        if from.power > 0 && to.power > 0 && (moved > 3.0 * read || 3.0 * moved < read) {
            moved = read;
        }
        let age = (now - (from.time + to.time) / 2).max(0) as f64;
        let weight = 0.5f64.powf(age / half);
        energy += weight * moved;
        time += weight * seconds;
    }
    if time < 30.0 || energy <= 0.0 {
        return None;
    }
    let before = usual.map_or(0.0, |_| 300.0 * 0.5f64.powf((now - began) as f64 / half));
    let drawn = energy / 1e6 * 3600.0 + before * usual.unwrap_or(0.0);
    Some(drawn / (time + before))
}

/// The draw of all the time on battery with a screen on, in watts, once there
/// is ten minutes of it.
pub fn usual(rows: &[Row]) -> Option<f64> {
    let (time, energy) = drains(rows)
        .filter(|(row, awake, _)| *awake > 0 && !row.dark)
        .fold((0, 0), |(t, e), (_, awake, gone)| (t + awake, e + gone));
    (time >= 600 && energy > 0).then(|| watts(energy, time))
}

/// Seconds to move so much energy at so many watts: over an hour in steps of
/// five minutes, as nobody knows it better.
fn seconds(energy: i64, watts: f64) -> i64 {
    let exact = energy.max(0) as f64 / 1e6 / watts * 3600.0;
    let step = if exact > 3600.0 { 300.0 } else { 1.0 };
    ((exact / step).round() * step) as i64
}

/// Right now.
pub struct Now {
    pub watts: f64,
    /// Until Nova sleeps or hibernates, while the battery drains.
    pub left: Option<i64>,
    /// Until it is full, or at its limit, while it charges.
    pub to_full: Option<i64>,
}

/// <dark>: every screen is off, and the <usual> draw, which is with one on,
/// says nothing of it.
pub fn now(battery: &Battery, rows: &[Row], usual: Option<f64>, dark: bool, now: i64) -> Now {
    let usual = usual.filter(|_| !dark);
    // The battery's own word for the moment: as a charger goes in or out, it
    // is of before, or nothing yet, so no time is said by it.
    let read = battery.power as f64 / 1e6;
    let time = |energy: i64, watts: Option<f64>| {
        let watts = watts.filter(|watts| *watts > 0.0 && energy > 0)?;
        Some(seconds(energy, watts))
    };
    match battery.state {
        State::Discharging => {
            let watts = rate(rows, battery.state, dark, usual, now).or(usual);
            Now {
                watts: watts.unwrap_or(read),
                left: time(battery.energy - battery.full * RESERVE / 100, watts),
                to_full: None,
            }
        }
        State::Charging if !battery.held() => {
            let watts = rate(rows, battery.state, false, None, now);
            let top = battery.full * battery.limit.map_or(100, |(_, end)| end) / 100;
            Now {
                watts: watts.unwrap_or(read),
                left: None,
                // Where a limit of the firmware's own stops, it does not say.
                to_full: time(top - battery.energy, watts).filter(|_| !battery.long_life),
            }
        }
        _ => Now {
            watts: read,
            left: None,
            to_full: None,
        },
    }
}

/// How long a full charge lasts at so many watts.
pub fn full_charge(full: i64, watts: f64) -> i64 {
    seconds(full * (100 - RESERVE) / 100, watts)
}

/// The stretch on battery going on.
pub struct Stretch {
    pub start: i64,
    pub percent: i64,
    pub awake: i64,
}

pub fn stretch(rows: &[Row]) -> Option<Stretch> {
    let mut first = rows.last().filter(|r| r.state == State::Discharging)?;
    let mut awake = 0;
    for pair in rows.windows(2).rev() {
        if pair[0].state != State::Discharging || charged(&pair[0], &pair[1]) {
            break;
        }
        awake += pair[1].awake;
        first = &pair[0];
    }
    Some(Stretch {
        start: first.time,
        percent: first.percent,
        awake,
    })
}

/// Time on battery: seconds awake, and the percent of a full charge that
/// went in them and while asleep.
#[derive(Clone, Default)]
pub struct Spell {
    pub awake: i64,
    energy: i64,
    asleep: i64,
    full: i64,
}

impl Spell {
    fn add(&mut self, row: &Row, awake: i64, gone: i64) {
        self.full = row.full;
        if awake > 0 {
            self.awake += awake;
            self.energy += gone;
        } else {
            self.asleep += gone;
        }
    }

    pub fn watts(&self) -> f64 {
        watts(self.energy, self.awake)
    }

    pub fn used(&self) -> f64 {
        (self.energy + self.asleep) as f64 * 100.0 / self.full.max(1) as f64
    }

    pub fn asleep(&self) -> f64 {
        self.asleep as f64 * 100.0 / self.full.max(1) as f64
    }
}

/// An hour of today: the charge at its end, and whether a charger was in.
pub struct Hour {
    pub percent: i64,
    pub plugged: bool,
    pub spell: Spell,
}

/// Today's hours up to this one; none before the first reading.
pub fn hours(rows: &[Row], now: i64) -> Vec<Option<Hour>> {
    let today = clock::date(now);
    let mut spells = vec![Spell::default(); 24];
    for (row, awake, gone) in drains(rows) {
        if clock::date(row.time) == today {
            spells[clock::hour(row.time)].add(row, awake, gone);
        }
    }
    let mut last = rows
        .iter()
        .rev()
        .find(|row| clock::date(row.time) < today)
        .cloned();
    let of_today: Vec<&Row> = rows
        .iter()
        .filter(|row| clock::date(row.time) == today)
        .collect();
    (0..=clock::hour(now))
        .zip(spells)
        .map(|(hour, spell)| {
            let newest = of_today.iter().rev().find(|r| clock::hour(r.time) == hour);
            if let Some(newest) = newest {
                last = Some(Row::clone(newest));
            }
            last.as_ref().map(|row| Hour {
                percent: row.percent,
                plugged: row.state != State::Discharging,
                spell,
            })
        })
        .collect()
}

pub fn days(rows: &[Row], dates: &[String]) -> Vec<Spell> {
    let mut spells = vec![Spell::default(); dates.len()];
    for (row, awake, gone) in drains(rows) {
        let date = clock::date(row.time);
        if let Some(day) = dates.iter().position(|d| *d == date) {
            spells[day].add(row, awake, gone);
        }
    }
    spells
}

/// The apps that used the processor most on <dates>, each with its share of
/// all it did, in percent; those of one percent or more, eight at most.
pub fn top_apps(used: &Use, dates: &[String]) -> Vec<(String, i64)> {
    let mut times: BTreeMap<&str, i64> = BTreeMap::new();
    for ((date, _, id), time) in used {
        if dates.contains(date) {
            *times.entry(id).or_default() += time;
        }
    }
    let all = times.remove(apps::ALL).unwrap_or(0).max(1);
    let mut shares: Vec<(String, i64)> = times
        .into_iter()
        .map(|(id, time)| (id.to_string(), ((time * 100 + all / 2) / all).min(100)))
        .filter(|(_, share)| *share > 0)
        .collect();
    shares.sort_by(|a, b| b.1.cmp(&a.1).then_with(|| a.0.cmp(&b.0)));
    shares.truncate(8);
    shares
}

#[cfg(test)]
mod tests {
    use super::*;

    /// 2026-12-03 at noon in UTC, whatever the test's zone makes of it.
    const NOON: i64 = 1_796_299_200;
    const FULL: i64 = 40_000_000;

    fn row(time: i64, state: State, energy: i64, awake: i64) -> Row {
        Row {
            time,
            state,
            percent: energy * 100 / FULL,
            energy,
            full: FULL,
            power: 0,
            awake,
            dark: false,
        }
    }

    /// On battery at <watts> from <energy> µWh, a reading a minute.
    fn drain(from: i64, minutes: i64, energy: i64, watts: f64) -> Vec<Row> {
        let step = (watts * 1e6 / 60.0) as i64;
        (0..=minutes)
            .map(|m| {
                let awake = if m == 0 { 0 } else { 60 };
                row(from + m * 60, State::Discharging, energy - m * step, awake)
            })
            .collect()
    }

    fn battery(state: State, energy: i64, power: i64) -> Battery {
        Battery {
            state,
            percent: energy * 100 / FULL,
            energy,
            full: FULL,
            design: FULL,
            power,
            cycles: vec![],
            limit: None,
            long_life: false,
            plugged: state != State::Discharging,
        }
    }

    #[test]
    fn the_time_left_is_to_where_nova_sleeps_at_the_measured_draw() {
        let rows = drain(NOON, 30, 30_000_000, 8.0);
        let last = rows.last().unwrap();
        // The gauge's 20 W of this second does not count.
        let now = now(
            &battery(State::Discharging, last.energy, 20_000_000),
            &rows,
            None,
            false,
            last.time,
        );
        assert!((now.watts - 8.0).abs() < 0.01, "{}", now.watts);
        // 24.8 Wh, in steps of five minutes: 3 h 6.
        assert_eq!(now.left.unwrap() / 60, 185);
    }

    #[test]
    fn the_draw_follows_a_change_within_minutes() {
        let mut rows = drain(NOON, 30, 30_000_000, 5.0);
        let (time, energy) = (rows[30].time, rows[30].energy);
        rows.extend_from_slice(&drain(time, 10, energy, 20.0)[1..]);
        let rate = rate(&rows, State::Discharging, false, None, time + 600).unwrap();
        assert!((15.0..18.0).contains(&rate), "{rate}");
    }

    #[test]
    fn the_time_left_does_not_jump_in_the_first_minutes() {
        let left = |rows: &[Row]| {
            let last = rows.last().unwrap();
            let battery = battery(State::Discharging, last.energy, 45_000_000);
            let now = now(&battery, rows, Some(7.0), false, last.time);
            now.left.unwrap() as f64
        };
        // A busy start, at three times the usual draw.
        let mut rows = drain(NOON, 1, 36_000_000, 21.0);
        let (at_once, minute) = (left(&rows[..1]), left(&rows));
        let ratio = minute / at_once;
        assert!((0.6..1.0).contains(&ratio), "{at_once} {minute}");
        // What goes on for a quarter of an hour is believed.
        let (time, energy) = (rows[1].time, rows[1].energy);
        rows.extend_from_slice(&drain(time, 15, energy, 21.0)[1..]);
        let rate = rate(&rows, State::Discharging, false, Some(7.0), time + 900).unwrap();
        assert!(rate > 18.0, "{rate}");
    }

    #[test]
    fn hours_with_the_lid_shut_say_nothing_of_the_time_left_in_use() {
        let mut rows = drain(NOON, 150, 39_000_000, 1.6);
        rows.iter_mut().for_each(|row| row.dark = true);
        let shut = rows.last().unwrap().clone();
        let asked = |rows: &[Row], dark| {
            let last = rows.last().unwrap();
            let battery = battery(State::Discharging, last.energy, 7_000_000);
            now(&battery, rows, usual(rows), dark, last.time).left
        };
        assert!(asked(&rows, true).unwrap() > 20 * 3600);
        assert_eq!(usual(&rows), None);
        // Opened: no time until there is a measure, and then that of the use.
        rows.extend_from_slice(&drain(shut.time, 15, shut.energy, 7.0)[1..]);
        for minute in 152..rows.len() {
            let left = asked(&rows[..=minute], false).unwrap();
            assert!((4 * 3600..6 * 3600).contains(&left), "{minute}: {left}");
        }
    }

    #[test]
    fn the_time_left_stands_still_in_ordinary_use() {
        // What a browser and an editor draw, minute by minute.
        let watts = [7.3, 8.0, 7.5, 6.6, 5.7, 5.1, 5.3, 5.4, 7.0, 7.3, 7.1, 5.5];
        let mut rows = drain(NOON, 0, 36_000_000, 0.0);
        for minute in 0..120 {
            let (last, watts) = (rows.last().unwrap(), watts[minute % watts.len()]);
            let next = drain(last.time, 1, last.energy, watts).remove(1);
            rows.push(next);
        }
        let lefts: Vec<i64> = (45..rows.len())
            .map(|end| {
                let last = &rows[end];
                let battery = battery(State::Discharging, last.energy, 0);
                let now = now(&battery, &rows[..=end], Some(6.5), false, last.time);
                now.left.unwrap() / 60
            })
            .collect();
        for pair in lefts.windows(2) {
            assert!((pair[0] - pair[1]).abs() <= 5, "{lefts:?}");
        }
        // And never more than a quarter of an hour before.
        let (ends, starts) = (lefts.iter().skip(15), lefts.iter());
        assert!(ends.zip(starts).all(|(end, start)| end <= start));
    }

    #[test]
    fn a_time_waits_for_a_measure() {
        // The charger just in: the battery still says next to nothing of it.
        let rows = [row(NOON, State::Charging, 20_000_000, 60)];
        let plugged = battery(State::Charging, 20_000_000, 300_000);
        let charging = now(&plugged, &rows, None, false, NOON);
        assert_eq!((charging.watts, charging.to_full), (0.3, None));
        // Just out, on a computer new to Nova: what it says is the charge's.
        let rows = [row(NOON, State::Discharging, 20_000_000, 60)];
        let unplugged = battery(State::Discharging, 20_000_000, 45_000_000);
        assert_eq!(now(&unplugged, &rows, None, false, NOON).left, None);
    }

    #[test]
    fn a_line_lost_or_a_day_out_of_order_is_no_time_on_battery() {
        let mut rows = drain(NOON, 20, 30_000_000, 6.0);
        rows.drain(5..10);
        assert!((usual(&rows).unwrap() - 6.0).abs() < 0.01);
        // West of midnight: the day before goes on, then today's first file.
        let mut rows = drain(NOON + 36_000, 30, 20_000_000, 6.0);
        rows.extend(drain(NOON, 30, 30_000_000, 6.0));
        rows.extend_from_slice(&drain(NOON + 37_800, 30, 17_000_000, 6.0)[1..]);
        assert!((usual(&rows).unwrap() - 6.0).abs() < 0.01);
    }

    #[test]
    fn charged_while_nobody_looked_is_no_time_on_battery() {
        let mut rows = drain(NOON, 20, 30_000_000, 6.0);
        let later = NOON + 1200 + 7200;
        rows.push(row(later, State::Discharging, 39_000_000, 7200));
        assert!((usual(&rows).unwrap() - 6.0).abs() < 0.01);
    }

    #[test]
    fn a_gauge_that_jumps_goes_by_the_power_it_read() {
        let mut rows = drain(NOON, 10, 30_000_000, 6.0);
        for (i, row) in rows.iter_mut().enumerate() {
            row.power = 6_000_000;
            if i > 5 {
                row.energy -= 5_000_000;
            }
        }
        let rate = rate(&rows, State::Discharging, false, None, NOON + 600).unwrap();
        assert!((rate - 6.0).abs() < 0.1, "{rate}");
    }

    #[test]
    fn sleep_is_no_time_on_battery_and_its_drain_is_told_apart() {
        let mut rows = drain(NOON, 60, 30_000_000, 6.0);
        let (time, energy) = (rows[60].time, rows[60].energy);
        rows.extend(drain(time + 3600, 60, energy - 400_000, 6.0));
        assert!((usual(&rows).unwrap() - 6.0).abs() < 0.01);
        let dates = clock::dates(time, 2);
        let spell = &days(&rows, &dates)[1];
        assert_eq!(spell.awake, 7200);
        assert!((spell.used() - 31.0).abs() < 0.01, "{}", spell.used());
        assert!((spell.asleep() - 1.0).abs() < 0.01);
        let stretch = stretch(&rows).unwrap();
        assert_eq!((stretch.start, stretch.percent), (NOON, 75));
        assert_eq!(stretch.awake, 7200);
    }

    #[test]
    fn a_charge_in_between_begins_a_new_stretch() {
        let mut rows = drain(NOON, 10, 20_000_000, 6.0);
        rows.extend(drain(NOON + 7200, 10, 38_000_000, 6.0));
        assert_eq!(stretch(&rows).unwrap().percent, 95);
        rows.push(row(NOON + 9000, State::Charging, 37_000_000, 60));
        assert!(stretch(&rows).is_none());
    }

    #[test]
    fn another_battery_put_in_used_no_energy() {
        let mut rows = drain(NOON, 20, 30_000_000, 6.0);
        let mut other = drain(NOON + 1260, 20, 10_000_000, 6.0);
        for row in &mut other {
            row.full = 20_000_000;
        }
        other[0].awake = 60;
        rows.extend(other);
        assert!((usual(&rows).unwrap() - 6.0).abs() < 0.01);
    }

    #[test]
    fn charging_counts_to_the_limit() {
        let rows: Vec<Row> = (0..=10)
            .map(|m| row(NOON + m * 60, State::Charging, 20_000_000 + m * 500_000, 60))
            .collect();
        let mut battery = battery(State::Charging, 25_000_000, 0);
        let to_full = |b: &Battery| now(b, &rows, None, false, NOON + 600).to_full.unwrap() / 60;
        assert_eq!(to_full(&battery), 30);
        battery.limit = Some((75, 80));
        assert_eq!(to_full(&battery), 14);
    }

    #[test]
    fn an_hour_keeps_the_charge_it_ended_on_and_one_asleep_the_one_before() {
        // Noon where the test runs, so that midnight is far.
        let noon = NOON + (12 - clock::hour(NOON) as i64) * 3600;
        let rows = drain(noon, 90, 30_000_000, 6.0);
        let first = 12;
        let hours = hours(&rows, noon + 3 * 3600);
        assert_eq!(hours.len(), first + 4);
        assert!(hours[..first].iter().all(Option::is_none));
        let at = |h: usize| hours[first + h].as_ref().unwrap();
        assert_eq!((at(1).percent, at(1).spell.awake), (rows[90].percent, 1860));
        assert_eq!((at(2).percent, at(2).spell.awake), (rows[90].percent, 0));
    }

    #[test]
    fn apps_are_shares_of_all_that_ran() {
        let day = "2026-12-03".to_string();
        let used: Use = [
            (9, apps::ALL, 1000),
            (9, "firefox", 300),
            (10, "firefox", 200),
        ]
        .into_iter()
        .chain([(9, "foot", 4), (10, apps::ALL, 1000), (10, "zed", 250)])
        .map(|(hour, id, time)| ((day.clone(), hour, id.to_string()), time))
        .collect();
        let shares = top_apps(&used, &[day]);
        assert_eq!(shares, [("firefox".into(), 25), ("zed".into(), 13)]);
    }
}
