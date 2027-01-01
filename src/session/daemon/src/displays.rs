//! Keeps the laptop's panel, the X11 scale and Nova's wallpaper right as
//! displays come and go.
//!
//! A display coming or going, or a reload of Hyprland's settings, calls for
//! work, which a thread of its own does, so that events keep being read: the
//! clamshell pass (the panel off with the lid shut and another display on, and
//! back), the scale X11 apps are told, and the wallpaper drawn at the
//! displays' size. Once they have settled, a lid that is still shut is looked
//! at again: unplugged from its display, the computer sleeps.

use std::path::Path;
use std::sync::mpsc::{self, Receiver, RecvTimeoutError};
use std::thread;
use std::time::{Duration, Instant};

use nova_sd::poll::{poll, PollFd, POLLIN};

use crate::common::Context;
use crate::hypr::{self, Events};
use crate::say;

pub const DUTY: &str = "display-watch";

/// How long things wait; tests make it short.
#[derive(Debug, Clone, Copy)]
pub struct Pace {
    /// After the newest event, a pass: a dock brings its displays one by one,
    /// and Hyprland takes a moment over each.
    soon: Duration,
    /// And the last, when they have settled.
    settled: Duration,
    /// After the first reload for a display with no mode; each after it
    /// waits twice as long as the one before.
    reload: Duration,
}

const PACE: Pace = Pace {
    soon: Duration::from_secs(1),
    settled: Duration::from_secs(5),
    reload: Duration::from_secs(3),
};

/// A display turned on after it was found says nothing when it is ready:
/// Hyprland is reloaded this often, until it has a mode, and no more.
const RELOADS: u32 = 5;

#[derive(Debug, Clone, Copy, PartialEq)]
enum Heard {
    /// A display came or went.
    Displays,
    /// Hyprland read its settings again: other scales, modes or turns.
    Reload,
}

/// X11 apps told the displays' scale, and Nova's wallpaper, where it is the
/// background, drawn for their size.
fn fit(ctx: &Context) {
    ctx.run(&["nova-hyprland-x11-scale"]);
    ctx.run_for(&["nova-theme", "sharpen"], None, Duration::from_secs(10));
}

/// Does what is heard of until the events end, asleep while nothing is due.
fn work(ctx: &Context, pace: Pace, heard: &Receiver<Heard>) {
    // The passes still to come, and whether each is the last.
    let mut passes: Vec<(Instant, bool)> = Vec::new();
    // The next look for a display with no mode, and the looks before it.
    let mut look: Option<(Instant, u32)> = None;
    loop {
        let next = passes.first().map(|(at, _)| *at);
        let next = next.into_iter().chain(look.map(|(at, _)| at)).min();
        let first = match next {
            None => heard.recv().map_err(|_| RecvTimeoutError::Disconnected),
            Some(at) => heard.recv_timeout(at.saturating_duration_since(Instant::now())),
        };
        if first == Err(RecvTimeoutError::Disconnected) {
            return;
        }
        let news: Vec<Heard> = first.into_iter().chain(heard.try_iter()).collect();
        let now = Instant::now();
        if news.contains(&Heard::Displays) {
            let at_once = passes.is_empty().then_some((now, false));
            let later = [(now + pace.soon, false), (now + pace.settled, true)];
            passes = at_once.into_iter().chain(later).collect();
            look = Some((now, 0));
        } else if !news.is_empty() {
            fit(ctx);
            // Not one of its own reloads, which a look under way waits for.
            look = look.or(Some((now, 0)));
        }
        if let Some((_, last)) = passes.first().copied().filter(|(at, _)| *at <= now) {
            passes.remove(0);
            ctx.run(&["nova-hyprland-monitor-clamshell"]);
            fit(ctx);
            if last {
                ctx.run(&["nova-system-lid", "check"]);
            }
        }
        if let Some((_, looks)) = look.filter(|(at, _)| *at <= now) {
            look = None;
            // 1: every display has a mode. Anything else may yet change.
            if ctx.run(&["nova-hyprland-monitor-modeless"]) != Some(1) && looks < RELOADS {
                if ctx.run(&["nova-hyprland-reload-guard", "paused"]) != Some(0) {
                    ctx.run(&["hyprctl", "reload"]);
                }
                look = Some((Instant::now() + pace.reload * 2u32.pow(looks), looks + 1));
            }
        }
    }
}

/// Watches the displays of the Hyprland at <hypr> until it ends.
pub fn watch(ctx: &Context, hypr: &Path, pace: Pace) -> Result<(), String> {
    let mut events = Events::connect(hypr).map_err(|e| format!("Hyprland's events: {e}"))?;
    let (tell, heard) = mpsc::channel();
    // What came and went before this watched.
    let _ = tell.send(Heard::Displays);
    let worker = ctx.clone();
    thread::Builder::new()
        .name("display-work".into())
        .stack_size(128 * 1024)
        .spawn(move || work(&worker, pace, &heard))
        .map_err(|e| format!("could not start its thread: {e}"))?;
    loop {
        let mut fds = [PollFd::new(events.fd(), POLLIN)];
        poll(&mut fds, None).map_err(|e| format!("could not wait: {e}"))?;
        let lines = events
            .lines()
            .map_err(|e| format!("Hyprland's events: {e}"))?;
        for line in lines.ok_or("Hyprland's events ended")? {
            let news = match hypr::split(&line).0 {
                "monitoradded" | "monitorremoved" => Heard::Displays,
                "configreloaded" => Heard::Reload,
                _ => continue,
            };
            let _ = tell.send(news);
        }
    }
}

pub fn run(ctx: &Context) -> Result<(), String> {
    let Some(hypr) = ctx.hypr.clone() else {
        say!(DUTY, "not running inside a Hyprland session");
        return Ok(());
    };
    watch(ctx, &hypr, PACE)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::testing::{calls, context, stub, wait_until};
    use nova_sd::testing::{scratch, Scratch};
    use std::fs;
    use std::io::Write;
    use std::os::unix::net::{UnixListener, UnixStream};

    const QUICK: Pace = Pace {
        soon: Duration::from_millis(400),
        settled: Duration::from_millis(900),
        reload: Duration::from_millis(50),
    };

    /// A watch on a Hyprland of the test's, with stubs for what it runs;
    /// <modeless> is the body of the look for a display with no mode.
    fn watched(modeless: &str) -> (Scratch, UnixStream) {
        let dir = scratch("displays");
        let ctx = context(&dir);
        for name in [
            "nova-hyprland-monitor-clamshell",
            "nova-hyprland-x11-scale",
            "nova-theme",
            "nova-system-lid",
            "hyprctl",
        ] {
            stub(&dir, name, "exit 0");
        }
        let held = format!("[[ -e '{}/held' ]]", dir.display());
        stub(&dir, "nova-hyprland-reload-guard", &held);
        stub(&dir, "nova-hyprland-monitor-modeless", modeless);
        let listener = UnixListener::bind(dir.join(".socket2.sock")).unwrap();
        let hypr = dir.to_path_buf();
        thread::spawn(move || watch(&ctx, &hypr, QUICK));
        let (hyprland, _) = listener.accept().unwrap();
        (dir, hyprland)
    }

    fn count(dir: &Path, call: &str) -> usize {
        calls(dir).iter().filter(|c| c.starts_with(call)).count()
    }

    #[test]
    fn displays_that_change_are_passed_over_at_once_and_as_they_settle() {
        let (dir, mut hyprland) = watched("exit 1");
        let clamshell = || count(&dir, "nova-hyprland-monitor-clamshell");
        let lid = || count(&dir, "nova-system-lid check");
        // The start: a pass at once, one soon and the last, each with the
        // scale and the wallpaper, and the lid looked at after the last.
        wait_until("the start's passes", || lid() == 1);
        assert_eq!(clamshell(), 3);
        assert_eq!(count(&dir, "nova-hyprland-x11-scale"), 3);
        assert_eq!(count(&dir, "nova-theme sharpen"), 3);
        // A dock's displays, one after another: one pass at once between them.
        hyprland
            .write_all(b"monitoradded>>DP-2\nmonitoraddedv2>>2,DP-2,Dell\n")
            .unwrap();
        wait_until("the pass at once", || clamshell() == 4);
        hyprland.write_all(b"monitoradded>>DP-3\n").unwrap();
        wait_until("the dock's passes", || lid() == 2);
        assert_eq!(clamshell(), 6);
        // A reload fits what may have changed, with no pass.
        hyprland
            .write_all(b"workspace>>3\nconfigreloaded>>\n")
            .unwrap();
        wait_until("the reload", || count(&dir, "nova-theme sharpen") == 7);
        // Nothing more comes of it.
        thread::sleep(QUICK.settled * 2);
        assert_eq!((clamshell(), lid()), (6, 2));
        assert_eq!(count(&dir, "nova-theme sharpen"), 7);
    }

    #[test]
    fn a_display_with_no_mode_has_hyprland_reloaded_a_few_times_and_no_more() {
        // Hyprland says so of each reload, which must not start it over.
        let (dir, mut hyprland) = watched("exit 0");
        for n in 1..=RELOADS as usize {
            wait_until("a reload", || count(&dir, "hyprctl reload") == n);
            hyprland.write_all(b"configreloaded>>\n").unwrap();
        }
        thread::sleep(QUICK.reload * 2u32.pow(RELOADS) + QUICK.settled);
        assert_eq!(count(&dir, "hyprctl reload"), RELOADS as usize);
    }

    #[test]
    fn a_display_that_got_its_mode_or_an_update_under_way_gets_no_reload() {
        let (dir, _hyprland) = watched("(($(grep -c modeless \"${0%/*}/../calls\") <= 2))");
        wait_until("its mode", || {
            count(&dir, "nova-hyprland-monitor-modeless") == 3
        });
        assert_eq!(count(&dir, "hyprctl reload"), 2);
        let (dir, _hyprland) = watched("exit 0");
        fs::write(dir.join("held"), "").unwrap();
        wait_until("the looks", || {
            count(&dir, "nova-hyprland-monitor-modeless") as u32 > RELOADS
        });
        assert!(count(&dir, "hyprctl reload") <= 1);
    }
}
