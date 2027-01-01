//! Day and night where the computer is, for the adaptive theme that is light
//! by day and dark by night.

use std::process::{Command, Stdio};
use std::sync::Mutex;
use std::time::{SystemTime, UNIX_EPOCH};

use crate::theme::quiet;

const DAY: f64 = 86400.0;

/// Whether the sun is up, and when that changes, in seconds since 1970.
#[derive(Clone, Copy, Debug)]
pub struct Sun {
    pub up: bool,
    pub until: u64,
}

/// The sun now, where the weather's place or the time zone is, as the night
/// light has it. With neither, as on the equator where it is this time of day:
/// from six to six by the clock.
pub fn now() -> Sun {
    static LAST: Mutex<Option<Sun>> = Mutex::new(None);
    let time = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap_or_default()
        .as_secs_f64();
    let mut last = LAST.lock().unwrap_or_else(|broken| broken.into_inner());
    if let Some(sun) = last.filter(|sun| time < sun.until as f64) {
        return sun;
    }
    let place = said("nova-nightlight-place", &[]);
    let (latitude, longitude) = degrees(&place, "latitude")
        .zip(degrees(&place, "longitude"))
        .unwrap_or_else(|| (0.0, clock(said("date", &["+%z"]).trim())));
    let sun = sun(time, latitude, longitude);
    *last = Some(sun);
    sun
}

/// What a command says, nothing where it cannot run.
fn said(program: &str, args: &[&str]) -> String {
    Command::new(program)
        .args(args)
        .stdin(Stdio::null())
        .stderr(Stdio::null())
        .output()
        .map(|out| String::from_utf8_lossy(&out.stdout).into_owned())
        .unwrap_or_default()
}

/// The number `"<key>":` has in a line of JSON.
fn degrees(json: &str, key: &str) -> Option<f64> {
    let (_, rest) = json.split_once(&format!("\"{key}\":"))?;
    rest.split([',', '}']).next()?.trim().parse().ok()
}

/// The longitude where the sun is as the clock has it, by what the clock is
/// from UTC: +0530 is 82.5 degrees.
fn clock(offset: &str) -> f64 {
    let offset: f64 = offset.parse().unwrap_or(0.0);
    ((offset / 100.0).trunc() + offset % 100.0 / 60.0) * 15.0
}

/// The sunrise equation, good to a minute or two. Where the sun does not set,
/// or does not rise, the answer holds for the day at hand.
fn sun(time: f64, latitude: f64, longitude: f64) -> Sun {
    // Days since noon of 1 January 2000, UTC.
    let days = |time: f64| time / DAY - 10957.5;
    let nearest = (days(time) + longitude / 360.0).round();
    let turns = [-1.0, 0.0, 1.0].map(|day| {
        let noon = nearest + day - longitude / 360.0;
        let anomaly = (357.5291 + 0.985_600_28 * noon).to_radians();
        let centre =
            1.9148 * anomaly.sin() + 0.02 * (2.0 * anomaly).sin() + 0.0003 * (3.0 * anomaly).sin();
        let ecliptic = anomaly + (centre + 180.0 + 102.9372).to_radians();
        let transit = noon + 0.0053 * anomaly.sin() - 0.0069 * (2.0 * ecliptic).sin();
        let declination = (ecliptic.sin() * 23.4397_f64.to_radians().sin()).asin();
        let latitude = latitude.to_radians();
        let hour = ((-0.833_f64).to_radians().sin() - latitude.sin() * declination.sin())
            / (latitude.cos() * declination.cos());
        // Where it does not set, past midnight on both sides: the days are not
        // quite of one length, and would leave seconds of night between two.
        let half = if hour <= -1.0 {
            0.51
        } else {
            hour.min(1.0).acos() / std::f64::consts::TAU
        };
        [transit - half, transit + half].map(|turn| (turn + 10957.5) * DAY)
    });
    Sun {
        up: turns
            .iter()
            .any(|[rise, set]| (*rise..*set).contains(&time)),
        until: turns
            .iter()
            .flatten()
            .copied()
            .filter(|turn| *turn > time + 1.0)
            .fold(time + DAY, f64::min)
            .ceil() as u64,
    }
}

/// Has systemd run `nova-theme refresh` at `time`, and whenever the computer
/// comes to another time zone, in this session only. One planned already is
/// left as it is. What an app's part of a theme has in the background
/// (nova-theme-apply) goes on once the refresh is done.
pub fn refresh_at(time: u64) {
    let unit = "--unit=nova-theme-daylight";
    for when in [
        [format!("{unit}-{time}"), format!("--on-calendar=@{time}")],
        [format!("{unit}-zone"), "--on-timezone-change".into()],
    ] {
        let _ = quiet("systemd-run")
            .args(["--user", "--quiet", "--collect"])
            .args(when)
            .arg("--timer-property=PartOf=nova-session.target")
            .arg("--property=KillMode=process")
            .args(["nova-theme", "refresh"])
            .status();
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// 20 March 2026, 12:00 UTC, and 21 June 2026, 12:00 UTC.
    const SPRING: f64 = 1_774_008_000.0;
    const SUMMER: f64 = 1_782_043_200.0;
    const HOUR: f64 = 3600.0;
    const ROME: (f64, f64) = (41.9, 12.4833);

    #[test]
    fn the_sun_rises_and_sets_as_the_almanac_has_it() {
        // Rome on 21 June: 03:35 to 18:48 UTC.
        let noon = sun(SUMMER, ROME.0, ROME.1);
        assert!(noon.up);
        assert!((noon.until as f64 - (SUMMER + 6.8 * HOUR)).abs() < 300.0);
        let night = sun(SUMMER - 10.0 * HOUR, ROME.0, ROME.1);
        assert!(!night.up);
        assert!((night.until as f64 - (SUMMER - 8.42 * HOUR)).abs() < 300.0);
        // Evening: dark until the next day's sunrise.
        let evening = sun(SUMMER + 8.0 * HOUR, ROME.0, ROME.1);
        assert!(!evening.up && evening.until as f64 > SUMMER + 15.0 * HOUR);
    }

    #[test]
    fn day_is_by_the_place_not_by_the_clock_of_greenwich() {
        // Noon in Greenwich is night in Auckland and early morning in Denver.
        assert!(!sun(SPRING, -36.85, 174.76).up);
        assert!(!sun(SPRING, 39.74, -104.99).up);
        assert!(sun(SPRING + 2.0 * HOUR, 39.74, -104.99).up);
    }

    #[test]
    fn each_turn_is_followed_by_the_other() {
        let (mut time, mut sun_now) = (SPRING, sun(SPRING, ROME.0, ROME.1));
        for _ in 0..20 {
            let next = sun_now.until as f64;
            assert!(next > time && next < time + DAY);
            let after = sun(next, ROME.0, ROME.1);
            assert_ne!(after.up, sun_now.up, "at {next}");
            (time, sun_now) = (next, after);
        }
    }

    #[test]
    fn where_the_sun_never_sets_it_is_day_and_looked_at_again() {
        for hours in 0..24 {
            let time = SUMMER + f64::from(hours) * HOUR;
            let summer = sun(time, 78.2, 15.6);
            assert!(summer.up, "{hours}");
            assert!(summer.until as f64 > time && summer.until as f64 <= time + DAY + 1.0);
            assert!(!sun(time, -78.2, 15.6).up, "{hours}");
        }
    }

    #[test]
    fn a_summer_past_the_polar_circle_has_no_moment_of_night() {
        // 30 days around midsummer, in the north and in the south.
        for (midsummer, latitude) in [(SUMMER, 78.2), (SUMMER + 183.0 * DAY, -78.2)] {
            let mut time = midsummer - 15.0 * DAY;
            while time < midsummer + 15.0 * DAY {
                let sun = sun(time, latitude, 15.6);
                assert!(sun.up, "{latitude} at {time}");
                time = sun.until as f64;
            }
        }
    }

    #[test]
    fn reads_the_place() {
        let place = "{\"latitude\":-36.85,\"longitude\":174.7667,\"name\":\"Auckland\"}\n";
        assert_eq!(degrees(place, "latitude"), Some(-36.85));
        assert_eq!(degrees(place, "longitude"), Some(174.7667));
        assert_eq!(degrees("", "latitude"), None);
        assert_eq!(clock("+0530"), 82.5);
        assert_eq!(clock("-0930"), -142.5);
        assert_eq!(clock(""), 0.0);
    }
}
