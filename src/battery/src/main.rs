//! nova battery: what the battery is doing, how long a charge lasts, and
//! what used it.
//!
//! The shell's battery service runs `sample` as the charge moves; the bar's
//! battery menu, its notification and Settings read the same figures here,
//! so that they never disagree.

mod apps;
mod battery;
mod clock;
mod figures;
mod record;
mod screen;

use std::env;
use std::io::{self, Write};
use std::path::PathBuf;
use std::process::ExitCode;

use battery::{Battery, State};
use figures::{Hour, Now, Spell};
use record::{Record, Row};

const USAGE: &str = "\
Usage: nova battery [info [--shell] | json | sample [--keep] | forget]

  nova battery          the charge, the time left and how long a charge lasts
  nova battery info     the same in one line; --shell: a field a line
  nova battery json     all Settings shows: today, the last week, what used it
  nova battery sample   note a reading now, as the shell does by itself;
                        --keep writes it to the disk at once
  nova battery forget   delete the record
";

/// An environment variable's folder, or <otherwise>. The tests set these.
fn folder(name: &str, otherwise: &str) -> PathBuf {
    env::var_os(name)
        .filter(|value| !value.is_empty())
        .map_or_else(|| otherwise.into(), PathBuf::from)
}

fn record() -> Record {
    let home = folder("HOME", "/").join(".local/state");
    let state = folder("XDG_STATE_HOME", &home.to_string_lossy());
    // Without a session there is no folder in memory, and nothing is noted.
    let run = folder("XDG_RUNTIME_DIR", "/nonexistent");
    Record {
        folder: state.join("nova/batterylife"),
        live: run.join("nova/batterylife"),
    }
}

fn read() -> Option<Battery> {
    battery::read(&folder("NOVA_POWER_SUPPLY", "/sys/class/power_supply"))
}

/// Whether every screen is off.
fn dark() -> bool {
    screen::dark(&folder("NOVA_DRM_PATH", "/sys/class/drm"))
}

fn main() -> ExitCode {
    let mut args: Vec<String> = env::args().collect();
    let name = args.remove(0);
    if name.ends_with("nova-battery-info") {
        args.insert(0, "info".into());
    }
    let words: Vec<&str> = args.iter().map(String::as_str).collect();
    let text = match words[..] {
        [] => status(),
        ["info"] => info(false),
        ["info", "--shell"] => info(true),
        ["json"] => json(),
        ["sample"] => return said(sample(false)),
        ["sample", "--keep"] => return said(sample(true)),
        ["forget"] => return said(record().forget()),
        ["-h" | "--help"] => USAGE.into(),
        _ => {
            eprint!("{USAGE}");
            return ExitCode::from(2);
        }
    };
    said(io::stdout().write_all(text.as_bytes()))
}

fn said(done: io::Result<()>) -> ExitCode {
    if let Err(why) = done {
        // The shell may be gone, which read this: eprintln! would panic.
        let _ = writeln!(io::stderr(), "nova-battery: {why}");
        return ExitCode::FAILURE;
    }
    ExitCode::SUCCESS
}

fn sample(keep: bool) -> io::Result<()> {
    let Some(battery) = read() else { return Ok(()) };
    let counters = apps::counters(&folder("NOVA_CGROUP", "/sys/fs/cgroup"));
    let (time, awake) = (clock::now(), clock::awake());
    record().note(&battery, dark(), counters, time, awake, keep)
}

/// Right now, the usual draw, and the readings of two weeks they come from.
fn look(battery: &Battery, time: i64) -> (Now, Option<f64>, Vec<Row>) {
    let (rows, _) = record().read(&clock::dates(time, figures::USUAL_DAYS));
    let usual = figures::usual(&rows);
    let now = figures::now(battery, &rows, usual, dark(), time);
    (now, usual, rows)
}

/// "3h 5m", "45m".
fn duration(seconds: i64) -> String {
    let minutes = (seconds + 30) / 60;
    match (minutes / 60, minutes % 60) {
        (0, 0) => "<1m".into(),
        (0, minutes) => format!("{minutes}m"),
        (hours, 0) => format!("{hours}h"),
        (hours, minutes) => format!("{hours}h {minutes}m"),
    }
}

/// "7.8", "12": a decimal only under ten, and never ".0".
fn short(watts: f64) -> String {
    let text = format!("{watts:.*}", usize::from(watts < 9.95));
    text.strip_suffix(".0").map(str::to_string).unwrap_or(text)
}

/// What the battery is doing, in words: "3h 5m left", "Holding at 80%".
fn doing(battery: &Battery, now: &Now) -> String {
    match (battery.state, now.left, now.to_full) {
        _ if battery.held() => match battery.limit {
            Some((_, end)) => format!("Holding at {end}%"),
            None => "Held at its limit".into(),
        },
        (_, Some(left), _) => format!("{} left", duration(left)),
        (_, _, Some(to_full)) => match battery.limit {
            Some((_, end)) => format!("{} to {end}%", duration(to_full)),
            None => format!("{} to full", duration(to_full)),
        },
        (State::Discharging, ..) => "On battery".into(),
        (State::Charging, ..) => "Charging".into(),
        (State::Full, ..) => "Fully charged".into(),
        (State::Waiting, ..) => "Not charging".into(),
    }
}

fn wh(energy: i64) -> String {
    ((energy + 500_000) / 1_000_000).to_string()
}

/// "144 cycles", and of two batteries "586 and 120 cycles".
fn cycles(battery: &Battery) -> String {
    let counts: Vec<String> = battery.cycles.iter().map(i64::to_string).collect();
    counts.join(" and ")
}

fn status() -> String {
    let Some(battery) = read() else {
        return "This computer has no battery.\n".into();
    };
    let time = clock::now();
    let (now, usual, rows) = look(&battery, time);
    let mut text = format!("{}%  {}", battery.percent, doing(&battery, &now));
    if now.watts > 0.05 {
        text += &format!(", {} W", short(now.watts));
    }
    text += "\n";
    if let Some(stretch) = figures::stretch(&rows).filter(|s| s.awake >= 60) {
        text += &format!(
            "On battery    {} since {}%\n",
            duration(stretch.awake),
            stretch.percent
        );
    }
    if let Some(usual) = usual {
        text += &format!(
            "Full charge   lasts {} at {} W, the last two weeks' draw in use\n",
            duration(figures::full_charge(battery.full, usual)),
            short(usual)
        );
    }
    text += &format!("Holds         {} Wh", wh(battery.full));
    if let Some(health) = battery.health() {
        text += &format!(" of {} when new ({health}%)", wh(battery.design));
    }
    if !battery.cycles.is_empty() {
        text += &format!(", {} cycles", cycles(&battery));
    }
    text + "\n"
}

fn info(fields: bool) -> String {
    let Some(battery) = read() else {
        return String::new();
    };
    let (now, ..) = look(&battery, clock::now());
    let (watts, size) = (short(now.watts), wh(battery.full));
    if !fields {
        return format!(
            "Battery {}%  ·  {}  ·  {watts} W  ·  {size} Wh\n",
            battery.percent,
            doing(&battery, &now)
        );
    }
    let time = now.left.or(now.to_full).map(duration).unwrap_or_default();
    let state = if battery.held() {
        "holding"
    } else {
        battery.state.word()
    };
    let mut text = format!(
        "percentage\t{}%\nstate\t{state}\nrate\t{watts} W\nsize\t{size} Wh\ntime\t{time}\n",
        battery.percent
    );
    if !battery.cycles.is_empty() {
        text += &format!("cycles\t{}\n", cycles(&battery));
    }
    text += &match battery.limit {
        Some((start, end)) if start > 0 => format!("threshold\t{start}-{end}%\n"),
        Some((_, end)) => format!("threshold\t{end}%\n"),
        None => String::new(),
    };
    text
}

/// A string as JSON writes it.
fn quoted(text: &str) -> String {
    let mut out = String::from("\"");
    for c in text.chars() {
        match c {
            '"' | '\\' => out.extend(['\\', c]),
            c if c < ' ' => out += &format!("\\u{:04x}", c as u32),
            c => out.push(c),
        }
    }
    out + "\""
}

fn or_null<T: ToString>(value: Option<T>) -> String {
    value.map_or("null".into(), |value| value.to_string())
}

fn list<T>(items: &[T], each: impl Fn(&T) -> String) -> String {
    let items: Vec<String> = items.iter().map(each).collect();
    format!("[{}]", items.join(","))
}

fn spell_json(spell: &Spell) -> String {
    format!(
        "\"awake\":{},\"watts\":{:.1},\"used\":{:.1},\"asleep\":{:.1}",
        spell.awake,
        spell.watts(),
        spell.used(),
        spell.asleep()
    )
}

fn hour_json(hour: &Option<Hour>) -> String {
    or_null(hour.as_ref().map(|hour| {
        format!(
            "{{\"percent\":{},\"plugged\":{},{}}}",
            hour.percent,
            hour.plugged,
            spell_json(&hour.spell)
        )
    }))
}

fn apps_json(apps: &[(String, i64)]) -> String {
    list(apps, |(id, share)| {
        format!("{{\"id\":{},\"share\":{share}}}", quoted(id))
    })
}

fn json() -> String {
    let Some(battery) = read() else {
        return "{\"present\":false}\n".into();
    };
    let time = clock::now();
    let (rows, used) = record().read(&clock::dates(time, figures::USUAL_DAYS));
    let usual = figures::usual(&rows);
    let now = figures::now(&battery, &rows, usual, dark(), time);
    let week = clock::dates(time, 7);
    let days = figures::days(&rows, &week);
    let today = &week[6..];

    let now = format!(
        "{{\"state\":{},\"percent\":{},\"plugged\":{},\"watts\":{:.1},\"left\":{},\"toFull\":{}}}",
        quoted(if battery.held() {
            "holding"
        } else {
            battery.state.word()
        }),
        battery.percent,
        battery.plugged,
        now.watts,
        or_null(now.left),
        or_null(now.to_full)
    );
    let stretch = or_null(figures::stretch(&rows).map(|s| {
        format!(
            "{{\"start\":{},\"percent\":{},\"awake\":{}}}",
            s.start, s.percent, s.awake
        )
    }));
    let usual = or_null(usual.map(|watts| {
        let seconds = figures::full_charge(battery.full, watts);
        format!("{{\"watts\":{watts:.1},\"seconds\":{seconds}}}")
    }));
    let dated: Vec<(&String, &Spell)> = week.iter().zip(&days).collect();
    format!(
        "{{\"present\":true,\"now\":{now},\"stretch\":{stretch},\"usual\":{usual},\
         \"health\":{},\"cycles\":{},\"fullWh\":{:.1},\"designWh\":{:.1},\
         \"today\":{{{},\"hours\":{},\"apps\":{}}},\
         \"week\":{{\"days\":{},\"apps\":{}}}}}\n",
        or_null(battery.health()),
        list(&battery.cycles, i64::to_string),
        battery.full as f64 / 1e6,
        battery.design as f64 / 1e6,
        spell_json(&days[6]),
        list(&figures::hours(&rows, time), hour_json),
        apps_json(&figures::top_apps(&used, today)),
        list(&dated, |(date, day)| {
            format!("{{\"date\":{},{}}}", quoted(date), spell_json(day))
        }),
        apps_json(&figures::top_apps(&used, &week)),
    )
}
