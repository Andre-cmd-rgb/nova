//! `nova battery`: Battery Life's commands.
//!
//! The shell's service asks for a sample every minute or so, and for the
//! record (`json`) as its panel opens. Everything else, the storage, the
//! runs, the arithmetic behind "a full charge lasts you 4h 05m", lives
//! here, so the numbers can be read, checked or thrown away from a terminal
//! without the shell running at all. Nothing here needs root: the readings
//! are the ones the kernel already publishes.

use std::ffi::OsString;
use std::fs;
use std::io::{self, Write};
use std::process::{Command, Stdio};
use std::time::Duration;

use crate::config::{self, SETTINGS};
use crate::ctx::Ctx;
use crate::history::{self, Row, Store};
use crate::json::{self, Value};
use crate::now::{self, Snapshot};
use crate::paths::Paths;
use crate::record::{self, Run};
use crate::{awk, clock, fsutil, learned, supply};

const PLUGIN_ID: &str = "nova.batterylife";

/// Two readings a few seconds apart are one reading. The panel asks for a
/// fresh sample when it opens, the resume check can ask at the same moment,
/// and a row pair that close together adds runtime with no measurable
/// charge between them, which drags every average down for as long as it
/// is kept. A change of power source is never held back: that is the row
/// a run's end is drawn from.
const SAMPLE_FLOOR: i128 = 15;

/// How far back the runs are looked for.
const RUNS_SPAN: i64 = 90;

/// The most days `--days` takes: ten years. `json` says each day of its
/// span, so a larger number would only fill memory with empty days.
const DAYS_MAX: i64 = 3650;

const USAGE: &str = "nova battery — how long this battery actually lasts.

Usage:
  nova battery status [--short]     charge, draw, and time left
  nova battery time                 the time left (or to full) in seconds
  nova battery sessions [n]         past discharge runs and what they cost
  nova battery health               capacity, wear, and cycle count
  nova battery empty [--json]       where this battery really runs out, as
                                    the gauge's percent Nova counts as empty
  nova battery json [--days n]      everything the window draws

  nova battery open [--week]        show it in Settings, under Battery
  nova battery import [--days n]    seed history from UPower's own log

  nova battery config [key]         show settings
  nova battery set <key> <value>    change one
  nova battery forget <date|all>    delete recorded history
  nova battery forget empty         forget where this battery runs out

  nova battery indicator on|off       show or hide the bar entry
  nova battery live on|off            the draw as the battery reads it, every
                                      two seconds on battery, beside it
  nova battery sample [--force]       record one reading (used by the shell)

Runtime is measured, not predicted: every figure comes from charge the
battery actually lost over time the machine was actually awake. Time spent
suspended counts against the charge and not against the runtime, which is
why these numbers are lower — and truer — than the ones in the stock readout.

Settings live in ~/.config/nova-batterylife/config, history in
~/.local/state/nova-batterylife/days/. Only charge, draw and capacity are
recorded — nothing about what the machine was doing at the time.
";

/// What a command ends with: its exit status, or a message and status 1.
type Done = Result<i32, String>;

/// Words a command does not take: "Usage:" and how it is run, on stderr,
/// and status 2, as every Nova program says them (scripts-alike.bats).
fn usage(form: &str) -> Done {
    eprintln!("Usage: nova battery {form}");
    Ok(2)
}

fn out(text: &str) {
    let _ = io::stdout().lock().write_all(text.as_bytes());
}

fn die<T>(message: impl Into<String>) -> Result<T, String> {
    Err(message.into())
}

/// Pads <s> to <width> bytes, as Bash's printf does.
fn pad(s: &str, width: usize, right: bool) -> String {
    let fill = " ".repeat(width.saturating_sub(s.len()));
    if right {
        format!("{fill}{s}")
    } else {
        format!("{s}{fill}")
    }
}

/// Runs `nova battery <args>`; its exit status.
pub fn main(args: Vec<OsString>) -> i32 {
    let args: Vec<String> = args
        .iter()
        .map(|a| a.to_string_lossy().into_owned())
        .collect();
    let (command, rest) = match args.split_first() {
        Some((first, rest)) if !first.is_empty() => (first.as_str(), rest),
        Some((_, rest)) => ("status", rest),
        None => ("status", &[][..]),
    };
    let Some(paths) = Paths::from_env() else {
        eprintln!("nova-battery: HOME is not set");
        return 1;
    };
    let ctx = Ctx::new(paths);
    let done = match command {
        "sample" => sample(&ctx, rest),
        "status" | "now" => status(&ctx, rest),
        "time" => Ok(time(&ctx)),
        "sessions" | "runs" => sessions(&ctx, rest),
        "health" => health(&ctx),
        "empty" => Ok(empty(&ctx, rest)),
        "json" => Ok(json_cmd(&ctx, rest)),
        "open" => open(rest),
        "import" => import(&ctx, rest),
        "config" => config_cmd(&ctx, rest),
        "set" => set(&ctx, rest),
        "forget" => forget(&ctx, rest),
        "prune" => {
            history::prune(&ctx.paths, &ctx.config, ctx.now);
            Ok(0)
        }
        "indicator" => indicator(rest),
        "live" => live(rest),
        "-h" | "--help" | "help" => {
            out(USAGE);
            Ok(0)
        }
        other => {
            eprintln!("nova-battery: unknown command: {other} — try: nova battery --help");
            Ok(2)
        }
    };
    let _ = io::stdout().flush();
    match done {
        Ok(status) => status,
        Err(message) => {
            eprintln!("nova-battery: {message}");
            1
        }
    }
}

// ------------------------------------------------------------------- record

/// The record's rows of the last <span> days, in time order.
fn span_rows<'a>(rows: &[Row<'a>], now: i64, span: i64) -> Vec<Row<'a>> {
    let cutoff = clock::days_before(now, span - 1);
    if cutoff.is_empty() {
        return Vec::new();
    }
    rows.iter()
        .filter(|r| r.date >= cutoff.as_str())
        .copied()
        .collect()
}

/// The discharge runs of the last 90 days, on the learned scale.
fn runs(ctx: &Ctx, rows: &[Row]) -> Vec<Run> {
    let rows = span_rows(rows, ctx.now, RUNS_SPAN);
    record::runs(
        &rows,
        ctx.gap(),
        awk::num(&ctx.learned().empty),
        ctx.limit(),
    )
}

/// Right now, and the runs it came from, from the record of <span> days
/// (90 at least).
fn look(ctx: &Ctx, store: &Store) -> (Snapshot, Vec<Run>) {
    let rows = store.rows();
    let runs = runs(ctx, &rows);
    let recent = span_rows(&rows, ctx.now, 2);
    (now::snapshot(ctx, &runs, &recent), runs)
}

fn load(ctx: &Ctx, span: i64) -> Store {
    Store::load(&history::span_files(
        &ctx.paths.days_dir,
        ctx.now,
        span.max(RUNS_SPAN),
    ))
}

/// The last line of today's file, as `tail -n1` gives it, says a sample of
/// <state> was taken less than SAMPLE_FLOOR seconds ago. A row from the
/// future (the clock set back since) holds nothing back.
fn too_soon(ctx: &Ctx, state: char) -> bool {
    let file = ctx.paths.day_file(&clock::date(ctx.now));
    if !supply::readable(&file) {
        return false;
    }
    let Some(line) = history::last_line(&file) else {
        return false;
    };
    let v = learned::read_vars(&line, 3, b"\t");
    let (ts, last_state) = (&v[0], &v[1]);
    let Some(ts) = awk::digits(ts)
        .then(|| std::str::from_utf8(ts).ok()?.parse::<i128>().ok())
        .flatten()
    else {
        return false;
    };
    let ago = i128::from(ctx.now) - ts;
    last_state.as_slice() == state.to_string().as_bytes() && (0..SAMPLE_FLOOR).contains(&ago)
}

fn sample(ctx: &Ctx, args: &[String]) -> Done {
    let Some(pack) = ctx.pack() else { return Ok(0) };
    let print = args.iter().any(|a| a == "--print");
    let force = args.iter().any(|a| a == "--force");
    let Some((now, full, _)) = pack.energy() else {
        return Ok(0);
    };
    let pct = pack.percent(false).unwrap_or_else(|| "0".into());
    let state = pack.state();
    let power = pack.power().unwrap_or(0);
    if !force && too_soon(ctx, state) {
        return Ok(0);
    }
    let ts = ctx.now;
    let day = clock::date(ts);
    let row = format!("{ts}\t{state}\t{pct}\t{now}\t{full}\t{power}");
    if let Err(e) = history::append(&ctx.paths, &ctx.config, ts, &day, row.as_bytes()) {
        // Still 0, as the shell asks again at its next sample, but said, so
        // that a record that stops (a full disk, a folder it cannot write,
        // the lock held) shows: the shell's battery service passes the line
        // on to its log, the user's journal (plugins/batterylife's
        // Service.qml).
        let _ = writeln!(
            io::stderr().lock(),
            "nova-battery: could not record a sample in {}: {e}",
            ctx.paths.day_file(&day).display()
        );
        return Ok(0);
    }
    // The first sample of a start looks at how the computer stopped before
    // it, with this reading among the record's (learned.rs).
    learned::check_start(ctx, full);
    // `sample --print` gives the caller the row it just wrote, so the shell
    // can record and refresh in one run rather than two.
    if print {
        out(&format!("{row}\n"));
    }
    Ok(0)
}

// ------------------------------------------------------------------ reports

fn state_word(state: &str) -> &'static str {
    match state {
        "D" => "Discharging",
        "C" => "Charging",
        "F" => "Full",
        "N" => "Not charging",
        _ => "Unknown",
    }
}

/// `[[ ${x:-0} -gt 0 ]]` for a whole number written by this program.
fn above(value: Option<&str>) -> bool {
    value
        .and_then(|v| v.parse::<i64>().ok())
        .is_some_and(|v| v > 0)
}

fn status(ctx: &Ctx, args: &[String]) -> Done {
    let short = args.first().is_some_and(|a| a == "--short");
    let (snap, _) = look(ctx, &load(ctx, RUNS_SPAN));
    if snap.get("present") != Some("1") {
        out("No battery.\n");
        return Ok(0);
    }
    let get = |key| snap.get(key).unwrap_or("");
    let (state, pct) = (get("state"), get("percent"));
    let (left, tofull) = (snap.get("timeLeft"), snap.get("timeToFull"));
    if short {
        // What the bar shows: one field, no punctuation to align.
        let line = match state {
            "D" if above(left) => now::duration(get("timeLeft")),
            "C" if above(tofull) => now::duration(get("timeToFull")),
            _ => format!("{pct}%"),
        };
        out(&format!("{line}\n"));
        return Ok(0);
    }
    // displayWatts, not rateWatts: while charging the drain rate describes
    // nothing that is happening.
    let mut text = format!("{pct}%  {}  {} W\n", state_word(state), get("displayWatts"));
    if above(left) {
        text += &format!("Time left        {}\n", now::duration(get("timeLeft")));
    }
    if above(tofull) {
        text += &format!("Until full       {}\n", now::duration(get("timeToFull")));
    }
    // A run with no runtime yet is one sample, not a run worth a line.
    let run_awake = snap.get("runAwake").unwrap_or("0");
    if awk::digits(run_awake) && above(Some(run_awake)) {
        text += &format!(
            "This run         {}  ·  {} Wh  ·  {} W\n",
            now::duration(run_awake),
            awk::f(awk::num(get("runEnergy")) / 1_000_000.0, 1),
            get("runWatts")
        );
    }
    let runs = get("typicalRuns");
    if above(snap.get("typicalSeconds")) {
        text += &format!(
            "Typical charge   {} at {} W  ({runs} {})\n",
            now::duration(get("typicalSeconds")),
            get("typicalWatts"),
            if runs == "1" { "run" } else { "runs" }
        );
    } else {
        text += "Typical charge   not enough history yet\n";
    }
    out(&text);
    Ok(0)
}

/// The time left while the battery drains, or to full while it charges, in
/// seconds: "left <seconds>" or "full <seconds>", or nothing where there is
/// no honest answer. The bar's battery panel and the battery notification
/// show this (nova-battery-info), so that they and Settings give one time,
/// the record's.
pub(crate) fn time_text(ctx: &Ctx) -> String {
    let (snap, _) = look(ctx, &load(ctx, RUNS_SPAN));
    if snap.get("present") != Some("1") {
        return String::new();
    }
    let (state, left, tofull) = (
        snap.get("state"),
        snap.get("timeLeft"),
        snap.get("timeToFull"),
    );
    if state == Some("D") && above(left) {
        format!("left {}\n", left.unwrap_or(""))
    } else if state == Some("C") && above(tofull) {
        format!("full {}\n", tofull.unwrap_or(""))
    } else {
        String::new()
    }
}

fn time(ctx: &Ctx) -> i32 {
    out(&time_text(ctx));
    0
}

/// What a run's full charge gives, to the reserve: "4h 05m", or "-".
fn full_charge(full: &str, drop: &str, awake: &str, usable: &str, rs: &str) -> String {
    let (f, d, s) = (awk::num(full), awk::num(drop), awk::num(awake));
    let r = if s > 0.0 { d / s } else { 0.0 };
    if r <= 0.0 {
        return "-".into();
    }
    let f = f * awk::num(usable);
    let mut t = (f / r - awk::num(rs)).trunc();
    if t < 0.0 {
        t = 0.0;
    }
    format!(
        "{}h {:0>2}m",
        awk::d((t / 3600.0).trunc()),
        awk::d(((t % 3600.0) / 60.0).trunc())
    )
}

fn sessions(ctx: &Ctx, args: &[String]) -> Done {
    let limit = args.first().map_or("10", String::as_str);
    let limit = if awk::digits(limit) { limit } else { "10" };
    let limit: usize = limit.trim_start_matches('0').parse().unwrap_or(
        if limit.trim_start_matches('0').is_empty() {
            0
        } else {
            usize::MAX
        },
    );
    let min = ctx.config.number("MIN_SESSION") as f64;
    // A full charge lasts to the reserve, as the headline's: where Nova or
    // UPower hibernates, not the gauge's 0.
    let (rp, rs) = ctx.reserve();
    let usable = awk::f(1.0 - awk::num(&rp) / 100.0, 4);
    let mut text = format!(
        "{}  {}  {}  {}  FULL CHARGE\n",
        pad("STARTED", 16, false),
        pad("CHARGE", 9, false),
        pad("RUNTIME", 8, false),
        pad("DRAW", 7, false)
    );
    let store = load(ctx, RUNS_SPAN);
    let rows = store.rows();
    let mut any = false;
    for run in runs(ctx, &rows).iter().rev().take(limit) {
        let c = &run.cols;
        if run.awake() < min {
            continue;
        }
        any = true;
        let watts = if awk::num(&c[5]) > 0.0 {
            awk::num(&c[6]) / awk::num(&c[5]) * 3600.0 / 1_000_000.0
        } else {
            0.0
        };
        text += &format!(
            "{}  {}% → {}%  {}  {}  {}\n",
            pad(&now::started(&c[0]), 16, false),
            pad(&c[2], 3, true),
            pad(&c[3], 3, false),
            pad(&now::duration(&c[5]), 8, false),
            pad(&format!("{} W", awk::f(watts, 1)), 7, false),
            full_charge(&c[8], &c[6], &c[5], &usable, &rs)
        );
        if c[10] == "1" {
            text += &format!("{}  (still running)\n", pad("", 16, false));
        }
    }
    if !any {
        text += &format!(
            "(no discharge runs longer than {} recorded yet)\n",
            now::duration(&awk::print(min))
        );
    }
    out(&text);
    Ok(0)
}

fn health(ctx: &Ctx) -> Done {
    let Some(pack) = ctx.pack() else {
        return die("no battery found");
    };
    let Some((energy, full, design)) = pack.energy() else {
        return die("could not read the battery");
    };
    let wh = |v: i64| awk::f(v as f64 / 1_000_000.0, 1);
    let mut text = format!("Capacity   {} Wh of {} Wh design\n", wh(full), wh(design));
    if design > 0 {
        text += &format!(
            "Health     {}%\n",
            awk::f(full as f64 * 100.0 / design as f64, 1)
        );
    }
    text += &format!("Cycles     {}\n", pack.cycles());
    // The gauge's own figures beside each other, and the charge as shown
    // where it runs from a point learned.
    let gauge = pack.percent(true).unwrap_or_else(|| "0".into());
    let gauge_whole = awk::d(awk::num(&gauge) + 0.5);
    let learned = ctx.learned();
    if !learned.empty.is_empty() {
        text += &format!(
            "Charge     {} Wh  ({gauge_whole}% on its gauge, {}% as shown)\n",
            wh(energy),
            ctx.shown_percent(&gauge)
        );
        text += &format!(
            "Empty      at {}% on its gauge, where it ran out ({} times); Nova counts that as 0%\n",
            awk::d(awk::num(&learned.empty) + 0.5),
            learned.runs
        );
    } else {
        text += &format!("Charge     {} Wh  ({gauge_whole}%)\n", wh(energy));
    }
    if !learned.hibernate.is_empty() {
        text += &format!(
            "Hibernate  at {}% on its gauge, before it runs out\n",
            awk::d(awk::num(&learned.hibernate) + 0.5)
        );
    }
    out(&text);
    Ok(0)
}

/// `nova battery empty`: the gauge's percent Nova counts as empty, or
/// nothing where none is learned.
pub(crate) fn empty_text(ctx: &Ctx) -> String {
    if ctx.pack().is_none() || ctx.learned().empty.is_empty() {
        return String::new();
    }
    format!("{}\n", ctx.learned().empty)
}

/// A field as jq's `num` reads it: 0 for nothing, else as `tonumber` keeps
/// a number given as text.
fn jq_num(s: Option<&str>) -> Result<Value, String> {
    match s {
        None | Some("") => Ok(Value::Lit("0".into())),
        Some(s) => json::literal(s).ok_or_else(|| s.to_string()),
    }
}

/// jq's word for a string that is no number, and its status.
fn jq_failed(s: &str) -> i32 {
    eprintln!(
        "jq: error (at <unknown>): string ({}) cannot be parsed as a number",
        json::compact(&Value::Str(s.into()))
    );
    5
}

fn empty(ctx: &Ctx, args: &[String]) -> i32 {
    if args.first().map(String::as_str) != Some("--json") {
        out(&empty_text(ctx));
        return 0;
    }
    // Where this battery runs out, of how many runs, and the gauge's percent
    // at which Nova hibernates; 0 each where none has been learned. For
    // Settings and the shell's Charge.
    if ctx.pack().is_none() {
        out("{\"percent\":0,\"runs\":0,\"hibernate\":0}\n");
        return 0;
    }
    let l = ctx.learned();
    let runs = if l.empty.is_empty() {
        ""
    } else {
        l.runs.as_str()
    };
    let fields = [
        ("percent", l.empty.as_str()),
        ("runs", runs),
        ("hibernate", l.hibernate.as_str()),
    ];
    let mut pairs = Vec::new();
    for (key, value) in fields {
        match jq_num(Some(value)) {
            Ok(v) => pairs.push((key.to_string(), v)),
            Err(s) => return jq_failed(&s),
        }
    }
    out(&format!("{}\n", json::compact(&Value::Obj(pairs))));
    0
}

/// `--days n` and `--sessions n`, as the Bash read them: a flag takes the
/// word after it, a number above 0 or nothing.
fn flag_numbers(args: &[String], flags: &[&str]) -> Vec<Option<i64>> {
    let mut found = vec![None; flags.len()];
    let mut i = 0;
    while i < args.len() {
        if let Some(k) = flags.iter().position(|f| *f == args[i]) {
            i += 1;
            if let Some(word) = args.get(i).filter(|w| awk::digits(w)) {
                let digits = word.trim_start_matches('0');
                found[k] = Some(if digits.is_empty() {
                    0
                } else {
                    digits.parse().unwrap_or(i64::MAX)
                });
            }
        }
        i += 1;
    }
    found
}

/// The days and the runs `json` says: 14 and 12 unless asked, the days
/// DAYS_MAX at most.
fn json_span(args: &[String]) -> (i64, i64) {
    let found = flag_numbers(args, &["--days", "--sessions"]);
    let span = found[0].filter(|&d| d > 0).unwrap_or(14).min(DAYS_MAX);
    let max_runs = found[1].filter(|&n| n > 0).unwrap_or(12);
    (span, max_runs)
}

fn json_cmd(ctx: &Ctx, args: &[String]) -> i32 {
    let (span, max_runs) = json_span(args);
    match json_value(ctx, span, max_runs) {
        Ok(v) => {
            out(&format!("{}\n", json::pretty(&v)));
            0
        }
        Err(s) => jq_failed(&s),
    }
}

/// The one call the panel makes. Everything on screen comes out of this, so
/// what the window shows and what the CLI prints can never disagree.
fn json_value(ctx: &Ctx, span: i64, max_runs: i64) -> Result<Value, String> {
    let store = load(ctx, span);
    let rows = store.rows();
    let runs = runs(ctx, &rows);
    let snap = now::snapshot(ctx, &runs, &span_rows(&rows, ctx.now, 2));
    let min = ctx.config.number("MIN_SESSION") as f64;
    // A run's full charge, as the headline's, to the reserve.
    let (rp, rs) = ctx.reserve();
    let usable = awk::num(awk::f(1.0 - awk::num(&rp) / 100.0, 4));
    let reserve_seconds = json::literal(if rs.is_empty() { "0" } else { rs.as_str() })
        .and_then(|v| v.number())
        .unwrap_or(0.0);

    let n = |key: &str| jq_num(snap.get(key));
    let per_million = |v: Value| Value::Num(v.number().unwrap_or(0.0) / 1_000_000.0);
    let obj = |pairs: Vec<(&str, Value)>| {
        Value::Obj(pairs.into_iter().map(|(k, v)| (k.to_string(), v)).collect())
    };
    let str_or =
        |key: &str, default: &str| Value::Str(snap.get(key).unwrap_or(default).to_string());

    // In jq's order, so that of two fields that are no number the same one
    // is named: the runs first, then the object's fields as they are written.
    let mut sessions = Vec::new();
    for run in runs.iter().filter(|r| match awk::strnum(&r.cols[5]) {
        Some(awake) => awake >= min,
        None => r.cols[5].as_str() >= awk::print(min).as_str(),
    }) {
        let c = |i: usize| jq_num(Some(run.cols[i].as_str()));
        let mut pairs = Vec::new();
        for (i, key) in ["start", "end", "startPct", "endPct", "wall", "awake"]
            .into_iter()
            .enumerate()
        {
            pairs.push((key, c(i)?));
        }
        pairs.push(("wh", per_million(c(6)?)));
        pairs.push(("totalWh", per_million(c(7)?)));
        let (awake, drop) = (c(5)?.number().unwrap_or(0.0), c(6)?.number().unwrap_or(0.0));
        let watts = if awake > 0.0 {
            Value::Num(drop / awake * 3600.0 / 1_000_000.0)
        } else {
            Value::Lit("0".into())
        };
        let full_seconds = if awake > 0.0 && drop > 0.0 {
            // [x, 0] | max: x where it is above 0, else the 0 (NaN too).
            let x = c(8)?.number().unwrap_or(0.0) * usable / (drop / awake) - reserve_seconds;
            if x > 0.0 {
                Value::Num(x)
            } else {
                Value::Lit("0".into())
            }
        } else {
            Value::Lit("0".into())
        };
        pairs.push(("watts", watts));
        pairs.push(("fullSeconds", full_seconds));
        pairs.push(("active", Value::Bool(c(10)?.number() == Some(1.0))));
        sessions.push(obj(pairs));
    }
    sessions.reverse();
    sessions.truncate(usize::try_from(max_runs).unwrap_or(usize::MAX));

    let present = Value::Bool(snap.get("present").unwrap_or("0") == "1");
    let right_now = obj(vec![
        ("state", str_or("state", "U")),
        ("percent", n("percent")?),
        ("gaugePercent", n("gaugePercent")?),
        ("empty", n("empty")?),
        ("watts", n("watts")?),
        ("displayWatts", n("displayWatts")?),
        (
            "displayLive",
            Value::Bool(snap.get("displayLive").unwrap_or("0") == "1"),
        ),
        ("chargeWatts", n("chargeWatts")?),
        ("recentWatts", n("recentWatts")?),
        ("rateWatts", n("rateWatts")?),
        ("energyWh", per_million(n("energy")?)),
        ("fullWh", per_million(n("full")?)),
        ("timeLeft", n("timeLeft")?),
        ("atRateSeconds", n("atRateSeconds")?),
        ("timeToFull", n("timeToFull")?),
    ]);
    let run = if snap.get("runAwake").is_none() {
        Value::Null
    } else {
        obj(vec![
            ("start", n("runStart")?),
            ("startPct", n("runStartPct")?),
            ("wall", n("runWall")?),
            ("awake", n("runAwake")?),
            ("wh", per_million(n("runEnergy")?)),
            ("watts", n("runWatts")?),
        ])
    };
    let typical = obj(vec![
        ("watts", n("typicalWatts")?),
        ("seconds", n("typicalSeconds")?),
        ("runs", n("typicalRuns")?),
    ]);

    let mut days = Vec::new();
    for day in record::days(&span_rows(&rows, ctx.now, span), ctx.now, span, ctx.gap()) {
        let c = |i: usize| jq_num(Some(day[i].as_str()));
        days.push(obj(vec![
            ("date", Value::Str(day[0].clone())),
            ("label", Value::Str(day[1].clone())),
            ("awake", c(2)?),
            ("wh", per_million(c(3)?)),
            ("watts", c(4)?),
        ]));
    }
    // Today's hours, none at all before today has a file (as awk, which
    // could not open it, printed none).
    let hours_today = match fs::read(ctx.paths.day_file(&clock::date(ctx.now))) {
        Ok(today) => record::hours(&today, ctx.gap()),
        Err(_) => Vec::new(),
    };
    let mut hours = Vec::new();
    for hour in hours_today {
        let c = |i: usize| jq_num(Some(hour[i].as_str()));
        hours.push(obj(vec![
            ("hour", c(0)?),
            ("awake", c(1)?),
            ("wh", per_million(c(2)?)),
            ("watts", c(3)?),
        ]));
    }

    Ok(obj(vec![
        ("present", present),
        ("now", right_now),
        ("run", run),
        ("typical", typical),
        ("rangeDays", Value::Lit(span.to_string())),
        ("sessions", Value::Arr(sessions)),
        ("days", Value::Arr(days)),
        ("hours", Value::Arr(hours)),
    ]))
}

// ------------------------------------------------------------------- import

/// One of UPower's states as a letter of the record's.
fn letter(state: f64) -> &'static str {
    if state == 1.0 {
        "C"
    } else if state == 2.0 {
        "D"
    } else if state == 4.0 {
        "F"
    } else if state == 5.0 || state == 6.0 {
        "N"
    } else {
        "U"
    }
}

/// UPower's charge history as rows of the record, each with the draw
/// measured nearest to it: rate samples land every 30 s or so, and a charge
/// sample further than two minutes from one gets no watts rather than a
/// made-up number. UPower gives a percentage, not watt-hours: those come
/// from the battery's size as it reads today, right to within the wear of
/// the window imported.
pub(crate) fn import_rows(charge: &[Vec<u8>], rate: &[Vec<u8>], full: &str) -> Vec<Vec<u8>> {
    let field = |line: &[u8], i: usize| awk::words(line).nth(i).unwrap_or(b"").to_vec();
    let rt: Vec<f64> = rate.iter().map(|l| awk::num(field(l, 0))).collect();
    let rw: Vec<Vec<u8>> = rate.iter().map(|l| field(l, 1)).collect();
    let mut rows = Vec::new();
    let mut ri = 0usize;
    for line in charge {
        let (ts, pct, st) = (
            awk::num(field(line, 0)),
            awk::num(field(line, 1)),
            awk::num(field(line, 2)),
        );
        // State 0 is UPower marking a gap in its own log, not a reading.
        if st == 0.0 {
            continue;
        }
        // ri counts the rate samples at or before this one, as awk's index.
        while ri < rt.len() && rt[ri] <= ts {
            ri += 1;
        }
        let before = if ri >= 1 { rt[ri - 1] } else { 0.0 };
        let mut best: Option<&[u8]> = None;
        if ri >= 1 && ts - before <= 120.0 {
            best = Some(&rw[ri - 1]);
        }
        if ri < rt.len() && rt[ri] - ts <= 120.0 {
            let below = best.is_none_or(|b| awk::num(b) < 0.0);
            if below || rt[ri] - ts < ts - before {
                best = Some(&rw[ri]);
            }
        }
        let watts = match best.map(awk::num) {
            Some(w) if w >= 0.0 => awk::print((w * 1_000_000.0).trunc()),
            _ => "0".into(),
        };
        let row = format!(
            "{}\t{}\t{}\t{}\t{full}\t{watts}",
            awk::print(ts),
            letter(st),
            awk::print((pct + 0.5).trunc()),
            awk::print((pct * awk::num(full) / 100.0).trunc())
        );
        rows.push(row.into_bytes());
    }
    rows
}

/// A day file's rows and the imported ones, merged: the rows already there
/// win, as they were measured here at full precision, and an import must
/// never coarsen history it did not make. Rows of six columns, the first
/// of a time kept, in time order.
pub(crate) fn merge(existing: &[u8], imported: &[Vec<u8>]) -> Vec<u8> {
    let mut seen = std::collections::HashSet::new();
    let mut lines: Vec<Vec<u8>> = Vec::new();
    for line in awk::records(existing)
        .into_iter()
        .chain(imported.iter().map(Vec::as_slice))
    {
        let cols: Vec<&[u8]> = line.split(|&c| c == b'\t').collect();
        if cols.len() == 6 && seen.insert(cols[0].to_vec()) {
            lines.push(line.to_vec());
        }
    }
    awk::sort_n(&mut lines);
    let mut text = Vec::new();
    for line in lines {
        text.extend_from_slice(&line);
        text.push(b'\n');
    }
    text
}

fn count_lines(path: &std::path::Path) -> i64 {
    if !supply::readable(path) {
        return 0;
    }
    fs::read(path).map_or(0, |t| t.iter().filter(|&&c| c == b'\n').count() as i64)
}

fn import(ctx: &Ctx, args: &[String]) -> Done {
    let days = flag_numbers(args, &["--days"])[0]
        .unwrap_or(0)
        .min(DAYS_MAX);
    let span = if days > 0 {
        days.saturating_mul(86400)
    } else {
        0
    };
    if fsutil::which("busctl").is_none() {
        return die("busctl is required to read UPower's history");
    }
    let Some(pack) = ctx.pack() else {
        return die("no battery found");
    };
    if pack.count() != 1 {
        return die("UPower keeps a history for each battery, not for two together");
    }
    let Some((_, full, _)) = pack.energy() else {
        return die("could not read the battery");
    };
    if full <= 0 {
        return die("the battery reports no capacity");
    }
    // UPower keeps a history for each battery, and none for its display
    // device.
    let name = pack.dirs[0]
        .file_name()
        .map(|n| n.to_string_lossy().into_owned())
        .unwrap_or_default();
    let (charge, rate) = if name.is_empty() {
        (Vec::new(), Vec::new())
    } else {
        (
            crate::upower::history(&name, "charge", span),
            crate::upower::history(&name, "rate", span),
        )
    };
    if charge.is_empty() {
        return die("UPower returned no history — is upower running?");
    }
    let rows = import_rows(&charge, &rate, &full.to_string());
    if rows.is_empty() {
        return die("nothing to import");
    }
    let days_dir = &ctx.paths.days_dir;
    if fs::create_dir_all(days_dir).is_err() {
        return die(format!("could not create {}", days_dir.display()));
    }
    // By local day, each merged in one pass.
    let mut by_day: std::collections::BTreeMap<String, Vec<Vec<u8>>> =
        std::collections::BTreeMap::new();
    for row in rows {
        let ts = awk::num(row.split(|&c| c == b'\t').next().unwrap_or(b""));
        by_day.entry(clock::date(ts as i64)).or_default().push(row);
    }
    let Ok(_lock) = fsutil::lock(&ctx.paths.state_dir.join(".lock"), Duration::from_secs(10))
    else {
        return die("could not lock the history");
    };
    let mut count = 0;
    for (day, imported) in by_day {
        let file = ctx.paths.day_file(&day);
        let before = count_lines(&file);
        let existing = fs::read(&file).unwrap_or_default();
        let _ = fsutil::write_atomic(&file, &merge(&existing, &imported), 0o666, false);
        count += count_lines(&file) - before;
    }
    out(&format!("Imported {count} samples from UPower.\n"));
    history::prune(&ctx.paths, &ctx.config, ctx.now);
    Ok(0)
}

// ----------------------------------------------------------------- settings

fn config_cmd(ctx: &Ctx, args: &[String]) -> Done {
    if let Some(given) = args.first() {
        let key = given.to_ascii_uppercase();
        let Some(default) = config::default(&key) else {
            return die(format!("unknown setting: {given}"));
        };
        out(&format!("{}\n", ctx.config.get(&key, default)));
        return Ok(0);
    }
    let mut text = String::new();
    for (key, default, help) in SETTINGS {
        text += &format!(
            "{} {}  {help}\n",
            pad(key, 16, false),
            pad(&ctx.config.get(key, default), 8, false)
        );
    }
    out(&text);
    Ok(0)
}

fn set(ctx: &Ctx, args: &[String]) -> Done {
    let given = args.first().map_or("", String::as_str);
    if given.is_empty() {
        return usage("set <key> <value>");
    }
    let key = given.to_ascii_uppercase();
    if config::default(&key).is_none() {
        return die(format!("unknown setting: {given}"));
    }
    if args.len() < 2 {
        return usage(&format!("set {key} <value>"));
    }
    let value = &args[1];
    if !awk::digits(value) {
        return die(format!("{key} takes a whole number of seconds or days"));
    }
    let paths = &ctx.paths;
    if config::set(&paths.config_dir, &paths.config, &key, value).is_err() {
        return die(format!("could not write {}", paths.config.display()));
    }
    out(&format!("{key}={value}\n"));
    Ok(0)
}

fn forget(ctx: &Ctx, args: &[String]) -> Done {
    let what = args.first().map_or("", String::as_str);
    let paths = &ctx.paths;
    if what.is_empty() {
        return usage("forget <YYYY-MM-DD|empty|all>");
    }
    if what == "all" {
        if let Ok(read) = fs::read_dir(&paths.days_dir) {
            for entry in read.flatten() {
                let name = entry.file_name();
                let name = name.to_string_lossy();
                if !name.starts_with('.') && name.ends_with(".tsv") {
                    let _ = fs::remove_file(entry.path());
                }
            }
        }
        for file in [&paths.deaths, &paths.empty, &paths.start] {
            let _ = fs::remove_file(file);
        }
        out("Deleted all recorded history.\n");
        return Ok(0);
    }
    // Where this battery runs out: the runs it was learned from go, and the
    // gauge's zero is empty again. Another battery's stay with it.
    if what == "empty" {
        if ctx.pack().is_none() {
            return die("no battery found");
        }
        let cannot = || format!("could not write {}", paths.deaths.display());
        if fs::create_dir_all(&paths.state_dir).is_err() {
            return die(cannot());
        }
        let Ok(_lock) = fsutil::lock(
            &paths.state_dir.join(".empty-lock"),
            Duration::from_secs(10),
        ) else {
            return die(cannot());
        };
        return match learned::forget(ctx) {
            Ok(true) => {
                out("Forgot where this battery runs out.\n");
                Ok(0)
            }
            Ok(false) => {
                out("Nothing was learned of where this battery runs out.\n");
                Ok(0)
            }
            Err(_) => die(cannot()),
        };
    }
    if !history::is_date(what) {
        return die(format!("not a date: {what}"));
    }
    let _ = fs::remove_file(paths.day_file(what));
    out(&format!("Deleted {what}.\n"));
    Ok(0)
}

// --------------------------------------------------------------- shell glue

/// Runs <program> as a step of a command: its output away, its errors
/// shown. Whether it succeeded.
fn run_quiet(program: &str, args: &[&str]) -> bool {
    Command::new(program)
        .args(args)
        .stdout(Stdio::null())
        .status()
        .is_ok_and(|s| s.success())
}

/// Its page in Settings, today or (--week) the last seven days.
fn open(args: &[String]) -> Done {
    let range = if args.first().is_some_and(|a| a == "--week") {
        "week"
    } else {
        "today"
    };
    if fsutil::which("nova-shell").is_none() {
        return die("nova-shell not found");
    }
    let page = format!("{{\"page\":\"battery\",\"range\":\"{range}\"}}");
    if !run_quiet("nova-shell", &["shell", "summon", "nova.settings", &page]) {
        return die("could not open Settings");
    }
    Ok(0)
}

/// Whether the plugin is on the bar: in the layout of ~/.config/nova/
/// shell.json, which `nova bar` keeps, or of the default one before there
/// is a file, and not switched off (an entry marked "off" keeps its place,
/// and is not shown). An entry is { id, ...settings } or the bare id.
fn in_bar_layout() -> bool {
    let set = |name: &str| std::env::var_os(name).filter(|v| !v.is_empty());
    let mut config = match set("XDG_CONFIG_HOME") {
        Some(dir) => std::path::PathBuf::from(dir),
        None => {
            let mut home = std::env::var_os("HOME").unwrap_or_default();
            home.push("/.config");
            std::path::PathBuf::from(home)
        }
    }
    .join("nova/shell.json");
    if !fs::metadata(&config).is_ok_and(|m| m.len() > 0) {
        let nova = set("NOVA_PATH").map_or_else(
            || std::path::PathBuf::from("/usr/share/nova"),
            std::path::PathBuf::from,
        );
        config = nova.join("default/shell.json");
    }
    let Ok(text) = fs::read(&config) else {
        return false;
    };
    let (values, whole) = json::parse_all(&text);
    if !whole {
        return false;
    }
    let in_layout = |v: &Value| -> bool {
        let Some(Value::Obj(_)) = v.get("bar").and_then(|bar| bar.get("layout")) else {
            return false;
        };
        let layout = v
            .get("bar")
            .and_then(|bar| bar.get("layout"))
            .unwrap_or(&Value::Null);
        ["left", "center", "right"]
            .iter()
            .any(|side| match layout.get(side) {
                Some(Value::Arr(entries)) => entries.iter().any(|entry| match entry {
                    Value::Obj(_) => {
                        entry.get("id") == Some(&Value::Str(PLUGIN_ID.into()))
                            && entry.get("off") != Some(&Value::Bool(true))
                    }
                    other => *other == Value::Str(PLUGIN_ID.into()),
                }),
                _ => false,
            })
    };
    values.last().is_some_and(in_layout)
}

fn bar_set(key: &str, state: &str, said: &str) -> Done {
    let value = if state == "on" { "true" } else { "false" };
    if !run_quiet("nova", &["bar", "set", PLUGIN_ID, key, value, "--json"]) {
        return die("could not update the bar entry — is the plugin enabled?");
    }
    out(&format!("{said} {state}.\n"));
    Ok(0)
}

fn indicator(args: &[String]) -> Done {
    let state = args.first().map_or("status", String::as_str);
    if fsutil::which("nova").is_none() {
        return die("the nova CLI is required");
    }
    match state {
        "on" | "off" => bar_set("indicator", state, "Bar indicator"),
        "status" => {
            out(if in_bar_layout() {
                "The plugin is in the bar layout.\n"
            } else {
                "The plugin is not in the bar layout.\n"
            });
            Ok(0)
        }
        _ => usage("indicator on|off"),
    }
}

/// The battery's own reading of the draw beside the bar entry's readout,
/// every two seconds while on battery: a measuring tool, so off unless
/// asked for.
fn live(args: &[String]) -> Done {
    let state = args.first().map_or("", String::as_str);
    if fsutil::which("nova").is_none() {
        return die("the nova CLI is required");
    }
    match state {
        "on" | "off" => bar_set("live", state, "Live draw"),
        _ => usage("live on|off"),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn imports_upowers_history_with_the_nearest_draw() {
        let charge: Vec<Vec<u8>> = vec![
            b"1000 50 2".to_vec(),
            b"1060 49.6 2".to_vec(),
            b"1100 0 0".to_vec(),
            b"2000 49 2".to_vec(),
        ];
        let rate: Vec<Vec<u8>> = vec![b"990 12.5 2".to_vec(), b"1050 13 2".to_vec()];
        let rows = import_rows(&charge, &rate, "80000000");
        let rows: Vec<String> = rows
            .iter()
            .map(|r| String::from_utf8_lossy(r).into_owned())
            .collect();
        assert_eq!(
            rows,
            vec![
                "1000\tD\t50\t40000000\t80000000\t12500000",
                "1060\tD\t50\t39680000\t80000000\t13000000",
                "2000\tD\t49\t39200000\t80000000\t0",
            ]
        );
        // With no draw recorded at all, the charge still comes in, with none.
        let rows = import_rows(&charge, &[], "80000000");
        assert_eq!(rows.len(), 3);
        assert!(rows.iter().all(|r| r.ends_with(b"\t0")));
    }

    #[test]
    fn an_import_never_coarsens_what_was_measured() {
        let existing = b"1060\tD\t50\t39700123\t80000000\t13100000\n1000\tD\t50\t1\t2";
        let imported = vec![
            b"1060\tD\t50\t39680000\t80000000\t13000000".to_vec(),
            b"900\tC\t49\t1\t2\t3".to_vec(),
        ];
        let merged = String::from_utf8(merge(existing, &imported)).unwrap();
        assert_eq!(
            merged,
            "900\tC\t49\t1\t2\t3\n1060\tD\t50\t39700123\t80000000\t13100000\n"
        );
    }

    #[test]
    fn pads_by_bytes_as_bashs_printf() {
        assert_eq!(pad("Mär", 5, false), "Mär ");
        assert_eq!(pad("7", 3, true), "  7");
        assert_eq!(
            full_charge("80000000", "20000000", "3600", "0.9800", "0"),
            "3h 55m"
        );
        assert_eq!(full_charge("80000000", "0", "3600", "0.9800", "0"), "-");
    }

    #[test]
    fn flags_take_the_word_after_them() {
        let args: Vec<String> = ["--days", "--sessions", "5", "--sessions", "007"]
            .iter()
            .map(|s| s.to_string())
            .collect();
        assert_eq!(
            flag_numbers(&args, &["--days", "--sessions"]),
            vec![None, Some(7)]
        );
    }

    #[test]
    fn json_says_ten_years_at_most() {
        let args = |words: &[&str]| words.iter().map(|w| w.to_string()).collect::<Vec<_>>();
        assert_eq!(json_span(&[]), (14, 12));
        assert_eq!(
            json_span(&args(&["--days", "7", "--sessions", "3"])),
            (7, 3)
        );
        assert_eq!(json_span(&args(&["--days", "3000000"])), (DAYS_MAX, 12));
        assert_eq!(
            json_span(&args(&["--days", "99999999999999999999999"])),
            (DAYS_MAX, 12)
        );
    }
}

/// The four ways the machine can surprise the record: no battery, another
/// battery put in, the clock set, and a file cut or garbled.
#[cfg(test)]
mod surprises {
    use std::path::Path;

    use super::*;
    use crate::testing::{paths, Scratch};

    const P1: &str = "Maker Pack_1 2895 90090000";

    /// A battery BAT0 in <root>'s power_supply: 35.59 of 74.48 Wh, drawing
    /// 19 W, of serial <serial>.
    fn battery(root: &Path, status: &str, serial: &str) {
        let dir = root.join("power_supply/BAT0");
        fs::create_dir_all(&dir).unwrap();
        for (name, value) in [
            ("type", "Battery"),
            ("present", "1"),
            ("status", status),
            ("energy_now", "35590000"),
            ("energy_full", "74480000"),
            ("energy_full_design", "90090000"),
            ("power_now", "18981000"),
            ("capacity", "47"),
            ("manufacturer", "Maker"),
            ("model_name", "Pack 1"),
            ("serial_number", serial),
        ] {
            fs::write(dir.join(name), format!("{value}\n")).unwrap();
        }
    }

    fn today(ctx: &Ctx) -> String {
        String::from_utf8(fs::read(ctx.paths.day_file(&clock::date(ctx.now))).unwrap_or_default())
            .unwrap()
    }

    fn args(words: &[&str]) -> Vec<String> {
        words.iter().map(|w| w.to_string()).collect()
    }

    #[test]
    fn words_a_command_does_not_take_are_status_2_a_failure_1() {
        let s = Scratch::new();
        let ctx = Ctx::new(paths(s.path()));
        assert_eq!(set(&ctx, &[]), Ok(2));
        assert_eq!(set(&ctx, &args(&["gap_seconds"])), Ok(2));
        assert_eq!(forget(&ctx, &[]), Ok(2));
        assert_eq!(
            set(&ctx, &args(&["nope", "1"])),
            Err("unknown setting: nope".to_string())
        );
        assert_eq!(
            set(&ctx, &args(&["gap_seconds", "soon"])),
            Err("GAP_SECONDS takes a whole number of seconds or days".to_string())
        );
    }

    #[test]
    fn no_battery_records_nothing_and_says_so() {
        let s = Scratch::new();
        let ctx = Ctx::new(paths(s.path()));
        assert_eq!(sample(&ctx, &args(&["--force"])), Ok(0));
        assert!(!ctx.paths.days_dir.exists(), "nothing written");
        assert_eq!(time_text(&ctx), "");
        assert_eq!(empty_text(&ctx), "");
        let v = json_value(&ctx, 14, 12).unwrap();
        assert_eq!(v.get("present"), Some(&Value::Bool(false)));
        assert_eq!(v.get("sessions"), Some(&Value::Arr(Vec::new())));
        assert_eq!(
            v.get("hours"),
            Some(&Value::Arr(Vec::new())),
            "no file for today: no hours"
        );
        assert_eq!(health(&ctx), Err("no battery found".to_string()));
        assert_eq!(
            forget(&ctx, &args(&["empty"])),
            Err("no battery found".to_string())
        );
        assert!(import(&ctx, &[]).is_err());
    }

    #[test]
    fn a_battery_put_in_keeps_nothing_learned_of_the_one_before() {
        let s = Scratch::new();
        battery(s.path(), "Discharging", "2895");
        let p = paths(s.path());
        fs::create_dir_all(&p.state_dir).unwrap();
        fs::write(
            &p.empty,
            format!("battery\t{P1}\nfull\t74480000\nempty\t11.18\nruns\t3\nhibernate\t13.5\n"),
        )
        .unwrap();
        assert_eq!(empty_text(&Ctx::new(paths(s.path()))), "11.18\n");
        // Another one in its place: its own gauge, from 0.
        battery(s.path(), "Discharging", "77");
        let ctx = Ctx::new(paths(s.path()));
        assert_eq!(empty_text(&ctx), "");
        assert_eq!(ctx.shown_percent("47.78"), "48");
        // And the record goes on with it.
        assert_eq!(sample(&ctx, &args(&["--force"])), Ok(0));
        assert_eq!(
            today(&ctx),
            format!("{}\tD\t47\t35590000\t74480000\t18981000\n", ctx.now)
        );
    }

    #[test]
    fn a_clock_set_back_holds_no_sample_back() {
        let s = Scratch::new();
        battery(s.path(), "Discharging", "2895");
        let ctx = Ctx::new(paths(s.path()));
        // A sample seconds after another is the same reading: not kept.
        assert_eq!(sample(&ctx, &[]), Ok(0));
        assert_eq!(sample(&ctx, &[]), Ok(0));
        assert_eq!(today(&ctx).lines().count(), 1);
        // One "after" a row from a minute ahead, written before the clock
        // was set back, is kept: the Bash held every sample back until the
        // clock had caught up.
        let ahead = format!("{}\tD\t47\t35590000\t74480000\t18981000\n", ctx.now + 60);
        fs::write(ctx.paths.day_file(&clock::date(ctx.now)), &ahead).unwrap();
        assert_eq!(sample(&ctx, &[]), Ok(0));
        assert_eq!(today(&ctx).lines().count(), 2);
        // A change of power source is never held back.
        battery(s.path(), "Charging", "2895");
        let ctx = Ctx::new(paths(s.path()));
        assert_eq!(sample(&ctx, &[]), Ok(0));
        assert_eq!(today(&ctx).lines().count(), 3);
    }

    #[test]
    fn a_cut_or_garbled_file_reads_as_what_of_it_is_whole() {
        let s = Scratch::new();
        battery(s.path(), "Discharging", "2895");
        let p = paths(s.path());
        fs::create_dir_all(&p.days_dir).unwrap();
        fs::create_dir_all(&p.config_dir).unwrap();
        let now = clock::now();
        let t = now - 600;
        // Five rows a minute apart, then garbage, and a row a crash cut.
        let mut text = String::new();
        for i in 0..5 {
            text += &format!(
                "{}\tD\t{}\t{}\t74480000\t20000000\n",
                t + i * 60,
                50 - i,
                37_000_000 - i * 333_333
            );
        }
        text += "garbage\n1x\tD\t40\t1\t2\t3\n\t\t\t\t\t\n\u{0}\u{ff}\n";
        text += &format!("{}\tD\t4", t + 290);
        fs::write(p.day_file(&clock::date(now)), &text).unwrap();
        fs::write(&p.config, "SAMPLE_INTERVAL=abc\nGAP_SECONDS=-5\nbogus\n").unwrap();
        fs::write(&p.empty, b"\xff\xfe\x00garbage").unwrap();
        fs::write(&p.deaths, b"1\t2\n\xff\n").unwrap();
        let ctx = Ctx::new(paths(s.path()));
        assert_eq!(
            ctx.gap(),
            300.0,
            "a setting that is no number is its default"
        );
        assert_eq!(empty_text(&ctx), "");
        let v = json_value(&ctx, 14, 12).unwrap();
        assert_eq!(v.get("present"), Some(&Value::Bool(true)));
        // The five whole rows: one run of four minutes, 1.33 Wh.
        let Some(Value::Obj(run)) = v.get("run") else {
            panic!("no run: {}", json::pretty(&v))
        };
        let get = |k: &str| {
            run.iter()
                .find(|(key, _)| key == k)
                .map(|(_, v)| json::compact(v))
        };
        assert_eq!(get("awake").as_deref(), Some("240"));
        assert_eq!(get("wh").as_deref(), Some("1.333332"));
        // The next sample takes the cut row's place: it neither joins it
        // nor leaves it to be read as a row with a figure cut short.
        assert_eq!(sample(&ctx, &args(&["--force"])), Ok(0));
        let row = format!("{}\tD\t47\t35590000\t74480000\t18981000\n", ctx.now);
        let text = today(&ctx);
        assert!(text.ends_with(&format!("\u{0}\u{ff}\n{row}")), "{text}");
    }
}
