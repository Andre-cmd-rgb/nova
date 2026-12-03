//! The record: one file per local day, `days/YYYY-MM-DD.tsv`, six
//! tab-separated columns a row:
//!
//!   epoch  state  percent  energy_uWh  full_uWh  power_uW
//!
//! Energy rather than power is what makes this honest. Integrating power
//! over a gap would lose whatever happened during a suspend; a charge
//! reading taken before and after tells how much went missing, however long
//! the machine was away and however few samples there are either side.
//!
//! Every reader takes the rows in time order, sorted on the timestamp
//! rather than trusting file order (an import writes into the middle of a
//! day, and a clock set back writes rows out of order), and only rows of six
//! columns whose time is digits: a row cut short is left out, not read as
//! zeros.

use std::cmp::Ordering;
use std::fs::{self, OpenOptions};
use std::io::{self, Read, Seek, SeekFrom, Write};
use std::path::{Path, PathBuf};
use std::time::Duration;

use crate::config::Config;
use crate::paths::Paths;
use crate::{awk, clock, fsutil};

/// Whether <name> is a date, `^[0-9]{4}-[0-9]{2}-[0-9]{2}$`.
pub fn is_date(name: &str) -> bool {
    let b = name.as_bytes();
    b.len() == 10
        && b[4] == b'-'
        && b[7] == b'-'
        && b.iter()
            .enumerate()
            .all(|(i, c)| i == 4 || i == 7 || c.is_ascii_digit())
}

/// The day files there are, by date, oldest first.
pub fn day_files(days_dir: &Path) -> Vec<(String, PathBuf)> {
    let Ok(read) = fs::read_dir(days_dir) else {
        return Vec::new();
    };
    let mut files: Vec<(String, PathBuf)> = read
        .filter_map(|e| e.ok())
        .filter_map(|e| {
            let name = e.file_name().into_string().ok()?;
            let date = name.strip_suffix(".tsv")?;
            is_date(date).then(|| (date.to_string(), e.path()))
        })
        .filter(|(_, path)| path.exists())
        .collect();
    files.sort();
    files
}

/// The day files of the last <span> days, ending today.
pub fn span_files(days_dir: &Path, now: i64, span: i64) -> Vec<(String, PathBuf)> {
    let cutoff = clock::days_before(now, span - 1);
    if cutoff.is_empty() {
        return Vec::new();
    }
    day_files(days_dir)
        .into_iter()
        .filter(|(date, _)| *date >= cutoff)
        .collect()
}

/// The day files from the day of <from> to the day of <to> (epoch seconds).
pub fn files_between(days_dir: &Path, from: i64, to: i64) -> Vec<(String, PathBuf)> {
    let (from, to) = (clock::date(from), clock::date(to));
    if from.is_empty() || to.is_empty() {
        return Vec::new();
    }
    day_files(days_dir)
        .into_iter()
        .filter(|(date, _)| *date >= from && *date <= to)
        .collect()
}

/// The files read, kept for the rows that point into them.
pub struct Store {
    files: Vec<(String, Vec<u8>)>,
}

/// A row of the record: the line and its six columns.
#[derive(Clone, Copy)]
pub struct Row<'a> {
    pub line: &'a [u8],
    pub cols: [&'a [u8]; 6],
    /// The date of the file it was read from.
    pub date: &'a str,
}

impl Row<'_> {
    pub fn ts(&self) -> f64 {
        awk::num(self.cols[0])
    }
    pub fn state(&self) -> &[u8] {
        self.cols[1]
    }
    pub fn energy(&self) -> f64 {
        awk::num(self.cols[3])
    }
    pub fn full(&self) -> f64 {
        awk::num(self.cols[4])
    }
}

/// The six columns of a line, where it has exactly six.
pub fn columns(line: &[u8]) -> Option<[&[u8]; 6]> {
    let mut cols = [&line[..0]; 6];
    let mut parts = line.split(|&c| c == b'\t');
    for col in cols.iter_mut() {
        *col = parts.next()?;
    }
    parts.next().is_none().then_some(cols)
}

impl Store {
    pub fn load(files: &[(String, PathBuf)]) -> Store {
        Store {
            files: files
                .iter()
                .filter_map(|(date, path)| Some((date.clone(), fs::read(path).ok()?)))
                .collect(),
        }
    }

    /// Every row, in time order (equal times by the whole line, as `sort`
    /// breaks a tie). A row is a line a newline ends: each is written whole
    /// with its newline, so a last line without one is a row a crash cut,
    /// whose last figure may be cut too. Each file is read on its own, so
    /// that one cut short does not swallow the next day's first row.
    pub fn rows(&self) -> Vec<Row<'_>> {
        let mut rows: Vec<Row> = self
            .files
            .iter()
            .flat_map(|(date, text)| {
                crate::learned::ended_lines(text)
                    .into_iter()
                    .filter_map(move |line| {
                        let cols = columns(line)?;
                        awk::digits(cols[0]).then_some(Row { line, cols, date })
                    })
            })
            .collect();
        rows.sort_by(|a, b| order(a, b));
        rows
    }
}

fn order(a: &Row, b: &Row) -> Ordering {
    awk::cmp_digits(a.cols[0], b.cols[0]).then_with(|| a.line.cmp(b.line))
}

/// Deletes the day files past RETENTION_DAYS (0 keeps everything).
pub fn prune(paths: &Paths, config: &Config, now: i64) {
    let keep = config.number("RETENTION_DAYS");
    if keep <= 0 {
        return;
    }
    let cutoff = clock::days_before(now, keep);
    if cutoff.is_empty() {
        return;
    }
    for (date, path) in day_files(&paths.days_dir) {
        if date < cutoff {
            let _ = fs::remove_file(path);
        }
    }
}

/// Adds <row> at the end of the day file of <day>. A new day's first row is
/// the moment to drop old history. Written under the record's lock, in one
/// write; a last line a crash cut (no newline ends it) goes first, so that
/// it neither takes this row with it nor becomes a row with a figure cut
/// short.
pub fn append(paths: &Paths, config: &Config, now: i64, day: &str, row: &[u8]) -> io::Result<()> {
    fs::create_dir_all(&paths.days_dir)?;
    let file = paths.day_file(day);
    if !file.exists() {
        prune(paths, config, now);
    }
    let _lock = fsutil::lock(&paths.state_dir.join(".lock"), Duration::from_secs(5))?;
    let mut out = OpenOptions::new()
        .read(true)
        .append(true)
        .create(true)
        .open(&file)?;
    let len = out.seek(SeekFrom::End(0))?;
    if len > 0 {
        let mut last = [0u8];
        out.seek(SeekFrom::Start(len - 1))?;
        out.read_exact(&mut last)?;
        if last[0] != b'\n' {
            let mut text = Vec::new();
            out.seek(SeekFrom::Start(0))?;
            out.read_to_end(&mut text)?;
            let whole = text.iter().rposition(|&c| c == b'\n').map_or(0, |i| i + 1);
            out.set_len(whole as u64)?;
        }
    }
    let mut line = Vec::with_capacity(row.len() + 1);
    line.extend_from_slice(row);
    line.push(b'\n');
    out.write_all(&line)
}

/// The last line of today's file as `tail -n1` gives it, where it ends.
pub fn last_line(path: &Path) -> Option<Vec<u8>> {
    let text = fs::read(path).ok()?;
    let body = text.strip_suffix(b"\n")?;
    let start = body.iter().rposition(|&c| c == b'\n').map_or(0, |i| i + 1);
    Some(body[start..].to_vec())
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::testing::Scratch;

    #[test]
    fn rows_in_time_order_and_only_whole_ones() {
        let s = Scratch::new();
        let a = s.path().join("2026-12-01.tsv");
        let b = s.path().join("2026-12-02.tsv");
        // A day cut short in the middle of its last row, and one whose rows
        // came out of order (a clock set back), with a broken one among them.
        fs::write(&a, "100\tD\t50\t1\t2\t3\n200\tD\t50\t1\t2\t3").unwrap();
        fs::write(
            &b,
            "300\tD\t1\t1\t2\t3\n90\tC\t1\t1\t2\t3\nx\tD\t1\t1\t2\t3\n1\tD\t1\n",
        )
        .unwrap();
        let store = Store::load(&day_files(s.path()));
        let times: Vec<&[u8]> = store.rows().iter().map(|r| r.cols[0]).collect();
        assert_eq!(times, vec![&b"90"[..], b"100", b"300"]);
    }

    #[test]
    fn a_row_a_crash_cut_goes_at_the_next() {
        let s = Scratch::new();
        let paths = crate::testing::paths(s.path());
        let config = Config::load(&paths.config);
        fs::create_dir_all(&paths.days_dir).unwrap();
        let file = paths.day_file("2026-12-03");
        fs::write(&file, "100\tD\t50\t1\t2\t3\n200\tD\t5").unwrap();
        append(&paths, &config, 0, "2026-12-03", b"300\tD\t50\t1\t2\t3").unwrap();
        assert_eq!(
            fs::read(&file).unwrap(),
            b"100\tD\t50\t1\t2\t3\n300\tD\t50\t1\t2\t3\n"
        );
        assert_eq!(last_line(&file).unwrap(), b"300\tD\t50\t1\t2\t3");
    }

    #[test]
    fn dates_are_dates() {
        assert!(is_date("2026-12-03"));
        assert!(!is_date("2026-12-3"));
        assert!(!is_date("2026_12_03"));
        assert!(!is_date("notes"));
    }
}
