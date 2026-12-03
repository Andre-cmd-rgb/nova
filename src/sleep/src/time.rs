//! Times as a person reads them: the local clock's day and time, and how
//! long something took.

use std::ffi::{c_char, c_int, c_long};

pub const SECOND: u64 = 1_000_000;
pub const MINUTE: u64 = 60 * SECOND;
pub const HOUR: u64 = 60 * MINUTE;

/// A moment on the local clock.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct Local {
    pub year: i32,
    pub month: u32,
    pub day: u32,
    pub hour: u32,
    pub minute: u32,
    /// Sunday 0 to Saturday 6.
    pub weekday: u32,
}

#[repr(C)]
struct Tm {
    tm_sec: c_int,
    tm_min: c_int,
    tm_hour: c_int,
    tm_mday: c_int,
    tm_mon: c_int,
    tm_year: c_int,
    tm_wday: c_int,
    tm_yday: c_int,
    tm_isdst: c_int,
    tm_gmtoff: c_long,
    tm_zone: *const c_char,
}

extern "C" {
    fn localtime_r(time: *const i64, result: *mut Tm) -> *mut Tm;
}

/// <us> since 1970 on this computer's clock, in its time zone (TZ, or
/// /etc/localtime).
pub fn local(us: u64) -> Local {
    let seconds = (us / SECOND) as i64;
    let mut tm = Tm {
        tm_sec: 0,
        tm_min: 0,
        tm_hour: 0,
        tm_mday: 1,
        tm_mon: 0,
        tm_year: 70,
        tm_wday: 4,
        tm_yday: 0,
        tm_isdst: 0,
        tm_gmtoff: 0,
        tm_zone: std::ptr::null(),
    };
    // SAFETY: valid pointers to a time and a struct tm of glibc's layout;
    // localtime_r is the thread-safe one.
    let done = unsafe { localtime_r(&seconds, &mut tm) };
    if done.is_null() {
        return utc(us);
    }
    Local {
        year: tm.tm_year + 1900,
        month: (tm.tm_mon + 1) as u32,
        day: tm.tm_mday as u32,
        hour: tm.tm_hour as u32,
        minute: tm.tm_min as u32,
        weekday: tm.tm_wday as u32,
    }
}

/// <us> since 1970 in UTC: for tests, and where the local time fails.
pub fn utc(us: u64) -> Local {
    let seconds = (us / SECOND) as i64;
    let days = seconds.div_euclid(86400);
    let (year, month, day) = civil_from_days(days);
    let rest = seconds.rem_euclid(86400);
    Local {
        year: year as i32,
        month: month as u32,
        day: day as u32,
        hour: (rest / 3600) as u32,
        minute: (rest / 60 % 60) as u32,
        weekday: (days + 4).rem_euclid(7) as u32,
    }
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

fn days_from_civil(y: i64, m: i64, d: i64) -> i64 {
    let y = if m <= 2 { y - 1 } else { y };
    let era = y.div_euclid(400);
    let yoe = y - era * 400;
    let mp = (m + 9) % 12;
    let doy = (153 * mp + 2) / 5 + d - 1;
    let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy;
    era * 146097 + doe - 719468
}

/// "2026-12-03T13:16:22.291Z", as JavaScript's toISOString writes it (the
/// lock's notes), in µs since 1970.
pub fn parse_iso(text: &str) -> Option<u64> {
    let text = text.strip_suffix('Z')?;
    let (date, time) = text.split_once('T')?;
    let mut date = date.split('-').map(|n| n.parse::<i64>().ok());
    let (y, m, d) = (date.next()??, date.next()??, date.next()??);
    let mut time = time.split(':');
    let hour = time.next()?.parse::<u64>().ok()?;
    let minute = time.next()?.parse::<u64>().ok()?;
    let seconds = time.next()?;
    let (whole, fraction) = seconds.split_once('.').unwrap_or((seconds, ""));
    let second = whole.parse::<u64>().ok()?;
    let digits = fraction.get(..fraction.len().min(6))?;
    let micros = if digits.is_empty() {
        0
    } else {
        digits.parse::<u64>().ok()? * 10u64.pow(6 - digits.len() as u32)
    };
    let days = days_from_civil(y, m, d);
    if days < 0 || hour > 23 || minute > 59 || second > 60 {
        return None;
    }
    Some(days as u64 * 86400 * SECOND + hour * HOUR + minute * MINUTE + second * SECOND + micros)
}

const DAYS: [&str; 7] = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"];
const MONTHS: [&str; 12] = [
    "Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec",
];

/// "Tue 2 Dec 23:41".
pub fn day_and_time(at: Local) -> String {
    format!(
        "{} {} {} {:02}:{:02}",
        DAYS[at.weekday as usize % 7],
        at.day,
        MONTHS[(at.month as usize + 11) % 12],
        at.hour,
        at.minute
    )
}

/// "23:41".
pub fn clock(at: Local) -> String {
    format!("{:02}:{:02}", at.hour, at.minute)
}

/// How long, as a person says it: "0.62 s", "4.1 s", "45 s", "12 min",
/// "8 h 11 min".
pub fn length(us: u64) -> String {
    if us < SECOND {
        format!("{:.2} s", us as f64 / SECOND as f64)
    } else if us < 10 * SECOND {
        format!("{:.1} s", us as f64 / SECOND as f64)
    } else if us < MINUTE {
        format!("{} s", (us + SECOND / 2) / SECOND)
    } else if us < HOUR {
        format!("{} min", (us + MINUTE / 2) / MINUTE)
    } else {
        let minutes = (us + MINUTE / 2) / MINUTE;
        format!("{} h {} min", minutes / 60, minutes % 60)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn iso_times_read_to_the_microsecond() {
        assert_eq!(parse_iso("1970-01-01T00:00:01.5Z"), Some(1_500_000));
        assert_eq!(
            parse_iso("2026-12-03T13:16:22.291Z"),
            Some(1796303782291000)
        );
        assert_eq!(parse_iso("2026-12-03T13:16:22Z"), Some(1796303782000000));
        assert_eq!(parse_iso("2026-12-03 13:16:22"), None);
        assert_eq!(parse_iso("garbage"), None);
    }

    #[test]
    fn utc_days_and_lengths_read_as_a_person_says_them() {
        let at = utc(parse_iso("2026-12-02T23:41:00.000Z").unwrap());
        assert_eq!(day_and_time(at), "Wed 2 Dec 23:41");
        assert_eq!(clock(at), "23:41");
        assert_eq!(length(620_000), "0.62 s");
        assert_eq!(length(4_140_000), "4.1 s");
        assert_eq!(length(44_600_000), "45 s");
        assert_eq!(length(12 * MINUTE + 10 * SECOND), "12 min");
        assert_eq!(length(8 * HOUR + 11 * MINUTE), "8 h 11 min");
    }
}
