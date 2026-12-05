// ---------------------------------------------------------------- wake

// What ends a long wait before its time (pace.rs): the things that used to be
// seen at the next second's look, told by the kernel instead of looked for.
//
// - **A load**: a trigger on /proc/pressure/cpu, which the kernel makes
//   readable once tasks have waited for a CPU for 20 ms of two seconds. A
//   build of as many jobs as the CPUs has threads makes its own tasks wait at
//   once.
// - **A plug or an unplug, a side applied, or a boost**: the udev rule
//   touches /run/nova-powerd.mains, nova-power puts /run/nova-power.source
//   in place by a rename at each side it applies (modes.rs), a USB-C desk's
//   too, and `nova power boost` writes or removes /run/nova-power.boost,
//   which an inotify watch on /run sees.
// - **A change of mode**: power-profiles-daemon writes the platform profile,
//   and the kernel notifies the file's readers (sysfs_notify), which poll()
//   hears as POLLPRI.
// - **A resume**: a timer on the wall clock that is cancelled whenever the
//   clock jumps, which the kernel counts a resume as (timerfd_resume). The
//   monotonic clock a wait is measured on stands still through a sleep, so
//   without it the firmware's own limits would hold for the rest of the wait.
//
// None of them costs anything while nothing happens. Without all four the
// waits stay a second long, as they always were.
//
// A signal that comes between the loop's look at its flags and the wait does
// not end the wait: a stop or a reload is then seen when it runs out, five
// seconds at most.

use std::fs::{File, OpenOptions};
use std::io::{ErrorKind, Read, Write};
use std::os::fd::{AsRawFd, FromRawFd};
use std::os::unix::ffi::OsStrExt;
use std::os::unix::fs::FileExt;
use std::path::Path;
use std::time::{Duration, Instant};

use crate::paths::{BOOST, MAINS_MARKER, PLATFORM_PROFILE, SOURCE};
use crate::sysfs::say;

// The CPU pressure trigger: 20 ms of waiting for a CPU in a two-second
// window, seen within about two seconds. The kernel weighs it with the
// averages it works out every two seconds anyway, as for any user's trigger,
// so long as the file is opened without CAP_SYS_RESOURCE (open_pressure).
// With that capability, root's, the kernel takes any window instead, and
// polls for it in a thread of its own (psimon), a tenth of the window apart,
// for as long as tasks keep waiting: on this machine at work, a one-second
// trigger so cost about 200 more wakeups in 30 s, and this one none (fact 64
// in the P1 Gen 4i notes).
const TRIGGER: &[u8] = b"some 20000 2000000\0";

// The capabilities' header and sets, as capget(2) and capset(2) take them
// (version 3: two sets of 32 bits each).
#[repr(C)]
struct CapHeader {
    version: u32,
    pid: i32,
}

#[repr(C)]
#[derive(Clone, Copy, Default)]
struct CapData {
    effective: u32,
    permitted: u32,
    inheritable: u32,
}

const CAP_VERSION_3: u32 = 0x2008_0522;
const CAP_SYS_RESOURCE: u32 = 24;

#[repr(C)]
struct PollFd {
    fd: i32,
    events: i16,
    revents: i16,
}

// x86-64's struct timespec and struct itimerspec.
#[repr(C)]
struct Timespec {
    seconds: i64,
    nanoseconds: i64,
}

#[repr(C)]
struct ITimerSpec {
    interval: Timespec,
    value: Timespec,
}

extern "C" {
    fn capget(header: *mut CapHeader, data: *mut CapData) -> i32;
    fn capset(header: *mut CapHeader, data: *const CapData) -> i32;
    fn poll(fds: *mut PollFd, count: u64, timeout_ms: i32) -> i32;
    fn inotify_init1(flags: i32) -> i32;
    fn inotify_add_watch(fd: i32, path: *const u8, mask: u32) -> i32;
    fn timerfd_create(clock: i32, flags: i32) -> i32;
    fn timerfd_settime(fd: i32, flags: i32, new: *const ITimerSpec, old: *mut ITimerSpec) -> i32;
}

const POLLIN: i16 = 0x1;
const POLLPRI: i16 = 0x2;
const POLLERR: i16 = 0x8;
const CLOEXEC: i32 = 0o2_000_000;
const NONBLOCK: i32 = 0o4_000;
const IN_ATTRIB: u32 = 0x4;
const IN_CLOSE_WRITE: u32 = 0x8;
const IN_MOVED_FROM: u32 = 0x40;
const IN_MOVED_TO: u32 = 0x80;
const IN_CREATE: u32 = 0x100;
const IN_DELETE: u32 = 0x200;
const CLOCK_REALTIME: i32 = 0;
const TFD_TIMER_ABSTIME: i32 = 1;
const TFD_TIMER_CANCEL_ON_SET: i32 = 2;
const ECANCELED: i32 = 125;

// How a wait ended, and what had come by its end.
#[derive(Clone, Copy, Debug, PartialEq)]
pub(crate) struct Waited {
    pub(crate) woke: Woke,
    // Anything came, as the wait ran out or while it was a second's.
    pub(crate) came: bool,
    // Every wake was there to end it early.
    pub(crate) complete: bool,
}

// What ended a wait.
#[derive(Clone, Copy, Debug, PartialEq)]
pub(crate) enum Woke {
    // Its time was up.
    Time,
    // The CPU pressure trigger fired.
    Load,
    // A plug, a boost, a change of mode or a resume.
    Event,
    // A signal: the loop looks at what it says.
    Signal,
}

pub(crate) struct Waker {
    pressure: Option<File>,
    markers: Option<File>,
    profile: Option<File>,
    resume: Option<File>,
}

impl Waker {
    pub(crate) fn open() -> Waker {
        let waker = Waker {
            pressure: or_say(PRESSURE, pressure_trigger(Path::new(PRESSURE))),
            markers: or_say("/run", watch_markers(Path::new("/run"))),
            profile: or_say(PLATFORM_PROFILE, File::open(PLATFORM_PROFILE)),
            resume: or_say("the wall clock", resume_timer()),
        };
        if !waker.complete() {
            say!("every look a second apart, as nothing would end a longer wait");
        }
        waker
    }

    // Whether a long wait has every one of its wakes.
    pub(crate) fn complete(&self) -> bool {
        self.pressure.is_some()
            && self.markers.is_some()
            && self.profile.is_some()
            && self.resume.is_some()
    }

    // Takes in what has come since the last wait ended, so that only what
    // comes after this ends the next one: whether anything had. Called
    // before the look reads anything, which then reads it for itself; a load
    // that came as the wait ran out, its trigger not yet heard, makes the
    // look no still one all the same.
    pub(crate) fn drain(&mut self) -> bool {
        let mut came = false;
        if let Some(p) = &self.pressure {
            // A fired trigger stays readable until poll() has said so once.
            came |= ready(p, POLLPRI);
        }
        if let Some(m) = &mut self.markers {
            came |= marker_touched(m);
        }
        if let Some(p) = &self.profile {
            came |= ready(p, POLLPRI);
            // Read again, the notification is taken: the next one is new.
            let _ = p.read_at(&mut [0u8; 64], 0);
        }
        if let Some(t) = &mut self.resume {
            came |= rearm_if_cancelled(t);
        }
        came
    }

    // Waits out <wait>, and takes in what came meanwhile (drain). A long
    // wait, longer than <fast>, is waited on the wakes; a second's is slept,
    // as the next look is a second away anyway, and what came is seen then.
    pub(crate) fn wait_out(&mut self, wait: Duration, fast: Duration) -> Waited {
        let woke = if wait > fast {
            self.wait(wait)
        } else {
            std::thread::sleep(wait);
            Woke::Time
        };
        Waited {
            woke,
            came: self.drain(),
            complete: self.complete(),
        }
    }

    // Waits up to <wait> for any of them.
    pub(crate) fn wait(&mut self, wait: Duration) -> Woke {
        let deadline = Instant::now() + wait;
        loop {
            let left = deadline.saturating_duration_since(Instant::now());
            if left.is_zero() {
                return Woke::Time;
            }
            let all = [
                (&self.pressure, POLLPRI),
                (&self.markers, POLLIN),
                (&self.profile, POLLPRI),
                (&self.resume, POLLIN),
            ];
            let mut fds: Vec<PollFd> = all
                .iter()
                .map(|(file, events)| PollFd {
                    fd: file.as_ref().map_or(-1, |f| f.as_raw_fd()),
                    events: *events,
                    revents: 0,
                })
                .collect();
            let ms = i32::try_from(left.as_micros().div_ceil(1000)).unwrap_or(i32::MAX);
            // SAFETY: a valid array of pollfd, as long as it is said to be;
            // poll() leaves alone an entry whose fd is -1.
            let ready = unsafe { poll(fds.as_mut_ptr(), fds.len() as u64, ms) };
            if ready < 0 {
                if std::io::Error::last_os_error().kind() == ErrorKind::Interrupted {
                    return Woke::Signal;
                }
                // poll() itself failing is no wake: the wait is slept out.
                std::thread::sleep(left);
                return Woke::Time;
            }
            if ready == 0 {
                return Woke::Time;
            }
            if fds[0].revents & (POLLPRI | POLLERR) != 0 {
                return Woke::Load;
            }
            if fds[2].revents & (POLLPRI | POLLERR) != 0 {
                return Woke::Event;
            }
            if fds[3].revents & POLLIN != 0 {
                if let Some(t) = &mut self.resume {
                    let _ = rearm_if_cancelled(t);
                }
                return Woke::Event;
            }
            // Something else in /run, Nova's own state among it: waited on.
            if fds[1].revents & POLLIN != 0 {
                if let Some(m) = &mut self.markers {
                    if marker_touched(m) {
                        return Woke::Event;
                    }
                }
            }
        }
    }
}

const PRESSURE: &str = "/proc/pressure/cpu";

fn or_say(what: &str, opened: std::io::Result<File>) -> Option<File> {
    match opened {
        Ok(file) => Some(file),
        Err(e) => {
            say!("nothing to wake on from {what}: {e}");
            None
        }
    }
}

fn pressure_trigger(path: &Path) -> std::io::Result<File> {
    let mut file = open_pressure(path)?;
    file.write_all(TRIGGER)?;
    Ok(file)
}

// A pressure file, opened without CAP_SYS_RESOURCE: the kernel decides how
// to weigh a trigger by what its file was opened with (TRIGGER). The
// capability is out of this thread's effective set for the open alone, and
// back after it; root keeps it, unasked for elsewhere.
fn open_pressure(path: &Path) -> std::io::Result<File> {
    let mut header = CapHeader {
        version: CAP_VERSION_3,
        pid: 0,
    };
    let mut caps = [CapData::default(); 2];
    // SAFETY: a valid header and the two sets version 3 fills.
    let read = unsafe { capget(&mut header, caps.as_mut_ptr()) } == 0;
    let bit = 1 << CAP_SYS_RESOURCE;
    let held = read && caps[0].effective & bit != 0;
    if held {
        let mut without = caps;
        without[0].effective &= !bit;
        // SAFETY: as above; taking a capability out of the effective set
        // is always allowed.
        if unsafe { capset(&mut header, without.as_ptr()) } != 0 {
            say!("CAP_SYS_RESOURCE could not be set aside: the kernel polls for the CPU trigger");
        }
    }
    let opened = OpenOptions::new().read(true).write(true).open(path);
    if held {
        // SAFETY: as above; it is back in the effective set from the
        // permitted one, where it stayed.
        unsafe { capset(&mut header, caps.as_ptr()) };
    }
    opened
}

// The files a wait ends at, each in /run, the one folder watched.
const MARKERS: [&str; 3] = [BOOST, MAINS_MARKER, SOURCE];

// An inotify watch on /run's entries: the markers are written, touched,
// created, removed and renamed onto there.
fn watch_markers(dir: &Path) -> std::io::Result<File> {
    // SAFETY: no pointers.
    let fd = unsafe { inotify_init1(CLOEXEC | NONBLOCK) };
    if fd < 0 {
        return Err(std::io::Error::last_os_error());
    }
    // SAFETY: a descriptor of our own, owned by the File from here on.
    let file = unsafe { File::from_raw_fd(fd) };
    let mut path = dir.as_os_str().as_bytes().to_vec();
    path.push(0);
    let mask = IN_ATTRIB | IN_CLOSE_WRITE | IN_CREATE | IN_DELETE | IN_MOVED_FROM | IN_MOVED_TO;
    // SAFETY: a NUL-terminated path.
    if unsafe { inotify_add_watch(fd, path.as_ptr(), mask) } < 0 {
        return Err(std::io::Error::last_os_error());
    }
    Ok(file)
}

// Reads the watch's events, all there are: whether one was a marker's.
fn marker_touched(watch: &mut File) -> bool {
    let names = MARKERS.map(|p| {
        Path::new(p)
            .file_name()
            .map(|n| n.as_bytes().to_vec())
            .unwrap_or_default()
    });
    let mut touched = false;
    let mut buf = [0u8; 4096];
    while let Ok(n) = watch.read(&mut buf) {
        if n == 0 {
            break;
        }
        touched |= event_names(&buf[..n]).any(|name| names.iter().any(|m| m == name));
    }
    touched
}

// The names in a buffer of struct inotify_event: wd, mask, cookie, then len
// and as many bytes of name, NUL-padded.
fn event_names(buf: &[u8]) -> impl Iterator<Item = &[u8]> {
    let mut at = 0;
    std::iter::from_fn(move || {
        let header = buf.get(at..at + 16)?;
        let len = u32::from_ne_bytes(header[12..16].try_into().ok()?) as usize;
        let name = buf.get(at + 16..at + 16 + len)?;
        at += 16 + len;
        Some(name.split(|&b| b == 0).next().unwrap_or_default())
    })
}

// A timer on the wall clock for a time that never comes, cancelled whenever
// the clock jumps: as it is set, and at every resume.
fn resume_timer() -> std::io::Result<File> {
    // SAFETY: no pointers.
    let fd = unsafe { timerfd_create(CLOCK_REALTIME, CLOEXEC | NONBLOCK) };
    if fd < 0 {
        return Err(std::io::Error::last_os_error());
    }
    // SAFETY: a descriptor of our own, owned by the File from here on.
    let file = unsafe { File::from_raw_fd(fd) };
    arm(&file)?;
    Ok(file)
}

fn arm(timer: &File) -> std::io::Result<()> {
    let never = ITimerSpec {
        interval: Timespec {
            seconds: 0,
            nanoseconds: 0,
        },
        value: Timespec {
            seconds: 1 << 40,
            nanoseconds: 0,
        },
    };
    // SAFETY: a valid itimerspec; the old one is not asked for.
    let set = unsafe {
        timerfd_settime(
            timer.as_raw_fd(),
            TFD_TIMER_ABSTIME | TFD_TIMER_CANCEL_ON_SET,
            &never,
            std::ptr::null_mut(),
        )
    };
    if set < 0 {
        return Err(std::io::Error::last_os_error());
    }
    Ok(())
}

// A cancelled timer reads ECANCELED, and is set again for the next jump:
// whether it had been.
fn rearm_if_cancelled(timer: &mut File) -> bool {
    let mut ticks = [0u8; 8];
    match timer.read(&mut ticks) {
        Err(e) if e.raw_os_error() == Some(ECANCELED) => {
            let _ = arm(timer);
            true
        }
        _ => false,
    }
}

// Whether poll() has <events> for <file> at once.
fn ready(file: &File, events: i16) -> bool {
    let mut fds = [PollFd {
        fd: file.as_raw_fd(),
        events,
        revents: 0,
    }];
    // SAFETY: a valid array of one pollfd.
    unsafe { poll(fds.as_mut_ptr(), 1, 0) > 0 }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn event(name: &str, padded: usize) -> Vec<u8> {
        let mut e = Vec::new();
        e.extend_from_slice(&1i32.to_ne_bytes());
        e.extend_from_slice(&IN_ATTRIB.to_ne_bytes());
        e.extend_from_slice(&0u32.to_ne_bytes());
        e.extend_from_slice(&(padded as u32).to_ne_bytes());
        let mut n = name.as_bytes().to_vec();
        n.resize(padded, 0);
        e.extend_from_slice(&n);
        e
    }

    #[test]
    fn the_names_come_out_of_the_watch_s_events() {
        let mut buf = event("nova-powerd.state.new", 32);
        buf.extend(event("nova-powerd.mains", 32));
        buf.extend(event("utmp", 16));
        let names: Vec<&[u8]> = event_names(&buf).collect();
        assert_eq!(
            names,
            [&b"nova-powerd.state.new"[..], b"nova-powerd.mains", b"utmp"]
        );
        // One cut short is not read past.
        assert_eq!(event_names(&buf[..20]).count(), 0);
    }

    // The watch, the timer and the trigger as the daemon opens them, on
    // scratch files: a marker written wakes a wait, anything else in the
    // folder does not, and a wait with nothing to wake it runs its time.
    #[test]
    fn a_marker_ends_a_wait_and_nothing_else_in_run_does() {
        let dir = crate::tests::scratch("wake");
        let mut waker = Waker {
            pressure: None,
            markers: Some(watch_markers(&dir).unwrap()),
            profile: None,
            resume: Some(resume_timer().unwrap()),
        };
        assert!(!waker.drain());
        let start = Instant::now();
        assert_eq!(waker.wait(Duration::from_millis(50)), Woke::Time);
        assert!(start.elapsed() >= Duration::from_millis(50));
        std::fs::write(dir.join("nova-powerd.state"), "ac 1 40 0 ?\n").unwrap();
        assert_eq!(waker.wait(Duration::from_millis(50)), Woke::Time);
        std::fs::write(dir.join("nova-powerd.mains"), "").unwrap();
        assert_eq!(waker.wait(Duration::from_secs(5)), Woke::Event);
        // Taken in, it does not wake the next wait.
        assert_eq!(waker.wait(Duration::from_millis(20)), Woke::Time);
        std::fs::write(dir.join("nova-power.boost"), "1\n").unwrap();
        assert!(waker.drain());
        assert!(!waker.drain());
        assert_eq!(waker.wait(Duration::from_millis(20)), Woke::Time);
        std::fs::remove_file(dir.join("nova-power.boost")).unwrap();
        assert_eq!(waker.wait(Duration::from_secs(5)), Woke::Event);
        // nova-power's side, as source_applied puts it in place: the file
        // beside it written does not wake, its rename onto the name does.
        std::fs::write(dir.join("nova-power.source.tmp"), "ac\n").unwrap();
        assert_eq!(waker.wait(Duration::from_millis(20)), Woke::Time);
        std::fs::rename(
            dir.join("nova-power.source.tmp"),
            dir.join("nova-power.source"),
        )
        .unwrap();
        assert_eq!(waker.wait(Duration::from_secs(5)), Woke::Event);
        let _ = std::fs::remove_dir_all(dir);
    }

    // Each marker in the one folder the daemon watches.
    #[test]
    fn every_marker_is_in_run() {
        for marker in MARKERS {
            assert_eq!(
                Path::new(marker).parent(),
                Some(Path::new("/run")),
                "{marker}"
            );
        }
    }

    // A long wait is waited on the wakes, and ends at the first; a second's
    // is slept out, and what came meanwhile is taken in at its end.
    #[test]
    fn a_long_wait_ends_at_a_wake_and_a_second_s_is_slept_out() {
        let dir = crate::tests::scratch("wait-out");
        let fast = Duration::from_millis(100);
        let mut waker = Waker {
            pressure: None,
            markers: Some(watch_markers(&dir).unwrap()),
            profile: None,
            resume: Some(resume_timer().unwrap()),
        };
        waker.drain();
        let quiet = Waited {
            woke: Woke::Time,
            came: false,
            complete: false,
        };
        let start = Instant::now();
        assert_eq!(waker.wait_out(Duration::from_millis(300), fast), quiet);
        assert!(start.elapsed() >= Duration::from_millis(300));
        std::fs::write(dir.join("nova-powerd.mains"), "").unwrap();
        let start = Instant::now();
        let woke = waker.wait_out(Duration::from_secs(5), fast);
        assert!(
            start.elapsed() < Duration::from_secs(2),
            "{:?}",
            start.elapsed()
        );
        assert_eq!(woke.woke, Woke::Event);
        std::fs::write(dir.join("nova-powerd.mains"), "").unwrap();
        let start = Instant::now();
        let slept = waker.wait_out(fast, fast);
        assert!(start.elapsed() >= fast);
        assert_eq!((slept.woke, slept.came), (Woke::Time, true));
        let _ = std::fs::remove_dir_all(dir);
    }

    // Only all four wakes make a long wait safe: without the resume's, the
    // firmware's own limits would hold until the wait ran out.
    #[test]
    fn a_long_wait_has_every_wake_or_none() {
        let any = || Some(File::open("/dev/null").unwrap());
        let all = || Waker {
            pressure: any(),
            markers: any(),
            profile: any(),
            resume: any(),
        };
        assert!(all().complete());
        for gone in 0..4 {
            let mut waker = all();
            match gone {
                0 => waker.pressure = None,
                1 => waker.markers = None,
                2 => waker.profile = None,
                _ => waker.resume = None,
            }
            assert!(!waker.complete(), "without wake {gone}");
        }
    }

    extern "C" {
        fn fork() -> i32;
        fn waitpid(pid: i32, status: *mut i32, options: i32) -> i32;
        fn unshare(flags: i32) -> i32;
        fn _exit(code: i32) -> !;
    }
    const CLONE_NEWUSER: i32 = 0x1000_0000;
    const EINVAL: i32 = 22;

    // Whether this process holds CAP_SYS_RESOURCE, as root does.
    fn holds_resource_cap() -> bool {
        let mut header = CapHeader {
            version: CAP_VERSION_3,
            pid: 0,
        };
        let mut caps = [CapData::default(); 2];
        // SAFETY: a valid header and the two sets version 3 fills.
        let read = unsafe { capget(&mut header, caps.as_mut_ptr()) } == 0;
        read && caps[0].effective & (1 << CAP_SYS_RESOURCE) != 0
    }

    // How a one-second trigger went on <file>: only a holder of
    // CAP_SYS_RESOURCE may set one.
    fn one_second(file: std::io::Result<File>) -> Result<(), Option<i32>> {
        const ONE_SECOND: &[u8] = b"some 10000 1000000\0";
        file.and_then(|mut f| f.write_all(ONE_SECOND))
            .map_err(|e| e.raw_os_error())
    }

    // Whether open_pressure sets the capability aside: a one-second trigger
    // is taken on a file opened as it is, and refused on open_pressure's.
    // As a code, for the child below to exit with: 0 yes, 1 no (taken on
    // open_pressure's too), 100 and the error when even the plain open's was
    // refused (no capability counted, or no pressure files).
    fn sets_the_capability_aside() -> i32 {
        if let Err(errno) = one_second(OpenOptions::new().read(true).write(true).open(PRESSURE)) {
            100 + errno.unwrap_or(0)
        } else if one_second(open_pressure(Path::new(PRESSURE))) == Err(Some(EINVAL)) {
            0
        } else {
            1
        }
    }

    // The trigger's file is opened without CAP_SYS_RESOURCE, or the kernel
    // would poll for it (TRIGGER). Checked as root with the capability, as
    // nova-powerd runs, or else in a child with a user namespace of its own,
    // whose every capability the kernel counts as root's, as it looks at the
    // opener's effective set. Where it can be neither, it fails: it never
    // passes having checked nothing, and so it is left out of a plain
    // `cargo test` (ignored), and run with --ignored where it can check, as
    // on a Nova machine. CI's container can be neither: it makes no user
    // namespace, and as root with the capability its AppArmor profile
    // refuses the write to /proc/pressure (Permission denied, on 12-05).
    #[test]
    #[ignore = "needs CAP_SYS_RESOURCE or a user namespace, which CI's container cannot give it"]
    fn the_trigger_is_set_as_any_user_s_even_by_root() {
        let code = if holds_resource_cap() {
            sets_the_capability_aside()
        } else {
            // SAFETY: the child, alone in its process, opens, writes and
            // exits; glibc's fork leaves its allocator usable there.
            let pid = unsafe { fork() };
            assert!(pid >= 0);
            if pid == 0 {
                let code = if unsafe { unshare(CLONE_NEWUSER) } != 0 {
                    2
                } else {
                    sets_the_capability_aside()
                };
                // SAFETY: the child ends here, running nothing of the parent's.
                unsafe { _exit(code) }
            }
            let mut status = 0;
            // SAFETY: the child just forked, and a valid place for its status.
            assert_eq!(unsafe { waitpid(pid, &mut status, 0) }, pid);
            (status >> 8) & 0xff
        };
        match code {
            0 => {}
            1 => panic!(
                "a one-second trigger was set on open_pressure's file: the kernel polls for it"
            ),
            2 => {
                panic!("not checked: no CAP_SYS_RESOURCE here, and no user namespace to have it in")
            }
            _ => panic!(
                "not checked: a one-second trigger was refused even with the capability: {}",
                std::io::Error::from_raw_os_error(code - 100)
            ),
        }
    }
}
