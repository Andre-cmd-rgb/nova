//! nova-battery-info: the battery in one line, as the battery notification
//! shows it, or with --shell as the power panel's fields, a name and a
//! value a line.
//!
//! UPower gives the battery's charge, size and state; Nova's own record the
//! time left or to full (nova battery time), and where the battery runs
//! out, which the charge is shown from (nova battery empty); the kernel the
//! power drawn right now and the cycle count; systemd whether a charger is
//! in; nova battery limit, the charge limit. Where the nova-battery on PATH
//! is this program's own, its two answers are worked out here rather than
//! asked of another process.

use std::collections::HashMap;
use std::ffi::OsString;
use std::io::{self, Write};
use std::os::unix::process::ExitStatusExt;
use std::path::PathBuf;
use std::process::{Command, Stdio};

use crate::ctx::Ctx;
use crate::json::{self, Value};
use crate::learned::{awk_escape, read_vars};
use crate::paths::Paths;
use crate::{awk, cli, fsutil, supply};

/// UPower's report: the first line of a name is the one that counts, and
/// the first "time to" of the two.
struct Report {
    fields: HashMap<String, String>,
    time: String,
}

impl Report {
    /// "    time to empty:       3.2 hours", a line a field, read as awk
    /// read it with FS ":[[:blank:]]*".
    fn parse(text: &str) -> Report {
        let mut fields = HashMap::new();
        let mut time = String::new();
        for line in text.split('\n').take(text.matches('\n').count()) {
            let mut parts = line.splitn(2, ':');
            let name = parts
                .next()
                .unwrap_or("")
                .trim_start_matches([' ', '\t'])
                .to_string();
            let value = parts
                .next()
                .map(|rest| rest.trim_start_matches([' ', '\t']))
                .map(|rest| rest.split(':').next().unwrap_or("").to_string())
                .unwrap_or_default();
            if fields.contains_key(&name) {
                continue;
            }
            if time.is_empty() && (name == "time to full" || name == "time to empty") {
                time = name.clone();
            }
            fields.insert(name, value);
        }
        Report { fields, time }
    }

    /// A word of a field: word("time to empty", 2) is "hours".
    fn word(&self, name: &str, n: usize) -> String {
        self.fields
            .get(name)
            .and_then(|v| {
                v.split([' ', '\t', '\n'])
                    .filter(|w| !w.is_empty())
                    .nth(n - 1)
            })
            .unwrap_or("")
            .to_string()
    }
}

/// A number of minutes to the nearest one, as "3h 12m" or "45m", and under
/// one as "<1m". <minutes> as awk holds it: a number, or text that may be
/// one.
fn clock(minutes: f64, below_one: bool) -> String {
    if below_one {
        return "<1m".into();
    }
    let minutes = (minutes + 0.5).trunc();
    if minutes < 60.0 {
        return format!("{}m", awk::print(minutes));
    }
    let rest = minutes % 60.0;
    let rest = if rest != 0.0 {
        format!(" {}m", awk::print(rest))
    } else {
        String::new()
    };
    format!("{}h{rest}", awk::print((minutes / 60.0).trunc()))
}

fn clock_of(minutes: f64) -> String {
    clock(minutes, minutes < 1.0)
}

/// UPower writes a time in seconds under a minute, minutes under an hour,
/// hours under 60 hours and days after that. It is shown to the nearest
/// minute, "3.2 hours" as "3h 12m", and under a minute as "<1m".
fn duration(amount: &str, unit: &str) -> String {
    if unit.starts_with("second") {
        "<1m".into()
    } else if unit.starts_with("minute") {
        let below_one = match awk::strnum(amount) {
            Some(v) => v < 1.0,
            None => amount < "1",
        };
        clock(awk::num(amount), below_one)
    } else if unit.starts_with("hour") {
        clock_of(awk::num(amount) * 60.0)
    } else if unit.starts_with("day") {
        clock_of(awk::num(amount) * 1440.0)
    } else {
        String::new()
    }
}

/// What a program printed, as `$( )` keeps it, and whether it succeeded.
fn ask(program: &str, args: &[&str]) -> Option<(bool, String)> {
    let (ok, out) = fsutil::output(program, args)?;
    Some((
        ok,
        String::from_utf8_lossy(&fsutil::chomp(out)).into_owned(),
    ))
}

/// Whether the nova-battery on PATH is this program's own, beside it.
fn own_nova_battery() -> bool {
    let (Some(found), Ok(me)) = (fsutil::which("nova-battery"), std::env::current_exe()) else {
        return false;
    };
    let Some(mine) = me.parent().map(|dir| dir.join("nova-battery")) else {
        return false;
    };
    match (std::fs::canonicalize(found), std::fs::canonicalize(mine)) {
        (Ok(a), Ok(b)) => a == b,
        _ => false,
    }
}

/// `nova battery time` and `nova battery empty`, as they print: here where
/// the program is this one's own, else asked of it. None where it fails.
/// <limit> is what `nova battery limit --json` printed, read once for both.
fn nova_battery(limit: &[u8]) -> (Option<String>, Option<String>) {
    if own_nova_battery() {
        let Some(paths) = Paths::from_env() else {
            return (None, None);
        };
        let ctx = Ctx::new(paths);
        ctx.limit_from(limit);
        let text = |s: String| String::from_utf8_lossy(&fsutil::chomp(s.into_bytes())).into_owned();
        return (
            Some(text(cli::time_text(&ctx))),
            Some(text(cli::empty_text(&ctx))),
        );
    }
    let run = |what: &str| ask("nova-battery", &[what]).and_then(|(ok, out)| ok.then_some(out));
    (run("time"), run("empty"))
}

/// The charge limit as nova battery limit reads it from the kernel, from
/// <out>, what it printed (None where it could not run): on, its stop and
/// its start, as `jq -r '"\(.on) \(.limit // "") \(.start // "")"'` wrote
/// them, the first line.
fn charge_limit(out: Option<&[u8]>) -> (String, String, String) {
    let none = (String::new(), String::new(), String::new());
    let Some(out) = out else {
        return none;
    };
    let (values, _) = json::parse_all(out);
    let Some(first) = values.first() else {
        return none;
    };
    if !matches!(first, Value::Obj(_) | Value::Null) {
        return none;
    }
    let field = |key: &str| {
        first
            .get(key)
            .map_or_else(|| "null".to_string(), Value::interpolated)
    };
    let alternative = |key: &str| match first.get(key) {
        None | Some(Value::Null) | Some(Value::Bool(false)) => String::new(),
        Some(v) => v.interpolated(),
    };
    let line = format!(
        "{} {} {}",
        field("on"),
        alternative("limit"),
        alternative("start")
    );
    let line = line.split('\n').next().unwrap_or("").as_bytes().to_vec();
    let v = read_vars(&line, 3, b" \t\n");
    let s = |i: usize| String::from_utf8_lossy(&v[i]).into_owned();
    (s(0), s(1), s(2))
}

pub fn main(args: Vec<OsString>) -> i32 {
    let fields = match args.first().and_then(|a| a.to_str()) {
        None | Some("") => false,
        Some("--shell") => true,
        _ => {
            eprintln!("Usage: nova-battery-info [--shell]");
            return 2;
        }
    };
    if args.first().is_some_and(|a| a.to_str().is_none()) {
        eprintln!("Usage: nova-battery-info [--shell]");
        return 2;
    }
    let status = run(fields);
    let _ = io::stdout().flush();
    status
}

fn run(fields: bool) -> i32 {
    // The computer's own batteries, whatever its firmware calls them (BAT0,
    // BATT, an LG gram's CMB0), and UPower's device for them: for one,
    // battery_ and the folder's name, with - : and . made _; for two, its
    // display device, the batteries as one, as the bar shows them.
    let supplies = std::env::var_os("NOVA_POWER_SUPPLY")
        .filter(|v| !v.is_empty())
        .map_or_else(|| PathBuf::from("/sys/class/power_supply"), PathBuf::from);
    let batteries = supply::hw_batteries(&supplies);
    if batteries.is_empty() {
        return 0;
    }
    let want = if batteries.len() == 1 {
        let name = batteries[0]
            .file_name()
            .map(|n| n.to_string_lossy().into_owned())
            .unwrap_or_default();
        format!("/battery_{}", name.replace(['-', ':', '.'], "_"))
    } else {
        "/DisplayDevice".to_string()
    };
    let devices = ask("upower", &["-e"])
        .map(|(_, out)| out)
        .unwrap_or_default();
    let Some(device) = devices
        .split('\n')
        .find(|line| line.ends_with(&want))
        .map(str::to_string)
    else {
        return 0;
    };
    // In no language but UPower's own: where numbers are written 3,2,
    // "3,2 hours" would be read as three.
    let report = match Command::new("upower")
        .args(["-i", &device])
        .env("LC_ALL", "C")
        .stderr(Stdio::inherit())
        .output()
    {
        Ok(out) if out.status.success() => out.stdout,
        Ok(out) => {
            return out
                .status
                .code()
                .unwrap_or_else(|| 128 + out.status.signal().unwrap_or(0))
        }
        Err(_) => return 127,
    };
    let mut report = String::from_utf8_lossy(&fsutil::chomp(report)).into_owned();
    report.push('\n');

    // Only a percentage counts as a limit, with the start below which the
    // battery charges again where it has one. Asked once, for this and for
    // the record's time and empty point below.
    let limit_said = fsutil::output("nova-battery-limit", &["--json"]).map(|(_, out)| out);
    let (on, mut limit_end, mut limit_start) = charge_limit(limit_said.as_deref());
    if !(on == "true" && awk::digits(&limit_end)) {
        limit_start.clear();
        limit_end.clear();
    }
    // Each battery's own count, "586 and 120" for two.
    let cycles: Vec<String> = batteries
        .iter()
        .filter_map(|b| supply::cycle_count(b))
        .collect();
    let cycles = cycles.join(" and ");

    // The time is Nova's estimate, the one Settings → Battery shows: the
    // record of the battery's measured draw, weighed to the last minutes.
    // UPower's divides the charge by this second's draw; it stands in only
    // where Nova's cannot be had (no nova-battery). An answer of nothing is
    // Nova's too: no honest time to give.
    let (time, empty) = nova_battery(limit_said.as_deref().unwrap_or_default());
    let estimated = time.is_some();
    let (mut kind, mut seconds) = (String::new(), String::new());
    if let Some(time) = time {
        let line = time.split('\n').next().unwrap_or("").as_bytes().to_vec();
        let v = read_vars(&line, 2, b" \t\n");
        let (k, s) = (
            String::from_utf8_lossy(&v[0]).into_owned(),
            String::from_utf8_lossy(&v[1]).into_owned(),
        );
        if (k == "left" || k == "full") && awk::digits(&s) {
            (kind, seconds) = (k, s);
        }
    }
    // Where this battery runs out, in percent of the gauge: the charge shown
    // runs from there (0 %) to full, a charge limit read as itself, as on
    // the bar. Nothing where none is learned.
    let empty = empty.filter(|e| awk::decimal(e)).unwrap_or_default();

    // Whether a charger is in: systemd's answer, logind's.
    let plugged = Command::new("systemd-ac-power")
        .stderr(Stdio::null())
        .status()
        .is_ok_and(|s| s.success());

    // The power drawn now, the kernel's, of every battery added up: of two,
    // the one the firmware is emptying draws, and the other reads 0. A
    // battery with no reading leaves UPower's figure, for them all.
    let microwatts = batteries
        .iter()
        .try_fold(0i64, |sum, b| Some(sum.wrapping_add(supply::drawn(b)?)));

    let line = render(
        &Report::parse(&report),
        &Given {
            fields,
            plugged,
            limit_start: String::from_utf8_lossy(&awk_escape(limit_start.as_bytes())).into_owned(),
            limit_end: String::from_utf8_lossy(&awk_escape(limit_end.as_bytes())).into_owned(),
            cycles: String::from_utf8_lossy(&awk_escape(cycles.as_bytes())).into_owned(),
            microwatts: microwatts.map(|m| m.to_string()),
            empty,
            estimated,
            kind,
            seconds,
        },
    );
    match line {
        Some(text) => {
            let _ = io::stdout().lock().write_all(text.as_bytes());
            0
        }
        // awk stopped, dividing by zero: a charge scale with no length.
        None => {
            eprintln!("nova-battery-info: division by zero attempted");
            2
        }
    }
}

/// What the report is read with.
struct Given {
    fields: bool,
    plugged: bool,
    limit_start: String,
    limit_end: String,
    cycles: String,
    microwatts: Option<String>,
    empty: String,
    estimated: bool,
    kind: String,
    seconds: String,
}

/// The line, or the fields; None where the charge scale has no length.
fn render(report: &Report, g: &Given) -> Option<String> {
    // The charge by the gauge, as UPower gives it, for the charge limit and
    // the rest, which go by the gauge; shown on the scale from where the
    // battery runs out, rounded as the bar rounds it, with the limit fixed
    // on it: a battery held at 80% reads 80%, as "Holding at 80%" says.
    let gauge = report.word("percentage", 1);
    let mut percent: Option<f64> = (!gauge.is_empty()).then(|| awk::num(&gauge).trunc());
    let size = report.word("energy-full", 1);
    let size = if size.is_empty() {
        size
    } else {
        awk::f(awk::num(&size), 0)
    };
    let state = report.word("state", 1);

    // The time of the record, for the way the battery goes as UPower has
    // it: none for a moment, as the charger goes in or out and the two
    // disagree.
    let left = if g.estimated {
        let seconds = awk::num(&g.seconds) / 60.0;
        if (g.kind == "left" && state == "discharging") || (g.kind == "full" && state == "charging")
        {
            clock_of(seconds)
        } else {
            String::new()
        }
    } else if report.time.is_empty() {
        String::new()
    } else {
        duration(&report.word(&report.time, 1), &report.word(&report.time, 2))
    };

    let mut rate = match &g.microwatts {
        Some(uw) => awk::num(uw) / 1e6,
        None => awk::num(report.word("energy-rate", 1)),
    };
    // A rate from UPower may be below zero too.
    if rate < 0.0 {
        rate = -rate;
    }
    let watts = awk::f(rate, 1);
    let watts = watts.strip_suffix(".0").unwrap_or(&watts).to_string();

    // Plugged in and kept from charging by the limit: UPower says
    // pending-charge, or fully-charged short of full, or charging while
    // nothing flows, once the limit is reached.
    let pct_num = percent.unwrap_or(0.0);
    let end = awk::num(&g.limit_end);
    let holding = g.plugged
        && !g.limit_end.is_empty()
        && (state == "pending-charge"
            || (state == "fully-charged" && pct_num < 99.0)
            || (state == "charging" && rate <= 0.2 && end < 99.0 && pct_num >= end));
    let limit = if !g.limit_start.is_empty() && g.limit_start != g.limit_end {
        format!("{}-{}", g.limit_start, g.limit_end)
    } else {
        g.limit_end.clone()
    };

    // Plugged in, its charge done and no limit on, a battery at 95% or more
    // is resting full: the charger tops it up only once it falls a few
    // percent. It reads 100%, as on the bar.
    if let Some(p) = percent {
        if g.plugged && g.limit_end.is_empty() && state == "fully-charged" && p >= 95.0 {
            percent = Some(100.0);
        } else {
            let mut shown = awk::num(&gauge);
            let empty = awk::num(&g.empty);
            if empty > 0.0 {
                let top = if end > empty && end < 100.0 {
                    end
                } else {
                    100.0
                };
                if shown < top {
                    if top - empty == 0.0 {
                        return None;
                    }
                    shown = (shown - empty) / (top - empty) * top;
                }
            }
            percent = Some(if shown < 0.0 {
                0.0
            } else {
                (shown + 0.5).trunc()
            });
        }
    }
    let percent = percent.map(awk::print).unwrap_or_default();

    if g.fields {
        let mut text = format!(
            "percentage\t{percent}%\nstate\t{}\nrate\t{watts}W\nsize\t{size}Wh\ntime\t{left}\n",
            if holding { "holding" } else { state.as_str() }
        );
        if !g.cycles.is_empty() {
            text += &format!("cycles\t{}\n", g.cycles);
        }
        if !g.limit_end.is_empty() {
            text += &format!("threshold\t{limit}%\n");
        }
        return Some(text);
    }
    let detail = if holding {
        format!("Holding at {limit}%")
    } else if state == "fully-charged" {
        "Fully charged".to_string()
    } else if left.is_empty() {
        let mut chars = state.chars();
        chars
            .next()
            .map_or_else(String::new, |c| c.to_uppercase().chain(chars).collect())
    } else if state == "charging" {
        format!("{left} to full")
    } else {
        format!("{left} left")
    };
    Some(format!(
        "Battery {percent}%  ·  {detail}  ·  {watts}W / {size}Wh\n"
    ))
}

#[cfg(test)]
mod tests {
    use super::*;

    fn given() -> Given {
        Given {
            fields: true,
            plugged: false,
            limit_start: String::new(),
            limit_end: String::new(),
            cycles: String::new(),
            microwatts: None,
            empty: String::new(),
            estimated: false,
            kind: String::new(),
            seconds: String::new(),
        }
    }

    const REPORT: &str = "  native-path:          BAT0\n    state:               charging\n    energy-full:         52.9 Wh\n    energy-rate:         20 W\n    percentage:          42%\n    updated:             Thu 03 Dec 2026 10:20:30 AM CET (5 seconds ago)\n    time to full:        1.2 hours\n    state:               discharging\n";

    #[test]
    fn reads_upowers_report() {
        let r = Report::parse(REPORT);
        assert_eq!(
            r.word("state", 1),
            "charging",
            "the first line of a name counts"
        );
        assert_eq!(r.word("updated", 5), "10");
        assert_eq!(r.time, "time to full");
        let out = render(&r, &given()).unwrap();
        assert_eq!(
            out,
            "percentage\t42%\nstate\tcharging\nrate\t20W\nsize\t53Wh\ntime\t1h 12m\n"
        );
        let out = render(
            &r,
            &Given {
                fields: false,
                ..given()
            },
        )
        .unwrap();
        assert_eq!(out, "Battery 42%  ·  1h 12m to full  ·  20W / 53Wh\n");
    }

    #[test]
    fn every_unit_upower_writes() {
        assert_eq!(duration("45", "seconds"), "<1m");
        assert_eq!(duration("1.5", "minutes"), "2m");
        assert_eq!(duration("59.9", "minutes"), "1h");
        assert_eq!(duration("1.2", "hours"), "1h 12m");
        assert_eq!(duration("2.6", "days"), "62h 24m");
        assert_eq!(duration("3", "fortnights"), "");
    }

    #[test]
    fn a_scale_with_no_length_says_nothing() {
        let r = Report::parse(REPORT);
        assert!(render(
            &r,
            &Given {
                empty: "100".into(),
                ..given()
            }
        )
        .is_none());
        let shown = render(
            &r,
            &Given {
                empty: "11.18".into(),
                ..given()
            },
        )
        .unwrap();
        assert!(shown.starts_with("percentage\t35%\n"));
    }
}
