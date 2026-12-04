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
//! program: the build drivers, whose every child inherits the step back as
//! it starts (make, ninja, makepkg: the compilers they run live a second or
//! less, too short to be found one by one), and the workers that run long
//! enough to be found on their own (rustc under cargo, which is left alone
//! so that what `cargo run` starts is not; the C and C++ compilers and
//! linkers started some other way; ffmpeg). What a driver starts later
//! inherits it, whoever it runs as: `makepkg -si` installs through `sudo
//! pacman` at nice 10, SCHED_BATCH and idle I/O too.
//!
//! How they are found, cheaply: the kernel's CPU pressure. A trigger on
//! /proc/pressure/cpu wakes this duty in any two seconds in which tasks
//! waited for a CPU for a tenth of the time (an unprivileged trigger's window
//! is a whole number of two seconds), and only then are the processes looked
//! at, the name and parent in each one's /proc/<pid>/stat, and whose it is
//! asked only of those chosen. A build with fewer jobs than the CPUs has
//! threads makes nothing wait and is left as it is; one that keeps every CPU
//! busy makes its own tasks wait, and steps back within two seconds even
//! alone, which costs it nothing while nothing else wants a CPU. A compiler
//! that lives less than the two seconds may end before it is found: what a
//! driver starts is caught through the driver, and rustc under cargo runs
//! long. Asleep on that one descriptor otherwise: no timer, no polling,
//! nothing read at rest. The duty's own thread runs as a batch job too, so
//! its looks never come before the desktop.
//!
//! A process steps back once, every thread of it, and is never put back: it
//! ends as a batch job. One already at nice 10 or more under SCHED_BATCH or
//! SCHED_IDLE is passed over, and so is one somebody put ahead on purpose: a
//! negative nice, or a real-time policy; a thread put ahead that way in a
//! process that steps back keeps its place too. Each look that steps one
//! back says which at debug priority.
//!
//! The idle I/O class counts only where the disk's scheduler has classes
//! (BFQ, mq-deadline); on an NVMe drive's "none" it changes nothing, and the
//! CPU's share is what matters (docs/performance.md).

use std::ffi::c_int;
use std::fs::{self, File, OpenOptions};
use std::io::{self, Write};
use std::os::fd::AsRawFd;
use std::os::unix::fs::MetadataExt;
use std::path::Path;

use nova_sd::poll::{poll, PollFd, POLLPRI};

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
/// Tasks waiting for a CPU for 200 ms of a two-second window.
const TRIGGER: &[u8] = b"some 200000 2000000\0";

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
    pub name: String,
    pub nice: i32,
    pub policy: i32,
}

/// /proc/<pid>/stat: the name between the first "(" and the last ")", then
/// the fields from the state on (ppid the 4th, nice the 19th, policy the 41st).
pub fn parse_stat(pid: u32, stat: &str) -> Option<Proc> {
    let open = stat.find('(')?;
    let close = stat.rfind(')')?;
    let name = stat.get(open + 1..close)?.to_owned();
    let fields: Vec<&str> = stat.get(close + 1..)?.split_whitespace().collect();
    let field = |n: usize| fields.get(n - 3)?.parse::<i64>().ok();
    Some(Proc {
        pid,
        ppid: field(4)? as u32,
        name,
        nice: field(19)? as i32,
        policy: field(41)? as i32,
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

/// Puts every thread of process <pid> at nice 10 (or the nice it has above
/// that), SCHED_BATCH (or the SCHED_IDLE it has) and the idle I/O class,
/// but for a thread put ahead on purpose. A process that ended meanwhile is
/// no error.
pub fn step_back(proc: &Path, pid: u32) -> io::Result<()> {
    let tasks = match fs::read_dir(proc.join(pid.to_string()).join("task")) {
        Ok(tasks) => tasks,
        Err(e) if e.kind() == io::ErrorKind::NotFound => return Ok(()),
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
    Ok(())
}

/// One look at the processes: each batch job of the user's apps steps
/// back. Those that did, as "name pid".
pub fn sweep(proc: &Path, uid: u32) -> Vec<String> {
    let procs = processes(proc);
    let mut stepped = Vec::new();
    for pid in to_step_back(&procs) {
        if steps_back_here(proc, pid, uid) && step_back(proc, pid).is_ok() {
            let name = procs
                .iter()
                .find(|p| p.pid == pid)
                .map_or("", |p| p.name.as_str());
            stepped.push(format!("{name} {pid}"));
        }
    }
    stepped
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

pub fn run(ctx: &Context) -> Result<(), String> {
    let path = ctx.proc.join("pressure/cpu");
    let pressure = match trigger(&path) {
        Ok(file) => file,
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
    loop {
        // POLLPRI: the trigger fired; POLLERR: the file went away.
        let mut fds = [PollFd::new(pressure.as_raw_fd(), POLLPRI)];
        poll(&mut fds, None).map_err(|e| format!("could not wait: {e}"))?;
        if fds[0].broken() {
            return Err("the CPU pressure trigger went away".into());
        }
        let stepped = sweep(&ctx.proc, uid);
        if !stepped.is_empty() {
            debug!(DUTY, "stepped back: {}", stepped.join(", "));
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
            name: name.into(),
            nice,
            policy,
        }
    }

    #[test]
    fn stat_is_read_with_a_name_that_holds_spaces_and_brackets() {
        let stat = "4242 (cc1 (x) y) R 4000 4242 4000 0 -1 4194560 100 0 0 0 7 1 0 0 \
                    20 0 1 0 12345 1000 100 18446744073709551615 0 0 0 0 0 0 0 0 0 0 0 0 \
                    17 3 0 0 0 0 0";
        assert_eq!(
            parse_stat(4242, stat),
            Some(proc(4242, 4000, "cc1 (x) y", 0, 0))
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
            // make, what it started, and what that started.
            proc(10, 1, "make", 0, 0),
            proc(11, 10, "sh", 0, 0),
            proc(12, 11, "cc1", 0, 0),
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
        step_back(proc, pid).unwrap();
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
        // One that is gone is no error.
        step_back(proc, pid).unwrap();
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
