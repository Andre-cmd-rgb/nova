//! The record: a reading of the battery a minute or so apart while its
//! charge moves, and what used the processor while it drained.
//!
//! Readings gather in the session's runtime folder, which is memory, and go
//! to the disk ten minutes at a time or as something happens, so that the
//! record does not keep the disk awake. On disk a day is two files:
//! DATE.tsv, a reading a line, and DATE.apps, processor time by hour and app.

use std::collections::BTreeMap;
use std::fs::{self, File};
use std::io::{self, Write};
use std::path::{Path, PathBuf};

use crate::apps::{self, Times};
use crate::battery::{Battery, State};
use crate::clock;

/// How long a reading may wait in memory, in seconds.
const WAIT: i64 = 600;
/// How many days are kept.
const KEEP: i32 = 30;
/// How many seconds the two clocks may differ over, between two readings,
/// before the computer slept or its clock was set.
pub const DRIFT: i64 = 5;

#[derive(Clone, Debug, PartialEq)]
pub struct Row {
    pub time: i64,
    pub state: State,
    pub percent: i64,
    pub energy: i64,
    pub full: i64,
    pub power: i64,
    /// Seconds since the reading before, if the computer was on and awake
    /// for all of them; else 0.
    pub awake: i64,
    /// On battery with every screen off: its state's letter is a small one.
    pub dark: bool,
}

impl Row {
    fn parse(line: &str) -> Option<Row> {
        let mut words = line.split('\t');
        let time = words.next()?.parse().ok()?;
        let letter = words.next()?;
        let state = State::from_letter(&letter.to_uppercase())?;
        let mut number = || words.next()?.parse::<i64>().ok();
        Some(Row {
            time,
            state,
            percent: number()?,
            energy: number()?,
            full: number().filter(|full| *full > 0)?,
            power: number()?,
            // A line cut off runs into the next one's time.
            awake: number().filter(|awake| *awake < time)?,
            dark: letter.starts_with(char::is_lowercase),
        })
    }

    fn line(&self) -> String {
        let mut letter = self.state.letter();
        if self.dark {
            letter.make_ascii_lowercase();
        }
        format!(
            "{}\t{}\t{}\t{}\t{}\t{}\t{}\n",
            self.time, letter, self.percent, self.energy, self.full, self.power, self.awake
        )
    }
}

/// Processor time by (date, hour, app).
pub type Use = BTreeMap<(String, usize, String), i64>;

/// What is in memory: the last reading's time, on both clocks, and its
/// counters; and what is not on the disk yet.
#[derive(Default)]
struct Live {
    time: i64,
    awake: i64,
    counters: Times,
    rows: Vec<Row>,
    used: Use,
}

impl Live {
    fn read(file: &Path) -> Live {
        let mut live = Live::default();
        for line in fs::read_to_string(file).unwrap_or_default().lines() {
            let (kind, rest) = line.split_once('\t').unwrap_or((line, ""));
            let words: Vec<&str> = rest.split('\t').collect();
            match (kind, &words[..]) {
                ("at", [time, awake]) => {
                    live.time = time.parse().unwrap_or(0);
                    live.awake = awake.parse().unwrap_or(0);
                }
                ("unit", [unit, time]) => {
                    live.counters
                        .insert(unit.to_string(), time.parse().unwrap_or(0));
                }
                ("row", _) => live.rows.extend(Row::parse(rest)),
                ("use", [date, hour, id, time]) => {
                    let key = (date.to_string(), hour.parse().unwrap_or(0), id.to_string());
                    live.used.insert(key, time.parse().unwrap_or(0));
                }
                _ => {}
            }
        }
        live
    }

    fn write(&self, file: &Path) -> io::Result<()> {
        let mut text = format!("at\t{}\t{}\n", self.time, self.awake);
        for (unit, time) in &self.counters {
            text += &format!("unit\t{unit}\t{time}\n");
        }
        for row in &self.rows {
            text += &format!("row\t{}", row.line());
        }
        for ((date, hour, id), time) in &self.used {
            text += &format!("use\t{date}\t{hour}\t{id}\t{time}\n");
        }
        replace(file, &text)
    }
}

/// A file written whole or not at all.
fn replace(file: &Path, text: &str) -> io::Result<()> {
    let new = file.with_extension("new");
    fs::write(&new, text)?;
    fs::rename(&new, file)
}

/// The day's file of processor time, added to <used>.
fn read_used(file: &Path, date: &str, used: &mut Use) {
    for line in fs::read_to_string(file).unwrap_or_default().lines() {
        let words: Vec<&str> = line.split('\t').collect();
        if let [hour, id, time] = words[..] {
            if let (Ok(hour), Ok(time)) = (hour.parse(), time.parse::<i64>()) {
                *used.entry((date.into(), hour, id.into())).or_default() += time;
            }
        }
    }
}

pub struct Record {
    /// On the disk, and in memory.
    pub folder: PathBuf,
    pub live: PathBuf,
}

impl Record {
    fn day(&self, date: &str, kind: &str) -> PathBuf {
        self.folder.join(format!("{date}.{kind}"))
    }

    /// Notes a reading taken at <time>, with <awake> on the clock that
    /// stands still in sleep, and every screen off or not. <keep> puts it on
    /// the disk at once.
    pub fn note(
        &self,
        battery: &Battery,
        dark: bool,
        counters: Times,
        time: i64,
        awake: i64,
        keep: bool,
    ) -> io::Result<()> {
        if let Some(folder) = self.live.parent() {
            fs::create_dir_all(folder)?;
        }
        let lock = File::create(self.live.with_extension("lock"))?;
        lock.lock()?;

        let mut live = Live::read(&self.live);
        let first = live.time == 0;
        let since = awake - live.awake;
        let slept = first || (time - live.time - since).abs() > DRIFT;
        let row = Row {
            time,
            state: battery.state,
            percent: battery.percent,
            energy: battery.energy,
            full: battery.full,
            power: battery.power,
            awake: if slept { 0 } else { since.max(0) },
            dark: dark && battery.state == State::Discharging,
        };
        let before = live.rows.last().cloned().or_else(|| self.last(time));
        let turned = before.is_none_or(|before| before.state != row.state);
        if !turned && row.state == State::Discharging {
            let (date, hour) = (clock::date(time), clock::hour(time));
            for (id, used) in apps::spent(&live.counters, &counters) {
                *live.used.entry((date.clone(), hour, id)).or_default() += used;
            }
        }
        live.time = time;
        live.awake = awake;
        live.counters = counters;
        live.rows.push(row);
        if keep || turned || slept || time - live.rows[0].time >= WAIT {
            self.save(&mut live)?;
        }
        live.write(&self.live)
    }

    /// The last reading on the disk, of today or the day before.
    fn last(&self, now: i64) -> Option<Row> {
        clock::dates(now, 2).iter().rev().find_map(|date| {
            let text = fs::read_to_string(self.day(date, "tsv")).ok()?;
            text.lines().rev().find_map(Row::parse)
        })
    }

    fn save(&self, live: &mut Live) -> io::Result<()> {
        fs::create_dir_all(&self.folder)?;
        let mut days: BTreeMap<String, String> = BTreeMap::new();
        for row in &live.rows {
            *days.entry(clock::date(row.time)).or_default() += &row.line();
        }
        for (date, text) in &days {
            let file = self.day(date, "tsv");
            let new = !file.exists();
            File::options()
                .create(true)
                .append(true)
                .open(file)?
                .write_all(text.as_bytes())?;
            if new {
                self.prune(live.time);
            }
        }
        live.rows.clear();

        let mut used = std::mem::take(&mut live.used);
        let dates: Vec<String> = days.into_keys().collect();
        for date in &dates {
            if !used.keys().any(|(day, _, _)| day == date) {
                continue;
            }
            let file = self.day(date, "apps");
            read_used(&file, date, &mut used);
            let text: String = used
                .iter()
                .filter(|((day, _, _), _)| day == date)
                .map(|((_, hour, id), time)| format!("{hour}\t{id}\t{time}\n"))
                .collect();
            replace(&file, &text)?;
        }
        Ok(())
    }

    /// Drops the days older than are kept, once a day.
    fn prune(&self, now: i64) {
        let oldest = clock::dates(now, KEEP).swap_remove(0);
        for file in fs::read_dir(&self.folder).into_iter().flatten().flatten() {
            if file.file_name().to_string_lossy().as_ref() < oldest.as_str() {
                let _ = fs::remove_file(file.path());
            }
        }
    }

    /// The readings and the processor time of <dates>, oldest first.
    pub fn read(&self, dates: &[String]) -> (Vec<Row>, Use) {
        // Not while `save` has them on the disk and still in memory. Without
        // a lock to take there is nothing in memory either.
        let lock = File::open(self.live.with_extension("lock"));
        let _held = lock.and_then(|lock| lock.lock_shared().map(|()| lock));
        let live = Live::read(&self.live);
        let (mut rows, mut used) = (Vec::new(), live.used);
        for date in dates {
            let text = fs::read(self.day(date, "tsv")).unwrap_or_default();
            rows.extend(
                String::from_utf8_lossy(&text)
                    .lines()
                    .filter_map(Row::parse),
            );
            read_used(&self.day(date, "apps"), date, &mut used);
        }
        rows.extend(live.rows);
        (rows, used)
    }

    pub fn forget(&self) -> io::Result<()> {
        for path in [&self.folder, &self.live] {
            let gone = if path.is_dir() {
                fs::remove_dir_all(path)
            } else {
                fs::remove_file(path)
            };
            if let Err(why) = gone {
                if why.kind() != io::ErrorKind::NotFound {
                    return Err(why);
                }
            }
        }
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_line_cut_off_gives_no_time_on_battery() {
        let line = "1796299200\tD\t50\t20000000\t40000000\t7000000\t60";
        for cut in 0..=line.len() {
            let row = Row::parse(&format!("{}{line}", &line[..cut]));
            assert!(row.is_none_or(|row| row.awake == 60), "cut at {cut}");
        }
    }

    #[test]
    fn a_reading_keeps_whether_the_screens_were_off() {
        for line in [
            "1796299200\td\t50\t20000000\t40000000\t1600000\t60\n",
            "1796299200\tD\t50\t20000000\t40000000\t7000000\t60\n",
        ] {
            let row = Row::parse(line.trim_end()).unwrap();
            assert_eq!(row.state, State::Discharging);
            assert_eq!(row.line(), line);
        }
    }
}
