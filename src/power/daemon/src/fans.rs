// ---------------------------------------------------------------- fans

use std::io::Write;
use std::path::Path;
use std::time::{Duration, Instant};

use crate::paths::FAN;
use crate::sysfs::{debug, read_trim, say, Writer};

// The EC owns the fans unless told otherwise, and it takes them back on its own
// if this process stops refreshing the watchdog. That ordering is the whole
// safety argument: the failure mode of a dead governor is a machine on the
// EC's own curve, not one that cooks.
pub(crate) struct Fans {
    pub(crate) available: bool,
    pub(crate) level: String,
    pub(crate) last_watchdog: Instant,
}

impl Fans {
    pub(crate) fn new() -> Self {
        // fan_control=0 is the default, and without it every level write is
        // rejected. Saying so once at startup is better than a silent no-op
        // that looks like a curve nobody tuned right.
        let available = Path::new(FAN).exists()
            && read_trim("/sys/module/thinkpad_acpi/parameters/fan_control").as_deref()
                == Some("Y");
        Fans {
            available,
            level: String::new(),
            last_watchdog: Instant::now() - Duration::from_secs(3600),
        }
    }

    pub(crate) fn set(&mut self, w: &mut Writer, level: &str, watchdog_secs: u64) {
        if !self.available {
            return;
        }
        // Refresh first, then set. If the level write fails, the watchdog we
        // just armed is what ends up mattering.
        let mut refreshed = false;
        if self.last_watchdog.elapsed() >= Duration::from_secs(watchdog_secs / 3 + 1)
            && w.write(FAN, &format!("watchdog {watchdog_secs}\n"))
        {
            self.last_watchdog = Instant::now();
            refreshed = true;
        }
        // Re-asserted on every refresh rather than only on change, because the
        // EC silently takes the fans back and our cache would never know: a
        // resume resets it, and so does the watchdog firing. A proc write every
        // ten seconds is cheaper than being wrong about it for an hour.
        if (self.level != level || refreshed) && w.write(FAN, &format!("level {level}\n")) {
            if self.level != level {
                debug!("fan level {level}");
            }
            self.level = level.to_string();
        }
    }

    // The fans back to the EC: on the way out, and with no temperature to go by.
    pub(crate) fn release(&mut self, w: &mut Writer) {
        if !self.available || self.level == "auto" {
            return;
        }
        if w.write(FAN, "level auto\n") {
            say!("fan level auto (released to the EC)");
            self.level = "auto".to_string();
        }
    }
}

// A fan level as the EC takes it: 0, still, to 7, and full speed, past 7 and
// unregulated, as fast as the fans go.
pub(crate) const FULL: u8 = 8;

pub(crate) fn level_name(level: u8) -> String {
    if level >= FULL {
        "full-speed".to_string()
    } else {
        level.to_string()
    }
}

// Each level from the temperature it starts at. The EC's own curve stops at
// about 3,600-4,000 rpm with the package held at its 96 °C, short of what the
// fans can do (fact 51). Plugged in, there is no battery to spare: the fans
// are still at rest and reach full speed under any load that lasts.
pub(crate) const AC_CURVE: &[(f64, u8)] = &[
    (55.0, 1),
    (62.0, 2),
    (68.0, 3),
    (74.0, 4),
    (79.0, 5),
    (84.0, 7),
    (88.0, FULL),
];

// On battery, still to 70 °C: a warm chassis is cheaper than a spinning fan,
// which is most of a watt itself, and the tiers keep the package cooler.
pub(crate) const BATTERY_CURVE: &[(f64, u8)] =
    &[(70.0, 1), (78.0, 2), (84.0, 4), (88.0, 7), (92.0, FULL)];

fn curve_level(curve: &[(f64, u8)], temp: f64) -> u8 {
    curve
        .iter()
        .take_while(|(at, _)| temp >= *at)
        .last()
        .map_or(0, |(_, level)| *level)
}

// The curve, read from the heat the fans can move rather than from every spike.
// A burst takes the package to 90 °C for a second and the heatsink barely
// notices, so the curve reads an average: of the last five seconds or so as
// the heat rises (the heatsink takes about that long to follow), so the fans
// rise as heat builds, not at each spike; of the last ten as it falls, as a
// heatsink cools slower than it warms. A package at its critical temperature
// for three polls is not a spike: full speed at once.
//
// They rise at once and come down slowly, a level at a time, once the average
// is 3 °C below where the level starts: full speed after 30 s, the loud
// levels above 4 after 50 s each, the quiet ones after 12 s. That time counts
// while the heat falls or holds, up to a degree over the average, so a load
// coming back does not count as cool while the average climbs back to it.
// With 12 s for every level, counted from the first cool poll, a build's
// pauses set them hunting: 383 changes in one boot, a typical run 5, 7, 5, 4,
// 5, full in four minutes, and a change is what is heard.
pub(crate) struct FanCurve {
    pub(crate) level: u8,
    average: Option<f64>,
    hot_polls: u32,
    // How long the heat has been under the level, counted while it falls or
    // holds: a load coming back stops the count while the average climbs
    // back, as a slow average rising through a cool stretch is no cooling.
    cool_for: Duration,
    last_step: Option<Instant>,
}

impl FanCurve {
    const DOWN_MARGIN: f64 = 3.0;
    // Over the average by more than this, the heat is rising: a degree, the
    // sensors' step. A steady 60 °C after a cooler minute stays just over an
    // average closing in on it, and counted as rising, it never counted as
    // cool: the fans stayed at 7 for good after a load.
    const RISING_BY: f64 = 1.0;
    const RISE: f64 = 0.2;
    const FALL: f64 = 0.1;

    // How long the average must stay under a level before the fans come down
    // from it.
    fn down_after(level: u8) -> Duration {
        Duration::from_secs(if level >= FULL {
            30
        } else if level > 4 {
            50
        } else {
            12
        })
    }

    pub(crate) fn new() -> Self {
        FanCurve {
            level: 0,
            average: None,
            hot_polls: 0,
            cool_for: Duration::ZERO,
            last_step: None,
        }
    }

    // A resume, or fans the EC has had: start from the heat there is now.
    pub(crate) fn forget(&mut self) {
        self.level = 0;
        self.average = None;
        self.hot_polls = 0;
        self.cool_for = Duration::ZERO;
        self.last_step = None;
    }

    pub(crate) fn step(
        &mut self,
        curve: &[(f64, u8)],
        temp: f64,
        critical: f64,
        now: Instant,
    ) -> u8 {
        let rising = self.average.is_some_and(|a| temp > a + Self::RISING_BY);
        let average = self.average.map_or(temp, |a| {
            a + (temp - a) * if rising { Self::RISE } else { Self::FALL }
        });
        self.average = Some(average);
        let since_last = self
            .last_step
            .map_or(Duration::ZERO, |t| now.saturating_duration_since(t));
        self.last_step = Some(now);
        self.hot_polls = if temp >= critical {
            self.hot_polls + 1
        } else {
            0
        };
        if self.hot_polls >= 3 {
            self.level = FULL;
            self.cool_for = Duration::ZERO;
            return FULL;
        }
        let want = curve_level(curve, average);
        if want >= self.level || curve_level(curve, average + Self::DOWN_MARGIN) >= self.level {
            self.level = self.level.max(want);
            self.cool_for = Duration::ZERO;
            return self.level;
        }
        if !rising {
            self.cool_for += since_last;
        }
        if self.cool_for >= Self::down_after(self.level) {
            // The curve's next level down, or still.
            self.level = curve
                .iter()
                .map(|(_, level)| *level)
                .filter(|level| *level < self.level)
                .max()
                .unwrap_or(0);
            self.cool_for = Duration::ZERO;
        }
        self.level
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    // A curve stepped once a second at each temperature in turn.
    fn heat(curve: &mut FanCurve, shape: &[(f64, u8)], temps: &[f64], from: Instant) -> Vec<u8> {
        temps
            .iter()
            .enumerate()
            .map(|(i, t)| curve.step(shape, *t, 92.0, from + Duration::from_secs(i as u64)))
            .collect()
    }

    #[test]
    fn a_second_long_spike_does_not_spin_the_fans() {
        let mut curve = FanCurve::new();
        let levels = heat(
            &mut curve,
            AC_CURVE,
            &[45.0, 45.0, 90.0, 45.0, 45.0],
            Instant::now(),
        );
        assert_eq!(levels, [0, 0, 0, 0, 0]);
    }

    #[test]
    fn plugged_in_a_load_that_lasts_reaches_full_speed() {
        let mut curve = FanCurve::new();
        // Under critical: the average climbs, in about 17 s to where full
        // speed starts. A package held at its 96 °C gets there in three.
        let temps: Vec<f64> = [45.0].into_iter().chain([89.0; 20]).collect();
        let levels = heat(&mut curve, AC_CURVE, &temps, Instant::now());
        assert_eq!(levels[1], 0);
        assert!(levels.windows(2).all(|w| w[1] >= w[0]), "{levels:?}");
        assert_eq!(*levels.last().unwrap(), FULL);
    }

    #[test]
    fn a_critical_package_for_three_polls_is_full_speed_at_once() {
        let mut curve = FanCurve::new();
        let levels = heat(
            &mut curve,
            BATTERY_CURVE,
            &[40.0, 95.0, 95.0, 95.0],
            Instant::now(),
        );
        assert_eq!(levels, [0, 0, 0, FULL]);
    }

    // Full speed held 30 s once the heat is gone, the levels above 4 50 s
    // each, the quiet ones 12 s: a load's end is heard as a slow fall, not as
    // steps every few seconds.
    #[test]
    fn the_fans_come_down_a_level_at_a_time_and_slowly_from_the_loud_ones() {
        let mut curve = FanCurve::new();
        let now = Instant::now();
        heat(&mut curve, AC_CURVE, &[95.0; 4], now);
        assert_eq!(curve.level, FULL);
        let levels = heat(
            &mut curve,
            AC_CURVE,
            &[40.0; 240],
            now + Duration::from_secs(4),
        );
        let polls_at = |level: u8| levels.iter().filter(|l| **l == level).count();
        assert!(polls_at(FULL) >= 30, "{levels:?}");
        assert_eq!(polls_at(7), 50, "{levels:?}");
        assert_eq!(polls_at(5), 50, "{levels:?}");
        assert_eq!(polls_at(4), 12, "{levels:?}");
        assert_eq!(polls_at(3), 12, "{levels:?}");
        assert!(levels.windows(2).all(|w| w[1] <= w[0]), "{levels:?}");
        assert_eq!(*levels.last().unwrap(), 0);
    }

    // A build plugged in: forty seconds of work, then twenty-five of linking
    // or waiting on the disk, ten minutes long. The fans reach full speed and
    // stay there. With 12 s a step they went full, 7, 5 and back up in
    // every pause, 38 changes in the ten minutes.
    #[test]
    fn a_build_s_pauses_do_not_set_the_fans_hunting() {
        let mut curve = FanCurve::new();
        let temps: Vec<f64> = (0..10)
            .flat_map(|_| [90.0; 40].into_iter().chain([62.0; 25]))
            .collect();
        let levels = heat(&mut curve, AC_CURVE, &temps, Instant::now());
        let top = levels.iter().position(|l| *l == FULL).unwrap();
        assert!(top < 20, "{levels:?}");
        let changes = levels[top..].windows(2).filter(|w| w[0] != w[1]).count();
        assert_eq!(changes, 0, "{levels:?}");
    }

    #[test]
    fn near_a_level_s_start_the_fans_hold() {
        let mut curve = FanCurve::new();
        let now = Instant::now();
        heat(&mut curve, AC_CURVE, &[75.0; 30], now);
        assert_eq!(curve.level, 4);
        // 2 °C under where level 4 starts, for a minute: within the margin.
        let levels = heat(
            &mut curve,
            AC_CURVE,
            &[72.0; 60],
            now + Duration::from_secs(30),
        );
        assert!(levels.iter().all(|l| *l == 4), "{levels:?}");
    }

    // A load, a minute a little cooler, then a steady 60 °C: the fans come
    // down to the level the 60 holds (2, within 3 °C of where it starts) in
    // under three minutes. Counted only while the heat was under the
    // average, they stayed at 7 for good, as a steady 60 read just over an
    // average closing in on it.
    #[test]
    fn a_steady_heat_after_a_load_brings_the_fans_down() {
        let mut curve = FanCurve::new();
        let temps: Vec<f64> = [90.0; 60]
            .into_iter()
            .chain([55.0; 60])
            .chain([60.0; 1800])
            .collect();
        let levels = heat(&mut curve, AC_CURVE, &temps, Instant::now());
        assert_eq!(levels[59], FULL);
        let down = levels.iter().skip(60).position(|l| *l == 2);
        assert!(down.is_some_and(|s| s < 180), "{down:?}");
        assert_eq!(*levels.last().unwrap(), 2);
    }
}
