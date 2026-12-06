//! A player's cover at an https address, fetched into a copy.
//!
//! Qt would fetch it from wherever it is sent, this computer's own services
//! too, so it is fetched here, and only from an address on the internet: the
//! host's address is looked up first (within 2 s), and the fetch held to it
//! (curl's --resolve), so that it cannot be another by the time curl asks.
//! Not on a metered connection, nor where NetworkManager says nothing, as the
//! cover can wait. curl reads nothing of the user's: no curlrc (-q, first),
//! so no cookies and no .netrc, and no proxy (--noproxy '*'), which would be
//! sent the host's name to connect to as it pleases, past --resolve; one
//! address, never a pattern of curl's (--globoff); https alone, following no
//! redirect, 1 MiB at most within 3 s, all within 4 s whatever curl does.
//! What it fetched is then a picture as a file's copy is (copy::place).

use std::ffi::OsStr;
use std::fs;
use std::io::Read;
use std::net::{IpAddr, Ipv4Addr, Ipv6Addr, ToSocketAddrs};
use std::os::fd::AsRawFd;
use std::os::unix::process::CommandExt;
use std::path::Path;
use std::process::{Command, Stdio};
use std::sync::mpsc;
use std::thread;
use std::time::Duration;

use crate::copy::{self, Work};
use crate::sandbox;

/// The most a cover may be.
const WEB_LIMIT: u64 = 1 << 20;

extern "C" {
    fn fcntl(fd: i32, command: i32, ...) -> i32;
}
const F_GETFL: i32 = 3;
const F_SETFL: i32 = 4;
const O_NONBLOCK: i32 = 0o4000;

/// The host and port of an https address as it is fetched: a name of
/// letters, digits, dots and dashes, or an IP address in brackets; a port
/// of 1 to 5 digits; then nothing, or a path, a query or a fragment with no
/// space or control character in it.
fn parse(url: &str) -> Option<(&str, u16)> {
    let rest = url.strip_prefix("https://")?;
    let (host, rest) = if let Some(inner) = rest.strip_prefix('[') {
        let end = inner.find(']')?;
        let host = &inner[..end];
        if host.is_empty()
            || !host
                .bytes()
                .all(|b| b.is_ascii_hexdigit() || b == b':' || b == b'.')
        {
            return None;
        }
        (host, &inner[end + 1..])
    } else {
        let end = rest
            .find(|c: char| !(c.is_ascii_alphanumeric() || c == '.' || c == '-'))
            .unwrap_or(rest.len());
        if end == 0 {
            return None;
        }
        (&rest[..end], &rest[end..])
    };
    let (port, rest) = match rest.strip_prefix(':') {
        Some(after) => {
            let digits = after.bytes().take_while(u8::is_ascii_digit).count();
            if digits == 0 || digits > 5 {
                return None;
            }
            (after[..digits].parse::<u32>().ok()?, &after[digits..])
        }
        None => (443, rest),
    };
    if !rest.is_empty() && !rest.starts_with(['/', '?', '#']) {
        return None;
    }
    if rest.chars().any(|c| c.is_whitespace() || c.is_control()) {
        return None;
    }
    let port = u16::try_from(port).ok().filter(|&p| p > 0)?;
    Some((host, port))
}

/// Whether <ip> is within <network>/<bits>.
fn in_v4(ip: Ipv4Addr, network: [u8; 4], bits: u32) -> bool {
    let mask = if bits == 0 {
        0
    } else {
        u32::MAX << (32 - bits)
    };
    u32::from(ip) & mask == u32::from(Ipv4Addr::from(network)) & mask
}

fn in_v6(ip: Ipv6Addr, network: &str, bits: u32) -> bool {
    let network: Ipv6Addr = network.parse().expect("a network written right");
    let mask = if bits == 0 {
        0
    } else {
        u128::MAX << (128 - bits)
    };
    u128::from(ip) & mask == u128::from(network) & mask
}

/// An IPv4 address IANA's registry of special ones says the internet
/// reaches, as Python's ipaddress (3.14) has it: none of these, but for the
/// two exceptions, and not a shared one (CGNAT, 100.64.0.0/10).
fn global_v4(ip: Ipv4Addr) -> bool {
    const PRIVATE: [([u8; 4], u32); 14] = [
        ([0, 0, 0, 0], 8),
        ([10, 0, 0, 0], 8),
        ([127, 0, 0, 0], 8),
        ([169, 254, 0, 0], 16),
        ([172, 16, 0, 0], 12),
        ([192, 0, 0, 0], 24),
        ([192, 0, 0, 170], 31),
        ([192, 0, 2, 0], 24),
        ([192, 168, 0, 0], 16),
        ([198, 18, 0, 0], 15),
        ([198, 51, 100, 0], 24),
        ([203, 0, 113, 0], 24),
        ([240, 0, 0, 0], 4),
        ([255, 255, 255, 255], 32),
    ];
    const EXCEPTIONS: [([u8; 4], u32); 2] = [([192, 0, 0, 9], 32), ([192, 0, 0, 10], 32)];
    let private = PRIVATE.iter().any(|&(n, b)| in_v4(ip, n, b))
        && !EXCEPTIONS.iter().any(|&(n, b)| in_v4(ip, n, b));
    !in_v4(ip, [100, 64, 0, 0], 10) && !private
}

/// The same for IPv6.
fn global_v6(ip: Ipv6Addr) -> bool {
    const PRIVATE: [(&str, u32); 11] = [
        ("::1", 128),
        ("::", 128),
        ("::ffff:0:0", 96),
        ("64:ff9b:1::", 48),
        ("100::", 64),
        ("2001::", 23),
        ("2001:db8::", 32),
        ("2002::", 16),
        ("3fff::", 20),
        ("fc00::", 7),
        ("fe80::", 10),
    ];
    const EXCEPTIONS: [(&str, u32); 6] = [
        ("2001:1::1", 128),
        ("2001:1::2", 128),
        ("2001:3::", 32),
        ("2001:4:112::", 48),
        ("2001:20::", 28),
        ("2001:30::", 28),
    ];
    let private = PRIVATE.iter().any(|&(n, b)| in_v6(ip, n, b))
        && !EXCEPTIONS.iter().any(|&(n, b)| in_v6(ip, n, b));
    !private
}

/// Whether <ip> is an address on the internet: not this computer's, a
/// private network's, a link-local, a shared (CGNAT) or a unique-local one,
/// a multicast or an IPv6 site-local one (fec0::/10), an IPv4-compatible or
/// IPv4-translated IPv6 one (::a.b.c.d, ::ffff:0:a.b.c.d, which Python's
/// ipaddress takes for global), nor one of those inside an IPv6 one
/// (IPv4-mapped, NAT64).
fn public(ip: IpAddr) -> bool {
    match ip {
        IpAddr::V4(v4) => !v4.is_multicast() && global_v4(v4),
        IpAddr::V6(v6) => {
            if let Some(mapped) = v6.to_ipv4_mapped() {
                return public(IpAddr::V4(mapped));
            }
            if in_v6(v6, "ff00::", 8)
                || in_v6(v6, "fec0::", 10)
                || in_v6(v6, "::", 96)
                || in_v6(v6, "::ffff:0:0:0", 96)
            {
                return false;
            }
            if in_v6(v6, "64:ff9b::", 96) {
                return public(IpAddr::V4(Ipv4Addr::from(u128::from(v6) as u32)));
            }
            global_v6(v6)
        }
    }
}

/// The address a test's own server is at (NOVA_PICTURE_TEST_ADDRESS), taken
/// though it is none on the internet: by a debug build alone, the tests'
/// (tests/unit/shell/picture-copy.bats), never by the release build the
/// package installs, so that an installed shell never fetches from this
/// computer or a private network, whatever its environment says.
fn test_address(debug: bool) -> Option<String> {
    if !debug {
        return None;
    }
    std::env::var("NOVA_PICTURE_TEST_ADDRESS")
        .ok()
        .filter(|a| !a.is_empty())
}

/// The first of <host>'s addresses that is on the internet (or the test's),
/// looked up within 2 s: on a thread of its own, let go of at its time.
fn public_address(host: &str, port: u16) -> Option<IpAddr> {
    let test = test_address(cfg!(debug_assertions));
    let host = host.to_owned();
    let (sent, heard) = mpsc::channel();
    thread::Builder::new()
        .stack_size(1 << 20)
        .spawn(move || {
            let found = (host.as_str(), port)
                .to_socket_addrs()
                .ok()
                .and_then(|mut all| {
                    all.find(|a| {
                        test.as_deref() == Some(a.ip().to_string().as_str()) || public(a.ip())
                    })
                });
            let _ = sent.send(found.map(|a| a.ip()));
        })
        .ok()?;
    heard.recv_timeout(Duration::from_secs(2)).ok().flatten()
}

/// What <command> prints, when it ends well within <time>; killed with all
/// it started past that. It runs with the address space this program
/// started with (main.rs caps its own).
fn output(mut command: Command, time: Duration) -> Option<String> {
    let most = crate::FIRST_MEMORY.load(std::sync::atomic::Ordering::Relaxed);
    command
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::null())
        .process_group(0);
    // SAFETY: setrlimit is async-signal-safe.
    unsafe {
        command.pre_exec(move || crate::memory(most));
    }
    let mut child = command.spawn().ok()?;
    let mut stdout = child.stdout.take()?;
    let status = sandbox::within(&mut child, time).ok()?;
    if !status.success() {
        return None;
    }
    // What it wrote is in the pipe: read without waiting on what it may
    // have left holding the pipe open.
    // SAFETY: a descriptor of ours, its flags read and set.
    unsafe {
        let fd = stdout.as_raw_fd();
        fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK);
    }
    let mut said = Vec::new();
    let mut chunk = [0u8; 4096];
    while let Ok(n) = stdout.read(&mut chunk) {
        if n == 0 {
            break;
        }
        said.extend_from_slice(&chunk[..n]);
    }
    String::from_utf8(said).ok()
}

/// NetworkManager's Metered: 1 is yes, 3 a guess of yes (a phone's hotspot);
/// no answer (no NetworkManager, a bus that is not there) is yes too.
fn metered() -> bool {
    let mut busctl = Command::new("busctl");
    busctl.args([
        "--system",
        "get-property",
        "org.freedesktop.NetworkManager",
        "/org/freedesktop/NetworkManager",
        "org.freedesktop.NetworkManager",
        "Metered",
    ]);
    match output(busctl, Duration::from_secs(1)) {
        Some(value) => matches!(value.trim_end_matches('\n'), "u 1" | "u 3"),
        None => true,
    }
}

/// `web <url> <to>`: the picture at <url> fetched to <to>, for <room> if
/// given; false when the connection is metered (or NetworkManager says
/// nothing), the host has no address on the internet, the answer is not a
/// 200 within 3 s, is over 1 MiB or is no picture.
pub fn fetch(url: &OsStr, to: &OsStr, room: Option<&OsStr>) -> bool {
    let Ok(px) = copy::room(room) else {
        return false;
    };
    let Some(url) = url.to_str() else {
        return false;
    };
    let Some((host, port)) = parse(url) else {
        return false;
    };
    if metered() {
        return false;
    }
    let Some(address) = public_address(host, port) else {
        return false;
    };
    let address = match address {
        IpAddr::V4(v4) => v4.to_string(),
        IpAddr::V6(v6) => format!("[{v6}]"),
    };
    let Ok(work) = Work::beside(to) else {
        return false;
    };
    let mut curl = Command::new("curl");
    curl.args([
        "-q",
        "--silent",
        "--globoff",
        "--proto",
        "=https",
        "--proto-redir",
        "=https",
    ])
    .args(["--max-redirs", "0", "--noproxy", "*", "--resolve"])
    .arg(format!("{host}:{port}:{address}"))
    .args([
        "--max-filesize",
        &WEB_LIMIT.to_string(),
        "--max-time",
        "3",
        "--output",
    ])
    .arg(work.read())
    .args(["--write-out", "%{http_code}", "--url", url]);
    output(curl, Duration::from_secs(4)).as_deref() == Some("200")
        && fs::metadata(work.read()).is_ok_and(|m| m.len() <= WEB_LIMIT)
        && copy::place(&work, Path::new(to), px)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn only_an_https_address_of_a_plain_host_is_fetched() {
        assert_eq!(parse("https://a.example/b.png"), Some(("a.example", 443)));
        assert_eq!(
            parse("https://127.0.0.1:8443/x?y#z"),
            Some(("127.0.0.1", 8443))
        );
        assert_eq!(parse("https://[::1]:443/x"), Some(("::1", 443)));
        assert_eq!(parse("https://a.example"), Some(("a.example", 443)));
        for bad in [
            "http://a/b.png",
            "https://user@a/b.png",
            "https://a:123456/b",
            "https://a:/b",
            "https://a:0/b",
            "https://a:99999/b",
            "https://a/b c",
            "https://a/b\u{3000}",
            "https://a/b\u{7f}",
            "https:///b",
            "https://[]/b",
            "https://[g::1]/b",
            "https://a_b/c",
            "file:///etc/passwd",
        ] {
            assert_eq!(parse(bad), None, "{bad}");
        }
    }

    /// The table tests/unit/shell/picture-copy.bats held Python's check to.
    #[test]
    fn only_an_address_on_the_internet_is_public() {
        for (address, is_public) in [
            ("127.0.0.1", false),
            ("::1", false),
            ("0.0.0.0", false),
            ("10.1.2.3", false),
            ("172.16.0.1", false),
            ("192.168.1.1", false),
            ("169.254.169.254", false),
            ("100.64.0.1", false),
            ("fd00::1", false),
            ("fe80::1", false),
            ("::ffff:127.0.0.1", false),
            ("64:ff9b::7f00:1", false),
            ("192.0.2.1", false),
            ("224.0.0.251", false),
            ("233.252.0.1", false),
            ("ff0e::1", false),
            ("fec0::1", false),
            ("::8.8.8.8", false),
            ("::7f00:1", false),
            ("::ffff:0:127.0.0.1", false),
            ("::ffff:0:8.8.8.8", false),
            ("255.255.255.255", false),
            ("240.0.0.1", false),
            ("2001:db8::1", false),
            ("2002::1", false),
            ("::ffff:224.0.0.1", false),
            ("8.8.8.8", true),
            ("2606:4700:4700::1111", true),
            ("::ffff:8.8.8.8", true),
            ("64:ff9b::808:808", true),
            ("192.0.0.9", true),
            ("2001:1::1", true),
            ("1.1.1.1", true),
        ] {
            let ip: IpAddr = address.parse().unwrap();
            assert_eq!(public(ip), is_public, "{address}");
        }
    }

    #[test]
    fn the_tests_address_is_never_taken_by_a_release_build() {
        std::env::set_var("NOVA_PICTURE_TEST_ADDRESS", "127.0.0.1");
        assert_eq!(test_address(false), None);
        assert_eq!(test_address(true).as_deref(), Some("127.0.0.1"));
        std::env::remove_var("NOVA_PICTURE_TEST_ADDRESS");
        assert_eq!(test_address(true), None);
    }
}
