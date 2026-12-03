//! Battery Life's settings: `~/.config/nova-batterylife/config`, KEY=value
//! a line, the last line of a key counting. Parsed, never run: anything of
//! the user's can write it. The shell's service reads the two intervals
//! from the same file as it changes.

use std::fs;
use std::io;
use std::path::Path;

use crate::{awk, fsutil};

/// The settings, their defaults and what each is for. Anything else is
/// refused rather than written and silently ignored later.
pub const SETTINGS: [(&str, &str, &str); 7] = [
    (
        "SAMPLE_INTERVAL",
        "60",
        "seconds between samples while on battery",
    ),
    (
        "AC_INTERVAL",
        "300",
        "seconds between samples while plugged in",
    ),
    (
        "RETENTION_DAYS",
        "180",
        "days of history to keep (0 keeps everything)",
    ),
    // A quiet stretch longer than this did not happen at the keyboard: the
    // machine was suspended, or the shell was not running. It still counts
    // as battery drained, but not as runtime got out of the battery.
    (
        "GAP_SECONDS",
        "300",
        "a quiet stretch longer than this counts as suspended",
    ),
    // Runs shorter than this are unplugging to move rooms, not battery life.
    (
        "MIN_SESSION",
        "600",
        "ignore discharge runs shorter than this many seconds",
    ),
    // How far back "typical" looks when projecting a full charge.
    (
        "TYPICAL_DAYS",
        "14",
        "days averaged into the full-charge projection",
    ),
    // Half-life of the weighting behind the live estimate: how quickly it
    // follows a change in what the machine is doing.
    (
        "RESPONSE_SECONDS",
        "300",
        "how fast the live estimate follows a change in load",
    ),
];

pub fn default(key: &str) -> Option<&'static str> {
    SETTINGS
        .iter()
        .find(|(k, _, _)| *k == key)
        .map(|(_, d, _)| *d)
}

fn is_space(c: u8) -> bool {
    matches!(c, b' ' | b'\t' | b'\n' | 0x0b | 0x0c | b'\r')
}

/// The rest of <line> after `^[[:space:]]*KEY[[:space:]]*=`, if it sets <key>.
fn setting<'a>(line: &'a [u8], key: &str) -> Option<&'a [u8]> {
    let start = line
        .iter()
        .position(|&c| !is_space(c))
        .unwrap_or(line.len());
    let rest = line[start..].strip_prefix(key.as_bytes())?;
    let at = rest.iter().position(|&c| !is_space(c))?;
    rest[at..].strip_prefix(b"=")
}

pub struct Config {
    text: Option<Vec<u8>>,
}

impl Config {
    pub fn load(path: &Path) -> Config {
        Config {
            text: fs::read(path).ok(),
        }
    }

    /// The value the last line setting <key> gives it: blanks after the =
    /// and at the end left out, and any carriage return.
    pub fn raw(&self, key: &str) -> Option<String> {
        let text = self.text.as_deref()?;
        let rest = awk::records(text)
            .into_iter()
            .rev()
            .find_map(|l| setting(l, key))?;
        let start = rest
            .iter()
            .position(|&c| !is_space(c))
            .unwrap_or(rest.len());
        let mut value: Vec<u8> = rest[start..]
            .iter()
            .copied()
            .filter(|&c| c != b'\r')
            .collect();
        while value.last().is_some_and(|&c| is_space(c)) {
            value.pop();
        }
        Some(String::from_utf8_lossy(&value).into_owned())
    }

    pub fn get(&self, key: &str, default: &str) -> String {
        self.raw(key).unwrap_or_else(|| default.to_string())
    }

    /// A setting as a whole number: its default unless it is digits alone.
    pub fn number(&self, key: &str) -> i64 {
        let default = default(key).unwrap_or("0");
        let value = self.get(key, default);
        let value = if awk::digits(&value) {
            value
        } else {
            default.to_string()
        };
        let digits = value.trim_start_matches('0');
        if digits.is_empty() {
            0
        } else {
            digits.parse().unwrap_or(i64::MAX)
        }
    }
}

/// Sets <key> to <value>: the first line that sets it is changed, any other
/// goes, and with none it is added at the end. A new file is the user's
/// alone.
pub fn set(dir: &Path, path: &Path, key: &str, value: &str) -> io::Result<()> {
    fs::create_dir_all(dir)?;
    if path.exists() && !path.is_file() {
        return Err(io::ErrorKind::InvalidInput.into());
    }
    let text = fs::read(path).or_else(|e| {
        if e.kind() == io::ErrorKind::NotFound {
            Ok(Vec::new())
        } else {
            Err(e)
        }
    })?;
    let mut out = Vec::with_capacity(text.len() + 32);
    let mut seen = false;
    for line in awk::records(&text) {
        if setting(line, key).is_some() {
            if !seen {
                out.extend_from_slice(format!("{key}={value}\n").as_bytes());
            }
            seen = true;
            continue;
        }
        out.extend_from_slice(line);
        out.push(b'\n');
    }
    if !seen {
        out.extend_from_slice(format!("{key}={value}\n").as_bytes());
    }
    fsutil::write_atomic(path, &out, 0o600, true)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::testing::Scratch;

    #[test]
    fn the_last_line_of_a_key_counts_and_anything_else_is_a_default() {
        let s = Scratch::new();
        let path = s.path().join("config");
        fs::write(
            &path,
            "GAP_SECONDS=10\n  GAP_SECONDS = 120 \r\nGAP_SECONDS_X=1\nMIN_SESSION=abc\n",
        )
        .unwrap();
        let c = Config::load(&path);
        assert_eq!(c.raw("GAP_SECONDS").as_deref(), Some("120"));
        assert_eq!(c.number("GAP_SECONDS"), 120);
        assert_eq!(c.raw("MIN_SESSION").as_deref(), Some("abc"));
        assert_eq!(c.number("MIN_SESSION"), 600, "no number: the default");
        assert_eq!(c.number("TYPICAL_DAYS"), 14);
        assert_eq!(
            Config::load(&s.path().join("none")).number("GAP_SECONDS"),
            300
        );
    }

    #[test]
    fn set_changes_the_first_line_and_drops_the_rest() {
        let s = Scratch::new();
        let path = s.path().join("dir/config");
        set(&s.path().join("dir"), &path, "GAP_SECONDS", "120").unwrap();
        assert_eq!(fs::read_to_string(&path).unwrap(), "GAP_SECONDS=120\n");
        use std::os::unix::fs::PermissionsExt;
        assert_eq!(fs::metadata(&path).unwrap().permissions().mode() & 0o077, 0);
        fs::write(
            &path,
            "# mine\nGAP_SECONDS=1\nAC_INTERVAL=30\n GAP_SECONDS=2",
        )
        .unwrap();
        set(&s.path().join("dir"), &path, "GAP_SECONDS", "300").unwrap();
        assert_eq!(
            fs::read_to_string(&path).unwrap(),
            "# mine\nGAP_SECONDS=300\nAC_INTERVAL=30\n"
        );
    }
}
