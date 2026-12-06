//! Files as the hook reads and writes them: paths as bytes, as the kernel
//! names them, and each read and write the way the shell version of the
//! hook did its own (bash's `read`, `[[ -r ]]`, `echo >`, a glob), so that
//! what it writes down is the same.

use std::ffi::{CString, OsStr};
use std::fs::{self, OpenOptions};
use std::io::{BufRead, BufReader, Write};
use std::os::raw::{c_char, c_int};
use std::os::unix::ffi::{OsStrExt, OsStringExt};
use std::path::Path;
use std::sync::mpsc;
use std::time::Duration;

extern "C" {
    fn faccessat(dirfd: c_int, path: *const c_char, mode: c_int, flags: c_int) -> c_int;
    fn geteuid() -> u32;
}

const AT_FDCWD: c_int = -100;
const AT_EACCESS: c_int = 0x200;
const R_OK: c_int = 4;
const W_OK: c_int = 2;

/// Whether this runs as root.
pub fn root() -> bool {
    // SAFETY: geteuid() cannot fail and touches no memory of ours.
    unsafe { geteuid() == 0 }
}

pub fn path(bytes: &[u8]) -> &Path {
    Path::new(OsStr::from_bytes(bytes))
}

/// `"$dir/$name"`, as the shell joins them: a plain slash between, whatever
/// either is.
pub fn join(dir: &[u8], name: &[u8]) -> Vec<u8> {
    let mut joined = Vec::with_capacity(dir.len() + name.len() + 1);
    joined.extend_from_slice(dir);
    joined.push(b'/');
    joined.extend_from_slice(name);
    joined
}

fn access(bytes: &[u8], mode: c_int) -> bool {
    let Ok(c) = CString::new(bytes) else {
        return false;
    };
    // SAFETY: a valid C string; faccessat reads it and nothing else.
    unsafe { faccessat(AT_FDCWD, c.as_ptr(), mode, AT_EACCESS) == 0 }
}

/// `[[ -r path ]]`.
pub fn readable(bytes: &[u8]) -> bool {
    access(bytes, R_OK)
}

/// `[[ -w path ]]`.
pub fn writable(bytes: &[u8]) -> bool {
    access(bytes, W_OK)
}

/// `[[ -e path ]]`, through links.
pub fn exists(bytes: &[u8]) -> bool {
    fs::metadata(path(bytes)).is_ok()
}

/// `[[ -d path ]]`, through links.
pub fn is_dir(bytes: &[u8]) -> bool {
    fs::metadata(path(bytes)).is_ok_and(|m| m.is_dir())
}

/// `[[ -L path ]]`.
pub fn is_link(bytes: &[u8]) -> bool {
    fs::symlink_metadata(path(bytes)).is_ok_and(|m| m.file_type().is_symlink())
}

/// `$(cd path && pwd -P)`: the folder's own path, through every link; none
/// for what is no folder to go into.
pub fn physical(bytes: &[u8]) -> Option<Vec<u8>> {
    if !is_dir(bytes) {
        return None;
    }
    fs::canonicalize(path(bytes))
        .ok()
        .map(|p| p.into_os_string().into_vec())
}

/// `${path##*/}`: what follows the last slash.
pub fn last(bytes: &[u8]) -> &[u8] {
    match bytes.iter().rposition(|&b| b == b'/') {
        Some(at) => &bytes[at + 1..],
        None => bytes,
    }
}

/// `basename "$(readlink path)"`: the name a link (a device's driver)
/// points at.
pub fn link_name(bytes: &[u8]) -> Vec<u8> {
    let Ok(target) = fs::read_link(path(bytes)) else {
        return Vec::new();
    };
    let target = target.into_os_string().into_vec();
    let trimmed = match target.iter().rposition(|&b| b != b'/') {
        Some(end) => &target[..=end],
        None if target.is_empty() => return Vec::new(),
        None => return b"/".to_vec(),
    };
    last(trimmed).to_vec()
}

/// The first line of what <reader> gives, as bash's `IFS= read -r line`
/// keeps it: up to the newline, without it, and with no NUL bytes.
fn first_line(reader: impl std::io::Read) -> Vec<u8> {
    let mut line = Vec::new();
    // A read that fails halfway keeps what came before, as bash's does.
    let _ = BufReader::new(reader).read_until(b'\n', &mut line);
    if line.last() == Some(&b'\n') {
        line.pop();
    }
    line.retain(|&b| b != 0);
    line
}

/// The file's first line, or nothing: the shell's `read_file`.
pub fn read_file(bytes: &[u8]) -> Vec<u8> {
    if !readable(bytes) {
        return Vec::new();
    }
    match fs::File::open(path(bytes)) {
        Ok(file) => first_line(file),
        Err(_) => Vec::new(),
    }
}

/// The same for a file whose read asks the firmware (a battery's, the
/// lid's), which a busy embedded controller can hold up: a second at most,
/// then nothing, as `timeout 1s head -n 1` gave. The read left waiting
/// ends on its own; nothing waits for it but the end of the program.
pub fn read_slow(bytes: &[u8]) -> Vec<u8> {
    if !readable(bytes) {
        return Vec::new();
    }
    let owned = bytes.to_vec();
    let (tx, rx) = mpsc::channel();
    let spawned = std::thread::Builder::new().spawn(move || {
        let line = fs::File::open(path(&owned))
            .map(first_line)
            .unwrap_or_default();
        let _ = tx.send(line);
    });
    match spawned {
        Ok(_) => rx.recv_timeout(Duration::from_secs(1)).unwrap_or_default(),
        Err(_) => read_file(bytes),
    }
}

/// The whole file, or nothing.
pub fn read_all(bytes: &[u8]) -> Option<Vec<u8>> {
    fs::read(path(bytes)).ok()
}

/// `dir/*` as bash expands it, the names <keep> takes, in C's order (a
/// name with a leading dot is never one); nothing where it matches nothing.
pub fn glob(dir: &[u8], keep: impl Fn(&[u8]) -> bool) -> Vec<Vec<u8>> {
    let Ok(entries) = fs::read_dir(path(dir)) else {
        return Vec::new();
    };
    let mut names: Vec<Vec<u8>> = entries
        .filter_map(|e| e.ok())
        .map(|e| e.file_name().into_vec())
        .filter(|n| n.first() != Some(&b'.') && keep(n))
        .collect();
    names.sort();
    names.into_iter().map(|n| join(dir, &n)).collect()
}

/// `echo "$text" >path` (text with its newline) or `cat kept >path` (text
/// as it is): whether it was written.
pub fn write(bytes: &[u8], text: &[u8]) -> bool {
    let file = OpenOptions::new()
        .write(true)
        .create(true)
        .truncate(true)
        .open(path(bytes));
    match file {
        Ok(mut file) => text.is_empty() || file.write_all(text).is_ok(),
        Err(_) => false,
    }
}

/// `echo "$line" >>path`.
pub fn append_line(bytes: &[u8], line: &[u8]) -> bool {
    let mut text = line.to_vec();
    text.push(b'\n');
    let file = OpenOptions::new()
        .append(true)
        .create(true)
        .open(path(bytes));
    match file {
        Ok(mut file) => file.write_all(&text).is_ok(),
        Err(_) => false,
    }
}

/// `mkdir -p path`.
pub fn mkdir_p(bytes: &[u8]) -> bool {
    fs::create_dir_all(path(bytes)).is_ok()
}

/// `rm -f path`.
pub fn remove(bytes: &[u8]) {
    let _ = fs::remove_file(path(bytes));
}

/// The lines of <text> that `while read` reads: each ended by a newline (a
/// last one without is never read).
pub fn whole_lines(text: &[u8]) -> impl Iterator<Item = &[u8]> {
    let end = text
        .iter()
        .rposition(|&b| b == b'\n')
        .map_or(0, |at| at + 1);
    text[..end]
        .split(|&b| b == b'\n')
        .take(text[..end].iter().filter(|&&b| b == b'\n').count())
}

/// `[[ value =~ ^[0-9]+$ ]]`.
pub fn digits(value: &[u8]) -> bool {
    !value.is_empty() && value.iter().all(u8::is_ascii_digit)
}

/// A number of digits, in decimal (the kernel writes none with a leading
/// zero, which bash would read as octal), wrapping as bash's arithmetic does.
pub fn number(value: &[u8]) -> i64 {
    value.iter().fold(0i64, |n, &d| {
        n.wrapping_mul(10)
            .wrapping_add(i64::from(d.wrapping_sub(b'0')))
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn whole_lines_skips_a_last_line_without_its_newline() {
        let lines: Vec<&[u8]> = whole_lines(b"a b\n\nc\nd").collect();
        assert_eq!(lines, vec![&b"a b"[..], b"", b"c"]);
        assert_eq!(whole_lines(b"").count(), 0);
        assert_eq!(whole_lines(b"x").count(), 0);
    }

    #[test]
    fn first_line_is_reads_own() {
        assert_eq!(first_line(&b"enabled\nmore\n"[..]), b"enabled");
        assert_eq!(first_line(&b"no newline"[..]), b"no newline");
        assert_eq!(first_line(&b"a\0b\n"[..]), b"ab");
        assert_eq!(first_line(&b""[..]), b"");
    }

    #[test]
    fn last_and_link_names() {
        assert_eq!(last(b"/sys/bus/usb/devices/3-1"), b"3-1");
        assert_eq!(last(b"plain"), b"plain");
        assert_eq!(last(b"/ends/"), b"");
    }

    #[test]
    fn numbers_as_bash_reads_them() {
        assert!(digits(b"0123") && !digits(b"") && !digits(b"12a") && !digits(b" 1"));
        assert_eq!(number(b"80000000"), 80_000_000);
    }
}
