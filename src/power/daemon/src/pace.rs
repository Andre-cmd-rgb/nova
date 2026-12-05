// ---------------------------------------------------------------- pace

// How long the loop waits between looks. Each wait is a wakeup, and each look
// reads the package's temperature, which the kernel takes from a register of
// one of the package's CPUs: an interrupt sent to it, and two sleeps here
// until it answers. A second apart, that was 185 wakeups a minute (the
// idle-cost audit, 2026-12-04).
//
// So: a second apart while anything can move, as it always was, and five once
// the machine has been still for five looks in a row. Still is all of:
//
// - **the package held to the mode's lowest tier**, no boost and not
//   everything (plugged in in Performance a package may draw 135 W, and one
//   thread's heat makes no task wait for a CPU, so nothing would say so);
// - **little load**: no more busy than counts as done (busy_fall);
// - **cool**: the package and what the fans go by 10 °C or more under the
//   lowest heat anything here acts at (the fans' first step on the curve in
//   use, the throttle);
// - **the fans at rest, or the EC's, and the discrete GPU asleep** (its heat
//   is read every 3 s while it is awake, inputs.rs);
// - **nothing but the time ended the wait**: no resume, plug, boost, change
//   of mode or load.
//
// A long wait ends early for any of those (wake.rs): a load that makes tasks
// wait for a CPU, a plug or a boost, a change of mode, a resume. The look
// then is not still, so the next is a second later, and the ladder's dwell
// starts there, about where a second's look would have started it.
//
// A look still but on the rise, 3 °C warmer or 10 points busier than the one
// before, is looked at again a second later: a rise that goes on is no longer
// still, and a blip (the package's sensor jumps a few degrees at a wakeup)
// costs that one look.

use std::time::Duration;

use crate::wake::{Waited, Woke};

pub(crate) const LONG: Duration = Duration::from_secs(5);
// Still looks in a row before the first long wait.
const STILL_LOOKS: u32 = 5;
// How far under the lowest heat anything acts at a still machine is.
const COOL_BY: f64 = 10.0;
// Warmer than the look before by this much: heat on its way, perhaps.
const WARMING_BY: f64 = 3.0;
// Busier than the look before by this much: a load on its way, perhaps.
const BUSIER_BY: f64 = 10.0;

// The long wait: five seconds, or the time a look takes anyway if that is
// longer, and never so long that the fan watchdog's refresh (every third of
// it, fans.rs) could come late.
pub(crate) fn long_wait(fast: Duration, fan_watchdog_secs: u64) -> Duration {
    LONG.min(Duration::from_secs(fan_watchdog_secs / 3))
        .max(fast)
}

// What happened since the look before, besides what the look reads: how its
// wait ended, and what the loop found as it began this one.
#[derive(Clone, Copy, Debug)]
pub(crate) struct Since {
    pub(crate) waited: Waited,
    // The settings read again (SIGHUP).
    pub(crate) reloaded: bool,
    // The computer slept, however briefly.
    pub(crate) resumed: bool,
    // Plugged in or out.
    pub(crate) plugged: bool,
}

impl Since {
    // Whether nothing but the time ended the wait (Look::quiet): it ran its
    // time with every wake there to end it early, nothing came meanwhile,
    // and the loop found no reload, resume or plug.
    pub(crate) fn quiet(&self) -> bool {
        self.waited.woke == Woke::Time
            && !self.waited.came
            && self.waited.complete
            && !self.reloaded
            && !self.resumed
            && !self.plugged
    }
}

// What one look found, as far as the wait after it goes.
#[derive(Clone, Copy, Debug)]
pub(crate) struct Look {
    // Nothing but the time ended the wait before it.
    pub(crate) quiet: bool,
    // The package held to the mode's lowest tier: no boost, not everything.
    pub(crate) at_floor: bool,
    pub(crate) busy: f64,
    pub(crate) busy_fall: f64,
    // The package's heat, and the hottest heat the fans go by.
    pub(crate) temp: Option<f64>,
    pub(crate) hottest: Option<f64>,
    // The lowest heat anything here acts at.
    pub(crate) acts_at: f64,
    // The fans still, or the EC's to run.
    pub(crate) fans_at_rest: bool,
    pub(crate) card_awake: bool,
}

#[derive(Debug, PartialEq)]
enum Found {
    Moving,
    // Still, but warmer or busier than the look before by enough to look
    // again soon.
    Rising,
    Still,
}

impl Look {
    fn found(&self, before: &Before) -> Found {
        let cool = self.acts_at - COOL_BY;
        let Some(temp) = self.temp else {
            return Found::Moving;
        };
        let still = self.quiet
            && self.at_floor
            && self.busy <= self.busy_fall
            && temp <= cool
            && self.hottest.is_none_or(|h| h <= cool)
            && self.fans_at_rest
            && !self.card_awake;
        // The first look has no look before it to tell a rise by.
        let rising = before.busy.is_none_or(|b| self.busy >= b + BUSIER_BY)
            || before.temp.is_none_or(|t| temp >= t + WARMING_BY);
        match (still, rising) {
            (false, _) => Found::Moving,
            (true, true) => Found::Rising,
            (true, false) => Found::Still,
        }
    }
}

// The look before's busy share and heat, the last there was.
#[derive(Default)]
struct Before {
    busy: Option<f64>,
    temp: Option<f64>,
}

pub(crate) struct Pace {
    fast: Duration,
    long: Duration,
    // Still looks in a row, a rising one counted as one short of enough.
    still: u32,
    before: Before,
}

impl Pace {
    pub(crate) fn new(fast: Duration, long: Duration) -> Pace {
        Pace {
            fast,
            long,
            still: 0,
            before: Before::default(),
        }
    }

    // The wait after <look>.
    pub(crate) fn next(&mut self, look: &Look) -> Duration {
        let found = look.found(&self.before);
        self.before.busy = Some(look.busy);
        if look.temp.is_some() {
            self.before.temp = look.temp;
        }
        self.still = match found {
            Found::Moving => 0,
            Found::Rising => self.still.min(STILL_LOOKS - 1),
            Found::Still => self.still.saturating_add(1),
        };
        if self.still >= STILL_LOOKS {
            self.long
        } else {
            self.fast
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::config::Config;
    use crate::fans::{FanCurve, AC_CURVE, BATTERY_CURVE};
    use crate::governor::{Governor, Mode};
    use crate::modes::Saving;
    use std::time::Instant;

    const FAST: Duration = Duration::from_secs(1);

    fn quiet_look(temp: f64) -> Look {
        Look {
            quiet: true,
            at_floor: true,
            busy: 2.0,
            busy_fall: 30.0,
            temp: Some(temp),
            hottest: Some(temp),
            acts_at: 70.0,
            fans_at_rest: true,
            card_awake: false,
        }
    }

    #[test]
    fn five_still_looks_make_the_wait_five_seconds_and_anything_else_a_second() {
        let mut pace = Pace::new(FAST, LONG);
        let waits: Vec<Duration> = (0..7).map(|_| pace.next(&quiet_look(45.0))).collect();
        // The first look has no heat before it to tell warming by.
        assert_eq!(waits, [FAST, FAST, FAST, FAST, FAST, LONG, LONG]);
        let not_still = [
            Look {
                quiet: false,
                ..quiet_look(45.0)
            },
            Look {
                at_floor: false,
                ..quiet_look(45.0)
            },
            Look {
                busy: 31.0,
                ..quiet_look(45.0)
            },
            Look {
                temp: None,
                ..quiet_look(45.0)
            },
            quiet_look(60.5),
            Look {
                hottest: Some(61.0),
                ..quiet_look(45.0)
            },
            Look {
                fans_at_rest: false,
                ..quiet_look(45.0)
            },
            Look {
                card_awake: true,
                ..quiet_look(45.0)
            },
        ];
        for look in not_still {
            let mut pace = Pace::new(FAST, LONG);
            for _ in 0..6 {
                pace.next(&quiet_look(45.0));
            }
            assert_eq!(pace.next(&look), FAST, "{look:?}");
            // And five still looks again before the next long wait.
            for _ in 0..4 {
                assert_eq!(pace.next(&quiet_look(45.0)), FAST);
            }
            assert_eq!(pace.next(&quiet_look(45.0)), LONG);
        }
        // Busier by 10 points, or 3 °C warmer, than the look before, however
        // little or cool: a second later, and back to five if that one is
        // still; a rise that goes on stays a second apart.
        let busier = Look {
            busy: 12.0,
            ..quiet_look(40.0)
        };
        for rise in [busier, quiet_look(43.0)] {
            let mut pace = Pace::new(FAST, LONG);
            for _ in 0..6 {
                pace.next(&quiet_look(40.0));
            }
            assert_eq!(pace.next(&rise), FAST, "{rise:?}");
            assert_eq!(pace.next(&rise), LONG, "{rise:?}");
        }
        let mut pace = Pace::new(FAST, LONG);
        for _ in 0..6 {
            pace.next(&quiet_look(40.0));
        }
        for temp in [43.0, 46.0, 49.0, 52.0] {
            assert_eq!(pace.next(&quiet_look(temp)), FAST, "{temp} °C");
        }
        assert_eq!(pace.next(&quiet_look(52.0)), LONG);
    }

    // Anything but the time running out, with every wake there to end the
    // wait, makes the look after it no still one.
    #[test]
    fn only_a_wait_that_ran_its_time_with_nothing_else_is_quiet() {
        let quiet = Since {
            waited: Waited {
                woke: Woke::Time,
                came: false,
                complete: true,
            },
            reloaded: false,
            resumed: false,
            plugged: false,
        };
        assert!(quiet.quiet());
        let mut not = Vec::new();
        for woke in [Woke::Load, Woke::Event, Woke::Signal] {
            not.push(Since {
                waited: Waited {
                    woke,
                    ..quiet.waited
                },
                ..quiet
            });
        }
        not.push(Since {
            waited: Waited {
                came: true,
                ..quiet.waited
            },
            ..quiet
        });
        // A wait that nothing could have ended early: a second's sleep
        // where a wake is missing.
        not.push(Since {
            waited: Waited {
                complete: false,
                ..quiet.waited
            },
            ..quiet
        });
        not.push(Since {
            reloaded: true,
            ..quiet
        });
        not.push(Since {
            resumed: true,
            ..quiet
        });
        not.push(Since {
            plugged: true,
            ..quiet
        });
        for since in not {
            assert!(!since.quiet(), "{since:?}");
        }
    }

    #[test]
    fn the_long_wait_keeps_the_fan_watchdog_fed() {
        assert_eq!(long_wait(FAST, 30), LONG);
        assert_eq!(long_wait(FAST, 12), Duration::from_secs(4));
        // A look every ten seconds by the config is that long already.
        assert_eq!(
            long_wait(Duration::from_secs(10), 30),
            Duration::from_secs(10)
        );
        assert_eq!(long_wait(FAST, 5), FAST);
    }

    // A machine for the loop to look at: its load and heat at t seconds, and
    // when the CPU pressure trigger would fire between two times, if it does.
    struct Machine {
        ac: bool,
        saving: Saving,
        busy: Box<dyn Fn(f64) -> f64>,
        heat: Box<dyn Fn(f64) -> f64>,
        pressure: Box<dyn Fn(f64, f64) -> Option<f64>>,
    }

    // What a look decided: when, the governor's mode, the fans' level.
    #[derive(Clone, Copy, Debug, PartialEq)]
    struct Seen {
        at: f64,
        mode: Mode,
        fans: u8,
    }

    // The busy share over [from, to], as /proc/stat's counters give it.
    fn busy_over(busy: &dyn Fn(f64) -> f64, from: f64, to: f64) -> f64 {
        let steps = ((to - from) * 100.0).round().max(1.0) as usize;
        let dt = (to - from) / steps as f64;
        (0..steps)
            .map(|i| busy(from + (i as f64 + 0.5) * dt))
            .sum::<f64>()
            / steps as f64
    }

    // The governor and the fans as the loop drives them for <secs>: a look a
    // second apart as before (paced false), or paced, with the trigger ending
    // a long wait.
    fn drive(machine: &Machine, paced: bool, secs: f64) -> Vec<Seen> {
        let cfg = Config::default();
        let mut gov = Governor::new(cfg.clone());
        let mut curve = FanCurve::new();
        let mut pace = Pace::new(FAST, LONG);
        let shape = if machine.ac { AC_CURVE } else { BATTERY_CURVE };
        let floor = machine.saving.range(cfg.tiers.len() - 1).0;
        let start = Instant::now();
        let (mut at, mut wait, mut seen) = (0.0, FAST, Vec::new());
        while at < secs {
            let before = at;
            let mut quiet = true;
            at += wait.as_secs_f64();
            // The trigger ends a long wait; one that fired as a wait ran out,
            // or in a second's, is taken in at the look, which is then no
            // still one.
            if let Some(fired) = (machine.pressure)(before, at) {
                quiet = false;
                if wait > FAST {
                    at = fired;
                }
            }
            let now = start + Duration::from_secs_f64(at);
            let busy = busy_over(&*machine.busy, before, at);
            let temp = (machine.heat)(at);
            let mode = gov.step(machine.ac, machine.saving, false, busy, Some(temp), now);
            gov.mode = mode;
            let fans = curve.step(shape, temp, cfg.temp_critical, now);
            seen.push(Seen { at, mode, fans });
            let look = Look {
                quiet,
                at_floor: mode == Mode::Tier(floor),
                busy,
                busy_fall: cfg.busy_fall,
                temp: Some(temp),
                hottest: Some(temp),
                acts_at: shape[0].0.min(cfg.temp_throttle),
                fans_at_rest: fans == 0,
                card_awake: false,
            };
            wait = if paced { pace.next(&look) } else { FAST };
        }
        seen
    }

    fn first(seen: &[Seen], what: impl Fn(&Seen) -> bool) -> f64 {
        seen.iter().find(|s| what(s)).expect("never seen").at
    }

    #[test]
    fn a_still_machine_settles_to_a_look_every_five_seconds() {
        let idle = Machine {
            ac: false,
            saving: Saving::Saver,
            busy: Box::new(|_| 2.0),
            heat: Box::new(|t| 45.0 + (t * 7.0).sin()),
            pressure: Box::new(|_, _| None),
        };
        let seen = drive(&idle, true, 600.0);
        // Six a second apart (the first has no heat before it to tell
        // warming by), then one every five seconds: 125, not 600.
        assert!(seen.len() <= 125, "{}", seen.len());
        assert!(seen[6..].windows(2).all(|w| w[1].at - w[0].at == 5.0));
        // And it does what a second's looks do.
        let before = drive(&idle, false, 600.0);
        assert!(seen
            .iter()
            .chain(&before)
            .all(|s| s.mode == Mode::Tier(0) && s.fans == 0));
    }

    // A build of as many jobs as the CPUs has threads, from <start>: its tasks
    // wait for a CPU at once, and the trigger fires at the kernel's next look
    // at its averages, which it takes every two seconds (wake.rs): up to two
    // seconds in.
    fn build(saving: Saving, start: f64, pressure: bool) -> Machine {
        Machine {
            ac: false,
            saving,
            busy: Box::new(move |t| if t >= start { 100.0 } else { 2.0 }),
            heat: Box::new(|_| 50.0),
            pressure: Box::new(move |from, to| {
                let fires = ((start + 0.02) / 2.0).ceil() * 2.0;
                (pressure && fires > from && fires <= to).then_some(fires)
            }),
        }
    }

    // Started at any moment of a long wait, a load that makes tasks wait
    // climbs the ladder within two seconds of when a look every second
    // climbed it, a rung at a time, in Balanced and in Performance: the
    // trigger's two seconds at most, where a look every second saw it
    // within one, then the same dwell.
    #[test]
    fn a_load_that_makes_tasks_wait_is_acted_on_within_the_trigger_s_two_seconds() {
        for saving in [Saving::Balanced, Saving::Performance] {
            let (floor, top) = saving.range(3);
            for tenth in 0..50 {
                let start = 100.0 + tenth as f64 / 10.0;
                let paced = drive(&build(saving, start, true), true, 200.0);
                let every_second = drive(&build(saving, start, false), false, 200.0);
                // At rest before it: long waits.
                assert!(paced.iter().filter(|s| s.at < start).count() < 30);
                for tier in floor + 1..=top {
                    let new = first(&paced, |s| s.mode == Mode::Tier(tier));
                    let old = first(&every_second, |s| s.mode == Mode::Tier(tier));
                    assert!(
                        new <= old + 2.0,
                        "{saving:?} from {start} s: tier {tier} at {new} s, not {old}"
                    );
                }
            }
        }
    }

    // A load that makes nothing wait (fewer jobs than threads) sends no
    // trigger: it is seen at the next look, and the ladder climbs at most a
    // long wait later than before (one that starts in the wait's last half
    // second reads as no load at all, and the look after is the long wait's).
    #[test]
    fn a_load_that_makes_nothing_wait_is_seen_at_the_next_look() {
        for tenth in 0..50 {
            let start = 100.0 + tenth as f64 / 10.0;
            let paced = drive(&build(Saving::Balanced, start, false), true, 200.0);
            let every_second = drive(&build(Saving::Balanced, start, false), false, 200.0);
            let new = first(&paced, |s| s.mode == Mode::Tier(1));
            let old = first(&every_second, |s| s.mode == Mode::Tier(1));
            assert!(
                new <= old + LONG.as_secs_f64(),
                "from {start} s: at {new} s, not {old}"
            );
        }
    }

    // Wherever heat can matter, the looks are a second apart and decide what
    // they did: plugged in in Performance, where the package may draw
    // everything, and on battery within 10 °C of the fans' first step. A heat
    // step there is acted on exactly as before.
    #[test]
    fn heat_where_it_can_matter_is_looked_at_every_second() {
        let hot_step = |at: f64| move |t: f64| if t >= at { 95.0 } else { 47.0 };
        let near = |t: f64| if t >= 130.3 { 80.0 } else { 62.0 };
        let machines = [
            (
                true,
                Saving::Performance,
                Box::new(hot_step(130.3)) as Box<dyn Fn(f64) -> f64>,
            ),
            (false, Saving::Balanced, Box::new(near)),
        ];
        for (ac, saving, heat) in machines {
            let machine = Machine {
                ac,
                saving,
                busy: Box::new(|_| 2.0),
                heat,
                pressure: Box::new(|_, _| None),
            };
            assert_eq!(drive(&machine, true, 300.0), drive(&machine, false, 300.0));
        }
    }

    // Heat from rest with no load to wake it (a thing the floor tier's watts
    // cannot do): seen at the next look, a long wait at most, and looked at
    // every second from there, so the fans come on at most that much later.
    #[test]
    fn heat_from_rest_is_seen_at_the_next_look_and_every_second_after() {
        for tenth in 0..50 {
            let step = 100.0 + tenth as f64 / 10.0;
            let machine = Machine {
                ac: false,
                saving: Saving::Saver,
                busy: Box::new(|_| 2.0),
                heat: Box::new(move |t| if t >= step { 90.0 } else { 45.0 }),
                pressure: Box::new(|_, _| None),
            };
            let paced = drive(&machine, true, 200.0);
            let every_second = drive(&machine, false, 200.0);
            let seen = first(&paced, |s| s.at >= step);
            assert!(seen - step <= LONG.as_secs_f64(), "at {seen} s");
            let after: Vec<&Seen> = paced.iter().filter(|s| s.at >= seen).take(60).collect();
            assert!(after.windows(2).all(|w| w[1].at - w[0].at == 1.0));
            let late = (LONG - FAST).as_secs_f64();
            for level in [1, 2, 4] {
                let new = first(&paced, |s| s.fans >= level);
                let old = first(&every_second, |s| s.fans >= level);
                assert!(new <= old + late, "level {level} at {new} s, not {old}");
            }
        }
    }
}
