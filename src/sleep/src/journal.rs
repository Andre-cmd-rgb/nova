//! The journal entries the report reads, from the journal itself (through
//! nova-sd) or from `journalctl -o export` written to a file: what
//! nova-sleep wrote around each sleep, the kernel's sleep messages, logind's
//! lid and keys, systemd-sleep's, and the lock's notes from the shell.

use std::collections::BTreeMap;
use std::io::{self, BufRead};
use std::os::unix::fs::MetadataExt;

use nova_sd::Journal;

/// Who wrote an entry.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Source {
    /// The kernel (its log, through journald).
    Kernel,
    /// logind: the lid, the keys, a sleep it was asked for.
    Logind,
    /// systemd-sleep: the sleep done, or failed.
    SystemdSleep,
    /// nova-sleep, the hook: the NOVA_SLEEP_ fields before and after.
    Hook,
    /// The shell's lock, its notes ("nova lock <time> <event>").
    Lock,
    /// nova-sessiond, whose nova-system-sleep-lock says when it gave up.
    Session,
}

/// One entry, as much of it as the report reads.
#[derive(Debug, Clone, PartialEq)]
pub struct Entry {
    pub boot: String,
    /// When journald wrote it, µs since 1970.
    pub realtime: u64,
    /// The kernel's own time of a kernel message, µs since its start, not
    /// counting the time asleep: the time between two of them.
    pub kernel_us: Option<u64>,
    pub priority: u8,
    pub source: Source,
    /// The message; of a lock note, the part from "nova lock" on.
    pub message: String,
    /// The hook's NOVA_SLEEP_ fields, by the name after the prefix.
    pub fields: BTreeMap<String, String>,
}

/// The hook's fields (src/sleep/system-sleep/nova-sleep).
pub const HOOK_FIELDS: &[&str] = &[
    "PHASE",
    "OPERATION",
    "ACTION",
    "MODE",
    "AC",
    "ENERGY",
    "ENERGY_FULL",
    "PERCENT",
    "S0IX_US",
    "PC10_US",
    "HW_SLEEP_TOTAL_US",
    "HW_SLEEP_US",
    "SCI",
    "LID",
    "DISPLAYS",
    "DGPU",
    "NVIDIA_S0IX",
    "WAKE_OFF",
    "WAKERS",
    "WAKE_IRQ",
    "WAKE_IRQ_NAME",
    "FAILED",
];

/// The writers the report reads, by SYSLOG_IDENTIFIER; the kernel's by its
/// transport.
const IDENTIFIERS: &[(&str, Source)] = &[
    ("nova-sleep", Source::Hook),
    ("systemd-logind", Source::Logind),
    ("systemd-sleep", Source::SystemdSleep),
    ("nova-shell", Source::Lock),
    ("nova-sessiond", Source::Session),
];

/// Whether <source> writes as root. A SYSLOG_IDENTIFIER is whatever the
/// writer says, and anyone may say "nova-sleep": the entries of these count
/// only from root (_UID, which journald sets itself). The others are a
/// user's own session's, and count from that user alone (session_user).
fn root_only(source: Source) -> bool {
    matches!(source, Source::Hook | Source::Logind | Source::SystemdSleep)
}

/// Whose session's lines (the lock's, nova-sessiond's) the journal's report
/// reads: the user's who runs it; run as root, the user's who ran sudo, or
/// any user's.
pub fn session_user() -> Option<String> {
    let uid = std::fs::metadata("/proc/self").ok()?.uid();
    if uid != 0 {
        return Some(uid.to_string());
    }
    std::env::var("SUDO_UID")
        .ok()
        .filter(|u| !u.is_empty() && u != "0")
}

/// logind's lines that matter here.
const LOGIND: &[&str] = &[
    "Lid closed.",
    "Lid opened.",
    "Power key pressed short.",
    "Suspend key pressed short.",
    "Suspending...",
    "Suspending, then hibernating...",
    "Hibernating...",
];

/// Whether a kernel message is one about sleep, or an error.
fn kernel_kept(message: &str, priority: u8) -> bool {
    priority <= 3
        || message.starts_with("PM: ")
        || message.starts_with("ACPI: PM: ")
        || message.starts_with("intel_pmc_core ")
        || message.starts_with("amd_pmc ")
        || message.contains("did not enter")
        || message.contains("deepest state")
}

/// An entry from its fields (<get> gives one by name), or none for one the
/// report has no use for. A session's lines count from <user> alone (its
/// _UID), where one is given.
pub fn entry(
    get: &mut dyn FnMut(&str) -> Option<String>,
    realtime: u64,
    user: Option<&str>,
) -> Option<Entry> {
    let source = if get("_TRANSPORT").as_deref() == Some("kernel") {
        Source::Kernel
    } else {
        let identifier = get("SYSLOG_IDENTIFIER")?;
        IDENTIFIERS
            .iter()
            .find(|(name, _)| *name == identifier)
            .map(|(_, source)| *source)?
    };
    let uid = get("_UID");
    if root_only(source) && uid.as_deref() != Some("0") {
        return None;
    }
    if matches!(source, Source::Lock | Source::Session) && user.is_some() && uid.as_deref() != user
    {
        return None;
    }
    let mut message = get("MESSAGE").unwrap_or_default();
    let priority = get("PRIORITY")
        .and_then(|p| p.trim().parse().ok())
        .unwrap_or(6);
    match source {
        Source::Kernel if !kernel_kept(&message, priority) => return None,
        Source::Logind
            if !LOGIND.contains(&message.as_str())
                && !message.starts_with("Delay lock is active") =>
        {
            return None
        }
        Source::Lock => {
            let at = message.find("nova lock ")?;
            message = message[at..].trim_end().to_owned();
        }
        Source::Session if !message.contains("suspending without a secure lock") => return None,
        _ => {}
    }
    let mut fields = BTreeMap::new();
    if source == Source::Hook {
        for name in HOOK_FIELDS {
            if let Some(value) = get(&format!("NOVA_SLEEP_{name}")) {
                fields.insert((*name).to_owned(), value);
            }
        }
    }
    let kernel_us = match source {
        Source::Kernel => get("_SOURCE_MONOTONIC_TIMESTAMP").and_then(|t| t.parse().ok()),
        _ => None,
    };
    Some(Entry {
        boot: get("_BOOT_ID").unwrap_or_default(),
        realtime,
        kernel_us,
        priority,
        source,
        message,
        fields,
    })
}

/// The entries of the last <since> µs before <now>, oldest first, from
/// this computer's journal: the system's, which a member of wheel may read,
/// and this user's own, with the lock's notes.
pub fn read_journal(now: u64, since: u64) -> Result<Vec<Entry>, String> {
    let mut journal = Journal::open_local().map_err(|e| e.to_string())?;
    let user = session_user();
    // The kernel's; or root's writers, as root; or the session's, as its
    // user. Matches of one field are alternatives, of two fields both must
    // hold.
    let matched = (|| {
        journal.add_match("_TRANSPORT", "kernel")?;
        journal.add_disjunction()?;
        for (identifier, source) in IDENTIFIERS {
            if root_only(*source) {
                journal.add_match("SYSLOG_IDENTIFIER", identifier)?;
            }
        }
        journal.add_match("_UID", "0")?;
        journal.add_disjunction()?;
        for (identifier, source) in IDENTIFIERS {
            if !root_only(*source) {
                journal.add_match("SYSLOG_IDENTIFIER", identifier)?;
            }
        }
        if let Some(user) = &user {
            journal.add_match("_UID", user)?;
        }
        journal.seek_tail()
    })();
    matched.map_err(|e| e.to_string())?;
    let cutoff = now.saturating_sub(since);
    let mut entries = Vec::new();
    while journal.previous_entry().map_err(|e| e.to_string())? {
        let realtime = journal.realtime_usec().map_err(|e| e.to_string())?;
        if realtime < cutoff {
            break;
        }
        let mut get = |name: &str| journal.field(name).ok().flatten();
        if let Some(entry) = entry(&mut get, realtime, user.as_deref()) {
            entries.push(entry);
        }
    }
    entries.reverse();
    Ok(entries)
}

/// The entries in journalctl's export format (`journalctl -o export`), in
/// its order, the session's lines of whichever user wrote them: the file is
/// read as whoever made it chose. The format: a field a line, NAME=value, or a field whose value is not
/// plain text as its name on a line of its own, then the value's length (8
/// bytes, little-endian), the value and a newline; an empty line between
/// entries.
pub fn read_export(input: &mut dyn BufRead) -> io::Result<Vec<Entry>> {
    let mut entries = Vec::new();
    let mut fields: BTreeMap<String, String> = BTreeMap::new();
    let mut line = Vec::new();
    loop {
        line.clear();
        let read = input.read_until(b'\n', &mut line)?;
        if line.last() == Some(&b'\n') {
            line.pop();
        }
        if read == 0 || line.is_empty() {
            if !fields.is_empty() {
                let realtime = fields
                    .get("__REALTIME_TIMESTAMP")
                    .and_then(|t| t.parse().ok())
                    .unwrap_or(0);
                let mut get = |name: &str| fields.get(name).cloned();
                if let Some(entry) = entry(&mut get, realtime, None) {
                    entries.push(entry);
                }
                fields.clear();
            }
            if read == 0 {
                return Ok(entries);
            }
            continue;
        }
        if let Some(at) = line.iter().position(|&b| b == b'=') {
            let name = String::from_utf8_lossy(&line[..at]).into_owned();
            let value = String::from_utf8_lossy(&line[at + 1..]).into_owned();
            fields.entry(name).or_insert(value);
        } else {
            let name = String::from_utf8_lossy(&line).into_owned();
            let mut size = [0u8; 8];
            input.read_exact(&mut size)?;
            let size = u64::from_le_bytes(size);
            if size > 1 << 24 {
                return Err(io::Error::new(
                    io::ErrorKind::InvalidData,
                    "a field longer than 16 MiB",
                ));
            }
            let mut value = vec![0u8; size as usize + 1];
            input.read_exact(&mut value)?;
            value.pop();
            fields
                .entry(name)
                .or_insert_with(|| String::from_utf8_lossy(&value).into_owned());
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn export(entries: &[&[(&str, &str)]]) -> Vec<u8> {
        let mut out = Vec::new();
        for entry in entries {
            for (name, value) in *entry {
                if value.contains('\n') || value.contains('\x1b') {
                    out.extend_from_slice(name.as_bytes());
                    out.push(b'\n');
                    out.extend_from_slice(&(value.len() as u64).to_le_bytes());
                    out.extend_from_slice(value.as_bytes());
                    out.push(b'\n');
                } else {
                    out.extend_from_slice(format!("{name}={value}\n").as_bytes());
                }
            }
            out.push(b'\n');
        }
        out
    }

    #[test]
    fn the_export_format_reads_plain_and_binary_fields_and_keeps_only_what_matters() {
        let bytes = export(&[
            &[
                ("__REALTIME_TIMESTAMP", "1000"),
                ("_BOOT_ID", "b1"),
                ("_TRANSPORT", "kernel"),
                ("PRIORITY", "6"),
                ("MESSAGE", "PM: suspend entry (s2idle)"),
                ("_SOURCE_MONOTONIC_TIMESTAMP", "5000"),
            ],
            &[
                ("__REALTIME_TIMESTAMP", "1001"),
                ("_BOOT_ID", "b1"),
                ("_TRANSPORT", "kernel"),
                ("PRIORITY", "6"),
                ("MESSAGE", "usb 3-9: reset full-speed USB device"),
            ],
            &[
                ("__REALTIME_TIMESTAMP", "1002"),
                ("_BOOT_ID", "b1"),
                ("SYSLOG_IDENTIFIER", "nova-shell"),
                (
                    "MESSAGE",
                    "\x1b[34m DEBUG\x1b[0m: nova lock 2026-12-03T13:16:22.291Z secure=true",
                ),
            ],
            &[
                ("__REALTIME_TIMESTAMP", "1003"),
                ("_BOOT_ID", "b1"),
                ("_UID", "0"),
                ("SYSLOG_IDENTIFIER", "nova-sleep"),
                ("MESSAGE", "Going to sleep (suspend)"),
                ("NOVA_SLEEP_PHASE", "pre"),
                ("NOVA_SLEEP_ENERGY", "80000000"),
                ("NOVA_SLEEP_SOMETHING_ELSE", "x"),
            ],
            &[
                ("__REALTIME_TIMESTAMP", "1004"),
                ("_BOOT_ID", "b1"),
                ("_UID", "0"),
                ("SYSLOG_IDENTIFIER", "systemd-logind"),
                ("MESSAGE", "New session 3 of user andre."),
            ],
            // Anyone may call themselves nova-sleep, or logind: only root's
            // count.
            &[
                ("__REALTIME_TIMESTAMP", "1005"),
                ("_BOOT_ID", "b1"),
                ("_UID", "1000"),
                ("SYSLOG_IDENTIFIER", "nova-sleep"),
                ("MESSAGE", "Going to sleep (suspend)"),
                ("NOVA_SLEEP_PHASE", "pre"),
            ],
            &[
                ("__REALTIME_TIMESTAMP", "1006"),
                ("_BOOT_ID", "b1"),
                ("SYSLOG_IDENTIFIER", "systemd-logind"),
                ("MESSAGE", "Lid closed."),
            ],
        ]);
        let entries = read_export(&mut bytes.as_slice()).unwrap();
        assert_eq!(entries.len(), 3);
        assert_eq!(entries[0].source, Source::Kernel);
        assert_eq!(entries[0].kernel_us, Some(5000));
        assert_eq!(entries[1].source, Source::Lock);
        assert_eq!(
            entries[1].message,
            "nova lock 2026-12-03T13:16:22.291Z secure=true"
        );
        assert_eq!(entries[2].source, Source::Hook);
        assert_eq!(entries[2].realtime, 1003);
        assert_eq!(
            entries[2].fields.get("PHASE").map(String::as_str),
            Some("pre")
        );
        assert_eq!(
            entries[2].fields.get("ENERGY").map(String::as_str),
            Some("80000000")
        );
        assert_eq!(entries[2].fields.len(), 2);
    }

    #[test]
    fn a_kernel_error_is_kept_and_its_chatter_is_not() {
        let mut get = |name: &str| match name {
            "_TRANSPORT" => Some("kernel".to_owned()),
            "PRIORITY" => Some("3".to_owned()),
            "MESSAGE" => Some("nvme nvme0: I/O 12 QID 0 timeout".to_owned()),
            _ => None,
        };
        assert!(entry(&mut get, 1, None).is_some());
        let mut get = |name: &str| match name {
            "_TRANSPORT" => Some("kernel".to_owned()),
            "PRIORITY" => Some("6".to_owned()),
            "MESSAGE" => Some("wlan0: associated".to_owned()),
            _ => None,
        };
        assert!(entry(&mut get, 1, None).is_none());
    }

    #[test]
    fn the_lock_s_notes_count_from_the_user_s_own_session_alone() {
        let note = |uid: &'static str| {
            move |name: &str| match name {
                "SYSLOG_IDENTIFIER" => Some("nova-shell".to_owned()),
                "_UID" => Some(uid.to_owned()),
                "MESSAGE" => Some("nova lock 2026-12-03T13:16:22.291Z secure=true".to_owned()),
                _ => None,
            }
        };
        assert!(entry(&mut note("1000"), 1, Some("1000")).is_some());
        assert!(entry(&mut note("1001"), 1, Some("1000")).is_none());
        assert!(entry(&mut note("1001"), 1, None).is_some());
    }
}
