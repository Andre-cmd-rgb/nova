//! Local dates and hours, from libc: std has none.

use std::os::raw::{c_char, c_int, c_long};

#[repr(C)]
struct Tm {
    sec: c_int,
    min: c_int,
    hour: c_int,
    mday: c_int,
    mon: c_int,
    year: c_int,
    wday: c_int,
    yday: c_int,
    isdst: c_int,
    gmtoff: c_long,
    zone: *const c_char,
}

#[repr(C)]
struct Timespec {
    sec: i64,
    nsec: c_long,
}

extern "C" {
    fn localtime_r(time: *const i64, tm: *mut Tm) -> *mut Tm;
    fn mktime(tm: *mut Tm) -> i64;
    fn clock_gettime(clock: c_int, time: *mut Timespec) -> c_int;
}

/// The wall clock, in seconds.
pub fn now() -> i64 {
    seconds(0)
}

/// Seconds the computer has been on and awake: CLOCK_MONOTONIC stands still
/// while it sleeps.
pub fn awake() -> i64 {
    seconds(1)
}

fn seconds(clock: c_int) -> i64 {
    let mut time = Timespec { sec: 0, nsec: 0 };
    // SAFETY: the pointer is to a local that outlives the call.
    unsafe { clock_gettime(clock, &mut time) };
    time.sec
}

fn local(time: i64) -> Tm {
    // SAFETY: all of Tm's fields may be zero, and both pointers are to
    // locals that outlive the call.
    unsafe {
        let mut tm: Tm = std::mem::zeroed();
        localtime_r(&time, &mut tm);
        tm
    }
}

/// The local date, YYYY-MM-DD.
pub fn date(time: i64) -> String {
    let tm = local(time);
    format!(
        "{:04}-{:02}-{:02}",
        tm.year + 1900,
        tm.mon + 1,
        tm.mday
    )
}

pub fn hour(time: i64) -> usize {
    local(time).hour as usize
}

/// The <count> dates up to today, oldest first. Stepped from noon by the
/// calendar, as a day may have 23 hours or 25.
pub fn dates(now: i64, count: i32) -> Vec<String> {
    (0..count)
        .rev()
        .map(|back| {
            let mut tm = local(now);
            tm.hour = 12;
            tm.mday -= back;
            tm.isdst = -1;
            // SAFETY: the pointer is to a local that outlives the call.
            date(unsafe { mktime(&mut tm) })
        })
        .collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn dates_go_back_a_day_at_a_time() {
        // Two years of days, over every change of the clocks.
        for day in 0..730 {
            let now = 1_767_225_600 + day * 86_400 + 1_800;
            let dates = dates(now, 7);
            assert_eq!(dates[6], date(now));
            assert!(dates.windows(2).all(|pair| pair[0] < pair[1]), "{dates:?}");
        }
    }
}
