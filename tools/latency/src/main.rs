//! nova-latency: how late the desktop would be while something heavy runs.
//!
//! `probe` stands in for what has to answer at once, a compositor or the app
//! in front: it wakes on a fixed beat (every 8.3 ms, 120 Hz), takes a fixed
//! amount of CPU time for each frame (2 ms), and sleeps again. It says how
//! late it woke (the scheduler's wakeup latency) and how late each frame was
//! done beyond the time its own work takes (the CPU it was refused, and any
//! wait for memory), as percentiles, and how many beats had no frame done in
//! them. Each frame can also touch memory, its own (anonymous) or a file's
//! pages, as a program's code is, so that memory taken from it under pressure
//! shows as lateness; and a thread beside it can write and flush a small file
//! at an interval, as an app saving does.
//!
//! `hog` holds memory and keeps using it, and asks for more in bursts, saying
//! how long each burst took to get.
//!
//! One JSON object per run on the standard output. tools/latency-check runs
//! them beside a real build.

use std::env;
use std::fs::{File, OpenOptions};
use std::os::fd::AsRawFd;
use std::os::unix::fs::FileExt;
use std::path::PathBuf;
use std::process::ExitCode;
use std::ptr;
use std::thread;
use std::time::{Duration, Instant};

#[repr(C)]
#[derive(Clone, Copy, Default)]
struct Timespec {
    sec: i64,
    nsec: i64,
}

/// struct sched_attr as far as its first version (48 bytes).
#[repr(C)]
struct SchedAttr {
    size: u32,
    policy: u32,
    flags: u64,
    nice: i32,
    priority: u32,
    runtime: u64,
    deadline: u64,
    period: u64,
}

extern "C" {
    fn clock_gettime(clock: i32, ts: *mut Timespec) -> i32;
    fn clock_nanosleep(
        clock: i32,
        flags: i32,
        request: *const Timespec,
        remain: *mut Timespec,
    ) -> i32;
    fn prctl(option: i32, arg2: u64, arg3: u64, arg4: u64, arg5: u64) -> i32;
    fn syscall(number: i64, ...) -> i64;
    fn getpriority(which: i32, who: u32) -> i32;
    fn getrusage(who: i32, usage: *mut [i64; 18]) -> i32;
    fn mmap(addr: *mut u8, len: usize, prot: i32, flags: i32, fd: i32, off: i64) -> *mut u8;
    fn munmap(addr: *mut u8, len: usize) -> i32;
}

const CLOCK_MONOTONIC: i32 = 1;
const CLOCK_THREAD_CPUTIME_ID: i32 = 3;
const TIMER_ABSTIME: i32 = 1;
const PR_SET_TIMERSLACK: i32 = 29;
const SYS_SCHED_SETATTR: i64 = 314;
const PROT_READ: i32 = 1;
const PROT_WRITE: i32 = 2;
const MAP_SHARED: i32 = 1;
const MAP_PRIVATE: i32 = 2;
const MAP_ANONYMOUS: i32 = 0x20;
const PAGE: usize = 4096;
const MIB: usize = 1 << 20;

fn now_ns(clock: i32) -> u64 {
    let mut ts = Timespec::default();
    // SAFETY: a valid timespec to fill.
    unsafe { clock_gettime(clock, &mut ts) };
    ts.sec as u64 * 1_000_000_000 + ts.nsec as u64
}

fn sleep_until(ns: u64) {
    let ts = Timespec {
        sec: (ns / 1_000_000_000) as i64,
        nsec: (ns % 1_000_000_000) as i64,
    };
    // EINTR (4): asleep again until the same moment.
    // SAFETY: a valid timespec; no remainder is asked for with TIMER_ABSTIME.
    while unsafe { clock_nanosleep(CLOCK_MONOTONIC, TIMER_ABSTIME, &ts, ptr::null_mut()) } == 4 {}
}

/// Major page faults of the whole process so far.
fn major_faults() -> i64 {
    let mut usage = [0i64; 18];
    // RUSAGE_SELF. SAFETY: struct rusage is 18 longs on x86-64.
    unsafe { getrusage(0, &mut usage) };
    // ru_utime and ru_stime (two longs each), then maxrss, ixrss, idrss,
    // isrss, minflt, majflt.
    usage[9]
}

/// A small, fast, repeatable stream of numbers (xorshift64).
struct Random(u64);

impl Random {
    fn next(&mut self) -> u64 {
        self.0 ^= self.0 << 13;
        self.0 ^= self.0 >> 7;
        self.0 ^= self.0 << 17;
        self.0
    }

    fn below(&mut self, n: usize) -> usize {
        (self.next() % n.max(1) as u64) as usize
    }
}

/// A mapping, unmapped when dropped.
struct Mapping {
    at: *mut u8,
    len: usize,
}

impl Mapping {
    fn anonymous(len: usize) -> Result<Mapping, String> {
        // SAFETY: a new private mapping, no address asked for.
        let at = unsafe {
            mmap(
                ptr::null_mut(),
                len,
                PROT_READ | PROT_WRITE,
                MAP_PRIVATE | MAP_ANONYMOUS,
                -1,
                0,
            )
        };
        if at as isize == -1 {
            return Err(format!("could not map {} MiB", len / MIB));
        }
        Ok(Mapping { at, len })
    }

    fn file(file: &File) -> Result<Mapping, String> {
        let len = file.metadata().map_err(|e| e.to_string())?.len() as usize;
        if len < PAGE {
            return Err("the file is smaller than a page".into());
        }
        // SAFETY: a read-only shared mapping of an open file.
        let at = unsafe {
            mmap(
                ptr::null_mut(),
                len,
                PROT_READ,
                MAP_SHARED,
                file.as_raw_fd(),
                0,
            )
        };
        if at as isize == -1 {
            return Err("could not map the file".into());
        }
        Ok(Mapping { at, len })
    }

    fn pages(&self) -> usize {
        self.len / PAGE
    }

    /// Fills page <page> as a program's memory is, about a third random and
    /// the rest repeating, so that it compresses about as well as real memory
    /// does in zram (3:1).
    fn fill(&self, page: usize, random: &mut Random) {
        let base = page * PAGE;
        for word in 0..PAGE / 8 {
            let value = if word < PAGE / 24 {
                random.next()
            } else {
                word as u64
            };
            // SAFETY: within the mapping, which is writable and 8-aligned.
            unsafe { ptr::write_volatile(self.at.add(base + word * 8) as *mut u64, value) };
        }
    }

    fn write(&self, page: usize) {
        // SAFETY: within the mapping, which is writable.
        unsafe {
            let at = self.at.add(page * PAGE + 64);
            ptr::write_volatile(at, ptr::read_volatile(at).wrapping_add(1));
        }
    }

    fn read(&self, page: usize) -> u8 {
        // SAFETY: within the mapping.
        unsafe { ptr::read_volatile(self.at.add(page * PAGE)) }
    }
}

impl Drop for Mapping {
    fn drop(&mut self) {
        // SAFETY: the mapping made in new, unmapped once.
        unsafe { munmap(self.at, self.len) };
    }
}

/// The nearest-rank percentile of sorted values.
fn percentile(sorted: &[u64], p: f64) -> u64 {
    if sorted.is_empty() {
        return 0;
    }
    let rank = ((p / 100.0) * sorted.len() as f64).ceil() as usize;
    sorted[rank.clamp(1, sorted.len()) - 1]
}

/// p50, p99, p99.9 and the most, in microseconds.
fn summary(name: &str, mut values: Vec<u64>) -> String {
    values.sort_unstable();
    let us = |ns: u64| ns / 1000;
    format!(
        "\"{name}_p50_us\":{},\"{name}_p99_us\":{},\"{name}_p999_us\":{},\"{name}_max_us\":{}",
        us(percentile(&values, 50.0)),
        us(percentile(&values, 99.0)),
        us(percentile(&values, 99.9)),
        us(values.last().copied().unwrap_or(0)),
    )
}

/// The beats of the frame loop: each is a period long, and a frame is due
/// in it. A frame done after its beat ended missed it, and every beat that
/// passed meanwhile had no frame begun on time and is missed too.
#[derive(Debug, Default, PartialEq)]
struct Beats {
    total: u64,
    missed: u64,
}

impl Beats {
    /// A frame begun for the beat at <due> and done at <done>: the next beat
    /// still ahead of <done>, counting what came between when <counted>.
    fn frame(&mut self, due: u64, period: u64, done: u64, counted: bool) -> u64 {
        let mut next = due + period;
        if counted {
            self.total += 1;
            if done > next {
                self.missed += 1;
            }
        }
        while next < done {
            if counted {
                self.total += 1;
                self.missed += 1;
            }
            next += period;
        }
        next
    }
}

struct Options {
    values: Vec<(String, String)>,
}

impl Options {
    fn parse(args: &[String]) -> Result<Options, String> {
        let mut values = Vec::new();
        let mut it = args.iter();
        while let Some(arg) = it.next() {
            let name = arg
                .strip_prefix("--")
                .ok_or_else(|| format!("not an option: {arg}"))?;
            let value = it.next().ok_or_else(|| format!("--{name} needs a value"))?;
            values.push((name.to_owned(), value.clone()));
        }
        Ok(Options { values })
    }

    fn text(&self, name: &str) -> Option<&str> {
        self.values
            .iter()
            .rev()
            .find(|(n, _)| n == name)
            .map(|(_, v)| v.as_str())
    }

    fn number(&self, name: &str, default: u64) -> Result<u64, String> {
        match self.text(name) {
            None => Ok(default),
            Some(v) => v
                .parse()
                .map_err(|_| format!("--{name}: not a number: {v}")),
        }
    }

    fn unknown(&self, known: &[&str]) -> Result<(), String> {
        match self
            .values
            .iter()
            .find(|(n, _)| !known.contains(&n.as_str()))
        {
            Some((n, _)) => Err(format!("unknown option --{n}")),
            None => Ok(()),
        }
    }
}

/// Asks the scheduler for a time slice of <slice_ns> for this thread, at its
/// own nice level, as a program that wants to be let in sooner may.
fn ask_slice(slice_ns: u64) -> Result<(), String> {
    // PRIO_PROCESS, this one. The C library gives the nice level itself.
    // SAFETY: no pointers.
    let nice = unsafe { getpriority(0, 0) };
    let attr = SchedAttr {
        size: 48,
        policy: 0,
        flags: 0,
        nice,
        priority: 0,
        runtime: slice_ns,
        deadline: 0,
        period: 0,
    };
    // SAFETY: a sched_attr of the size it says, for this thread.
    if unsafe { syscall(SYS_SCHED_SETATTR, 0i64, &attr as *const SchedAttr, 0i64) } != 0 {
        return Err(format!(
            "sched_setattr: {}",
            std::io::Error::last_os_error()
        ));
    }
    Ok(())
}

fn probe(options: &Options) -> Result<String, String> {
    options.unknown(&[
        "period-us",
        "work-us",
        "secs",
        "warmup-secs",
        "anon-mib",
        "anon-pages",
        "file",
        "file-pages",
        "fsync",
        "fsync-ms",
        "slice-us",
        "label",
    ])?;
    let period = options.number("period-us", 8333)? * 1000;
    let work = options.number("work-us", 2000)? * 1000;
    let warmup = options.number("warmup-secs", 2)? * 1_000_000_000;
    let length = options.number("secs", 30)? * 1_000_000_000;
    let anon_pages = options.number("anon-pages", 64)? as usize;
    let file_pages = options.number("file-pages", 64)? as usize;
    let label = options.text("label").unwrap_or("probe").to_owned();
    if period == 0 || work >= period {
        return Err("the work must be shorter than the period".into());
    }

    // The scheduler's lateness, not the timer's: no slack on the wakeups.
    // SAFETY: a plain prctl.
    unsafe { prctl(PR_SET_TIMERSLACK, 1, 0, 0, 0) };
    if let Some(slice) = options.text("slice-us") {
        let slice: u64 = slice.parse().map_err(|_| "--slice-us: not a number")?;
        ask_slice(slice * 1000)?;
    }

    let mut random = Random(0x9e37_79b9_7f4a_7c15);
    let anon = match options.number("anon-mib", 0)? as usize {
        0 => None,
        mib => {
            let map = Mapping::anonymous(mib * MIB)?;
            for page in 0..map.pages() {
                map.fill(page, &mut random);
            }
            Some(map)
        }
    };
    let file = match options.text("file") {
        None => None,
        Some(path) => {
            let file = File::open(path).map_err(|e| format!("{path}: {e}"))?;
            let map = Mapping::file(&file)?;
            for page in 0..map.pages() {
                map.read(page);
            }
            Some(map)
        }
    };

    let start = now_ns(CLOCK_MONOTONIC) + 10_000_000;
    let counted_from = start + warmup;
    let end = counted_from + length;

    let fsync = match options.text("fsync") {
        None => None,
        Some(dir) => {
            let every = Duration::from_millis(options.number("fsync-ms", 100)?);
            let path = PathBuf::from(dir).join(format!("nova-latency.{}", std::process::id()));
            Some(thread::spawn(move || {
                saves(&path, every, counted_from, end)
            }))
        }
    };

    let faults_before = major_faults();
    let mut wakes = Vec::new();
    let mut lates = Vec::new();
    let mut beats = Beats::default();
    let mut due = start;
    while due < end {
        sleep_until(due);
        let woke = now_ns(CLOCK_MONOTONIC);
        let cpu = now_ns(CLOCK_THREAD_CPUTIME_ID);
        if let Some(map) = &anon {
            for _ in 0..anon_pages {
                map.write(random.below(map.pages()));
            }
        }
        if let Some(map) = &file {
            for _ in 0..file_pages {
                map.read(random.below(map.pages()));
            }
        }
        while now_ns(CLOCK_THREAD_CPUTIME_ID) - cpu < work {}
        let done = now_ns(CLOCK_MONOTONIC);
        let counted = due >= counted_from;
        if counted {
            wakes.push(woke - due);
            lates.push(done.saturating_sub(due + work));
        }
        due = beats.frame(due, period, done, counted);
    }
    let faults = major_faults() - faults_before;

    let mut out = format!("{{\"label\":\"{label}\",");
    out += &summary("wake", wakes);
    out += ",";
    out += &summary("late", lates);
    out += &format!(
        ",\"beats\":{},\"missed\":{},\"major_faults\":{faults}",
        beats.total, beats.missed
    );
    if let Some(saver) = fsync {
        let times = saver.join().map_err(|_| "the saving thread failed")??;
        out += &format!(",\"saves\":{},", times.len());
        out += &summary("save", times);
    }
    out += "}";
    Ok(out)
}

/// Writes 4 KiB to <path> and flushes it to the disk every <every>, timing
/// each, until <end>; only those begun after <counted_from> are kept.
fn saves(path: &PathBuf, every: Duration, counted_from: u64, end: u64) -> Result<Vec<u64>, String> {
    let file = OpenOptions::new()
        .create(true)
        .truncate(true)
        .write(true)
        .open(path)
        .map_err(|e| format!("{}: {e}", path.display()))?;
    let block = [0x5au8; 4096];
    let mut times = Vec::new();
    let mut n = 0u64;
    while now_ns(CLOCK_MONOTONIC) < end {
        let began = now_ns(CLOCK_MONOTONIC);
        file.write_all_at(&block, (n % 256) * 4096)
            .and_then(|_| file.sync_data())
            .map_err(|e| format!("{}: {e}", path.display()))?;
        if began >= counted_from {
            times.push(now_ns(CLOCK_MONOTONIC) - began);
        }
        n += 1;
        thread::sleep(every);
    }
    let _ = std::fs::remove_file(path);
    Ok(times)
}

fn hog(options: &Options) -> Result<String, String> {
    options.unknown(&["mib", "touch-percent", "burst-mib", "burst-ms", "secs"])?;
    let mib = options.number("mib", 0)? as usize;
    let touch = options.number("touch-percent", 20)? as usize;
    let burst_mib = options.number("burst-mib", 0)? as usize;
    let burst_every = Duration::from_millis(options.number("burst-ms", 2000)?);
    let length = Duration::from_secs(options.number("secs", 0)?);

    let started = Instant::now();
    let mut random = Random(0x2545_f491_4f6c_dd1d);
    let held = match mib {
        0 => None,
        mib => {
            let map = Mapping::anonymous(mib * MIB)?;
            for page in 0..map.pages() {
                map.fill(page, &mut random);
            }
            Some(map)
        }
    };
    let filled_in = started.elapsed();

    // A tenth of <touch> percent of what it holds every 100 ms, in order, so
    // that it stays in use; a burst asked for, filled and given back on its
    // own beat.
    let step = Duration::from_millis(100);
    let mut next_burst = Instant::now() + burst_every;
    let mut at = 0usize;
    let mut bursts = Vec::new();
    while length.is_zero() || started.elapsed() < length {
        if let Some(map) = &held {
            let pages = (map.pages() * touch / 1000).max(1);
            for _ in 0..pages {
                map.write(at % map.pages());
                at += 1;
            }
        }
        if burst_mib > 0 && Instant::now() >= next_burst {
            let began = Instant::now();
            let map = Mapping::anonymous(burst_mib * MIB)?;
            for page in 0..map.pages() {
                map.fill(page, &mut random);
            }
            drop(map);
            bursts.push(began.elapsed().as_nanos() as u64);
            next_burst += burst_every;
        }
        thread::sleep(step);
    }
    Ok(format!(
        "{{\"label\":\"hog\",\"held_mib\":{mib},\"filled_ms\":{},\"bursts\":{},{}}}",
        filled_in.as_millis(),
        bursts.len(),
        summary("burst", bursts)
    ))
}

const USAGE: &str = "\
Usage:
  nova-latency probe [--period-us 8333] [--work-us 2000] [--secs 30] [--warmup-secs 2]
                     [--anon-mib M [--anon-pages 64]] [--file PATH [--file-pages 64]]
                     [--fsync DIR [--fsync-ms 100]] [--slice-us N] [--label NAME]
  nova-latency hog --mib M [--touch-percent 20] [--burst-mib B [--burst-ms 2000]] [--secs S]";

fn main() -> ExitCode {
    let args: Vec<String> = env::args().skip(1).collect();
    let run = match args.split_first() {
        Some((mode, rest)) if mode == "probe" => Options::parse(rest).and_then(|o| probe(&o)),
        Some((mode, rest)) if mode == "hog" => Options::parse(rest).and_then(|o| hog(&o)),
        _ => {
            eprintln!("{USAGE}");
            return ExitCode::from(2);
        }
    };
    match run {
        Ok(line) => {
            println!("{line}");
            ExitCode::SUCCESS
        }
        Err(e) => {
            eprintln!("nova-latency: {e}");
            ExitCode::FAILURE
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn percentiles_are_nearest_rank() {
        let values: Vec<u64> = (1..=100).collect();
        assert_eq!(percentile(&values, 50.0), 50);
        assert_eq!(percentile(&values, 99.0), 99);
        assert_eq!(percentile(&values, 99.9), 100);
        assert_eq!(percentile(&[7], 99.0), 7);
        assert_eq!(percentile(&[], 50.0), 0);
    }

    #[test]
    fn a_frame_done_in_its_beat_misses_nothing_and_one_done_late_misses_every_beat_it_covered() {
        let mut beats = Beats::default();
        // Done within its 10-unit beat: the next beat is the following one.
        assert_eq!(beats.frame(0, 10, 4, true), 10);
        assert_eq!(
            beats,
            Beats {
                total: 1,
                missed: 0
            }
        );
        // Done at 33: its own beat and the two it ran through are missed, and
        // the next frame is for the beat at 40.
        assert_eq!(beats.frame(10, 10, 33, true), 40);
        assert_eq!(
            beats,
            Beats {
                total: 4,
                missed: 3
            }
        );
        // Before the counting starts, nothing is counted.
        let mut early = Beats::default();
        assert_eq!(early.frame(0, 10, 25, false), 30);
        assert_eq!(early, Beats::default());
    }

    #[test]
    fn options_take_values_and_refuse_what_they_do_not_know() {
        let args: Vec<String> = ["--secs", "5", "--label", "x"]
            .iter()
            .map(|s| s.to_string())
            .collect();
        let options = Options::parse(&args).unwrap();
        assert_eq!(options.number("secs", 30).unwrap(), 5);
        assert_eq!(options.number("period-us", 8333).unwrap(), 8333);
        assert_eq!(options.text("label"), Some("x"));
        assert!(options.unknown(&["secs", "label"]).is_ok());
        assert!(options.unknown(&["secs"]).is_err());
        assert!(Options::parse(&["--secs".to_string()]).is_err());
        assert!(Options::parse(&["secs".to_string()]).is_err());
    }
}
