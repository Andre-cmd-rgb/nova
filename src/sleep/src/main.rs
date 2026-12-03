//! nova-sleep-report (`nova sleep report`): each recent sleep of this
//! computer in plain words. When it went to sleep and how long after the lid
//! shut, whether the lock was up first, how long it slept and how deep (the
//! share in S0ix, or S3), what it cost the battery an hour, what woke it,
//! how soon the devices and the fingerprint reader were back, and where it
//! cost much, the likely why.
//!
//! It reads the journal: what nova-sleep, the system-sleep hook, writes
//! before and after each sleep (the battery, the deep-sleep counters, the
//! firmware's interrupts, what woke it), the kernel's sleep messages, which
//! the hook has the kernel say in full for the sleep, logind's lid and keys,
//! and the lock's notes in the shell's log. A file of `journalctl -o export`
//! stands in for the journal with --from, from another computer say.
//!
//!   nova sleep report [--days <n>] [--from <file>]

mod journal;
mod report;
mod sleeps;
mod time;

use std::fs::File;
use std::io::BufReader;
use std::path::PathBuf;
use std::process::ExitCode;
use std::time::{SystemTime, UNIX_EPOCH};

use time::{local, SECOND};

const USAGE: &str = "\
Usage: nova-sleep-report [--days <n>] [--from <file>]

Each sleep of the last <n> days (7), oldest first: when, how long after the lid
shut it slept and whether it was locked, how long it slept and how deep (the
share of the time in S0ix, the processor's deep sleep, or S3), how much of
the battery it used an hour, what woke it and how soon the devices and the
fingerprint reader were back, and the likely why of a sleep that used much.

  --days <n>     the sleeps of the last <n> days
  --from <file>  read `journalctl -o export` written to <file>, not the
                 journal: the last <n> days before its last entry

A member of wheel reads the system's journal; anyone else sees only the
lock's side.";

struct Options {
    days: u64,
    from: Option<PathBuf>,
}

fn options(args: &[String]) -> Result<Options, String> {
    let mut options = Options {
        days: 7,
        from: None,
    };
    let mut args = args.iter();
    while let Some(arg) = args.next() {
        match arg.as_str() {
            "--days" => {
                let days = args.next().ok_or("--days wants a number of days")?;
                options.days = days
                    .parse()
                    .ok()
                    .filter(|&d| (1..=3650).contains(&d))
                    .ok_or_else(|| {
                        format!("--days wants a number of days from 1 to 3650, not \"{days}\"")
                    })?;
            }
            "--from" => options.from = Some(args.next().ok_or("--from wants a file")?.into()),
            other => return Err(format!("no option {other}")),
        }
    }
    Ok(options)
}

/// /sys, or NOVA_SYS in a test.
fn sys() -> PathBuf {
    std::env::var_os("NOVA_SYS").map_or_else(|| PathBuf::from("/sys"), PathBuf::from)
}

fn run(options: &Options) -> Result<String, String> {
    let now = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_micros() as u64)
        .unwrap_or(0);
    let since = options.days * 86400 * SECOND;
    let entries = match &options.from {
        // A file's last days are those before its last entry, as it may
        // have been written long ago.
        Some(path) => {
            let file = File::open(path).map_err(|e| format!("{}: {e}", path.display()))?;
            let mut entries = journal::read_export(&mut BufReader::new(file))
                .map_err(|e| format!("{}: {e}", path.display()))?;
            let last = entries.iter().map(|e| e.realtime).max().unwrap_or(0);
            entries.retain(|e| e.realtime >= last.saturating_sub(since));
            entries
        }
        None => journal::read_journal(now, since)?,
    };
    let mut out = String::new();
    if options.from.is_none() {
        let mem_sleep = std::fs::read_to_string(sys().join("power/mem_sleep")).unwrap_or_default();
        if let Some(kind) = report::sleep_kind(&mem_sleep) {
            out += &format!("This computer sleeps in {kind}.\n\n");
        }
    }
    let found = sleeps::sleeps(&entries);
    if found.is_empty() {
        let days = if options.days == 1 {
            "day".to_owned()
        } else {
            format!("{} days", options.days)
        };
        out += &match options.from {
            Some(_) => format!("No sleep in the file's last {days}.\n"),
            None => format!(
                "No sleep in the journal for the last {days}. nova-sleep writes one down at each\nsleep, from the update that brought it on.\n"
            ),
        };
        return Ok(out);
    }
    let shown: Vec<String> = found
        .iter()
        .map(|sleep| report::describe(sleep, &local))
        .collect();
    out += &shown.join("\n");
    Ok(out)
}

fn main() -> ExitCode {
    let args: Vec<String> = std::env::args().skip(1).collect();
    if args.iter().any(|a| a == "-h" || a == "--help") {
        println!("{USAGE}");
        return ExitCode::SUCCESS;
    }
    let options = match options(&args) {
        Ok(options) => options,
        Err(e) => {
            eprintln!("nova-sleep-report: {e}\n\n{USAGE}");
            return ExitCode::from(2);
        }
    };
    match run(&options) {
        Ok(text) => {
            print!("{text}");
            ExitCode::SUCCESS
        }
        Err(e) => {
            eprintln!("nova-sleep-report: {e}");
            ExitCode::FAILURE
        }
    }
}
