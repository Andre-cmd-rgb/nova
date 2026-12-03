//! UPower's side: where it acts on a low battery, and its own history.
//!
//! The computer does not run to an empty battery: UPower acts first, which
//! Nova makes a hibernate (data/battery/upower.conf), once the charge is down
//! to PercentageAction, 2 % unless set otherwise, or, with
//! UsePercentageForPolicy off, once TimeAction seconds are left. The time
//! left is the time to that point. Read as UPower reads it: UPower.conf,
//! then UPower.conf.d/*.conf in order, a later file winning; a
//! CriticalPowerAction of Ignore keeps nothing back.

use std::fs;
use std::path::Path;

use crate::{awk, supply};

/// UPower's policy for a low battery.
pub struct Policy {
    /// PercentageAction, as written ("%.2f"), 50 at most.
    pub percent: String,
    /// TimeAction, as written ("%d").
    pub seconds: String,
    pub by_percent: bool,
    pub ignore: bool,
}

/// What `[[:space:]]` is.
fn space(c: char) -> bool {
    matches!(c, ' ' | '\t' | '\n' | '\x0b' | '\x0c' | '\r')
}

pub fn policy(dir: &Path) -> Policy {
    let mut files = Vec::new();
    let main = dir.join("UPower.conf");
    if supply::readable(&main) {
        files.push(main);
    }
    if let Ok(read) = fs::read_dir(dir.join("UPower.conf.d")) {
        let mut more: Vec<_> = read
            .filter_map(|e| e.ok().map(|e| e.path()))
            .filter(|p| {
                p.file_name()
                    .and_then(|n| n.to_str())
                    .is_some_and(|n| n.ends_with(".conf") && !n.starts_with('.'))
            })
            .filter(|p| supply::readable(p))
            .collect();
        more.sort();
        files.extend(more);
    }
    let (mut percent, mut seconds, mut by_percent, mut ignore) = (2.0f64, 120.0f64, true, false);
    for file in files {
        let Ok(text) = fs::read(&file) else { continue };
        let mut section = String::new();
        for line in awk::records(&text) {
            let line = String::from_utf8_lossy(line);
            if line.trim_start_matches(space).starts_with('[') {
                section = line
                    .chars()
                    .filter(|&c| c != '[' && c != ']' && !space(c))
                    .collect();
                continue;
            }
            if section != "UPower" {
                continue;
            }
            let Some((key, value)) = line.split_once('=') else {
                continue;
            };
            let key: String = key.chars().filter(|&c| !space(c)).collect();
            let value = value.trim_matches(space);
            match key.as_str() {
                "UsePercentageForPolicy" => by_percent = value.to_lowercase() != "false",
                "PercentageAction" if awk::decimal(value) => percent = awk::num(value),
                "TimeAction" if awk::digits(value) => seconds = awk::num(value),
                "CriticalPowerAction" => ignore = value == "Ignore",
                _ => {}
            }
        }
    }
    if percent > 50.0 {
        percent = 50.0;
    }
    Policy {
        percent: awk::f(percent, 2),
        seconds: awk::d(seconds),
        by_percent,
        ignore,
    }
}

/// UPower's history of one battery, "time value state" a line, oldest
/// first, as busctl gives it; nothing where it gives none.
pub fn history(battery: &str, kind: &str, span: i64) -> Vec<Vec<u8>> {
    let path = format!("/org/freedesktop/UPower/devices/battery_{battery}");
    let span = span.to_string();
    let args = [
        "--system",
        "call",
        "org.freedesktop.UPower",
        &path,
        "org.freedesktop.UPower.Device",
        "GetHistory",
        "suu",
        kind,
        &span,
        "1000000",
    ];
    let Some((_, out)) = crate::fsutil::output("busctl", &args) else {
        return Vec::new();
    };
    // a(udu) <count> then flat triples. The count is not trusted for the
    // loop: a short reply reads as fewer rows, not as garbage past the end.
    let mut lines = Vec::new();
    for line in awk::records(&out) {
        let f: Vec<&[u8]> = awk::words(line).collect();
        let mut i = 2;
        while i + 2 < f.len() {
            lines.push([f[i], f[i + 1], f[i + 2]].join(&b' '));
            i += 3;
        }
    }
    awk::sort_n(&mut lines);
    lines
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::testing::Scratch;

    #[test]
    fn reads_upowers_settings_as_upower_does() {
        let s = Scratch::new();
        let dir = s.path();
        let p = policy(dir);
        assert_eq!(
            (
                p.percent.as_str(),
                p.seconds.as_str(),
                p.by_percent,
                p.ignore
            ),
            ("2.00", "120", true, false)
        );
        fs::create_dir_all(dir.join("UPower.conf.d")).unwrap();
        fs::write(
            dir.join("UPower.conf"),
            "[UPower]\nPercentageAction=5\n[Other]\nPercentageAction=40\n",
        )
        .unwrap();
        fs::write(
            dir.join("UPower.conf.d/10-nova.conf"),
            "[UPower]\nCriticalPowerAction=Hibernate\n",
        )
        .unwrap();
        fs::write(
            dir.join("UPower.conf.d/50-local.conf"),
            "[ UPower ]\r\n PercentageAction = 10 \r\nTimeAction=abc\n",
        )
        .unwrap();
        let p = policy(dir);
        assert_eq!(
            (p.percent.as_str(), p.seconds.as_str(), p.ignore),
            ("10.00", "120", false)
        );
        fs::write(dir.join("UPower.conf.d/60-more.conf"), "[UPower]\nUsePercentageForPolicy=FALSE\nTimeAction=300\nCriticalPowerAction=Ignore\nPercentageAction=90\n").unwrap();
        let p = policy(dir);
        assert_eq!(
            (
                p.percent.as_str(),
                p.seconds.as_str(),
                p.by_percent,
                p.ignore
            ),
            ("50.00", "300", false, true)
        );
    }
}
