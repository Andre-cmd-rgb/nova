//! Where this battery really runs out.
//!
//! A gauge counts the charge down from what it thinks a full battery holds,
//! and a worn or third-party battery's can be a tenth out: a P1's "90 Wh"
//! pack gave 80 and went off at 11 % shown, so UPower's hibernate at its own
//! 2 % never came and what was open was lost.
//!
//! So the first sample of each start asks how the start before it ended. It
//! counts as the battery running out while the computer ran when all of
//! this holds, each against one of the other ways a computer stops:
//!
//!   - the journal of the start before has no shutdown and no sleep at its
//!     end, and its system part can be read;
//!   - the record's last reading before this start was discharging, at most
//!     EMPTY_MAX % by the gauge, and taken no more than GAP_SECONDS before
//!     the journal ended;
//!   - the first reading of this start, taken within FIRST_WITHIN of it, is
//!     FIRST_MAX % or less as read, and counted back to the start (less what
//!     a charger put in since, at the most it could have) AFTER_MAX % or
//!     less, DROP_MIN points or more below that last reading: the battery
//!     was empty, and its gauge, set right by the voltage, says so;
//!   - and the drop is more than OFF_WATTS over the time off: a computer
//!     left off for days after a crash drains on its own, a few tenths of a
//!     watt at most.
//!
//! None of that tells a power cut from a computer that froze and drained
//! until it was empty, so one death moves nothing. What Nova counts as
//! empty is where two of this battery's deaths agree, within AGREE points:
//! the median of those among its last EMPTY_RUNS. A stop that passes all of
//! it but the gauge reading more than AFTER_MAX %, up to FIRST_MAX %, at
//! rest after, is a near miss: it moves only where Nova hibernates, and only
//! on a battery whose empty point is learned and within SPREAD points above
//! it. A death is dated by the last reading before it, so the same reading
//! is never two deaths.
//!
//! All of it only for the battery in now (another put in starts again),
//! while its size by the gauge stays within SAME_FULL % of theirs, and none
//! above EMPTY_MAX. Written to `empty`, which everything that shows the
//! charge reads through `nova battery empty`:
//!
//!   battery    the batteries it is for (Pack::id)
//!   full       their size by the gauge when it was written, in µWh
//!   empty      the gauge's percent counted as empty, with none agreed on none
//!   runs       of how many runs it is the median
//!   hibernate  the gauge's percent at which Nova hibernates; none with
//!              nothing learned, or UPower's critical action Ignore
//!
//! Battery Life's README has the evidence behind each number.

use std::fs;
use std::os::unix::ffi::OsStrExt;
use std::path::Path;
use std::time::Duration;

use crate::ctx::Ctx;
use crate::history::{self, Row, Store};
use crate::json::{self, Value};
use crate::{awk, fsutil, supply};

/// The most of the gauge counted as empty or hibernated at: the root half's
/// cap too (CAP in nova-battery-critical-apply; tests/unit/battery keeps the
/// two the same).
pub const EMPTY_MAX: u32 = 25;
const MAX: f64 = EMPTY_MAX as f64;
const EMPTY_RUNS: usize = 5;
const AFTER_MAX: f64 = 3.0;
const FIRST_MAX: f64 = 8.0;
const DROP_MIN: f64 = 3.0;
const OFF_WATTS: f64 = 0.5;
const FIRST_WITHIN: f64 = 1800.0;
const SAME_FULL: i128 = 5;
const SPREAD: f64 = 5.0;
/// Above the highest run's reading: the last sample can come up to a minute
/// before the power goes.
const MARGIN: f64 = 1.0;
/// Two deaths this close agree.
const AGREE: f64 = 3.0;

/// systemd's own: a shutdown begun, a sleep entered, a sleep left.
const SHUTDOWN_ID: &str = "98268866d1d54a499c4e98921d93bc40";
const SLEEP_ID: &str = "6bbd95ee977941e497c48be27c254128";
const WOKE_ID: &str = "8811e6df2a8e40f58a94cea26f8ebf14";

/// What is learned of the batteries in now, as written; each empty where
/// nothing is.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct Learned {
    pub empty: String,
    pub runs: String,
    pub hibernate: String,
}

// ------------------------------------------------------------ reading lines

/// What `IFS=<ifs> read -r a b ...` gives <n> names from <line>, for an IFS
/// of blanks: the fields, runs of blanks between them, and the last name the
/// rest of the line, blanks at its ends left out.
pub fn read_vars(line: &[u8], n: usize, ifs: &[u8]) -> Vec<Vec<u8>> {
    let is = |c: u8| ifs.contains(&c);
    let mut out = Vec::with_capacity(n);
    let mut i = 0;
    while i < line.len() && is(line[i]) {
        i += 1;
    }
    for k in 0..n {
        if k + 1 == n {
            let mut end = line.len();
            while end > i && is(line[end - 1]) {
                end -= 1;
            }
            out.push(line[i..end].to_vec());
        } else {
            let start = i;
            while i < line.len() && !is(line[i]) {
                i += 1;
            }
            out.push(line[start..i].to_vec());
            while i < line.len() && is(line[i]) {
                i += 1;
            }
        }
    }
    out
}

/// The lines a `while read` loop reads: only those a newline ends.
pub fn ended_lines(text: &[u8]) -> Vec<&[u8]> {
    let mut parts: Vec<&[u8]> = text.split(|&c| c == b'\n').collect();
    parts.pop();
    parts
}

/// The first line of a file as `read` takes it, ended or not; None where it
/// cannot be read.
fn first_line(path: &Path) -> Option<Vec<u8>> {
    if !supply::readable(path) {
        return None;
    }
    let text = fs::read(path).ok()?;
    Some(text.split(|&c| c == b'\n').next().unwrap_or(b"").to_vec())
}

/// A string as awk takes it from `-v name=value`: its escapes made the
/// characters they stand for.
pub fn awk_escape(s: &[u8]) -> Vec<u8> {
    let mut out = Vec::with_capacity(s.len());
    let mut i = 0;
    while i < s.len() {
        if s[i] != b'\\' || i + 1 >= s.len() {
            out.push(s[i]);
            i += 1;
            continue;
        }
        let c = s[i + 1];
        i += 2;
        match c {
            b'n' => out.push(b'\n'),
            b't' => out.push(b'\t'),
            b'r' => out.push(b'\r'),
            b'a' => out.push(7),
            b'b' => out.push(8),
            b'f' => out.push(12),
            b'v' => out.push(11),
            b'0'..=b'7' => {
                let mut v = u32::from(c - b'0');
                let mut k = 0;
                while k < 2 && i < s.len() && (b'0'..=b'7').contains(&s[i]) {
                    v = v * 8 + u32::from(s[i] - b'0');
                    i += 1;
                    k += 1;
                }
                out.push(v as u8);
            }
            b'x' if s.get(i).is_some_and(u8::is_ascii_hexdigit) => {
                let mut v = 0u32;
                let mut k = 0;
                while k < 2 && s.get(i).is_some_and(u8::is_ascii_hexdigit) {
                    v = v * 16 + (s[i] as char).to_digit(16).unwrap_or(0);
                    i += 1;
                    k += 1;
                }
                out.push(v as u8);
            }
            other => out.push(other),
        }
    }
    out
}

fn nonempty(path: &Path) -> bool {
    fs::metadata(path).is_ok_and(|m| m.len() > 0)
}

fn int(s: &[u8]) -> Option<i128> {
    std::str::from_utf8(s).ok()?.parse().ok()
}

// ------------------------------------------------------------------ reading

/// Whether <value> is a percent of the gauge above 0, at least <floor> and
/// at most EMPTY_MAX.
fn in_bounds(value: &str, floor: f64) -> bool {
    let v = awk::num(value);
    awk::decimal(value) && v > 0.0 && v >= floor && v <= MAX
}

/// What is learned of the batteries in now. Only where the file is theirs:
/// the same batteries (Battery Life may have been off when another went
/// in) and their size by the gauge within SAME_FULL % of what it was; and
/// only numbers in bounds, as anything of the user's can write the file.
pub fn read(ctx: &Ctx) -> Learned {
    let none = Learned::default();
    let path = &ctx.paths.empty;
    if !supply::readable(path) {
        return none;
    }
    let Some(pack) = ctx.pack() else { return none };
    let Ok(text) = fs::read(path) else {
        return none;
    };
    let (mut battery, mut written, mut empty, mut runs, mut hibernate) =
        (Vec::new(), Vec::new(), Vec::new(), Vec::new(), Vec::new());
    for line in ended_lines(&text) {
        let mut v = read_vars(line, 2, b"\t");
        let value = v.pop().unwrap_or_default();
        match v[0].as_slice() {
            b"battery" => battery = value,
            b"full" => written = value,
            b"empty" => empty = value,
            b"runs" => runs = value,
            b"hibernate" => hibernate = value,
            _ => {}
        }
    }
    if battery.is_empty() || battery != pack.id() || !awk::digits(&written) {
        return none;
    }
    let (Some(written), Some((_, full, _))) = (int(&written), pack.energy()) else {
        return none;
    };
    let full = full as i128;
    let same = written > 0
        && full * 100 >= written * (100 - SAME_FULL)
        && full * 100 <= written * (100 + SAME_FULL);
    let empty = String::from_utf8_lossy(&empty).into_owned();
    if !same || !in_bounds(&empty, 0.0) {
        return none;
    }
    let runs = if awk::digits(&runs) {
        String::from_utf8_lossy(&runs).into_owned()
    } else {
        "2".into()
    };
    let hibernate = String::from_utf8_lossy(&hibernate).into_owned();
    let hibernate = if in_bounds(&hibernate, awk::num(&empty)) {
        hibernate
    } else {
        String::new()
    };
    Learned {
        empty,
        runs,
        hibernate,
    }
}

/// The stop of a charge limit that holds the battery to a number (nova
/// battery limit), in percent of the gauge, and only where an empty point
/// is learned: the scale fixes it, and with none there is nothing to
/// rescale and nothing to ask. 0 for no limit on, a firmware's own switch
/// with no number, or no nova battery limit to ask.
pub fn limit(ctx: &Ctx) -> f64 {
    if ctx.learned().empty.is_empty() {
        return 0.0;
    }
    let Some((_, out)) = fsutil::output("nova-battery-limit", &["--json"]) else {
        return 0.0;
    };
    limit_of(&out)
}

/// The stop of a charge limit in <out>, what `nova battery limit --json`
/// printed: 0 for none that holds the battery to a number.
pub fn limit_of(out: &[u8]) -> f64 {
    let (values, _) = json::parse_all(out);
    for v in values {
        match v {
            Value::Obj(_) => {}
            Value::Null => continue,
            // .on of anything else stops jq where it is.
            _ => break,
        }
        let on = v.get("on") == Some(&Value::Bool(true));
        let threshold = matches!(v.get("kind"), Some(Value::Str(k)) if k == "threshold");
        if let (true, true, Some(limit)) = (on, threshold, v.get("limit").and_then(Value::number)) {
            if limit > 0.0 && limit < 100.0 {
                return limit;
            }
        }
    }
    0.0
}

/// A field of the empty file as written, or nothing.
fn empty_field(path: &Path, key: &[u8]) -> Vec<u8> {
    if !supply::readable(path) {
        return Vec::new();
    }
    let text = fs::read(path).unwrap_or_default();
    for line in ended_lines(&text) {
        let mut v = read_vars(line, 2, b"\t");
        if v[0] == key {
            return v.pop().unwrap_or_default();
        }
    }
    Vec::new()
}

/// This start's id, as the journal writes it: the kernel's has hyphens
/// (2be747c6-9ba7-...), journalctl --list-boots none.
fn boot_id(path: &Path) -> Option<String> {
    let line = first_line(path)?;
    let line = read_vars(&line, 1, b" \t").pop()?;
    let boot: Vec<u8> = line.into_iter().filter(|&c| c != b'-').collect();
    (!boot.is_empty()).then(|| String::from_utf8_lossy(&boot).into_owned())
}

/// The start the last sample was of, without hyphens, and its batteries.
fn last_start(path: &Path) -> (String, Vec<u8>) {
    let Some(line) = first_line(path) else {
        return (String::new(), Vec::new());
    };
    let mut v = read_vars(&line, 2, b"\t");
    let id = v.pop().unwrap_or_default();
    let last: Vec<u8> = v
        .pop()
        .unwrap_or_default()
        .into_iter()
        .filter(|&c| c != b'-')
        .collect();
    (String::from_utf8_lossy(&last).into_owned(), id)
}

// ---------------------------------------------------------------- the point

/// What this battery's deaths say of where it runs out, as written: empty
/// runs high near, "0.00 0 0.00 0.00" for none. empty is the median of its
/// last EMPTY_RUNS deaths that agree with another, runs how many, high the
/// highest of them within SPREAD of it, near the highest of its last
/// EMPTY_RUNS near misses within SPREAD above it. <deaths> is deaths.tsv,
/// <id> the batteries' as awk was given it.
pub fn point(deaths: &[u8], id: &[u8], full: f64) -> [String; 4] {
    let mut died: Vec<(f64, f64)> = Vec::new();
    let mut near: Vec<(f64, f64)> = Vec::new();
    for line in awk::records(deaths) {
        let f: Vec<&[u8]> = line.split(|&c| c == b'\t').collect();
        if f.len() < 6
            || f[5] != id
            || !awk::digits(f[0])
            || !awk::above_zero(f[3])
            || awk::num(f[1]) > MAX
        {
            continue;
        }
        let size = awk::num(f[3]);
        if !(full - size <= size * 5.0 / 100.0 && size - full <= size * 5.0 / 100.0) {
            continue;
        }
        match f[4] {
            b"death" => died.push((awk::num(f[0]), awk::num(f[1]))),
            b"near" => near.push((awk::num(f[0]), awk::num(f[1]))),
            _ => {}
        }
    }
    // Oldest first, as the file need not be.
    let by_time =
        |a: &(f64, f64), b: &(f64, f64)| a.0.partial_cmp(&b.0).unwrap_or(std::cmp::Ordering::Equal);
    died.sort_by(by_time);
    near.sort_by(by_time);
    let d: Vec<f64> = died.iter().map(|x| x.1).collect();
    let from = d.len().saturating_sub(EMPTY_RUNS);
    let mut agreed: Vec<f64> = (from..d.len())
        .filter(|&i| {
            (from..d.len()).any(|j| j != i && d[j] - d[i] <= AGREE && d[i] - d[j] <= AGREE)
        })
        .map(|i| d[i])
        .collect();
    let (mut median, mut high, mut close) = (0.0, 0.0, 0.0);
    let n = agreed.len();
    if n > 0 {
        agreed.sort_by(|a, b| a.partial_cmp(b).unwrap_or(std::cmp::Ordering::Equal));
        median = if n % 2 == 1 {
            agreed[n / 2]
        } else {
            (agreed[n / 2 - 1] + agreed[n / 2]) / 2.0
        };
        high = median;
        for &b in &agreed {
            if b > high && b <= median + SPREAD {
                high = b;
            }
        }
        for &(_, v) in &near[near.len().saturating_sub(EMPTY_RUNS)..] {
            if v > close && v <= median + SPREAD {
                close = v;
            }
        }
    }
    [
        awk::f(median, 2),
        n.to_string(),
        awk::f(high, 2),
        awk::f(close, 2),
    ]
}

/// Where Nova hibernates, in percent of the gauge, as written: UPower's
/// PercentageAction <p> of what is left above the empty point <e>, or above
/// the highest of the deaths that agree, or above a near miss, whichever is
/// highest, and EMPTY_MAX at most. Nothing where no point is learned.
pub fn hibernate_at(e: f64, p: f64, high: f64, near: f64) -> String {
    if e <= 0.0 {
        return String::new();
    }
    let mut at = e + (100.0 - e) * p / 100.0;
    if high > e && high + MARGIN > at {
        at = high + MARGIN;
    }
    if near > 0.0 && near + MARGIN > at {
        at = near + MARGIN;
    }
    if at > MAX {
        at = MAX;
    }
    awk::f(at, 2)
}

/// The empty file for the batteries in now (<id>, of size <full>), written
/// only where it changed (the shell watches it); gone with no death
/// recorded.
pub fn write_empty(ctx: &Ctx, id: &[u8], full: &str) {
    let paths = &ctx.paths;
    if !nonempty(&paths.deaths) {
        let _ = fs::remove_file(&paths.empty);
        return;
    }
    let [empty, runs, high, near] =
        match supply::readable(&paths.deaths).then(|| fs::read(&paths.deaths)) {
            Some(Ok(text)) => point(&text, &awk_escape(id), awk::num(full)),
            _ => Default::default(),
        };
    let or = |s: &str, default: &'static str| {
        if s.is_empty() {
            default.to_string()
        } else {
            s.to_string()
        }
    };
    let policy = ctx.policy();
    let hibernate = if policy.ignore {
        String::new()
    } else {
        let num = |s: &str, d| awk::num(or(s, d));
        hibernate_at(
            num(&empty, "0"),
            num(&policy.percent, "2"),
            num(&high, "0"),
            num(&near, "0"),
        )
    };
    if fs::create_dir_all(&paths.state_dir).is_err() {
        return;
    }
    let mut text = Vec::new();
    text.extend_from_slice(b"battery\t");
    text.extend_from_slice(id);
    text.extend_from_slice(format!("\nfull\t{full}\n").as_bytes());
    if awk::num(or(&empty, "0")) > 0.0 {
        text.extend_from_slice(format!("empty\t{empty}\nruns\t{runs}\n").as_bytes());
        if !hibernate.is_empty() {
            text.extend_from_slice(format!("hibernate\t{hibernate}\n").as_bytes());
        }
    }
    if fs::read(&paths.empty).is_ok_and(|old| old == text) {
        return;
    }
    let _ = fsutil::write_atomic(&paths.empty, &text, 0o600, false);
}

// --------------------------------------------------------------- the starts

/// Whether a sample has anything to do here: the first of a start has, and
/// within a start one whose batteries' size moved by more than a run allows
/// (3 %): one swapped while the other runs the computer, or a gauge that
/// relearned. Most samples find nothing to do, and take no lock.
fn start_work(ctx: &Ctx, full: i64) -> bool {
    let paths = &ctx.paths;
    let Some(boot) = boot_id(&paths.boot_id) else {
        return false;
    };
    if boot != last_start(&paths.start).0 {
        return true;
    }
    if !nonempty(&paths.deaths) {
        return false;
    }
    let written = empty_field(&paths.empty, b"full");
    let Some(written) = awk::digits(&written).then(|| int(&written)).flatten() else {
        return true;
    };
    let full = full as i128;
    full * 100 < written * 97 || full * 100 > written * 103
}

/// Run by each sample, after its row is written: at the first of a start,
/// the starts since the last sample are looked at, and the empty file is
/// written for the batteries in now. What writes, writes under a lock, and
/// looks again there, as another sampler may have been first.
pub fn check_start(ctx: &Ctx, full: i64) {
    if !start_work(ctx, full) {
        return;
    }
    let paths = &ctx.paths;
    if fs::create_dir_all(&paths.state_dir).is_err() {
        return;
    }
    let Ok(_lock) = fsutil::lock(
        &paths.state_dir.join(".empty-lock"),
        Duration::from_secs(10),
    ) else {
        return;
    };
    if !start_work(ctx, full) {
        return;
    }
    let (Some(boot), Some(pack)) = (boot_id(&paths.boot_id), ctx.pack()) else {
        return;
    };
    let (last, last_id) = last_start(&paths.start);
    let id = pack.id();
    let full = full.to_string();
    if boot == last {
        write_empty(ctx, &id, &full);
        return;
    }
    let mut start = format!("{boot}\t").into_bytes();
    start.extend_from_slice(&id);
    start.push(b'\n');
    let _ = fsutil::write_atomic(&paths.start, &start, 0o666, true);
    // The batteries changed while the computer was off: what the record
    // says before is another battery's. A start with none before it (Battery
    // Life's first) looks back over this battery's whole record, once.
    if last.is_empty() {
        learn_deaths(ctx, &id, "");
    } else if last_id == id {
        learn_deaths(ctx, &id, &last);
    }
    write_empty(ctx, &id, &full);
}

/// The starts the journal has, oldest first, a line each: id, first and
/// last entry (µs), as `jq -r '.[]? | "\(.boot_id) \(.first_entry)
/// \(.last_entry)"'` wrote them.
fn boots(list: &[u8]) -> Vec<u8> {
    let (values, _) = json::parse_all(list);
    let mut text = Vec::new();
    for v in &values {
        let items: Vec<&Value> = match v {
            Value::Arr(items) => items.iter().collect(),
            Value::Obj(pairs) => pairs.iter().map(|(_, v)| v).collect(),
            _ => Vec::new(),
        };
        for item in items {
            if !matches!(item, Value::Obj(_) | Value::Null) {
                // .boot_id of anything else stops jq where it is.
                return text;
            }
            let field = |key: &str| {
                item.get(key)
                    .map_or_else(|| "null".to_string(), Value::interpolated)
            };
            text.extend_from_slice(
                format!(
                    "{} {} {}\n",
                    field("boot_id"),
                    field("first_entry"),
                    field("last_entry")
                )
                .as_bytes(),
            );
        }
    }
    text
}

/// Each start and the one before it, "start end boot" a line: when the
/// later began (this one's, <now_start>, from the kernel, whose clock is the
/// one set; an earlier one's by its first entry, which a clock wrong at the
/// start can put before the end of the one before, and then it is left
/// out), when the one before last logged, and its id. After <since> where
/// one is given, else every start but the first.
fn pairs(boots: &[&[u8]], since: &str, now_start: &str) -> Vec<Vec<u8>> {
    let n = boots.len();
    let mut ids = Vec::with_capacity(n);
    let mut first = Vec::with_capacity(n);
    let mut last = Vec::with_capacity(n);
    for line in boots {
        let w: Vec<&[u8]> = awk::words(line).collect();
        let field = |i: usize| w.get(i).copied().unwrap_or(b"");
        ids.push(
            field(0)
                .iter()
                .copied()
                .filter(|&c| c != b'-')
                .collect::<Vec<u8>>(),
        );
        first.push((awk::num(field(1)) / 1_000_000.0).trunc());
        last.push((awk::num(field(2)) / 1_000_000.0).trunc());
    }
    let mut from = 1;
    if !since.is_empty() {
        from = n - 1;
        let since = awk_escape(since.as_bytes());
        if let Some(i) = ids[..n - 1].iter().rposition(|id| *id == since) {
            from = i + 1;
        }
    }
    let mut out = Vec::new();
    for i in from..n {
        let (text, start) = if i == n - 1 {
            (now_start.to_string(), awk::num(now_start))
        } else {
            (awk::print(first[i]), first[i])
        };
        if start > last[i - 1] {
            let mut line = format!("{text} {} ", awk::print(last[i - 1])).into_bytes();
            line.extend_from_slice(&ids[i - 1]);
            out.push(line);
        }
    }
    out
}

/// The record's side of each death. <pairs> are "start end boot" a line,
/// in the order of their starts: the start at <start> after the start
/// <boot>, whose journal ended at <end>. Each is judged by the last reading
/// before its start and the first after. "boot<TAB>row for deaths.tsv" for
/// each that holds, the row dated by that last reading.
pub fn deaths_at(rows: &[Row], pairs: &[Vec<u8>], gap: f64, id: &[u8]) -> Vec<Vec<u8>> {
    let parsed: Vec<(f64, f64, Vec<u8>)> = pairs
        .iter()
        .map(|line| {
            let w: Vec<&[u8]> = awk::words(line).collect();
            let field = |i: usize| w.get(i).copied().unwrap_or(b"");
            (awk::num(field(0)), awk::num(field(1)), field(2).to_vec())
        })
        .collect();
    let mut out = Vec::new();
    let mut p = 0;
    let mut last: Option<&Row> = None;
    for row in rows {
        while p < parsed.len() && row.ts() >= parsed[p].0 {
            if let Some(l) = last {
                let (start, end, ref boot) = parsed[p];
                if let Some(death) = judge(l, row, start, end, gap) {
                    let mut line = boot.clone();
                    line.push(b'\t');
                    line.extend_from_slice(death.as_bytes());
                    line.extend_from_slice(id);
                    out.push(line);
                }
            }
            p += 1;
        }
        last = Some(row);
    }
    out
}

/// The row for deaths.tsv, up to its battery, where the stop between <last>
/// and <first> was the battery running out (or a near miss).
fn judge(last: &Row, first: &Row, start: f64, end: f64, gap: f64) -> Option<String> {
    let l = &last.cols;
    let f = &first.cols;
    let (lts, le, lf) = (awk::num(l[0]), awk::num(l[3]), awk::num(l[4]));
    let (fts, fstate, fe, ff, fp) = (
        awk::num(f[0]),
        f[1],
        awk::num(f[3]),
        awk::num(f[4]),
        awk::num(f[5]),
    );
    if l[1] != b"D" || lf <= 0.0 || ff <= 0.0 || lts < end - gap || ff < lf * 0.97 || ff > lf * 1.03
    {
        return None;
    }
    let dt = fts - start;
    if dt < 0.0 || dt > FIRST_WITHIN || fe * 100.0 / ff > FIRST_MAX {
        return None;
    }
    let mut after = match fstate {
        b"C" => fe - fp * dt / 3600.0,
        b"D" => fe + fp * dt / 3600.0,
        _ => fe,
    };
    if after < 0.0 {
        after = 0.0;
    }
    let before_pct = le * 100.0 / lf;
    let after_pct = after * 100.0 / ff;
    if before_pct > MAX || after_pct > FIRST_MAX || before_pct - after_pct < DROP_MIN {
        return None;
    }
    let died = if lts > end { lts } else { end };
    let off = (start - died).max(60.0);
    if (le - after) / 1_000_000.0 / (off / 3600.0) < OFF_WATTS {
        return None;
    }
    let kind = if after_pct > AFTER_MAX {
        "near"
    } else {
        "death"
    };
    Some(format!(
        "{}\t{}\t{}\t{}\t{kind}\t",
        awk::d(lts),
        awk::f(before_pct, 2),
        awk::d(le),
        awk::d(lf)
    ))
}

/// Whether the start <boot> ended with the computer running, by its
/// journal: its system part there to read, and neither a shutdown nor a
/// sleep the last of the two to begin.
fn journal_ran_out(boot: &[u8]) -> bool {
    let boot = std::ffi::OsStr::from_bytes(boot);
    let ask = |args: &[&std::ffi::OsStr]| {
        fsutil::output("journalctl", args)
            .map(|(_, out)| String::from_utf8_lossy(&fsutil::chomp(out)).into_owned())
    };
    let os = |s: &'static str| std::ffi::OsStr::new(s);
    let pid1 = ask(&[
        os("-q"),
        os("-b"),
        boot,
        os("-n"),
        os("1"),
        os("-o"),
        os("short-unix"),
        os("_PID=1"),
    ]);
    if pid1.is_none_or(|out| out.is_empty()) {
        return false;
    }
    let shutdown = format!("MESSAGE_ID={SHUTDOWN_ID}");
    let sleep = format!("MESSAGE_ID={SLEEP_ID}");
    let woke = format!("MESSAGE_ID={WOKE_ID}");
    let how = ask(&[
        os("-q"),
        os("-b"),
        boot,
        os("-n"),
        os("1"),
        os("-o"),
        os("cat"),
        os("--output-fields=MESSAGE_ID"),
        shutdown.as_ref(),
        sleep.as_ref(),
        woke.as_ref(),
    ])
    .unwrap_or_default();
    how != SHUTDOWN_ID && how != SLEEP_ID
}

/// Every start after <since> (a boot id, as the journal writes it; with
/// none, every start of this battery's record) that came after the battery
/// ran out, or stopped short as if it had, added to deaths.tsv.
fn learn_deaths(ctx: &Ctx, id: &[u8], since: &str) {
    let paths = &ctx.paths;
    if fsutil::which("journalctl").is_none() {
        return;
    }
    let Ok(stat) = fs::read(&paths.proc_stat) else {
        return;
    };
    let btime = awk::records(&stat)
        .into_iter()
        .map(|l| awk::words(l).collect::<Vec<_>>())
        .find(|w| w.first() == Some(&&b"btime"[..]))
        .map(|w| w.get(1).copied().unwrap_or(b"").to_vec());
    let Some(now_start) = btime.filter(|b| awk::digits(b)) else {
        return;
    };
    let now_start = String::from_utf8_lossy(&now_start).into_owned();

    // Looking back over the whole record, as far as it is this battery's: as
    // far back as the batteries' size stays within 3 % of what it is now,
    // and only where it has a reading from before this start, so that a new
    // record (a new install) leaves the journal alone.
    let mut first = "0".to_string();
    if since.is_empty() {
        let store = Store::load(&history::day_files(&paths.days_dir));
        let rows = store.rows();
        let Some(newest) = rows.last() else { return };
        let size = newest.full();
        let mut from = newest.cols[0];
        for row in rows.iter().rev() {
            let f = row.full();
            if !(f >= size * 0.97 && f <= size * 1.03) {
                break;
            }
            from = row.cols[0];
        }
        if awk::num(from) >= awk::num(&now_start) {
            return;
        }
        first = String::from_utf8_lossy(from).into_owned();
    }

    let Some((_, list)) = fsutil::output("journalctl", &["-q", "--list-boots", "-o", "json"])
    else {
        return;
    };
    let list = boots(&list);
    let lines = awk::records(&list);
    if lines.len() < 2 {
        return;
    }
    // awk's $2 >= first: as numbers where both are, else as strings.
    let mut pairs: Vec<Vec<u8>> = pairs(&lines, since, &now_start)
        .into_iter()
        .filter(|line| {
            let end = awk::words(line).nth(1).unwrap_or(b"");
            match (awk::strnum(end), awk::strnum(&first)) {
                (Some(end), Some(first)) => end >= first,
                _ => end >= first.as_bytes(),
            }
        })
        .collect();
    if pairs.is_empty() {
        return;
    }
    awk::sort_n(&mut pairs);

    let gap = ctx.gap();
    let (mut from, mut to) = (0.0, 0.0);
    for (k, line) in pairs.iter().enumerate() {
        let w: Vec<&[u8]> = awk::words(line).collect();
        let (start, end) = (
            awk::num(w.first().unwrap_or(&&b""[..])),
            awk::num(w.get(1).unwrap_or(&&b""[..])),
        );
        if k == 0 || end - gap < from {
            from = end - gap;
        }
        if k == 0 || start + FIRST_WITHIN > to {
            to = start + FIRST_WITHIN;
        }
    }
    let store = Store::load(&history::files_between(
        &paths.days_dir,
        from as i64,
        to as i64,
    ));
    let rows = store.rows();
    let found = deaths_at(&rows, &pairs, gap, &awk_escape(id));
    if found.is_empty() {
        return;
    }

    // One that is there and cannot be read is left as it is.
    let mut deaths = match fs::read(&paths.deaths) {
        Ok(text) => text,
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => Vec::new(),
        Err(_) => return,
    };
    let before = deaths.len();
    for line in found {
        let v = read_vars(&line, 2, b"\t");
        let (boot, died) = (&v[0], &v[1]);
        if died.is_empty() || !journal_ran_out(boot) {
            continue;
        }
        // Each last reading once, among the starts whose journal says they
        // ran out: a start that failed in its boot spike after the one that
        // ran out has the same last reading before it, and a start looked at
        // again adds nothing.
        let when = died.split(|&c| c == b'\t').next().unwrap_or(b"");
        let mut key = when.to_vec();
        key.push(b'\t');
        if awk::records(&deaths).iter().any(|l| l.starts_with(&key)) {
            continue;
        }
        if !deaths.is_empty() && deaths.last() != Some(&b'\n') {
            deaths.push(b'\n');
        }
        deaths.extend_from_slice(died);
        deaths.push(b'\n');
    }
    if deaths.len() != before && fs::create_dir_all(&paths.state_dir).is_ok() {
        let _ = fsutil::write_atomic(&paths.deaths, &deaths, 0o666, true);
    }
}

/// Forgets where the batteries in now run out: their runs go from
/// deaths.tsv, and the empty file is written again. Whether there were any.
pub fn forget(ctx: &Ctx) -> std::io::Result<bool> {
    let paths = &ctx.paths;
    let Some(pack) = ctx.pack() else {
        return Ok(false);
    };
    let id = pack.id();
    let full = pack
        .energy()
        .map_or_else(|| "0".to_string(), |e| e.1.to_string());
    let mut before = 0;
    if supply::readable(&paths.deaths) {
        let text = fs::read(&paths.deaths)?;
        let key = awk_escape(&id);
        let mut kept = Vec::with_capacity(text.len());
        for line in awk::records(&text) {
            if line.split(|&c| c == b'\t').nth(5) == Some(&key[..]) {
                before += 1;
            } else {
                kept.extend_from_slice(line);
                kept.push(b'\n');
            }
        }
        fsutil::write_atomic(&paths.deaths, &kept, 0o600, false)?;
        if kept.is_empty() {
            let _ = fs::remove_file(&paths.deaths);
        }
    }
    write_empty(ctx, &id, &full);
    Ok(before > 0)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::history::columns;

    #[test]
    fn reads_lines_as_bash_does() {
        assert_eq!(
            read_vars(b"\tempty\t\t11.19\t", 2, b"\t"),
            vec![b"empty".to_vec(), b"11.19".to_vec()]
        );
        assert_eq!(
            read_vars(b"battery\tA b\tc", 2, b"\t"),
            vec![b"battery".to_vec(), b"A b\tc".to_vec()]
        );
        assert_eq!(
            read_vars(b"key", 2, b"\t"),
            vec![b"key".to_vec(), b"".to_vec()]
        );
        assert_eq!(ended_lines(b"a\nb\nc"), vec![&b"a"[..], b"b"]);
        assert_eq!(awk_escape(b"a\\tb\\\\c\\101\\q"), b"a\tb\\cAq".to_vec());
    }

    const ID: &[u8] = b"Maker Pack_1 2895 90090000";

    fn deaths(rows: &[(&str, &str, &str)]) -> Vec<u8> {
        let mut text = Vec::new();
        for (ts, pct, kind) in rows {
            text.extend_from_slice(format!("{ts}\t{pct}\t9000000\t80000000\t{kind}\t").as_bytes());
            text.extend_from_slice(ID);
            text.push(b'\n');
        }
        text
    }

    #[test]
    fn one_death_moves_nothing_and_two_that_agree_do() {
        let one = deaths(&[("100", "11.18", "death")]);
        assert_eq!(point(&one, ID, 80_000_000.0), ["0.00", "0", "0.00", "0.00"]);
        let two = deaths(&[("200", "11.20", "death"), ("100", "11.18", "death")]);
        assert_eq!(
            point(&two, ID, 80_000_000.0),
            ["11.19", "2", "11.20", "0.00"]
        );
        // A freeze at 22 % among them agrees with neither.
        let three = deaths(&[
            ("100", "11.18", "death"),
            ("200", "22.00", "death"),
            ("300", "11.20", "death"),
        ]);
        assert_eq!(
            point(&three, ID, 80_000_000.0)[..2],
            ["11.19".to_string(), "2".into()]
        );
        // Another battery's, or this one's after the gauge relearned its size
        // by more than 5 %, count for nothing.
        assert_eq!(point(&two, b"Other 1 2 3", 80_000_000.0)[1], "0");
        assert_eq!(point(&two, ID, 70_000_000.0)[1], "0");
        // A near miss moves where Nova hibernates, within SPREAD above.
        let near = deaths(&[
            ("100", "11.18", "death"),
            ("200", "11.20", "death"),
            ("300", "14.50", "near"),
        ]);
        assert_eq!(point(&near, ID, 80_000_000.0)[3], "14.50");
        assert_eq!(hibernate_at(11.19, 2.0, 11.20, 14.5), "15.50");
        assert_eq!(hibernate_at(11.19, 2.0, 11.20, 0.0), "12.97");
        assert_eq!(hibernate_at(24.0, 2.0, 0.0, 0.0), "25.00");
        assert_eq!(hibernate_at(0.0, 2.0, 0.0, 0.0), "");
    }

    #[test]
    fn a_corrupt_deaths_file_reads_as_what_of_it_is_whole() {
        let mut text = deaths(&[("100", "11.18", "death"), ("200", "11.20", "death")]);
        text.extend_from_slice(b"garbage\n\nx\t1\t2\t3\tdeath\t");
        text.extend_from_slice(ID);
        text.extend_from_slice(b"\n300\t9");
        assert_eq!(
            point(&text, ID, 80_000_000.0),
            ["11.19", "2", "11.20", "0.00"]
        );
    }

    fn row(line: &str) -> Row<'_> {
        Row {
            line: line.as_bytes(),
            cols: columns(line.as_bytes()).unwrap(),
            date: "",
        }
    }

    #[test]
    fn a_power_cut_is_a_death_and_a_shutdown_on_the_way_is_not_judged_here() {
        // Running down at 15 W to 12 % at 10:00, off; on again at 11:00 at 1 %.
        let lines = [
            "35990\tD\t13\t10400000\t80000000\t15000000".to_string(),
            "36000\tD\t12\t9600000\t80000000\t15000000".into(),
            "39600\tC\t1\t800000\t80000000\t30000000".into(),
        ];
        let rows: Vec<Row> = lines.iter().map(|l| row(l)).collect();
        let pairs = vec![b"39590 36010 b1".to_vec()];
        let found = deaths_at(&rows, &pairs, 300.0, ID);
        assert_eq!(found.len(), 1);
        assert!(found[0].starts_with(b"b1\t36000\t12.00\t9600000\t80000000\tdeath\t"));
        // Found at 6 % at rest: a near miss.
        let lines = [
            lines[0].clone(),
            lines[1].clone(),
            "39600\tD\t6\t4800000\t80000000\t15000000".into(),
        ];
        let rows: Vec<Row> = lines.iter().map(|l| row(l)).collect();
        let found = deaths_at(&rows, &pairs, 300.0, ID);
        assert!(found[0].windows(6).any(|w| w == b"\tnear\t"));
        // The record stopped long before the journal did: not the battery.
        let pairs = vec![b"39590 37000 b1".to_vec()];
        assert!(deaths_at(&rows, &pairs, 300.0, ID).is_empty());
    }

    #[test]
    fn the_starts_after_the_last_one_seen() {
        let seen: Vec<&[u8]> = vec![
            b"aa-1 1000000000 2000000000",
            b"bb-2 3000000000 4000000000",
            b"cc-3 5000000000 6000000000",
        ];
        assert_eq!(
            pairs(&seen, "", "9000"),
            vec![b"3000 2000 aa1".to_vec(), b"9000 4000 bb2".to_vec()]
        );
        assert_eq!(pairs(&seen, "bb2", "9000"), vec![b"9000 4000 bb2".to_vec()]);
        // A start whose clock put it before the end of the one before: out.
        let late: Vec<&[u8]> = vec![
            b"aa 1000000000 5000000000",
            b"bb 3000000000 4000000000",
            b"cc 0 0",
        ];
        assert_eq!(pairs(&late, "", "9000"), vec![b"9000 4000 bb".to_vec()]);
        let mut lines = vec![b"30 1 x".to_vec(), b"4 2 y".to_vec(), b"30 1 a".to_vec()];
        awk::sort_n(&mut lines);
        assert_eq!(
            lines,
            vec![b"4 2 y".to_vec(), b"30 1 a".to_vec(), b"30 1 x".to_vec()]
        );
        let list = boots_text();
        assert_eq!(boots(list.as_bytes()), b"a-1 10 20\nb 30 null\n".to_vec());
    }

    fn boots_text() -> String {
        r#"[{"boot_id":"a-1","first_entry":10,"last_entry":20},{"boot_id":"b","first_entry":30}]"#
            .into()
    }
}
