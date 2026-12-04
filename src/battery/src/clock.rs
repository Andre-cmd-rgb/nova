//! Local time, from libc as `date` and gawk had it.
//!
//! A day file is named by the local date of its rows, the week's columns are
//! local days stepped from local noon, the hours are local hours, and the
//! day names are the user's language's (LC_TIME). libc's localtime_r,
//! mktime and strftime are what `date` and gawk call, so the zone (TZ, or
//! /etc/localtime) and the names are the same ones.

use std::ffi::CString;
use std::os::raw::{c_char, c_int, c_long};
use std::sync::Once;
use std::time::{SystemTime, UNIX_EPOCH};

/// time_t on glibc's 64-bit targets, which are Nova's.
type TimeT = i64;

#[repr(C)]
#[derive(Clone, Copy)]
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

impl Tm {
    fn zero() -> Tm {
        Tm {
            sec: 0,
            min: 0,
            hour: 0,
            mday: 0,
            mon: 0,
            year: 0,
            wday: 0,
            yday: 0,
            isdst: 0,
            gmtoff: 0,
            zone: std::ptr::null(),
        }
    }
}

extern "C" {
    fn tzset();
    fn localtime_r(t: *const TimeT, tm: *mut Tm) -> *mut Tm;
    fn mktime(tm: *mut Tm) -> TimeT;
    fn strftime(s: *mut c_char, max: usize, format: *const c_char, tm: *const Tm) -> usize;
    fn setlocale(category: c_int, locale: *const c_char) -> *mut c_char;
}

/// glibc's LC_TIME.
const LC_TIME: c_int = 2;

static ZONE: Once = Once::new();
static NAMES: Once = Once::new();

fn zone() {
    // SAFETY: tzset reads TZ and the zone file into libc's own state; it is
    // called once, before any other time call here.
    ZONE.call_once(|| unsafe { tzset() });
}

/// Seconds since 1970, the wall clock's.
pub fn now() -> i64 {
    match SystemTime::now().duration_since(UNIX_EPOCH) {
        Ok(d) => d.as_secs() as i64,
        Err(e) => -(e.duration().as_secs() as i64),
    }
}

fn local(t: i64) -> Option<Tm> {
    zone();
    let mut tm = Tm::zero();
    // SAFETY: both pointers are to locals that outlive the call.
    let r = unsafe { localtime_r(&t, &mut tm) };
    (!r.is_null()).then_some(tm)
}

/// The local date of <t>, YYYY-MM-DD (`date -d @t +%F`); "" for a time
/// libc cannot place.
pub fn date(t: i64) -> String {
    local(t).map_or_else(String::new, |tm| {
        format!(
            "{:04}-{:02}-{:02}",
            tm.year as i64 + 1900,
            tm.mon + 1,
            tm.mday
        )
    })
}

/// The local hour of <t>, 0 to 23.
pub fn hour(t: i64) -> i64 {
    local(t).map_or(0, |tm| tm.hour as i64)
}

/// Local noon of the day <t> is in, as gawk's mktime("Y M D 12 00 00")
/// gives it: daylight saving left to libc.
pub fn noon(t: i64) -> i64 {
    let Some(mut tm) = local(t) else { return -1 };
    tm.hour = 12;
    tm.min = 0;
    tm.sec = 0;
    tm.isdst = -1;
    // SAFETY: tm is a local, filled by localtime_r.
    unsafe { mktime(&mut tm) }
}

/// The date <n> days before the local date of <t>, by the calendar. The
/// Bash version's `date -d "-n day" +%F` differs in one hour: it kept <t>'s
/// daylight saving, so within an hour of midnight, with daylight saving
/// changed in between, it gave the day next to this one. This one is right,
/// a deliberate difference (the first day of a span and the 90-day edge
/// of the runs).
pub fn days_before(t: i64, n: i64) -> String {
    let Some(tm) = local(t) else {
        return String::new();
    };
    let days = days_from_civil(tm.year as i64 + 1900, tm.mon as i64 + 1, tm.mday as i64);
    let (y, m, d) = civil_from_days(days.saturating_sub(n.clamp(-1_000_000_000, 1_000_000_000)));
    if y < 0 {
        format!("-{:04}-{m:02}-{d:02}", -y)
    } else {
        format!("{y:04}-{m:02}-{d:02}")
    }
}

/// <t> through strftime's <format> in the user's language, as `date` and
/// gawk write a day's or a month's name.
pub fn format(t: i64, format: &str) -> String {
    // SAFETY: setlocale with "" reads the environment; called once, before
    // the first strftime, with no other thread running.
    NAMES.call_once(|| unsafe {
        setlocale(LC_TIME, c"".as_ptr());
    });
    let (Some(tm), Ok(fmt)) = (local(t), CString::new(format)) else {
        return String::new();
    };
    let mut buf = vec![0u8; 256];
    // SAFETY: buf has the length given; fmt is NUL-terminated; tm is a local.
    let n = unsafe { strftime(buf.as_mut_ptr().cast(), buf.len(), fmt.as_ptr(), &tm) };
    buf.truncate(n);
    String::from_utf8_lossy(&buf).into_owned()
}

/// Days from 1970-01-01 to <y>-<m>-<d>.
fn days_from_civil(y: i64, m: i64, d: i64) -> i64 {
    let y = if m <= 2 { y - 1 } else { y };
    let era = y.div_euclid(400);
    let yoe = y - era * 400;
    let mp = (m + 9) % 12;
    let doy = (153 * mp + 2) / 5 + d - 1;
    let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy;
    era * 146097 + doe - 719468
}

fn civil_from_days(z: i64) -> (i64, i64, i64) {
    let z = z + 719468;
    let era = z.div_euclid(146097);
    let doe = z - era * 146097;
    let yoe = (doe - doe / 1460 + doe / 36524 - doe / 146096) / 365;
    let y = yoe + era * 400;
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    let mp = (5 * doy + 2) / 153;
    let d = doy - (153 * mp + 2) / 5 + 1;
    let m = if mp < 10 { mp + 3 } else { mp - 9 };
    (if m <= 2 { y + 1 } else { y }, m, d)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn counts_days_across_months_and_years() {
        for (y, m, d) in [
            (2026, 3, 1),
            (2024, 2, 29),
            (2000, 1, 1),
            (1970, 1, 1),
            (2026, 12, 31),
        ] {
            assert_eq!(civil_from_days(days_from_civil(y, m, d)), (y, m, d));
        }
        assert_eq!(
            days_from_civil(2026, 3, 1) - days_from_civil(2026, 2, 28),
            1
        );
        assert_eq!(
            days_from_civil(2024, 3, 1) - days_from_civil(2024, 2, 28),
            2
        );
    }
}
