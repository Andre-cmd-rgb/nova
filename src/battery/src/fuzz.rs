//! A fuzz, from the port's robustness review: random bytes into the history
//! reader, the appender, the sysfs reader, the deaths, journal and limit
//! parsers and every command that reads, for FUZZ_SECONDS (30 by default).
//! A panic is caught, and its input kept under FUZZ_OUT (a new folder in the
//! temporary directory by default). It sets PATH, HOME and the record's
//! folders for the whole test process, so it is ignored by default and run
//! alone:
//!
//!   cargo test -p nova-battery fuzz -- --ignored
//!
//! nova-battery-info runs here with no nova-battery on PATH (the program is
//! built for integration tests alone), so it says no time; info.bats covers
//! it with one.

use std::fs;
use std::panic::{self, AssertUnwindSafe};
use std::path::{Path, PathBuf};
use std::time::{Duration, Instant};

use crate::{awk, cli, clock, config, history, info, json, learned, paths, record, supply};

struct Rng(u64);
impl Rng {
    fn next(&mut self) -> u64 {
        let mut x = self.0;
        x ^= x << 13;
        x ^= x >> 7;
        x ^= x << 17;
        self.0 = x;
        x
    }
    fn below(&mut self, n: u64) -> u64 {
        self.next() % n.max(1)
    }
    fn chance(&mut self, k: u64) -> bool {
        self.below(k) == 0
    }
    fn raw(&mut self, max: usize) -> Vec<u8> {
        let n = self.below(max as u64 + 1) as usize;
        (0..n).map(|_| self.next() as u8).collect()
    }
    /// A value a sysfs file or a column might hold.
    fn value(&mut self) -> Vec<u8> {
        match self.below(16) {
            0 => Vec::new(),
            1 => b"N/A".to_vec(),
            2 => b"-1".to_vec(),
            3 => format!("-{}", self.next()).into_bytes(),
            4 => b"99999999999999999999999999999999".to_vec(),
            5 => b"inf".to_vec(),
            6 => b"-nan".to_vec(),
            7 => b"1e999".to_vec(),
            8 => b"0".to_vec(),
            9 => self.raw(12),
            10 => vec![0u8; self.below(8) as usize],
            11 => format!("{}", i64::MAX).into_bytes(),
            12 => format!("{}", i64::MIN).into_bytes(),
            13 => format!("{}.{}", self.below(100), self.below(100)).into_bytes(),
            _ => format!("{}", self.below(100_000_000)).into_bytes(),
        }
    }
    fn state(&mut self) -> Vec<u8> {
        match self.below(8) {
            0 => b"D".to_vec(),
            1 => b"C".to_vec(),
            2 => b"F".to_vec(),
            3 => b"N".to_vec(),
            4 => b"U".to_vec(),
            5 => self.raw(3),
            _ => b"D".to_vec(),
        }
    }
    /// A day file: mostly plausible rows near <now>, with every way to
    /// break one.
    fn history(&mut self, now: i64) -> Vec<u8> {
        if self.chance(12) {
            return self.raw(4096);
        }
        let mut out = Vec::new();
        let mut ts = now - self.below(86400 * 3) as i64;
        let mut e: i64 = 60_000_000;
        let rows = self.below(400);
        for _ in 0..rows {
            ts += self.below(400) as i64 - if self.chance(20) { 5000 } else { 0 };
            e -= self.below(400_000) as i64;
            if self.chance(30) {
                e += 20_000_000;
            }
            let mut cols: Vec<Vec<u8>> = vec![
                if self.chance(15) {
                    self.value()
                } else {
                    ts.to_string().into_bytes()
                },
                self.state(),
                if self.chance(10) {
                    self.value()
                } else {
                    b"50".to_vec()
                },
                if self.chance(10) {
                    self.value()
                } else {
                    e.to_string().into_bytes()
                },
                if self.chance(10) {
                    self.value()
                } else {
                    b"74480000".to_vec()
                },
                if self.chance(10) {
                    self.value()
                } else {
                    self.below(30_000_000).to_string().into_bytes()
                },
            ];
            if self.chance(25) {
                cols.pop();
            }
            if self.chance(25) {
                cols.push(self.value());
            }
            let sep: &[u8] = if self.chance(30) { b" " } else { b"\t" };
            out.extend_from_slice(&cols.join(sep));
            match self.below(40) {
                0 => {}
                1 => out.extend_from_slice(b"\r\n"),
                2 => out.extend(std::iter::repeat_n(0u8, self.below(600) as usize)),
                _ => out.push(b'\n'),
            }
        }
        // A cut tail: a part row, or a block of NULs where the power went.
        match self.below(5) {
            0 => {
                let cut = self.below(out.len() as u64 + 1) as usize;
                out.truncate(cut);
            }
            1 => out.extend(std::iter::repeat_n(0u8, 1 + self.below(4096) as usize)),
            _ => {}
        }
        out
    }
}

fn write_value(rng: &mut Rng, path: &Path) {
    let mut v = rng.value();
    if !rng.chance(8) {
        v.push(b'\n');
    }
    let _ = fs::write(path, v);
}

/// One whole fixture: HOME, the record, settings, sysfs, UPower, stubs.
fn fixture(rng: &mut Rng, root: &Path, now: i64) {
    let _ = fs::remove_dir_all(root);
    let state = root.join("state/nova-batterylife");
    let days = state.join("days");
    fs::create_dir_all(&days).unwrap();
    fs::create_dir_all(root.join("config/nova-batterylife")).unwrap();
    for k in 0..(1 + rng.below(5)) as i64 {
        let day = clock::date(now - k * 86400);
        let _ = fs::write(
            days.join(format!("{day}.tsv")),
            rng.history(now - k * 86400),
        );
    }
    if rng.chance(10) {
        let _ = fs::write(days.join("garbage.tsv"), rng.raw(100));
    }
    // settings
    let mut cfg = Vec::new();
    for (key, _, _) in config::SETTINGS {
        if rng.chance(3) {
            cfg.extend_from_slice(key.as_bytes());
            cfg.push(b'=');
            let v = if rng.chance(2) {
                rng.value()
            } else {
                rng.below(1000).to_string().into_bytes()
            };
            cfg.extend_from_slice(&v);
            cfg.push(b'\n');
        }
    }
    // Never prune the fixture to nothing every time.
    let _ = fs::write(root.join("config/nova-batterylife/config"), cfg);
    // sysfs
    let ps = root.join("power_supply");
    for name in ["BAT0", "BAT1"] {
        if name == "BAT1" && !rng.chance(3) {
            continue;
        }
        let dir = ps.join(name);
        fs::create_dir_all(&dir).unwrap();
        let _ = fs::write(
            dir.join("type"),
            if rng.chance(10) {
                &b"Battery"[..]
            } else {
                &b"Battery\n"[..]
            },
        );
        for f in [
            "present",
            "status",
            "energy_now",
            "energy_full",
            "energy_full_design",
            "power_now",
            "capacity",
            "charge_now",
            "charge_full",
            "charge_full_design",
            "voltage_now",
            "voltage_min_design",
            "current_now",
            "cycle_count",
            "manufacturer",
            "model_name",
            "serial_number",
            "scope",
        ] {
            if rng.chance(4) {
                continue;
            }
            match f {
                "status" if !rng.chance(4) => {
                    let s = [
                        "Discharging\n",
                        "Charging\n",
                        "Full\n",
                        "Not charging\n",
                        "Unknown\n",
                    ];
                    let _ = fs::write(dir.join(f), s[rng.below(5) as usize]);
                }
                "present" if !rng.chance(4) => {
                    let _ = fs::write(dir.join(f), "1\n");
                }
                "scope" if !rng.chance(4) => {}
                _ => write_value(rng, &dir.join(f)),
            }
        }
    }
    // what is learned
    if rng.chance(2) {
        let pack = supply::Pack::find(&ps);
        let id = pack.as_ref().map(|p| p.id()).unwrap_or_default();
        let mut t = b"battery\t".to_vec();
        t.extend_from_slice(if rng.chance(4) { &[][..] } else { &id });
        t.extend_from_slice(b"\nfull\t");
        t.extend_from_slice(&if rng.chance(2) {
            b"74480000".to_vec()
        } else {
            rng.value()
        });
        t.extend_from_slice(b"\nempty\t");
        t.extend_from_slice(&if rng.chance(2) {
            b"11.18".to_vec()
        } else {
            rng.value()
        });
        t.extend_from_slice(b"\nruns\t");
        t.extend_from_slice(&rng.value());
        t.extend_from_slice(b"\nhibernate\t");
        t.extend_from_slice(&rng.value());
        t.push(b'\n');
        if rng.chance(10) {
            t = rng.raw(200);
        }
        let _ = fs::write(state.join("empty"), t);
    }
    if rng.chance(2) {
        let mut d = Vec::new();
        for _ in 0..rng.below(10) {
            let cols = [
                rng.value(),
                rng.value(),
                rng.value(),
                rng.value(),
                if rng.chance(2) {
                    b"death".to_vec()
                } else {
                    b"near".to_vec()
                },
                rng.raw(10),
            ];
            d.extend_from_slice(&cols.join(&b'\t'));
            d.push(b'\n');
        }
        let _ = fs::write(state.join("deaths.tsv"), d);
    }
    if rng.chance(2) {
        let _ = fs::write(state.join("start"), rng.raw(60));
    }
    let _ = fs::write(
        root.join("boot_id"),
        if rng.chance(3) {
            rng.raw(40)
        } else {
            b"2be747c6-9ba7-4b1a-9c5e-0123456789ab\n".to_vec()
        },
    );
    let _ = fs::write(
        root.join("stat"),
        if rng.chance(3) {
            rng.raw(40)
        } else {
            format!("cpu 1 2 3\nbtime {}\n", now - 600).into_bytes()
        },
    );
    fs::create_dir_all(root.join("upower/UPower.conf.d")).unwrap();
    let _ = fs::write(root.join("upower/UPower.conf"), {
        let mut t = b"[UPower]\nPercentageAction=".to_vec();
        t.extend_from_slice(&rng.value());
        t.extend_from_slice(b"\nTimeAction=");
        t.extend_from_slice(&rng.value());
        t.push(b'\n');
        t
    });
    // stubs' answers
    let stub = root.join("answers");
    fs::create_dir_all(&stub).unwrap();
    let boots = if rng.chance(3) {
        rng.raw(300)
    } else {
        let mut t = b"[".to_vec();
        for i in 0..rng.below(6) {
            if i > 0 {
                t.push(b',');
            }
            t.extend_from_slice(
                format!("{{\"boot_id\":\"{:032x}\",\"first_entry\":", rng.next()).as_bytes(),
            );
            t.extend_from_slice(&rng.value());
            t.extend_from_slice(b",\"last_entry\":");
            t.extend_from_slice(&rng.value());
            t.push(b'}');
        }
        t.push(b']');
        t
    };
    let _ = fs::write(stub.join("boots"), boots);
    let limit = match rng.below(4) {
        0 => rng.raw(80),
        1 => {
            let mut t = b"{\"on\":true,\"kind\":\"threshold\",\"limit\":".to_vec();
            t.extend_from_slice(&rng.value());
            t.extend_from_slice(b",\"start\":");
            t.extend_from_slice(&rng.value());
            t.push(b'}');
            t
        }
        2 => "[".repeat(rng.below(5000) as usize).into_bytes(),
        _ => b"{\"on\":true,\"kind\":\"threshold\",\"limit\":80,\"start\":75}".to_vec(),
    };
    let _ = fs::write(stub.join("limit"), limit);
    let report = if rng.chance(3) {
        rng.raw(400)
    } else {
        let mut t = b"  native-path:          BAT0\n  power supply:         yes\n  battery\n    state:               ".to_vec();
        t.extend_from_slice(&rng.value());
        t.extend_from_slice(b"\n    energy-full:         ");
        t.extend_from_slice(&rng.value());
        t.extend_from_slice(b" Wh\n    energy-rate:         ");
        t.extend_from_slice(&rng.value());
        t.extend_from_slice(b" W\n    percentage:          ");
        t.extend_from_slice(&rng.value());
        t.extend_from_slice(b"%\n    time to empty:       ");
        t.extend_from_slice(&rng.value());
        let units = [" seconds", " minutes", " hours", " days", " weeks", ""];
        t.extend_from_slice(units[rng.below(6) as usize].as_bytes());
        t.push(b'\n');
        t
    };
    let _ = fs::write(stub.join("report"), report);
    let _ = fs::write(stub.join("ac"), if rng.chance(2) { "0" } else { "1" });
}

fn stubs(dir: &Path, answers: &Path) {
    fs::create_dir_all(dir).unwrap();
    let a = answers.display();
    let scripts = [
        ("journalctl", format!("#!/bin/bash\nif [[ \" $* \" == *\" --list-boots \"* ]]; then cat {a}/boots; exit 0; fi\nif [[ \" $* \" == *\" _PID=1 \"* ]]; then echo 1700000000.000000 x; exit 0; fi\nexit 0\n")),
        ("nova-battery-limit", format!("#!/bin/bash\ncat {a}/limit\n")),
        ("upower", format!("#!/bin/bash\nif [[ $1 == -e ]]; then echo /org/freedesktop/UPower/devices/battery_BAT0; echo /org/freedesktop/UPower/devices/DisplayDevice; exit 0; fi\ncat {a}/report\n")),
        ("systemd-ac-power", format!("#!/bin/bash\nexit $(cat {a}/ac)\n")),
    ];
    for (name, body) in scripts {
        let p = dir.join(name);
        fs::write(&p, body).unwrap();
        use std::os::unix::fs::PermissionsExt;
        fs::set_permissions(&p, fs::Permissions::from_mode(0o755)).unwrap();
    }
}

/// Append's promise: the rows whole before stay, the new one is last and
/// ended, nothing a cut left is kept.
fn check_append(rng: &mut Rng, root: &Path, now: i64) -> Result<(), String> {
    let p = test_paths(root);
    let cfg = config::Config::load(&root.join("none"));
    let day = clock::date(now);
    let file = p.day_file(&day);
    fs::create_dir_all(&p.days_dir).unwrap();
    let before = rng.history(now);
    fs::write(&file, &before).unwrap();
    let row = format!("{now}\tD\t50\t1\t2\t3");
    history::append(&p, &cfg, now, &day, row.as_bytes()).map_err(|e| e.to_string())?;
    let after = fs::read(&file).unwrap();
    let whole = before
        .iter()
        .rposition(|&c| c == b'\n')
        .map_or(0, |i| i + 1);
    let mut want = before[..whole].to_vec();
    want.extend_from_slice(row.as_bytes());
    want.push(b'\n');
    if after != want {
        return Err(format!(
            "append: got {} bytes, want {}",
            after.len(),
            want.len()
        ));
    }
    if history::last_line(&file).as_deref() != Some(row.as_bytes()) {
        return Err("append: last_line is not the row".into());
    }
    // The reader keeps only whole six-column rows with a digit time.
    let store = history::Store::load(&history::day_files(&p.days_dir));
    for r in store.rows() {
        if !awk::digits(r.cols[0]) || r.line.contains(&b'\n') {
            return Err("reader: a row that is not whole".into());
        }
    }
    Ok(())
}

fn test_paths(root: &Path) -> paths::Paths {
    let state_dir = root.join("state/nova-batterylife");
    let config_dir = root.join("config/nova-batterylife");
    paths::Paths {
        config: config_dir.join("config"),
        config_dir,
        days_dir: state_dir.join("days"),
        deaths: state_dir.join("deaths.tsv"),
        empty: state_dir.join("empty"),
        start: state_dir.join("start"),
        state_dir,
        power_supply: root.join("power_supply"),
        upower_dir: root.join("upower"),
        boot_id: root.join("boot_id"),
        proc_stat: root.join("stat"),
    }
}

fn pure(rng: &mut Rng, now: i64) {
    let blob = rng.raw(300);
    let _ = awk::num(&blob);
    let _ = awk::strnum(&blob);
    let _ = awk::above_zero(&blob);
    let x = f64::from_bits(rng.next());
    let _ = (
        awk::d(x),
        awk::f(x, 2),
        awk::print(x),
        awk::g(x, 6),
        json::number(x),
    );
    let _ = json::parse_all(&blob);
    if let Ok(s) = std::str::from_utf8(&blob) {
        let _ = json::literal(s);
    }
    let _ = json::literal(&String::from_utf8_lossy(&rng.value()));
    let _ = learned::read_vars(&blob, 1 + rng.below(4) as usize, b" \t");
    let _ = learned::awk_escape(&blob);
    let _ = learned::point(&rng.raw(500), &rng.raw(5), awk::num(rng.value()));
    let _ = learned::hibernate_at(
        awk::num(rng.value()),
        awk::num(rng.value()),
        awk::num(rng.value()),
        awk::num(rng.value()),
    );
    let text = rng.history(now);
    let _ = record::hours(&text, awk::num(rng.value()));
    let charge: Vec<Vec<u8>> = (0..rng.below(20))
        .map(|_| [rng.value(), rng.value(), rng.value()].join(&b' '))
        .collect();
    let rate: Vec<Vec<u8>> = (0..rng.below(20))
        .map(|_| [rng.value(), rng.value(), rng.value()].join(&b' '))
        .collect();
    let rows = cli::import_rows(&charge, &rate, &String::from_utf8_lossy(&rng.value()));
    let _ = cli::merge(&text, &rows);
    let mut lines: Vec<Vec<u8>> = (0..rng.below(20)).map(|_| rng.raw(20)).collect();
    awk::sort_n(&mut lines);
    let _ = clock::date(rng.next() as i64);
    let _ = clock::days_before(rng.next() as i64, rng.next() as i64);
    let _ = clock::noon(rng.next() as i64);
    let _ = clock::hour(rng.next() as i64);
}

#[test]
#[ignore = "sets the process's environment; run alone with --ignored"]
fn fuzz() {
    let secs: u64 = std::env::var("FUZZ_SECONDS")
        .ok()
        .and_then(|s| s.parse().ok())
        .unwrap_or(30);
    let out = std::env::var_os("FUZZ_OUT")
        .map(PathBuf::from)
        .unwrap_or_else(|| {
            std::env::temp_dir().join(format!("nova-battery-fuzz-{}", std::process::id()))
        });
    fs::create_dir_all(&out).unwrap();
    let work = out.join("work");
    let bin = out.join("stubs");
    let answers = work.join("answers");
    stubs(&bin, &answers);
    // Every program the crate asks is a stub; nothing else on PATH.
    std::env::set_var("PATH", format!("{}:/usr/bin", bin.display()));
    std::env::set_var("HOME", &work);
    std::env::set_var("XDG_STATE_HOME", work.join("state"));
    std::env::set_var("XDG_CONFIG_HOME", work.join("config"));
    std::env::set_var("BATTERYLIFE_POWER_SUPPLY_DIR", work.join("power_supply"));
    std::env::set_var("BATTERYLIFE_UPOWER_DIR", work.join("upower"));
    std::env::set_var("BATTERYLIFE_BOOT_ID", work.join("boot_id"));
    std::env::set_var("BATTERYLIFE_PROC_STAT", work.join("stat"));
    std::env::set_var("NOVA_POWER_SUPPLY", work.join("power_supply"));
    // Keep panics quiet; count them ourselves.
    let seed: u64 = std::env::var("FUZZ_SEED")
        .ok()
        .and_then(|s| s.parse().ok())
        .unwrap_or(0x9e3779b97f4a7c15);
    let mut rng = Rng(seed);
    let now = clock::now();
    let deadline = Instant::now() + Duration::from_secs(secs);
    let mut iters = 0u64;
    let mut failures: Vec<String> = Vec::new();
    let commands: [&[&str]; 13] = [
        &["sample", "--force", "--print"],
        &["sample"],
        &["status"],
        &["status", "--short"],
        &["time"],
        &["sessions"],
        &["sessions", "999999999999999999999999"],
        &["health"],
        &["empty"],
        &["empty", "--json"],
        &["json", "--days", "7", "--sessions", "12"],
        &["config"],
        &["forget", "empty"],
    ];
    let prev_hook = panic::take_hook();
    panic::set_hook(Box::new(|_| {}));
    while Instant::now() < deadline {
        iters += 1;
        let state = rng.0;
        let r = panic::catch_unwind(AssertUnwindSafe(|| {
            let mut local = Rng(state);
            fixture(&mut local, &work, now);
            pure(&mut local, now);
            let cmd = commands[local.below(commands.len() as u64) as usize];
            let args = cmd.iter().map(|s| s.into()).collect();
            let label = cmd.join(" ");
            let status = cli::main(args);
            if !(0..=2).contains(&status) {
                panic!("odd status {status} from {label}");
            }
            if local.chance(6) {
                let status = info::main(if local.chance(2) {
                    vec!["--shell".into()]
                } else {
                    vec![]
                });
                if !(0..=2).contains(&status) {
                    panic!("odd status {status} from info");
                }
            }
            let sub = work.join("append");
            check_append(&mut local, &sub, now).map_err(|e| e.to_string())
        }));
        match r {
            Ok(Ok(())) => {}
            Ok(Err(e)) => {
                failures.push(format!("iter {iter} seed-state {state}: {e}", iter = iters))
            }
            Err(p) => {
                let msg = p
                    .downcast_ref::<String>()
                    .cloned()
                    .or_else(|| p.downcast_ref::<&str>().map(|s| s.to_string()))
                    .unwrap_or_default();
                let keep = out.join(format!("panic-{iters}"));
                let _ = std::process::Command::new("cp")
                    .arg("-a")
                    .arg(&work)
                    .arg(&keep)
                    .status();
                failures.push(format!("iter {iters} seed-state {state}: PANIC {msg}"));
            }
        }
        rng.next();
        rng.next();
        if failures.len() > 50 {
            break;
        }
    }
    panic::set_hook(prev_hook);
    let report = format!(
        "iterations {iters}, failures {}\n{}\n",
        failures.len(),
        failures.join("\n")
    );
    fs::write(out.join("report.txt"), &report).unwrap();
    eprintln!("{report}");
    assert!(failures.is_empty(), "{report}");
}
