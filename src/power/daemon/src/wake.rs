// ---------------------------------------------------------------- wake

// What ends a long wait before its time (pace.rs): the things that used to be
// seen at the next second's look, told by the kernel instead of looked for.
//
// - **A load**: a trigger on /proc/pressure/cpu, which the kernel makes
//   readable once tasks have waited for a CPU for 10 ms of a second. A build
//   of as many jobs as the CPUs has threads makes its own tasks wait at once.
// - **A plug or an unplug, or a boost**: the udev rule touches
//   /run/nova-powerd.mains, and `nova power boost` writes or removes
//   /run/nova-power.boost, which an inotify watch on /run sees.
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

use std::fs::{File, OpenOptions};
use std::io::{ErrorKind, Read, Write};
use std::os::fd::{AsRawFd, FromRawFd};
use std::os::unix::ffi::OsStrExt;
use std::os::unix::fs::FileExt;
use std::path::Path;
use std::time::{Duration, Instant};

use crate::paths::{BOOST, MAINS_MARKER, PLATFORM_PROFILE};
use crate::sysfs::say;

// The CPU pressure trigger: 10 ms of waiting for a CPU in a one-second window.
// Root may choose any window from half a second to ten; another user only
// whole multiples of two seconds, which the second try asks for.
const TRIGGERS: [&[u8]; 2] = [b"some 10000 1000000\0", b"some 20000 2000000\0"];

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
    let mut last = None;
    for trigger in TRIGGERS {
        let attempt = OpenOptions::new()
            .read(true)
            .write(true)
            .open(path)
            .and_then(|mut file| file.write_all(trigger).map(|()| file));
        match attempt {
            Ok(file) => return Ok(file),
            Err(e) => last = Some(e),
        }
    }
    Err(last.unwrap_or_else(|| ErrorKind::Unsupported.into()))
}

// An inotify watch on /run's entries: the markers are written, touched,
// created and removed there.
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
    let names = [BOOST, MAINS_MARKER].map(|p| {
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
        let _ = std::fs::remove_dir_all(dir);
    }
}
