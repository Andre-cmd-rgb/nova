//! The hook's one entry in the journal, sent as journald's native protocol
//! (what sd_journal_send() and `logger --journald` send): one datagram to
//! its socket, a NAME=value line each field. Nothing is started for it,
//! and a journal that does not take it within 2 s (a stuck journald) loses
//! the entry, never the sleep, as the bash version's `timeout 2s logger`
//! did.

use std::io::{self, Write};
use std::os::unix::net::UnixDatagram;
use std::time::Duration;

use crate::files::path;

pub const SOCKET: &[u8] = b"/run/systemd/journal/socket";

const LIMIT: Duration = Duration::from_secs(2);

/// The datagram of <fields>: NAME=value and a newline each, or, for a
/// value with a newline in it, the name, a newline, its length (64 bits,
/// little-endian), the value and a newline.
pub fn datagram(fields: &[(Vec<u8>, Vec<u8>)]) -> Vec<u8> {
    let mut out = Vec::new();
    for (name, value) in fields {
        out.extend_from_slice(name);
        if value.contains(&b'\n') {
            out.push(b'\n');
            out.extend_from_slice(&(value.len() as u64).to_le_bytes());
        } else {
            out.push(b'=');
        }
        out.extend_from_slice(value);
        out.push(b'\n');
    }
    out
}

/// Sends <fields> to the journal's socket at <socket>.
pub fn send(socket: &[u8], fields: &[(Vec<u8>, Vec<u8>)]) -> io::Result<()> {
    let out = UnixDatagram::unbound()?;
    out.set_write_timeout(Some(LIMIT))?;
    out.send_to(&datagram(fields), path(socket)).map(|_| ())
}

/// A test's journal: the datagram appended to the file at <file>, an
/// empty line after it, as the journal's export format has its entries.
pub fn append_to(file: &[u8], fields: &[(Vec<u8>, Vec<u8>)]) {
    let mut entry = datagram(fields);
    entry.push(b'\n');
    let _ = std::fs::OpenOptions::new()
        .create(true)
        .append(true)
        .open(path(file))
        .and_then(|mut f| f.write_all(&entry));
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::os::unix::ffi::OsStrExt;

    fn fields(list: &[(&str, &[u8])]) -> Vec<(Vec<u8>, Vec<u8>)> {
        list.iter()
            .map(|(n, v)| (n.as_bytes().to_vec(), v.to_vec()))
            .collect()
    }

    #[test]
    fn a_line_each_field_and_a_length_for_one_with_a_newline() {
        let sent = datagram(&fields(&[
            ("MESSAGE", b"Going to sleep (suspend)"),
            ("NOVA_SLEEP_X", b"a\nb"),
        ]));
        let mut want = b"MESSAGE=Going to sleep (suspend)\nNOVA_SLEEP_X\n".to_vec();
        want.extend_from_slice(&3u64.to_le_bytes());
        want.extend_from_slice(b"a\nb\n");
        assert_eq!(sent, want);
    }

    #[test]
    fn the_journal_gets_one_datagram() {
        let dir = std::env::temp_dir().join(format!("nova-sleep-journal-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir).unwrap();
        let socket = dir.join("socket");
        let journal = UnixDatagram::bind(&socket).unwrap();
        let entry = fields(&[
            ("MESSAGE", b"Woke from sleep (suspend)"),
            ("SYSLOG_IDENTIFIER", b"nova-sleep"),
        ]);
        send(socket.as_os_str().as_bytes(), &entry).unwrap();
        let mut buf = [0u8; 4096];
        let n = journal.recv(&mut buf).unwrap();
        assert_eq!(
            &buf[..n],
            b"MESSAGE=Woke from sleep (suspend)\nSYSLOG_IDENTIFIER=nova-sleep\n"
        );
        // No journal there: an error, and nothing waits.
        let _ = std::fs::remove_file(&socket);
        assert!(send(socket.as_os_str().as_bytes(), &entry).is_err());
        let _ = std::fs::remove_dir_all(&dir);
    }
}
