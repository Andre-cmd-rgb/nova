//! Who woke the X server: the processes whose connections wait in the queue
//! of the sockets Hyprland handed over, named before Xwayland takes them.
//! The kernel says, for a listening socket, the inode of each queued
//! connection's other end (sock_diag, UNIX_DIAG_ICONS); /proc says which
//! process holds that end. Asked when a connection comes while the server
//! sleeps: is it a browser's GPU process's, turned away (first, below), or an
//! app's, which wakes the server (waiting)?

use std::fs;
use std::os::fd::{AsRawFd, FromRawFd, OwnedFd, RawFd};
use std::os::unix::fs::MetadataExt;

const AF_NETLINK: i32 = 16;
const AF_UNIX: u8 = 1;
const SOCK_DGRAM: i32 = 2;
const SOCK_CLOEXEC: i32 = 0o2000000;
const NETLINK_SOCK_DIAG: i32 = 4;
const SOCK_DIAG_BY_FAMILY: u16 = 20;
const NLM_F_REQUEST: u16 = 1;
const UDIAG_SHOW_ICONS: u32 = 0x08;
const UNIX_DIAG_ICONS: u16 = 3;
const TCP_LISTEN: u32 = 10;

extern "C" {
    fn socket(domain: i32, kind: i32, protocol: i32) -> i32;
    fn send(fd: i32, buffer: *const u8, length: usize, flags: i32) -> isize;
    fn recv(fd: i32, buffer: *mut u8, length: usize, flags: i32) -> isize;
}

/// A process that waits on the X server: its pid, its name, its parent's
/// name and the program it runs, its file's name (never the rest of its
/// command line, which can hold what is nobody's business, a URL, a token).
#[derive(Debug, PartialEq)]
pub struct Waiting {
    pub pid: u32,
    pub name: String,
    pub parent: String,
    pub program: String,
}

impl std::fmt::Display for Waiting {
    fn fmt(&self, f: &mut std::fmt::Formatter) -> std::fmt::Result {
        write!(
            f,
            "{} (pid {}, started by {}): {}",
            self.name, self.pid, self.parent, self.program
        )
    }
}

/// The processes whose connections wait in these listening sockets' queues,
/// in the order they came; none where the kernel or /proc cannot say.
pub fn waiting(listen: &[RawFd]) -> Vec<Waiting> {
    let ends: Vec<u64> = listen
        .iter()
        .filter_map(|fd| fs::metadata(format!("/proc/self/fd/{fd}")).ok())
        .filter_map(|socket| queued(socket.ino()))
        .flatten()
        // A connection whose app has closed it: nobody holds its other end.
        .filter(|end| *end != 0)
        .collect();
    if ends.is_empty() {
        return Vec::new();
    }
    let mut found = holders(&ends);
    found.sort_by_key(|(end, _)| ends.iter().position(|e| e == end));
    found.dedup_by_key(|(_, pid)| *pid);
    found.into_iter().map(|(_, pid)| describe(pid)).collect()
}

/// What waits first in one listening socket's queue: the connection
/// `accept` would take next.
#[derive(Debug, PartialEq)]
pub enum First {
    /// Nothing waits: the kernel lists the queue, and it is empty.
    Nobody,
    /// The processes that hold its other end.
    Held(Vec<u32>),
    /// Whether anything waits, or whose it is, nobody can say: the kernel
    /// answered with an error (one without unix_diag, or not a listening
    /// socket of its), the app has closed its end already (killed as it
    /// started, a check that connects and leaves), or no process this one
    /// can look into holds it.
    Unknown,
}

/// What waits first in the queue of the listening socket `listen`. The
/// kernel lists a queue in the order `accept` takes it.
pub fn first(listen: RawFd) -> First {
    let Ok(socket) = fs::metadata(format!("/proc/self/fd/{listen}")) else {
        return First::Unknown;
    };
    let Some(ends) = queued(socket.ino()) else {
        return First::Unknown;
    };
    let end = match ends.first() {
        None => return First::Nobody,
        // Its app has closed it: whose it was, the kernel no longer says.
        Some(0) => return First::Unknown,
        Some(&end) => end,
    };
    let pids: Vec<u32> = holders(&[end]).into_iter().map(|(_, pid)| pid).collect();
    if pids.is_empty() {
        First::Unknown
    } else {
        First::Held(pids)
    }
}

/// Whether the process is a GPU process of Chromium's on Wayland: Chrome's,
/// Chromium's, Brave's, Edge's, an Electron app's. It draws through its
/// browser's Wayland connection, never through X, and opens the X display
/// only to ask for NVIDIA's NV-CONTROL extension, which no Xwayland has
/// (ANGLE's GetNvidiaDriverVersionWithXNVCtrl, run as it starts wherever
/// the PCI scan finds an NVIDIA card, or one Intel card alone).
pub fn draws_on_wayland_alone(pid: u32) -> bool {
    is_wayland_gpu_process(&fs::read(format!("/proc/{pid}/cmdline")).unwrap_or_default())
}

/// The same, of a command line as /proc has it: words after NULs, or, as
/// Chrome and Electron rewrite it, all of them in argv[0] after spaces.
fn is_wayland_gpu_process(cmdline: &[u8]) -> bool {
    let (mut gpu, mut wayland) = (false, false);
    for word in cmdline.split(|&b| b == 0 || b.is_ascii_whitespace()) {
        gpu |= word == b"--type=gpu-process";
        wayland |= word == b"--ozone-platform=wayland";
    }
    gpu && wayland
}

/// The inodes of the other ends of the connections queued on the listening
/// socket with this inode, in the order `accept` takes them, 0 for one
/// whose app has closed it; none where the kernel cannot list them.
fn queued(inode: u64) -> Option<Vec<u64>> {
    let fd = unsafe { socket(AF_NETLINK, SOCK_DGRAM | SOCK_CLOEXEC, NETLINK_SOCK_DIAG) };
    if fd < 0 {
        return None;
    }
    let fd = unsafe { OwnedFd::from_raw_fd(fd) };
    let request = request(inode as u32);
    if unsafe { send(fd.as_raw_fd(), request.as_ptr(), request.len(), 0) } < 0 {
        return None;
    }
    let mut reply = vec![0u8; 65536];
    let length = unsafe { recv(fd.as_raw_fd(), reply.as_mut_ptr(), reply.len(), 0) };
    if length < 0 {
        return None;
    }
    reply.truncate(length as usize);
    icons(&reply)
}

/// A netlink request for one AF_UNIX socket by its inode, listening, with
/// the connections queued on it: nlmsghdr, then unix_diag_req.
fn request(inode: u32) -> Vec<u8> {
    let mut message = Vec::with_capacity(40);
    message.extend_from_slice(&40u32.to_ne_bytes());
    message.extend_from_slice(&SOCK_DIAG_BY_FAMILY.to_ne_bytes());
    message.extend_from_slice(&NLM_F_REQUEST.to_ne_bytes());
    message.extend_from_slice(&1u32.to_ne_bytes()); // sequence
    message.extend_from_slice(&0u32.to_ne_bytes()); // port: the kernel's
    message.extend_from_slice(&[AF_UNIX, 0, 0, 0]); // family, protocol, padding
    message.extend_from_slice(&(1u32 << TCP_LISTEN).to_ne_bytes());
    message.extend_from_slice(&inode.to_ne_bytes());
    message.extend_from_slice(&UDIAG_SHOW_ICONS.to_ne_bytes());
    // No cookie: the inode alone names it.
    message.extend_from_slice(&[0xff; 8]);
    message
}

/// The UNIX_DIAG_ICONS of the kernel's reply: nlmsghdr, unix_diag_msg (16
/// bytes), then attributes, each its length, its type and its data, padded
/// to four bytes. A listening socket's reply always has it, its queue
/// listed, empty or not, with 0 for a connection whose app has closed it
/// (sock_i_ino of a socket no file holds). An error reply (NLMSG_ERROR: no
/// unix_diag, no socket of the kernel's by that inode), a reply without it
/// (a socket not listening) or anything short lists nothing: None, never
/// an empty queue.
fn icons(reply: &[u8]) -> Option<Vec<u64>> {
    let u16_at = |at: usize| {
        reply
            .get(at..at + 2)
            .map(|b| u16::from_ne_bytes([b[0], b[1]]))
    };
    let u32_at = |at: usize| {
        reply
            .get(at..at + 4)
            .map(|b| u32::from_ne_bytes([b[0], b[1], b[2], b[3]]))
    };
    let (length, kind) = (u32_at(0)?, u16_at(4)?);
    if kind != SOCK_DIAG_BY_FAMILY {
        return None;
    }
    let end = (length as usize).min(reply.len());
    let mut at = 16 + 16;
    let mut found = None;
    while at + 4 <= end {
        let (Some(size), Some(kind)) = (u16_at(at), u16_at(at + 2)) else {
            break;
        };
        let size = size as usize;
        if size < 4 || at + size > end {
            break;
        }
        if kind == UNIX_DIAG_ICONS {
            found.get_or_insert_with(Vec::new).extend(
                (at + 4..at + size)
                    .step_by(4)
                    .filter_map(u32_at)
                    .map(u64::from),
            );
        }
        at += size.div_ceil(4) * 4;
    }
    found
}

/// Which process holds each of these sockets: (inode, pid), for the
/// processes /proc lets this one look into (the session's own).
fn holders(ends: &[u64]) -> Vec<(u64, u32)> {
    let names: Vec<String> = ends.iter().map(|end| format!("socket:[{end}]")).collect();
    let mut found = Vec::new();
    let Ok(processes) = fs::read_dir("/proc") else {
        return found;
    };
    for process in processes.flatten() {
        let Some(pid) = process
            .file_name()
            .to_str()
            .and_then(|n| n.parse::<u32>().ok())
        else {
            continue;
        };
        let Ok(fds) = fs::read_dir(process.path().join("fd")) else {
            continue;
        };
        for fd in fds.flatten() {
            let Ok(target) = fs::read_link(fd.path()) else {
                continue;
            };
            if let Some(index) = names
                .iter()
                .position(|name| target.as_os_str() == name.as_str())
            {
                found.push((ends[index], pid));
            }
        }
    }
    found
}

/// The process with this pid, as the journal names it.
pub fn describe(pid: u32) -> Waiting {
    let read = |pid: u32, what: &str| fs::read(format!("/proc/{pid}/{what}")).unwrap_or_default();
    let name = |pid: u32| {
        String::from_utf8_lossy(&read(pid, "comm"))
            .trim()
            .to_string()
    };
    // The parent is the fourth field of stat, after the name in parentheses.
    let stat = String::from_utf8_lossy(&read(pid, "stat")).into_owned();
    let parent = stat
        .rsplit_once(") ")
        .and_then(|(_, rest)| rest.split(' ').nth(1))
        .and_then(|ppid| ppid.parse::<u32>().ok())
        .map(name)
        .unwrap_or_default();
    Waiting {
        pid,
        name: name(pid),
        parent,
        program: program(
            fs::read_link(format!("/proc/{pid}/exe")).ok().as_deref(),
            &read(pid, "cmdline"),
        ),
    }
}

/// The longest path the kernel takes, its closing NUL counted.
const PATH_MAX: usize = 4096;

/// The program's file name: from the link to its file, or else from argv[0].
/// Chrome and Electron write their whole command line into argv[0], one
/// string, arguments and all (a URL, a file), and a program's own path can
/// have a space in it (/opt/My App/my-app): the program is the longest start
/// of argv[0], ending at whitespace, that is a file, or else what comes before
/// its first whitespace. Never anything after: only the file's name goes to
/// the journal.
fn program(exe: Option<&std::path::Path>, cmdline: &[u8]) -> String {
    program_with(exe, cmdline, |path| std::path::Path::new(path).is_file())
}

fn program_with(
    exe: Option<&std::path::Path>,
    cmdline: &[u8],
    is_file: impl Fn(&str) -> bool,
) -> String {
    let path = match exe {
        Some(exe) => exe
            .to_string_lossy()
            .trim_end_matches(" (deleted)")
            .to_string(),
        None => {
            let first = cmdline
                .split(|&b| b == 0)
                .find(|word| !word.is_empty())
                .unwrap_or_default();
            let first = String::from_utf8_lossy(first);
            let line = first.trim();
            let ends = line
                .char_indices()
                .filter(|(_, c)| c.is_whitespace())
                .map(|(at, _)| at)
                .chain([line.len()])
                .collect::<Vec<_>>();
            ends.iter()
                .rev()
                .map(|&end| &line[..end])
                .filter(|start| start.len() < PATH_MAX)
                .find(|start| start.starts_with('/') && is_file(start))
                .unwrap_or_else(|| line.split(char::is_whitespace).next().unwrap_or_default())
                .to_string()
        }
    };
    path.rsplit('/').next().unwrap_or_default().to_string()
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::os::unix::net::{UnixListener, UnixStream};

    #[test]
    fn a_connection_in_the_queue_is_named_by_the_process_that_made_it() {
        let dir = std::env::temp_dir().join(format!("nova-xwayland-waker-{}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(&dir).unwrap();
        let listener = UnixListener::bind(dir.join("X7")).unwrap();
        let other = UnixListener::bind(dir.join("X7_")).unwrap();
        assert_eq!(waiting(&[listener.as_raw_fd(), other.as_raw_fd()]), []);
        // Not taken: it waits in the queue, as an app's does while the
        // starter sleeps.
        let _app = UnixStream::connect(dir.join("X7")).unwrap();
        let found = waiting(&[listener.as_raw_fd(), other.as_raw_fd()]);
        assert_eq!(found.len(), 1, "{found:?}");
        assert_eq!(found[0].pid, std::process::id());
        assert!(!found[0].name.is_empty());
        let own = std::env::current_exe().unwrap();
        assert_eq!(found[0].program, own.file_name().unwrap().to_string_lossy());
        // Taken, it is the server's, and nobody waits.
        let _taken = listener.accept().unwrap();
        assert_eq!(waiting(&[listener.as_raw_fd()]), []);
        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn what_waits_first_is_the_connection_accept_takes_next() {
        let dir = std::env::temp_dir().join(format!("nova-xwayland-first-{}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(&dir).unwrap();
        let listener = UnixListener::bind(dir.join("X7")).unwrap();
        assert_eq!(first(listener.as_raw_fd()), First::Nobody);
        let _app = UnixStream::connect(dir.join("X7")).unwrap();
        let _second = UnixStream::connect(dir.join("X7")).unwrap();
        assert_eq!(
            first(listener.as_raw_fd()),
            First::Held(vec![std::process::id()])
        );
        let _taken = listener.accept().unwrap();
        let _taken = listener.accept().unwrap();
        assert_eq!(first(listener.as_raw_fd()), First::Nobody);
        // Not a listening socket of this process's: nobody can say.
        assert_eq!(first(-1), First::Unknown);
        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn what_the_kernel_cannot_list_or_name_is_unknown_never_nobody() {
        // An error from the kernel, as on one without unix_diag: no socket
        // of its has a pipe's inode.
        let (pipe, _other) = std::io::pipe().unwrap();
        assert_eq!(first(pipe.as_raw_fd()), First::Unknown);
        // A socket with no queue to list: not a listening one.
        let (connected, _peer) = UnixStream::pair().unwrap();
        assert_eq!(first(connected.as_raw_fd()), First::Unknown);
        // A connection whose app closed it before anyone asked: it waits in
        // the queue, and `accept` takes it next, whatever waits behind it.
        use std::os::linux::net::SocketAddrExt;
        let name = format!("nova-xwayland-gone-{}", std::process::id());
        let address = std::os::unix::net::SocketAddr::from_abstract_name(name).unwrap();
        let listener = UnixListener::bind_addr(&address).unwrap();
        drop(UnixStream::connect_addr(&address).unwrap());
        assert_eq!(first(listener.as_raw_fd()), First::Unknown);
        let _app = UnixStream::connect_addr(&address).unwrap();
        assert_eq!(first(listener.as_raw_fd()), First::Unknown);
        // Taken, the app's is next.
        drop(listener.accept().unwrap());
        assert_eq!(
            first(listener.as_raw_fd()),
            First::Held(vec![std::process::id()])
        );
    }

    #[test]
    fn a_gpu_process_on_wayland_is_told_by_its_type_and_platform_as_whole_words() {
        // Chrome's, its whole command line in argv[0] (live, 2026-12-06).
        assert!(is_wayland_gpu_process(
            b"/opt/google/chrome/chrome --type=gpu-process --gpu-recent-crash-count=0 \
--ozone-platform=wayland --render-node-override=/dev/dri/renderD128\0\0\0"
        ));
        // An Electron app's, its words apart.
        assert!(is_wayland_gpu_process(
            b"/usr/lib/electron39/electron\0--type=gpu-process\0--ozone-platform=wayland\0"
        ));
        for other in [
            // On X11 it draws through X: an app, which wakes the server.
            &b"/opt/google/chrome/chrome --type=gpu-process --ozone-platform=x11\0"[..],
            // No platform named: nothing says it is not X11's.
            b"/opt/google/chrome/chrome --type=gpu-process\0",
            // The browser itself, a renderer, a utility process.
            b"/opt/google/chrome/chrome\0--ozone-platform=wayland\0",
            b"/opt/google/chrome/chrome --type=renderer --ozone-platform=wayland\0",
            b"/opt/google/chrome/chrome --type=utility --ozone-platform=wayland\0",
            // Inside another word, an address, it is no flag.
            b"/usr/bin/xterm\0-e\0open https://example.com/?--type=gpu-process&--ozone-platform=wayland\0",
            b"/usr/bin/app\0x--type=gpu-process\0--ozone-platform=wayland\0",
            b"",
        ] {
            assert!(
                !is_wayland_gpu_process(other),
                "{}",
                String::from_utf8_lossy(other)
            );
        }
        assert!(!draws_on_wayland_alone(std::process::id()));
    }

    #[test]
    fn a_program_is_named_by_its_file_never_its_command_line() {
        // Chrome's GPU process: its whole command line in argv[0].
        let chrome = b"/opt/google/chrome/chrome --type=gpu-process --ozone-platform=wayland \
--field-trial-handle=3,i,1234567890,987654321,262144 --variations-seed-version\0\0\0";
        assert_eq!(program(None, chrome), "chrome");
        assert_eq!(
            program(
                Some(std::path::Path::new("/opt/google/chrome/chrome")),
                chrome
            ),
            "chrome"
        );
        assert_eq!(program(None, b"/usr/bin/xclock\0-digital\0"), "xclock");
        // A path with a space, as its own word or in a rewritten line, where
        // that file is there.
        let there = |files: &'static [&'static str]| move |path: &str| files.contains(&path);
        let app = there(&["/opt/My App/my-app", "/opt/My -App/app"]);
        for line in [
            &b"/opt/My App/my-app\0--x\0"[..],
            b"/opt/My App/my-app --type=gpu-process\0\0",
            b"/opt/My App/my-app\t--type=gpu-process\0",
        ] {
            let named = program_with(None, line, app);
            assert_eq!(named, "my-app", "{}", String::from_utf8_lossy(line));
        }
        assert_eq!(program_with(None, b"/opt/My -App/app --x\0", app), "app");
        // Not there: what comes before the first whitespace.
        assert_eq!(
            program_with(None, b"/opt/My App/my-app --type=gpu-process\0", there(&[])),
            "My"
        );
        assert_eq!(
            program_with(None, b"/opt/My App/my-app\0--x\0", there(&[])),
            "My"
        );
        // Arguments never reach the journal, whatever they are, and however
        // many words the command line has.
        for line in [
            &b"chrome https://bank.example/acct?session=abc\0"[..],
            b"/opt/google/chrome/chrome https://bank.example/acct?session=abc\0",
            b"/opt/google/chrome/chrome /home/someone/secret file.pdf --x\0",
            b"/opt/google/chrome/chrome\thttps://bank.example/acct?session=abc\0",
            b"/opt/google/chrome/chrome\nhttps://bank.example/a/b\0",
            b"/opt/google/chrome/chrome https://bank.example/a/b\0--x\0",
            b"chrome https://bank.example/acct?session=abc\0--type=renderer\0",
        ] {
            let named = program_with(None, line, there(&["/opt/google/chrome/chrome"]));
            assert_eq!(named, "chrome", "{}", String::from_utf8_lossy(line));
        }
        // No start longer than a path can be is looked for.
        let long = format!("/opt/google/chrome/chrome {}\0", "a/".repeat(PATH_MAX));
        let asked = std::cell::Cell::new(0);
        let named = program_with(None, long.as_bytes(), |path: &str| {
            asked.set(asked.get() + 1);
            assert!(path.len() < PATH_MAX, "asked for {} bytes", path.len());
            path == "/opt/google/chrome/chrome"
        });
        assert_eq!((named.as_str(), asked.get()), ("chrome", 1));
        assert_eq!(
            program_with(None, b"electron code.mjs --inspect\0", there(&[])),
            "electron"
        );
        assert_eq!(program(None, b"xeyes\0"), "xeyes");
        assert_eq!(
            program(
                Some(std::path::Path::new("/usr/lib/app/app (deleted)")),
                b""
            ),
            "app"
        );
        assert_eq!(program(None, b""), "");
    }

    #[test]
    fn a_reply_lists_the_queue_or_nothing_never_an_empty_one_it_does_not_have() {
        // nlmsghdr and unix_diag_msg, then the attributes given.
        let reply = |kind: u16, attributes: &[u8]| {
            let mut reply = vec![0u8; 32];
            reply[4..6].copy_from_slice(&kind.to_ne_bytes());
            reply.extend_from_slice(attributes);
            let length = reply.len() as u32;
            reply[0..4].copy_from_slice(&length.to_ne_bytes());
            reply
        };
        let attribute = |kind: u16, data: &[u32]| {
            let mut attribute = (4 + 4 * data.len() as u16).to_ne_bytes().to_vec();
            attribute.extend_from_slice(&kind.to_ne_bytes());
            data.iter()
                .for_each(|d| attribute.extend_from_slice(&d.to_ne_bytes()));
            attribute
        };
        // Short, an error (NLMSG_ERROR, 2), or no queue listed (a socket
        // not listening): nothing.
        assert_eq!(icons(&[]), None);
        assert_eq!(icons(&reply(SOCK_DIAG_BY_FAMILY, &[])[..4]), None);
        assert_eq!(icons(&reply(2, &[])), None);
        assert_eq!(icons(&reply(SOCK_DIAG_BY_FAMILY, &[])), None);
        // A listening socket's: its queue, empty or not, a gone app's 0
        // kept, in the order accept takes them; other attributes skipped.
        let empty = attribute(UNIX_DIAG_ICONS, &[]);
        assert_eq!(icons(&reply(SOCK_DIAG_BY_FAMILY, &empty)), Some(vec![]));
        let mut two = attribute(UNIX_DIAG_ICONS, &[0, 42]);
        two.extend_from_slice(&5u16.to_ne_bytes());
        two.extend_from_slice(&0u16.to_ne_bytes());
        two.extend_from_slice(&[9, 0, 0, 0]);
        assert_eq!(icons(&reply(SOCK_DIAG_BY_FAMILY, &two)), Some(vec![0, 42]));
    }

    #[test]
    fn the_request_is_forty_bytes_with_the_inode_where_the_kernel_reads_it() {
        let request = request(0x01020304);
        assert_eq!(request.len(), 40);
        assert_eq!(&request[0..4], &40u32.to_ne_bytes());
        assert_eq!(request[16], AF_UNIX);
        assert_eq!(&request[24..28], &0x01020304u32.to_ne_bytes());
        assert_eq!(&request[32..40], &[0xff; 8]);
    }
}
