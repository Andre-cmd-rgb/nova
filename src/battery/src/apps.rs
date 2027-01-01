//! What used the processor, by app. Nova starts each app in a systemd unit
//! of its own, and the kernel counts the processor time of each.

use std::collections::BTreeMap;
use std::fs;
use std::os::unix::fs::MetadataExt;
use std::path::Path;

/// Microseconds by unit, or by app.
pub type Times = BTreeMap<String, i64>;

/// Everything that ran, the desktop itself, and work sent to the background
/// (a build). No app's id starts with a dot.
pub const ALL: &str = ".all";
pub const DESKTOP: &str = ".desktop";
pub const BACKGROUND: &str = ".background";

fn time(group: &Path) -> Option<i64> {
    let stat = fs::read_to_string(group.join("cpu.stat")).ok()?;
    stat.lines()
        .find_map(|line| line.strip_prefix("usage_usec "))?
        .parse()
        .ok()
}

/// The counters now, by unit. <root> is /sys/fs/cgroup.
pub fn counters(root: &Path) -> Times {
    let mut times = Times::new();
    let Some(all) = time(root) else { return times };
    times.insert(ALL.into(), all);
    let Ok(uid) = fs::metadata("/proc/self").map(|me| me.uid()) else {
        return times;
    };
    let user = root.join(format!("user.slice/user-{uid}.slice/user@{uid}.service"));
    for (name, slice) in [(DESKTOP, "session.slice"), (BACKGROUND, "background.slice")] {
        if let Some(time) = time(&user.join(slice)) {
            times.insert(name.into(), time);
        }
    }
    for slice in ["app.slice", "app.slice/app-graphical.slice"] {
        let Ok(units) = fs::read_dir(user.join(slice)) else {
            continue;
        };
        for unit in units.flatten() {
            let name = unit.file_name().to_string_lossy().into_owned();
            if app(&name).is_none() {
                continue;
            }
            if let Some(time) = time(&unit.path()) {
                times.insert(name, time);
            }
        }
    }
    times
}

/// The app a unit is for, by the names uwsm, KDE and Flatpak all use:
/// app[-launcher]-ID-RANDOM.scope, app[-launcher]-ID@RANDOM.service and
/// app-ID.slice, with a dash in an ID written \x2d.
fn app(unit: &str) -> Option<String> {
    if unit.starts_with('.') {
        return Some(unit.into());
    }
    let (name, kind) = unit.strip_prefix("app-")?.rsplit_once('.')?;
    let name = match kind {
        "scope" => name.rsplit_once('-')?.0,
        "service" => name.split('@').next()?,
        "slice" if name != "graphical" => name,
        _ => return None,
    };
    let id = name.rsplit('-').next()?.replace("\\x2d", "-");
    // One the message bus started: dbus-:1.21-org.example.App.
    let id = match id.strip_prefix("dbus-:") {
        Some(rest) => rest.split_once('-')?.1.to_string(),
        None => id,
    };
    (!id.is_empty()).then_some(id)
}

/// What each app used between two readings. A unit new since then is taken
/// whole: it began in between.
pub fn spent(before: &Times, now: &Times) -> Times {
    let mut spent = Times::new();
    if before.is_empty() {
        return spent;
    }
    for (unit, time) in now {
        let used = time - before.get(unit).copied().unwrap_or(0);
        if let Some(id) = app(unit).filter(|_| used > 0) {
            *spent.entry(id).or_default() += used;
        }
    }
    spent
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn units_are_named_by_their_apps() {
        for (unit, id) in [
            (
                "app-Hyprland-google\\x2dchrome-b495a5aa.scope",
                "google-chrome",
            ),
            ("app-flatpak-us.zoom.Zoom-12345.scope", "us.zoom.Zoom"),
            ("app-mpv-2.scope", "mpv"),
            ("app-firefox@4642ef3c.service", "firefox"),
            ("app-org.kde.konsole.slice", "org.kde.konsole"),
            (
                "app-dbus\\x2d:1.2\\x2dorg.gnome.Maps.slice",
                "org.gnome.Maps",
            ),
        ] {
            assert_eq!(app(unit).as_deref(), Some(id), "{unit}");
        }
        for unit in ["app-graphical.slice", "dconf.service", "cpu.stat", "app-x"] {
            assert_eq!(app(unit), None, "{unit}");
        }
    }

    #[test]
    fn an_apps_windows_add_up_and_one_that_ended_takes_nothing_away() {
        let times = |units: &[(&str, i64)]| -> Times {
            units.iter().map(|(u, t)| (u.to_string(), *t)).collect()
        };
        let before = times(&[
            (ALL, 100),
            ("app-foot-1.scope", 40),
            ("app-foot-2.scope", 50),
        ]);
        let now = times(&[
            (ALL, 190),
            ("app-foot-1.scope", 45),
            ("app-foot-3.scope", 7),
        ]);
        assert_eq!(spent(&before, &now), times(&[(ALL, 90), ("foot", 12)]));
        assert!(spent(&Times::new(), &now).is_empty(), "the first reading");
    }
}
