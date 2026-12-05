//! Known batch jobs step back by themselves: a build, a compiler or linker
//! and a video encode run at nice 10, under SCHED_BATCH and in the idle I/O
//! class, so that the desktop and the apps in use go first while they run,
//! and they take what is left, which on a busy computer is most of it. Only
//! the user's own processes in app.slice (an app's, a terminal's), so no
//! privilege is needed, as anybody may lower their own processes' priority,
//! and the desktop's own helpers in session.slice (the shell's screen
//! recording, Quick Look's decoders) are left as they are.
//!
//! What steps back is a short list of names (JOBS), not a database of every
//! program: the build drivers with the processes they have started directly
//! (make, ninja, makepkg: the compilers they run live a second or less, too
//! short to be found one by one, and inherit the step back as they start),
//! and the workers that run long enough to be found on their own (rustc:
//! cargo itself does not step back, so that what `cargo run` starts does
//! not, and each rustc it runs steps back as it is found, as do the linkers
//! and C compilers under it, by their own names; the C and C++ compilers
//! and linkers started some other way; ffmpeg, an encode in a terminal
//! too). What a driver starts later inherits it, and
//! keeps it, whoever it runs as and whatever it is: the app `make run`
//! starts, and `makepkg -si`'s `sudo pacman`, run at nice 10, SCHED_BATCH
//! and idle I/O.
//!
//! How they are found, cheaply: the kernel's CPU pressure. A trigger on
//! /proc/pressure/cpu wakes this duty in any two seconds in which tasks
//! waited for a CPU for a tenth of the time (an unprivileged trigger's window
//! is a whole number of two seconds), and only then are the processes looked
//! at, the name and parent in each one's /proc/<pid>/stat, and whose it is
//! asked only of those chosen. A build with fewer jobs than the CPUs has
//! threads makes nothing wait and is left as it is; one that keeps every CPU
//! busy makes its own tasks wait, and steps back within two seconds even
//! alone, which costs it nothing while nothing else wants a CPU (when it
//! starts during another load, see the rests below). A compiler that lives
//! less than that may end before it is found: what a driver starts is
//! caught through the driver, and the rustc that takes a build's time runs
//! long. Asleep on that one descriptor otherwise: no timer, no polling,
//! nothing read at rest. The duty's own thread runs as a batch job too, so
//! its looks never come before the desktop.
//!
//! A load that is not a build (a game, a VM) keeps the pressure up with no
//! job to step back: after a look that finds none, the duty rests 4 s, then
//! 8 at most, before it looks again, and the pace starts again from every
//! two seconds once the pressure has dropped (Pace). The trigger still wakes
//! it during a rest, and the rest ends there if tasks have waited for a CPU
//! since the last wake a quarter of the time more than the load made them
//! wait over its last ten seconds (Rise): a build started during a game can
//! end it, and step back before the rest's end. A load at three quarters or
//! more leaves no room to rise, and its rests are slept out: a build
//! started during one steps back within 8 s and a window. (A trigger set
//! above the load for each rest would wake the duty less, but a new
//! unprivileged trigger fires once or twice in its first windows whatever
//! the pressure: the kernel starts its window from the totals of the
//! privileged triggers' polling, psi_trigger_create's window_reset, which
//! nothing updates when there are none, so those windows count much of the
//! stall since boot. The duty's own trigger, made once, does that only at
//! its start.)
//!
//! A process steps back once, every thread of it, and is never put back: it
//! ends as a batch job. One already at nice 10 or more under SCHED_BATCH or
//! SCHED_IDLE is passed over, and so is one somebody put ahead on purpose: a
//! negative nice, or a real-time policy; a thread put ahead that way in a
//! process that steps back keeps its place too. A process is stepped back
//! only if it is still the one that was looked at (its start time), not
//! another that took its number since.
//!
//! The journal hears, at debug priority, the first process of each job
//! (process group) that steps back, and once the pressure has dropped how
//! many stepped back in how many jobs (Episode): two lines for a build, not
//! one every two seconds while it runs. The pressure may drop for two
//! windows in the middle of a build too (a long link, a configure step):
//! the journal then hears the count so far, and the build's next step back
//! starts a new one. That is the journal's alone: nothing steps forward.
//!
//! The idle I/O class counts only where the disk's scheduler has classes
//! (BFQ, mq-deadline); on an NVMe drive's "none" it changes nothing, and the
//! CPU's share is what matters (docs/performance.md).

use std::collections::{HashMap, HashSet};
use std::ffi::c_int;
use std::fs::{self, File, OpenOptions};
use std::io::{self, Write};
use std::os::fd::AsRawFd;
use std::os::unix::fs::MetadataExt;
use std::path::{Path, PathBuf};
use std::time::{Duration, Instant};

use nova_sd::poll::{poll, sooner, PollFd, POLLPRI};

use crate::common::Context;
use crate::{debug, say};

pub const DUTY: &str = "batch-jobs";

/// The programs that step back, by the name the kernel gives them (at most
/// 15 bytes of the file they run).
#[rustfmt::skip]
pub const JOBS: [&str; 17] = [
    // Build drivers: what they start inherits it.
    "make", "gmake", "ninja", "samu", "makepkg",
    // Compilers and linkers that run long enough to be found by themselves.
    "rustc", "cc1", "cc1plus", "clang", "clang++",
    "ld", "ld.bfd", "ld.gold", "ld.lld", "lld", "mold",
    // Encodes.
    "ffmpeg",
];

/// The nice level a batch job runs at: a tenth of the share of a process at
/// the default 0 (weights 110 against 1024).
pub const NICE: i32 = 10;
/// Tasks waiting for a CPU for 200 ms of a two-second window (an
/// unprivileged trigger's is a whole number of two seconds).
const TRIGGER: &[u8] = b"some 200000 2000000\0";
/// A rest ends once tasks wait for a CPU a quarter of the time more than
/// during the load it rests from.
const RISE: f64 = 0.25;
/// The trigger fires once a window while the pressure lasts: two windows
/// without it, and the load is over.
const QUIET: Duration = Duration::from_secs(4);
/// The first rest after a look that found no job, and the longest: a build
/// started during a load that leaves no room to rise steps back within it.
const FIRST: Duration = Duration::from_secs(4);
const LONGEST: Duration = Duration::from_secs(8);

const SCHED_BATCH: c_int = 3;
const SCHED_IDLE: c_int = 5;
// x86-64's system call number (the C library has no wrapper); Nova builds
// for x86-64 alone.
#[cfg(target_arch = "x86_64")]
const SYS_IOPRIO_SET: i64 = 251;
const IOPRIO_WHO_PROCESS: i64 = 1;
const IOPRIO_IDLE: i64 = 3 << 13;

#[repr(C)]
struct SchedParam {
    priority: c_int,
}

extern "C" {
    fn setpriority(which: c_int, who: u32, nice: c_int) -> c_int;
    fn sched_setscheduler(pid: c_int, policy: c_int, param: *const SchedParam) -> c_int;
    fn syscall(number: i64, ...) -> i64;
    fn getuid() -> u32;
}

/// A process as /proc/<pid>/stat has it.
#[derive(Debug, Clone, PartialEq)]
pub struct Proc {
    pub pid: u32,
    pub ppid: u32,
    /// Its process group: a shell's job.
    pub group: u32,
    pub name: String,
    pub nice: i32,
    pub policy: i32,
    /// When it started, in clock ticks since boot: with the pid, which
    /// process this is.
    pub start: u64,
}

/// /proc/<pid>/stat: the name between the first "(" and the last ")", then
/// the fields from the state on (ppid the 4th, the process group the 5th,
/// nice the 19th, the start time the 22nd, policy the 41st).
pub fn parse_stat(pid: u32, stat: &str) -> Option<Proc> {
    let open = stat.find('(')?;
    let close = stat.rfind(')')?;
    let name = stat.get(open + 1..close)?.to_owned();
    let fields: Vec<&str> = stat.get(close + 1..)?.split_whitespace().collect();
    let field = |n: usize| fields.get(n - 3)?.parse::<i64>().ok();
    Some(Proc {
        pid,
        ppid: field(4)? as u32,
        group: field(5)? as u32,
        name,
        nice: field(19)? as i32,
        policy: field(41)? as i32,
        start: field(22)? as u64,
    })
}

/// Whether <name> is a batch job's.
pub fn is_job(name: &str) -> bool {
    JOBS.contains(&name)
}

/// Whether <p> was put ahead on purpose: a negative nice; SCHED_FIFO,
/// SCHED_RR or SCHED_DEADLINE.
fn ahead(p: &Proc) -> bool {
    p.nice < 0 || matches!(p.policy, 1 | 2 | 6)
}

/// Whether <p> has stepped back already, or was put ahead on purpose.
fn settled(p: &Proc) -> bool {
    ahead(p) || (p.nice >= NICE && (p.policy == SCHED_BATCH || p.policy == SCHED_IDLE))
}

/// The processes of <procs> that are to step back now: each batch job, and
/// what a build driver among them started before it stepped back (started
/// after, it inherits), that has not already.
pub fn to_step_back(procs: &[Proc]) -> Vec<u32> {
    let mut children: std::collections::HashMap<u32, Vec<&Proc>> = Default::default();
    for p in procs {
        children.entry(p.ppid).or_default().push(p);
    }
    let mut chosen = Vec::new();
    let mut seen = std::collections::HashSet::new();
    let mut stack: Vec<&Proc> = procs.iter().filter(|p| is_job(&p.name)).collect();
    while let Some(p) = stack.pop() {
        if !seen.insert(p.pid) {
            continue;
        }
        if !settled(p) {
            chosen.push(p.pid);
        }
        // Only a driver's children come with it: what rustc or ffmpeg
        // starts is its own business.
        if matches!(
            p.name.as_str(),
            "make" | "gmake" | "ninja" | "samu" | "makepkg"
        ) {
            if let Some(kids) = children.get(&p.pid) {
                stack.extend(kids.iter().copied());
            }
        }
    }
    chosen.sort_unstable();
    chosen
}

/// Every process under <proc>, whoever's: only a name and a parent are
/// read, one file each, and whose it is and where it runs only for what is
/// chosen (steps_back_here).
pub fn processes(proc: &Path) -> Vec<Proc> {
    let Ok(entries) = fs::read_dir(proc) else {
        return Vec::new();
    };
    entries
        .flatten()
        .filter_map(|e| {
            let pid: u32 = e.file_name().to_str()?.parse().ok()?;
            let stat = fs::read_to_string(e.path().join("stat")).ok()?;
            parse_stat(pid, &stat)
        })
        .collect()
}

/// Whether process <pid> is <uid>'s and runs in its app.slice, as an app's
/// or a terminal's does; not in session.slice, where the desktop's own
/// helpers run.
fn steps_back_here(proc: &Path, pid: u32, uid: u32) -> bool {
    let dir = proc.join(pid.to_string());
    let apps = format!("/user.slice/user-{uid}.slice/user@{uid}.service/app.slice/");
    fs::metadata(&dir).is_ok_and(|m| m.uid() == uid)
        && fs::read_to_string(dir.join("cgroup")).is_ok_and(|c| {
            c.lines()
                .filter_map(|l| l.strip_prefix("0::"))
                .any(|path| path.starts_with(&apps))
        })
}

/// Puts every thread of process <pid>, started at <start>, at nice 10 (or
/// the nice it has above that), SCHED_BATCH (or the SCHED_IDLE it has) and
/// the idle I/O class, but for a thread put ahead on purpose. Whether it
/// tried (a thread that ends meanwhile is passed over): a process that ended
/// meanwhile is no error, nor one that took its number since, and neither is
/// tried.
pub fn step_back(proc: &Path, pid: u32, start: u64) -> io::Result<bool> {
    let dir = proc.join(pid.to_string());
    let now = fs::read_to_string(dir.join("stat"))
        .ok()
        .and_then(|s| parse_stat(pid, &s));
    if now.is_none_or(|p| p.start != start) {
        return Ok(false);
    }
    let tasks = match fs::read_dir(dir.join("task")) {
        Ok(tasks) => tasks,
        Err(e) if e.kind() == io::ErrorKind::NotFound => return Ok(false),
        Err(e) => return Err(e),
    };
    for task in tasks.flatten() {
        let Some(tid) = task
            .file_name()
            .to_str()
            .and_then(|t| t.parse::<u32>().ok())
        else {
            continue;
        };
        let Some(now) = fs::read_to_string(task.path().join("stat"))
            .ok()
            .and_then(|s| parse_stat(tid, &s))
        else {
            continue;
        };
        if ahead(&now) {
            continue;
        }
        if now.nice < NICE {
            // PRIO_PROCESS with a thread's id: that thread alone.
            // SAFETY: no pointers.
            unsafe { setpriority(0, tid, NICE) };
        }
        if now.policy != SCHED_BATCH && now.policy != SCHED_IDLE {
            let param = SchedParam { priority: 0 };
            // SAFETY: a valid sched_param.
            unsafe { sched_setscheduler(tid as c_int, SCHED_BATCH, &param) };
        }
        // SAFETY: no pointers.
        unsafe { syscall(SYS_IOPRIO_SET, IOPRIO_WHO_PROCESS, tid as i64, IOPRIO_IDLE) };
    }
    Ok(true)
}

/// What one look found: whether the user's apps run a batch job at all,
/// and the processes it stepped back.
#[derive(Debug, Default, PartialEq)]
pub struct Look {
    pub jobs: bool,
    pub stepped: Vec<Proc>,
}

/// One look at the processes: each batch job of the user's apps steps back.
pub fn sweep(proc: &Path, uid: u32) -> Look {
    let procs = processes(proc);
    let by_pid: HashMap<u32, &Proc> = procs.iter().map(|p| (p.pid, p)).collect();
    let mut look = Look {
        jobs: procs
            .iter()
            .any(|p| is_job(&p.name) && steps_back_here(proc, p.pid, uid)),
        stepped: Vec::new(),
    };
    for pid in to_step_back(&procs) {
        let Some(p) = by_pid.get(&pid) else { continue };
        if steps_back_here(proc, pid, uid) && step_back(proc, pid, p.start).is_ok_and(|did| did) {
            look.stepped.push((*p).clone());
        }
    }
    look
}

/// How often the processes are looked at while the pressure lasts: at each
/// window the trigger fires in while the user's apps run a batch job; after
/// a look that found none (the load is a game's, a VM's), not before a rest
/// of 4 s, then 8 at most; from the start again once the load is over.
#[derive(Debug, Default)]
pub struct Pace {
    wait: Duration,
    rest: Option<Duration>,
    loaded: bool,
}

impl Pace {
    /// A look found a job (<jobs>) or none.
    pub fn looked(&mut self, jobs: bool) {
        self.loaded = true;
        self.wait = if jobs {
            Duration::ZERO
        } else {
            (self.wait * 2).clamp(FIRST, LONGEST)
        };
        self.rest = (!jobs).then_some(self.wait);
    }

    /// The rest due before the trigger is heard again, if any: once.
    pub fn rest(&mut self) -> Option<Duration> {
        self.rest.take()
    }

    /// How long the trigger may stay quiet before the load counts as over:
    /// for ever at rest.
    pub fn quiet(&self) -> Option<Duration> {
        self.loaded.then_some(QUIET)
    }
}

/// What the journal hears of one load: the first process of each job that
/// steps back, then how many did once it is over.
#[derive(Debug, Default)]
pub struct Episode {
    groups: HashSet<u32>,
    stepped: usize,
}

impl Episode {
    /// The lines for what a look stepped back: one for a job's first.
    pub fn stepped(&mut self, stepped: &[Proc]) -> Vec<String> {
        self.stepped += stepped.len();
        stepped
            .iter()
            .filter(|p| self.groups.insert(p.group))
            .map(|p| format!("{} {} steps back, and its job with it", p.name, p.pid))
            .collect()
    }

    /// The load is over: how many stepped back, if any; and a new episode.
    pub fn over(&mut self) -> Option<String> {
        let line = (self.stepped > 0).then(|| {
            format!(
                "the load is over: {} of {} stepped back",
                count(self.stepped, "process", "processes"),
                count(self.groups.len(), "job", "jobs")
            )
        });
        *self = Episode::default();
        line
    }
}

/// <n> of <one> or of <many>: "1 job", "2 jobs".
fn count(n: usize, one: &str, many: &str) -> String {
    format!("{n} {}", if n == 1 { one } else { many })
}

/// Puts the calling thread at nice 10 and SCHED_BATCH.
fn step_back_this_thread() {
    // SAFETY: no pointers; 0 is the calling thread for both.
    unsafe { setpriority(0, 0, NICE) };
    let param = SchedParam { priority: 0 };
    // SAFETY: a valid sched_param.
    unsafe { sched_setscheduler(0, SCHED_BATCH, &param) };
}

/// The CPU pressure trigger: readable (POLLPRI) once tasks have waited for
/// a CPU for 200 ms of a two-second window.
fn trigger(path: &Path) -> io::Result<File> {
    let mut file = OpenOptions::new().read(true).write(true).open(path)?;
    file.write_all(TRIGGER)?;
    Ok(file)
}

/// From /proc/pressure/cpu's <text>: the share of the last ten seconds in
/// which tasks waited for a CPU (avg10, 0 to 1), and how long they have
/// waited since boot (total).
pub fn stall(text: &str) -> Option<(f64, Duration)> {
    let some = text.lines().find_map(|line| line.strip_prefix("some "))?;
    let field = |name: &str| {
        some.split_whitespace()
            .find_map(|field| field.strip_prefix(name))
    };
    let avg10 = field("avg10=")?
        .parse::<f64>()
        .ok()
        .filter(|a| a.is_finite())?;
    let total: u64 = field("total=")?.parse().ok()?;
    Some((
        (avg10 / 100.0).clamp(0.0, 1.0),
        Duration::from_micros(total),
    ))
}

/// Whether tasks that waited for a CPU for <waited> of <elapsed> waited a
/// quarter of the time more than during a load at <level>. No time, no rise.
pub fn rose(level: f64, waited: Duration, elapsed: Duration) -> bool {
    !elapsed.is_zero() && waited.as_secs_f64() >= (level + RISE) * elapsed.as_secs_f64()
}

/// A rest from a load, watched for a rise at the trigger's wakes: the load's
/// share, and how long tasks had waited at the last wake that counted, and
/// when.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct Rise {
    level: f64,
    waited: Duration,
    since: Instant,
}

impl Rise {
    /// A rest that starts at <now> from what the pressure file says
    /// (<stall>, none if it could not be read). None when there is nothing
    /// to watch: nothing read, or a load at three quarters or more, which
    /// leaves no room to rise.
    pub fn new(stall: Option<(f64, Duration)>, now: Instant) -> Option<Rise> {
        let (level, waited) = stall?;
        (level + RISE < 1.0).then_some(Rise {
            level,
            waited,
            since: now,
        })
    }

    /// The trigger woke the rest at <now>, and the pressure file says
    /// <stall>: whether the rest ends. A wake less than a second after the
    /// last that counted is no measure (one the trigger kept from before
    /// the rest, or a new trigger's first), nor one with nothing read; a
    /// total that went back is no rise, and is measured from.
    pub fn woke(&mut self, stall: Option<(f64, Duration)>, now: Instant) -> bool {
        let elapsed = now.saturating_duration_since(self.since);
        if elapsed < Duration::from_secs(1) {
            return false;
        }
        let Some((_, total)) = stall else {
            return false;
        };
        if rose(self.level, total.saturating_sub(self.waited), elapsed) {
            return true;
        }
        (self.waited, self.since) = (total, now);
        false
    }
}

/// What the duty waits on.
trait Pressure {
    /// Waits up to <wait> (for ever, for none) for the trigger: whether it
    /// fired.
    fn fired(&mut self, wait: Option<Duration>) -> Result<bool, String>;
    /// Rests up to <rest> from a load a look found no job in, and less if
    /// the pressure rises over it meanwhile.
    fn rest(&mut self, rest: Duration) -> Result<(), String>;
}

/// The CPU pressure trigger, and the file it is on.
struct Trigger {
    file: File,
    path: PathBuf,
    /// A rest ended on the trigger: what it said is still to be heard.
    risen: bool,
}

impl Trigger {
    fn new(path: &Path) -> io::Result<Trigger> {
        Ok(Trigger {
            file: trigger(path)?,
            path: path.to_owned(),
            risen: false,
        })
    }

    fn stall(&self) -> Option<(f64, Duration)> {
        stall(&fs::read_to_string(&self.path).ok()?)
    }
}

impl Pressure for Trigger {
    fn fired(&mut self, wait: Option<Duration>) -> Result<bool, String> {
        if std::mem::take(&mut self.risen) {
            return Ok(true);
        }
        // POLLPRI: the trigger fired; POLLERR: the file went away.
        let mut fds = [PollFd::new(self.file.as_raw_fd(), POLLPRI)];
        let ready = poll(&mut fds, wait).map_err(|e| format!("could not wait: {e}"))?;
        if fds[0].broken() {
            return Err("the CPU pressure trigger went away".into());
        }
        Ok(ready > 0)
    }

    fn rest(&mut self, rest: Duration) -> Result<(), String> {
        let start = Instant::now();
        let Some(mut rise) = Rise::new(self.stall(), start) else {
            // No room to rise, or the pressure file could not be read: the
            // rest is slept out, and the trigger keeps what it hears
            // meanwhile.
            std::thread::sleep(rest);
            return Ok(());
        };
        loop {
            let left = (start + rest).saturating_duration_since(Instant::now());
            if left.is_zero() {
                return Ok(());
            }
            if self.fired(Some(left))? && rise.woke(self.stall(), Instant::now()) {
                self.risen = true;
                return Ok(());
            }
        }
    }
}

pub fn run(ctx: &Context) -> Result<(), String> {
    let path = ctx.proc.join("pressure/cpu");
    let mut pressure = match Trigger::new(&path) {
        Ok(trigger) => trigger,
        Err(e) => {
            // A kernel without pressure information, or one that refuses an
            // unprivileged trigger: nothing steps back, and nothing else is lost.
            say!(DUTY, "no CPU pressure to wait on ({}: {e})", path.display());
            return Ok(());
        }
    };
    step_back_this_thread();
    // SAFETY: no arguments; it cannot fail.
    let uid = unsafe { getuid() };
    let episode = std::cell::RefCell::new(Episode::default());
    follow(
        &mut pressure,
        true,
        None,
        || {
            let look = sweep(&ctx.proc, uid);
            for line in episode.borrow_mut().stepped(&look.stepped) {
                debug!(DUTY, "{line}");
            }
            look.jobs
        },
        || {
            if let Some(line) = episode.borrow_mut().over() {
                debug!(DUTY, "{line}");
            }
        },
    )
    .map(|_| ())
}

/// Waits on <pressure> and calls <look> (which says whether it found a job)
/// while the pressure lasts, at the Pace if <paced>, and <over> each time it
/// ends; until <deadline>, if any. How many looks.
fn follow(
    pressure: &mut impl Pressure,
    paced: bool,
    deadline: Option<Instant>,
    mut look: impl FnMut() -> bool,
    mut over: impl FnMut(),
) -> Result<usize, String> {
    let mut pace = Pace::default();
    let mut looks = 0;
    loop {
        let left = deadline.map(|d| d.saturating_duration_since(Instant::now()));
        if left.is_some_and(|l| l.is_zero()) {
            return Ok(looks);
        }
        // Resting from a load that is not a build: the trigger keeps what
        // it heard meanwhile, and says it once the rest is over.
        if let Some(rest) = pace.rest() {
            pressure.rest(left.map_or(rest, |l| rest.min(l)))?;
            continue;
        }
        if !pressure.fired(sooner(pace.quiet(), left))? {
            // Quiet for two windows: the load is over.
            if pace.quiet().is_some() && left.is_none_or(|l| l > QUIET) {
                over();
                pace = Pace::default();
            }
            continue;
        }
        looks += 1;
        let jobs = look();
        if paced {
            pace.looked(jobs);
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::process::{Command, Stdio};

    fn proc(pid: u32, ppid: u32, name: &str, nice: i32, policy: i32) -> Proc {
        Proc {
            pid,
            ppid,
            group: pid,
            name: name.into(),
            nice,
            policy,
            start: 0,
        }
    }

    #[test]
    fn stat_is_read_with_a_name_that_holds_spaces_and_brackets() {
        let stat = "4242 (cc1 (x) y) R 4000 4242 4000 0 -1 4194560 100 0 0 0 7 1 0 0 \
                    20 0 1 0 12345 1000 100 18446744073709551615 0 0 0 0 0 0 0 0 0 0 0 0 \
                    17 3 0 0 0 0 0";
        assert_eq!(
            parse_stat(4242, stat),
            Some(Proc {
                start: 12345,
                ..proc(4242, 4000, "cc1 (x) y", 0, 0)
            })
        );
        let niced = stat
            .replace(" 20 0 1 0 ", " 30 10 1 0 ")
            .replace(" 17 3 0 0 0 0 0", " 17 3 0 3 0 0 0");
        assert_eq!(
            parse_stat(1, &niced).map(|p| (p.nice, p.policy)),
            Some((10, 3))
        );
        assert_eq!(parse_stat(1, "garbage"), None);
    }

    #[test]
    fn a_driver_steps_back_with_what_it_started_and_a_worker_alone() {
        let procs = [
            proc(1, 0, "bash", 0, 0),
            // make, what it started, and what that started: a job by itself,
            // or not (as, which comes along only once sh has stepped back,
            // as it starts).
            proc(10, 1, "make", 0, 0),
            proc(11, 10, "sh", 0, 0),
            proc(12, 11, "cc1", 0, 0),
            proc(13, 11, "as", 0, 0),
            // cargo is left alone, and what it runs other than rustc too.
            proc(20, 1, "cargo", 0, 0),
            proc(21, 20, "rustc", 0, 0),
            proc(22, 20, "my-app", 0, 0),
            // ffmpeg, and what it started is its own business.
            proc(30, 1, "ffmpeg", 0, 0),
            proc(31, 30, "helper", 0, 0),
            // Stepped back already, or put ahead on purpose.
            proc(40, 1, "rustc", 10, SCHED_BATCH),
            proc(41, 1, "rustc", 15, SCHED_IDLE),
            proc(42, 1, "ld", -5, 0),
            proc(44, 1, "ffmpeg", 0, 2),
            // A driver stepped back already, and what it started before.
            proc(60, 1, "make", 10, SCHED_BATCH),
            proc(61, 60, "cc1", 0, 0),
            proc(62, 60, "sh", 10, SCHED_BATCH),
            // At nice 10 but not a batch job yet (nova-heavy's): still chosen.
            proc(43, 1, "ninja", 10, 0),
            proc(50, 1, "chrome", 0, 0),
        ];
        assert_eq!(to_step_back(&procs), vec![10, 11, 12, 21, 30, 43, 61]);
        assert!(is_job("cc1plus") && is_job("makepkg") && !is_job("cargo") && !is_job("bash"));
    }

    /// Not a test by itself: the job of several threads the next test
    /// starts, this test program run by the name "ffmpeg" with NOVA_BATCH_JOB.
    #[test]
    fn a_job_of_threads() {
        if std::env::var_os("NOVA_BATCH_JOB").is_none() {
            // lint-patterns: returned the next test's job, run as ffmpeg with NOVA_BATCH_JOB
            return;
        }
        let threads: Vec<_> = (0..3)
            .map(|_| std::thread::spawn(|| std::thread::sleep(std::time::Duration::from_secs(30))))
            .collect();
        for thread in threads {
            let _ = thread.join();
        }
    }

    /// Thread <tid>'s I/O class (3 is idle).
    fn io_class(tid: u32) -> i64 {
        // SAFETY: no pointers. 252 is x86-64's ioprio_get.
        (unsafe { syscall(252, IOPRIO_WHO_PROCESS, tid as i64) }) >> 13
    }

    fn threads(proc: &Path, pid: u32) -> Vec<Proc> {
        fs::read_dir(proc.join(pid.to_string()).join("task"))
            .map(|tasks| {
                tasks
                    .flatten()
                    .filter_map(|t| {
                        let tid = t.file_name().to_str()?.parse().ok()?;
                        parse_stat(tid, &fs::read_to_string(t.path().join("stat")).ok()?)
                    })
                    .collect()
            })
            .unwrap_or_default()
    }

    #[test]
    fn a_job_steps_back_every_thread_of_it_and_then_counts_as_settled() {
        // A child of the test's own, of four threads or more, by a job's name.
        let dir = nova_sd::testing::scratch("batch");
        let job = dir.join("ffmpeg");
        std::os::unix::fs::symlink(std::env::current_exe().unwrap(), &job).unwrap();
        let mut child = Command::new(&job)
            .args([
                "--exact",
                "batch::tests::a_job_of_threads",
                "--test-threads",
                "1",
            ])
            .env("NOVA_BATCH_JOB", "1")
            .stdin(Stdio::null())
            .stdout(Stdio::null())
            .spawn()
            .unwrap();
        let pid = child.id();
        let proc = Path::new("/proc");
        // Only the test's own child is looked at: the computer's other
        // processes are never touched here.
        let mine = || -> Vec<Proc> {
            processes(proc)
                .into_iter()
                .filter(|p| p.pid == pid)
                .collect()
        };
        crate::testing::wait_until("the job's threads started", || {
            mine().first().is_some_and(|p| p.name == "ffmpeg") && threads(proc, pid).len() >= 4
        });
        // It inherits how the test runs: stepped back already when the test
        // does (a package's check() under a build that stepped back), not
        // chosen again then.
        let before = mine().remove(0);
        let expected = if settled(&before) { vec![] } else { vec![pid] };
        assert_eq!(to_step_back(&mine()), expected);
        // Another process by its number (another start): left alone, and
        // not counted as stepped back.
        assert!(!step_back(proc, pid, before.start + 1).unwrap());
        assert_eq!(mine().remove(0).nice, before.nice);
        assert!(step_back(proc, pid, before.start).unwrap());
        for thread in threads(proc, pid) {
            assert!(
                thread.nice >= NICE,
                "thread {} at nice {}",
                thread.pid,
                thread.nice
            );
            assert!(
                thread.policy == SCHED_BATCH || thread.policy == SCHED_IDLE,
                "thread {} under policy {}",
                thread.pid,
                thread.policy
            );
            assert_eq!(io_class(thread.pid), 3, "thread {}", thread.pid);
        }
        assert!(to_step_back(&mine()).is_empty());
        let _ = child.kill();
        let _ = child.wait();
        // One that is gone is no error, and does not step back.
        assert!(!step_back(proc, pid, before.start).unwrap());
    }

    #[test]
    fn a_load_without_a_job_is_looked_at_less_and_less_until_it_is_over() {
        let s = Duration::from_secs;
        let mut pace = Pace::default();
        // At rest: the trigger is waited for as long as it takes.
        assert_eq!(pace.quiet(), None);
        assert_eq!(pace.rest(), None);
        // A build: a look at every window.
        pace.looked(true);
        assert_eq!(pace.rest(), None);
        assert_eq!(pace.quiet(), Some(QUIET));
        // A game's load: a rest of 4 s, then 8 at most, each taken once.
        let mut rests = Vec::new();
        for _ in 0..4 {
            pace.looked(false);
            rests.push(pace.rest().unwrap());
            assert_eq!(pace.rest(), None);
        }
        assert_eq!(rests, [s(4), s(8), s(8), s(8)]);
        // A build again: every window again.
        pace.looked(true);
        assert_eq!(pace.rest(), None);
        pace.looked(false);
        assert_eq!(pace.rest(), Some(s(4)));
    }

    /// A trigger of the test's own: whether it fires, wait after wait, until
    /// it has no more to say. A rest ends at once, as one the pressure rises
    /// in does. What is asked of it goes in <heard>.
    struct Script<'a> {
        fires: std::collections::VecDeque<bool>,
        heard: &'a std::cell::RefCell<Vec<String>>,
    }

    impl Pressure for Script<'_> {
        fn fired(&mut self, wait: Option<Duration>) -> Result<bool, String> {
            let fired = self.fires.pop_front().ok_or("nothing more")?;
            self.heard.borrow_mut().push(format!(
                "trigger, within {}: {}",
                wait.map_or("ever".into(), |w| format!("{} s", w.as_secs())),
                if fired { "fired" } else { "quiet" }
            ));
            Ok(fired)
        }

        fn rest(&mut self, rest: Duration) -> Result<(), String> {
            self.heard
                .borrow_mut()
                .push(format!("rest of {} s, ended by a rise", rest.as_secs()));
            Ok(())
        }
    }

    #[test]
    fn a_trigger_during_a_rest_is_heard_when_the_rest_ends() {
        let heard = std::cell::RefCell::new(Vec::new());
        // A game's load: a look finds no job. A build starts during the
        // rest that follows, and the pressure rises over the game's: the
        // trigger fired meanwhile, and the next look is at once, not after
        // another rest. Then the build ends.
        let mut pressure = Script {
            fires: [true, true, true, false].into(),
            heard: &heard,
        };
        let mut jobs = [false, true, true].into_iter();
        let looks = follow(
            &mut pressure,
            true,
            None,
            || {
                let job = jobs.next().unwrap();
                heard
                    .borrow_mut()
                    .push(format!("look: {}", if job { "a job" } else { "none" }));
                job
            },
            || heard.borrow_mut().push("the load is over".into()),
        );
        assert_eq!(looks, Err("nothing more".into()));
        assert_eq!(
            *heard.borrow(),
            [
                "trigger, within ever: fired",
                "look: none",
                "rest of 4 s, ended by a rise",
                "trigger, within 4 s: fired",
                "look: a job",
                "trigger, within 4 s: fired",
                "look: a job",
                "trigger, within 4 s: quiet",
                "the load is over",
            ]
        );
    }

    #[test]
    fn the_pressure_file_says_the_loads_share_and_how_long_tasks_waited() {
        let us = Duration::from_micros;
        assert_eq!(
            stall(
                "some avg10=16.00 avg60=10.00 avg300=5.00 total=123456\n\
                 full avg10=0.00 avg60=0.00 avg300=0.00 total=0\n"
            ),
            Some((0.16, us(123456)))
        );
        // Its fields in any order, and no "full" line.
        assert_eq!(
            stall("some total=7 avg300=0 avg60=0 avg10=2.50\n"),
            Some((0.025, us(7)))
        );
        // A share beyond 0 to 100 is held to it; one that is no number, or
        // a total below zero, is nothing read.
        assert_eq!(stall("some avg10=150.00 total=5\n"), Some((1.0, us(5))));
        assert_eq!(stall("some avg10=-3 total=5\n"), Some((0.0, us(5))));
        assert_eq!(stall("some avg10=nan total=5\n"), None);
        assert_eq!(stall("some avg10=1.00 total=-1\n"), None);
        assert_eq!(
            stall("some avg10=1.00 total=18446744073709551615\n"),
            Some((0.01, us(u64::MAX)))
        );
        assert_eq!(stall("garbage"), None);
        assert_eq!(stall(""), None);
    }

    #[test]
    fn a_rise_is_a_quarter_of_the_time_more_than_the_load_made_tasks_wait() {
        let ms = Duration::from_millis;
        // A load at 16%: 830 ms of two seconds is a rise (41% is 820 ms),
        // 800 ms is not.
        assert!(rose(0.16, ms(830), ms(2000)));
        assert!(!rose(0.16, ms(800), ms(2000)));
        // At 40%, 40% again is no rise, 67% is; so is 66% of a second.
        assert!(!rose(0.40, ms(800), ms(2000)));
        assert!(rose(0.40, ms(1340), ms(2000)));
        assert!(rose(0.40, ms(660), ms(1000)));
        // Points of the share, not a ratio: at 5%, twice as much is no
        // rise, seven times as much is.
        assert!(!rose(0.05, ms(200), ms(2000)));
        assert!(rose(0.05, ms(700), ms(2000)));
        // At 80%, even all the time is no rise; and no time is none.
        assert!(!rose(0.80, ms(2000), ms(2000)));
        assert!(!rose(0.50, Duration::ZERO, Duration::ZERO));
    }

    #[test]
    fn a_rest_ends_at_a_wake_a_second_or_more_after_the_last_once_the_pressure_rises() {
        let t = Instant::now();
        let ms = Duration::from_millis;
        let at = |level: f64, total: u64| Some((level, ms(total)));
        // Nothing to watch: a load at three quarters or more, or nothing
        // read. The rest is slept out.
        assert_eq!(Rise::new(at(0.75, 0), t), None);
        assert_eq!(Rise::new(None, t), None);
        assert!(Rise::new(at(0.74, 0), t).is_some());
        // A load at 40%, with 10 s waited since boot.
        let mut rise = Rise::new(at(0.40, 10_000), t).unwrap();
        // A wake within a second of the rest's start (one the trigger kept,
        // or a new trigger's first, which counts the stall since boot): no
        // measure, however much it says.
        assert!(!rise.woke(at(0.40, 60_000), t + ms(300)));
        // The load as it was: 40% of the next two seconds.
        assert!(!rise.woke(at(0.40, 10_800), t + ms(2000)));
        // Nothing read: the rest goes on, measured from the last wake that
        // counted.
        assert!(!rise.woke(None, t + ms(4000)));
        // 60% of the four seconds since: no rise yet. The share is the
        // load's at the rest's start, whatever avg10 says since.
        assert!(!rise.woke(at(0.10, 13_200), t + ms(6000)));
        // A total that went back: no rise, and measured from there.
        assert!(!rise.woke(at(0.40, 12_000), t + ms(8000)));
        // 70% of the next two seconds: the rest ends.
        assert!(rise.woke(at(0.40, 13_400), t + ms(10_000)));
    }

    #[test]
    fn the_journal_hears_a_jobs_first_step_back_and_once_the_load_is_over() {
        let mut episode = Episode::default();
        let cargo = |pid, name: &str| Proc {
            group: 500,
            ..proc(pid, 500, name, 0, 0)
        };
        let make = |pid, name: &str| Proc {
            group: 900,
            ..proc(pid, 900, name, 0, 0)
        };
        assert_eq!(
            episode.stepped(&[cargo(501, "rustc"), cargo(502, "rustc")]),
            ["rustc 501 steps back, and its job with it"]
        );
        // The same job's next compilers, look after look: nothing more.
        assert!(episode.stepped(&[cargo(503, "rustc")]).is_empty());
        assert!(episode.stepped(&[]).is_empty());
        assert_eq!(
            episode.stepped(&[make(901, "make"), cargo(504, "rustc")]),
            ["make 901 steps back, and its job with it"]
        );
        assert_eq!(
            episode.over().as_deref(),
            Some("the load is over: 5 processes of 2 jobs stepped back")
        );
        // A load in which nothing stepped back says nothing; the next
        // load's first steps back are heard again.
        assert_eq!(episode.over(), None);
        assert_eq!(episode.stepped(&[cargo(505, "rustc")]).len(), 1);
        assert_eq!(
            episode.over().as_deref(),
            Some("the load is over: 1 process of 1 job stepped back")
        );
    }

    #[test]
    fn only_a_job_in_the_users_app_slice_steps_back() {
        // A /proc of the test's own: each process's folder (the test's, so
        // the user's) and its cgroup.
        let dir = nova_sd::testing::scratch("batch-cgroup");
        // SAFETY: no arguments.
        let uid = unsafe { getuid() };
        let manager = format!("/user.slice/user-{uid}.slice/user@{uid}.service");
        let other = format!("/user.slice/user-{0}.slice/user@{0}.service", uid + 1);
        for (pid, cgroup) in [
            (
                1,
                format!("{manager}/app.slice/app-graphical.slice/app-Hyprland-foot-1a.scope"),
            ),
            (
                2,
                format!("{manager}/app.slice/app-flatpak-org.gimp.GIMP-1234.scope/sub"),
            ),
            (
                3,
                format!("{manager}/session.slice/wayland-wm@hyprland.desktop.service"),
            ),
            (4, "/system.slice/sshd.service".into()),
            (5, format!("{other}/app.slice/app-x.scope")),
        ] {
            let at = dir.join(pid.to_string());
            fs::create_dir_all(&at).unwrap();
            fs::write(at.join("cgroup"), format!("0::{cgroup}\n")).unwrap();
        }
        assert!(steps_back_here(&dir, 1, uid));
        assert!(steps_back_here(&dir, 2, uid));
        // The desktop's own helpers (the shell's screen recording, Quick
        // Look's decoders), another's, a system service's, one that is gone.
        assert!(!steps_back_here(&dir, 3, uid));
        assert!(!steps_back_here(&dir, 4, uid));
        assert!(!steps_back_here(&dir, 5, uid));
        assert!(!steps_back_here(&dir, 6, uid));
    }

    #[test]
    fn without_cpu_pressure_to_wait_on_the_duty_ends_and_steps_nothing_back() {
        let dir = nova_sd::testing::scratch("batch-no-pressure");
        let mut ctx = crate::testing::context(&dir);
        // A /proc with no pressure/cpu, as a kernel without PSI has it.
        ctx.proc = dir.join("proc");
        assert_eq!(run(&ctx), Ok(()));
    }

    /// Runs <f> while two threads a CPU spin on four CPUs, from <after> on,
    /// at SCHED_IDLE: a load that is not a build, as a game's or a VM's,
    /// that gives way to everything else.
    fn under_load<R>(after: Duration, f: impl FnOnce() -> R) -> R {
        use std::sync::atomic::{AtomicBool, Ordering};
        extern "C" {
            fn sched_setaffinity(pid: c_int, size: usize, mask: *const u64) -> c_int;
        }
        /// Stops the threads however <f> ends, a panic too.
        struct Stop<'a>(&'a AtomicBool);
        impl Drop for Stop<'_> {
            fn drop(&mut self) {
                self.0.store(true, Ordering::Relaxed);
            }
        }
        let stop = AtomicBool::new(false);
        std::thread::scope(|scope| {
            for n in 0..8 {
                let stop = &stop;
                scope.spawn(move || {
                    let mask = 1u64 << (n / 2);
                    let param = SchedParam { priority: 0 };
                    // SAFETY: a mask of 8 bytes; a valid sched_param.
                    unsafe { sched_setaffinity(0, 8, &mask) };
                    unsafe { sched_setscheduler(0, SCHED_IDLE, &param) };
                    std::thread::sleep(after);
                    while !stop.load(Ordering::Relaxed) {
                        std::hint::spin_loop();
                    }
                });
            }
            let _stop = Stop(&stop);
            f()
        })
    }

    /// What a minute of CPU pressure that is not a build costs, at the pace
    /// and at every window as before it, by hand:
    /// `cargo test -p nova-sessiond batch::tests::what_pressure_without_a_job_costs -- --ignored --nocapture`.
    /// The load is under_load's, for both minutes alike; the looks read and
    /// choose, and step nothing back.
    #[test]
    #[ignore = "loads this computer"]
    fn what_pressure_without_a_job_costs() {
        extern "C" {
            fn getrusage(who: c_int, usage: *mut [i64; 18]) -> c_int;
        }
        // This thread's CPU time (RUSAGE_THREAD).
        let cpu = || {
            let mut usage = [0i64; 18];
            // SAFETY: a buffer of struct rusage's size on x86-64.
            unsafe { getrusage(1, &mut usage) };
            Duration::from_micros(
                (usage[0] * 1_000_000 + usage[1] + usage[2] * 1_000_000 + usage[3]) as u64,
            )
        };
        let proc = Path::new("/proc");
        let secs = std::env::var("NOVA_BATCH_SECS")
            .ok()
            .and_then(|s| s.parse().ok())
            .unwrap_or(60);
        under_load(Duration::ZERO, || {
            // The load's pressure settles first.
            std::thread::sleep(Duration::from_secs(10));
            for paced in [false, true] {
                let mut pressure = Trigger::new(&proc.join("pressure/cpu")).unwrap();
                let before = cpu();
                let looks = follow(
                    &mut pressure,
                    paced,
                    Some(Instant::now() + Duration::from_secs(secs)),
                    || {
                        let _ = to_step_back(&processes(proc));
                        false
                    },
                    || {},
                )
                .unwrap();
                println!(
                    "{}: {looks} looks in {secs} s, {:?} of CPU; {}",
                    if paced { "paced" } else { "every window" },
                    cpu() - before,
                    fs::read_to_string(proc.join("pressure/cpu"))
                        .unwrap()
                        .lines()
                        .next()
                        .unwrap_or("")
                );
            }
        });
    }

    /// That a rest is slept out while the pressure stays as it was, and
    /// ends once it rises over the load it rests from (under_load's, from a
    /// second in), by hand: `cargo test -p nova-sessiond
    /// batch::tests::a_rest_ends_when_the_pressure_rises -- --ignored --nocapture`.
    /// The computer's own load must hold still meanwhile.
    #[test]
    #[ignore = "loads this computer"]
    fn a_rest_ends_when_the_pressure_rises() {
        let path = Path::new("/proc/pressure/cpu");
        let first = |text: String| text.lines().next().unwrap_or("").to_owned();
        let level = first(fs::read_to_string(path).unwrap());
        // A new trigger fires in its first windows whatever the pressure
        // (its window starts from totals nothing updates): that is no rise.
        let mut pressure = Trigger::new(path).unwrap();
        let started = Instant::now();
        pressure.rest(Duration::from_secs(6)).unwrap();
        let quiet = started.elapsed();
        println!("a rest of 6 s from {level}, the load as it was: {quiet:?}");
        assert!(
            quiet >= Duration::from_secs(5),
            "it ended after {quiet:?}; now {}",
            first(fs::read_to_string(path).unwrap())
        );
        let level = first(fs::read_to_string(path).unwrap());
        let started = Instant::now();
        let took = under_load(Duration::from_secs(1), || {
            pressure.rest(Duration::from_secs(20)).unwrap();
            started.elapsed()
        });
        println!(
            "a rest of 20 s from {level}, a rise after 1 s: {took:?}; now {}",
            first(fs::read_to_string(path).unwrap())
        );
        assert!(took < Duration::from_secs(10), "the rest was slept out");
        // What the trigger said is heard at once.
        assert_eq!(pressure.fired(Some(Duration::ZERO)), Ok(true));
    }

    /// What a look at the processes costs here, by hand:
    /// `cargo test -p nova-sessiond batch::tests::what_a_look_costs -- --ignored --nocapture`.
    /// It reads and chooses, and steps nothing back.
    #[test]
    #[ignore = "measures this computer"]
    fn what_a_look_costs() {
        let proc = Path::new("/proc");
        let started = std::time::Instant::now();
        let mut chosen = 0;
        for _ in 0..20 {
            chosen = to_step_back(&processes(proc)).len();
        }
        println!(
            "{} processes, {chosen} chosen, {:?} a look",
            processes(proc).len(),
            started.elapsed() / 20
        );
    }
}
