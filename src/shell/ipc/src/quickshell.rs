//! Quickshell's side, as its 0.3.2 has it (packaging/quickshell): where a
//! running shell's IPC socket is, and the bytes of a call and of its answer.
//!
//! Where (src/core/paths.cpp, src/launch/command.cpp): under
//! $XDG_RUNTIME_DIR/quickshell, by-path/<MD5 of the config file's path> is a
//! link to by-shell/<shell id>, which holds a link per instance to
//! by-id/<instance id>. That folder has instance.lock, which the instance
//! holds an fcntl write lock on for as long as it runs and which holds its
//! InstanceInfo (instanceinfo.cpp), and ipc.sock. `qs ipc -n` picks the
//! newest live instance whose display is the caller's.
//!
//! The bytes (src/ipc/, src/io/ipccomm.cpp) are QDataStream's, big-endian:
//! a command is its index in IpcCommand (StringCallCommand is 3), then the
//! target, the function and the list of arguments; a string is its length
//! in bytes as a u32 (0xffffffff for a null one), then UTF-16. The answer is
//! a StringCallResponse, its index first. Neither has a length of its own:
//! the answer is complete once it reads whole.
//!
//! Only links laid out as Quickshell lays them are taken, and none is
//! followed: each is read, and the folder it names is reached from the
//! runtime folder. A folder, lock or socket that is not this user's, or
//! that others may write to, is never used. Whatever else is not as this
//! reads it (another layout, another InstanceInfo, more than one shell to
//! choose from) is left to `qs ipc` itself: see Lookup::Unknown.

use std::fs::{self, File, Metadata};
use std::io::{ErrorKind, Read};
use std::os::fd::AsRawFd;
use std::os::unix::fs::{FileTypeExt, MetadataExt, OpenOptionsExt};
use std::path::{Path, PathBuf};

extern "C" {
    fn geteuid() -> u32;
    fn fcntl(fd: i32, cmd: i32, ...) -> i32;
}

const O_NOFOLLOW: i32 = 0o400000;
const F_GETLK: i32 = 5;
const F_WRLCK: i16 = 1;
const F_UNLCK: i16 = 2;

/// struct flock as Linux lays it out for 64-bit file offsets.
#[repr(C)]
struct Flock {
    l_type: i16,
    l_whence: i16,
    l_start: i64,
    l_len: i64,
    l_pid: i32,
}

/// Where the shell is, as far as it can be told without asking it.
#[derive(Debug, PartialEq)]
pub enum Lookup {
    /// The socket of the one shell running for the config, on this display.
    Socket(PathBuf),
    /// No shell runs for the config on this display: what `qs ipc` says
    /// with "No running instances". Also where what there is would be
    /// another user's, or writable by others: never asked.
    NotRunning,
    /// Not as this reads it: `qs ipc` is asked instead, nothing having been
    /// sent.
    Unknown,
}

/// The running shell for `config` (the config file's whole path, as
/// Quickshell would write it) on `display` ("wayland/<name>",
/// "x11/<name>" or "unk"), in `runtime` (XDG_RUNTIME_DIR).
pub fn find(runtime: &Path, config: &str, display: &str) -> Lookup {
    let uid = unsafe { geteuid() };
    let ours = |meta: &Metadata| meta.uid() == uid && meta.mode() & 0o022 == 0;
    let ours_dir = |path: &Path| match fs::symlink_metadata(path) {
        Ok(meta) if meta.file_type().is_dir() && ours(&meta) => Ok(true),
        Ok(meta) if meta.file_type().is_symlink() => Err(Lookup::Unknown),
        Ok(_) => Ok(false),
        Err(_) => Ok(false),
    };
    macro_rules! dir_or_return {
        ($path:expr) => {
            match ours_dir($path) {
                Ok(true) => {}
                Ok(false) => return Lookup::NotRunning,
                Err(unknown) => return unknown,
            }
        };
    }

    // The runtime folder itself may not be a link: /run/user/<uid> is none.
    match fs::symlink_metadata(runtime) {
        Ok(meta) if meta.file_type().is_dir() && ours(&meta) => {}
        _ => return Lookup::NotRunning,
    }
    let base = runtime.join("quickshell");
    dir_or_return!(&base);
    // Quickshell writes its links to the canonical path of what they name.
    let Ok(canonical) = fs::canonicalize(&base) else {
        return Lookup::NotRunning;
    };
    dir_or_return!(&base.join("by-path"));

    let link = base
        .join("by-path")
        .join(crate::md5::hex(config.as_bytes()));
    let shell_id = match fs::symlink_metadata(&link) {
        Err(error) if error.kind() == ErrorKind::NotFound => return Lookup::NotRunning,
        Ok(meta) if meta.file_type().is_symlink() => {
            match named(&link, &canonical.join("by-shell")) {
                Some(name) => name,
                None => return Lookup::Unknown,
            }
        }
        _ => return Lookup::Unknown,
    };
    let shell_dir = base.join("by-shell").join(&shell_id);
    dir_or_return!(&base.join("by-shell"));
    dir_or_return!(&shell_dir);
    dir_or_return!(&base.join("by-id"));

    let Ok(entries) = fs::read_dir(&shell_dir) else {
        return Lookup::NotRunning;
    };
    let mut live = Vec::new();
    for entry in entries {
        let Ok(entry) = entry else {
            return Lookup::NotRunning;
        };
        let Some(name) = entry.file_name().to_str().map(str::to_owned) else {
            return Lookup::Unknown;
        };
        // QDir's Dirs list leaves out hidden entries.
        if name.starts_with('.') {
            continue;
        }
        match entry.file_type() {
            Ok(kind) if kind.is_symlink() => {}
            Ok(kind) if kind.is_dir() => return Lookup::Unknown,
            _ => continue,
        }
        if named(&entry.path(), &canonical.join("by-id")).as_deref() != Some(name.as_str()) {
            return Lookup::Unknown;
        }
        let instance_dir = base.join("by-id").join(&name);
        match ours_dir(&instance_dir) {
            Ok(true) => {}
            // Gone (a dangling link, which QDir lists as no folder), or
            // somebody else's: not a shell to ask.
            Ok(false) => continue,
            Err(unknown) => return unknown,
        }
        let Some(lock) = open_lock(&instance_dir.join("instance.lock"), &ours) else {
            continue;
        };
        if !held(&lock) {
            continue;
        }
        let info = match read_info(lock) {
            Some(info) => info,
            None => return Lookup::Unknown,
        };
        if info.display != display {
            continue;
        }
        if info.id != name {
            return Lookup::Unknown;
        }
        live.push(name);
    }

    match live.as_slice() {
        [] => Lookup::NotRunning,
        [id] => {
            let socket = base.join("by-id").join(id).join("ipc.sock");
            match fs::symlink_metadata(&socket) {
                Ok(meta) if meta.file_type().is_socket() && meta.uid() == uid => {
                    Lookup::Socket(socket)
                }
                _ => Lookup::NotRunning,
            }
        }
        // qs takes the newest, by a launch time whose order this does not
        // reproduce (a local time across a change of the clocks).
        _ => Lookup::Unknown,
    }
}

/// The last part of what `link` names, if it is a folder right in `parent`.
fn named(link: &Path, parent: &Path) -> Option<String> {
    let target = fs::read_link(link).ok()?;
    let name = target.file_name()?.to_str()?;
    (target.parent() == Some(parent) && name != "." && name != "..").then(|| name.to_owned())
}

fn open_lock(path: &Path, ours: &dyn Fn(&Metadata) -> bool) -> Option<File> {
    let file = fs::OpenOptions::new()
        .read(true)
        .custom_flags(O_NOFOLLOW)
        .open(path)
        .ok()?;
    let meta = file.metadata().ok()?;
    (meta.file_type().is_file() && ours(&meta)).then_some(file)
}

/// Whether the instance still holds its lock, asked as Quickshell asks
/// (QsPaths::checkLock).
fn held(lock: &File) -> bool {
    let mut probe = Flock {
        l_type: F_WRLCK,
        l_whence: 0,
        l_start: 0,
        l_len: 0,
        l_pid: 0,
    };
    let ok = unsafe { fcntl(lock.as_raw_fd(), F_GETLK, &mut probe as *mut Flock) } == 0;
    ok && probe.l_type != F_UNLCK
}

struct Info {
    id: String,
    display: String,
}

/// An InstanceInfo, which must be the whole file: one with more or fewer
/// fields is another Quickshell's.
fn read_info(mut lock: File) -> Option<Info> {
    let mut bytes = Vec::new();
    lock.by_ref().take(1 << 20).read_to_end(&mut bytes).ok()?;
    let mut reader = Reader {
        bytes: &bytes,
        at: 0,
    };
    let id = reader.string()??;
    for _ in 0..3 {
        reader.string()?; // configPath, shellId, appId
    }
    // launchTime, a QDateTime: the Julian day, the msecs of the day, the
    // time spec, and for an offset from UTC the offset. A time zone's is
    // not read here.
    reader.take(8)?;
    reader.take(4)?;
    match reader.take(1)?[0] {
        0 | 1 => {}
        2 => {
            reader.take(4)?;
        }
        _ => return None,
    }
    reader.take(4)?; // pid
    let display = reader.string()?.unwrap_or_default();
    (reader.at == bytes.len()).then_some(Info { id, display })
}

/// QDataStream's reading of what Quickshell writes.
pub struct Reader<'a> {
    pub bytes: &'a [u8],
    pub at: usize,
}

impl Reader<'_> {
    pub fn take(&mut self, count: usize) -> Option<&[u8]> {
        let slice = self.bytes.get(self.at..self.at.checked_add(count)?)?;
        self.at += count;
        Some(slice)
    }

    fn u32(&mut self) -> Option<u32> {
        let b = self.take(4)?;
        Some(u32::from_be_bytes([b[0], b[1], b[2], b[3]]))
    }

    /// A QString: None if the bytes end first; Some(None) for a null one.
    /// The 64-bit length Qt 6.7 writes for one of 4 GiB and more is not.
    pub fn string(&mut self) -> Option<Option<String>> {
        let length = self.u32()?;
        if length == 0xffff_ffff {
            return Some(None);
        }
        if length == 0xffff_fffe || length % 2 != 0 {
            return None;
        }
        let units: Vec<u16> = self
            .take(length as usize)?
            .as_chunks::<2>()
            .0
            .iter()
            .map(|b| u16::from_be_bytes(*b))
            .collect();
        Some(Some(String::from_utf16_lossy(&units)))
    }
}

fn put_string(out: &mut Vec<u8>, text: &str) {
    let units: Vec<u16> = text.encode_utf16().collect();
    out.extend_from_slice(&((units.len() * 2) as u32).to_be_bytes());
    for unit in units {
        out.extend_from_slice(&unit.to_be_bytes());
    }
}

/// `qs ipc call <target> <function> <arguments…>`'s bytes.
pub fn call(target: &str, function: &str, arguments: &[String]) -> Vec<u8> {
    let mut out = vec![3u8];
    put_string(&mut out, target);
    put_string(&mut out, function);
    out.extend_from_slice(&(arguments.len() as u32).to_be_bytes());
    for argument in arguments {
        put_string(&mut out, argument);
    }
    out
}

/// A StringCallResponse, as far as it has come.
#[derive(Debug, PartialEq)]
pub enum Answer {
    /// Not all of it yet.
    Partial,
    /// NoCurrentGeneration: qs says "Not ready to accept queries yet."
    NotReady,
    /// qs says "Target not found."
    NoTarget,
    /// qs says "Function not found."
    NoFunction,
    /// ArgParseFailed: the function was not run.
    BadArguments,
    /// Completed: what the function returned, None for a void one.
    Done(Option<String>),
    /// No answer Quickshell 0.3.2 gives.
    Unknown,
}

pub fn answer(bytes: &[u8]) -> Answer {
    let mut reader = Reader { bytes, at: 0 };
    let Some(tag) = reader.take(1) else {
        return Answer::Partial;
    };
    match tag[0] {
        1 => Answer::NotReady,
        2 => Answer::NoTarget,
        3 => Answer::NoFunction,
        4 => Answer::BadArguments,
        5 => {
            let Some(is_void) = reader.take(1).map(|b| b[0] != 0) else {
                return Answer::Partial;
            };
            match reader.string() {
                None => Answer::Partial,
                Some(value) if reader.at == bytes.len() => Answer::Done(if is_void {
                    None
                } else {
                    Some(value.unwrap_or_default())
                }),
                Some(_) => Answer::Unknown,
            }
        }
        _ => Answer::Unknown,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn string(text: &str) -> Vec<u8> {
        let mut out = Vec::new();
        put_string(&mut out, text);
        out
    }

    #[test]
    fn a_call_is_its_command_index_then_its_strings() {
        let bytes = call("lock", "state", &["{}".to_owned()]);
        let mut expected = vec![3];
        expected.extend(string("lock"));
        expected.extend(string("state"));
        expected.extend([0, 0, 0, 1]);
        expected.extend([0, 0, 0, 4, 0, b'{', 0, b'}']);
        assert_eq!(bytes, expected);
        // Beyond the BMP: two UTF-16 units, so eight bytes.
        assert_eq!(
            string("é😀"),
            [0, 0, 0, 6, 0x00, 0xe9, 0xd8, 0x3d, 0xde, 0x00]
        );
    }

    #[test]
    fn answers_read_whole_or_not_yet() {
        let mut done = vec![5, 0];
        done.extend(string("secure"));
        assert_eq!(answer(&done), Answer::Done(Some("secure".to_owned())));
        for cut in 0..done.len() {
            assert_eq!(answer(&done[..cut]), Answer::Partial, "{cut} bytes");
        }
        assert_eq!(answer(&[5, 1, 0, 0, 0, 0]), Answer::Done(None));
        assert_eq!(
            answer(&[5, 0, 0xff, 0xff, 0xff, 0xff]),
            Answer::Done(Some(String::new()))
        );
        assert_eq!(answer(&[1]), Answer::NotReady);
        assert_eq!(answer(&[2]), Answer::NoTarget);
        assert_eq!(answer(&[3]), Answer::NoFunction);
        assert_eq!(answer(&[4, 0, 0]), Answer::BadArguments);
        assert_eq!(answer(&[0]), Answer::Unknown);
        assert_eq!(answer(&[6, 0, 0]), Answer::Unknown);
        // More than a Completed holds.
        assert_eq!(answer(&[5, 1, 0, 0, 0, 0, 9]), Answer::Unknown);
    }

    #[test]
    fn the_lock_of_the_p1s_shell_reads() {
        // instance.lock of the shell running on the P1 on 12-06, as
        // Quickshell 0.3.2 against Qt 6.12.1 wrote it.
        let mut lock = Vec::new();
        for text in [
            "ma2xhhmpt",
            "/usr/share/nova/shell/shell.qml",
            "8fdeadd3271808e87d7d35c285f095ef",
            "org.quickshell",
        ] {
            lock.extend(string(text));
        }
        lock.extend([
            0, 0, 0, 0, 0, 0x25, 0x8e, 0xc5, 0x02, 0xcd, 0x5e, 0xa1, 0x00,
        ]);
        lock.extend([0, 0, 0x0b, 0x9e]);
        lock.extend(string("wayland/wayland-1"));
        assert_eq!(lock.len(), 243);
        let path = std::env::temp_dir().join(format!("nova-shell-lock-{}", std::process::id()));
        fs::write(&path, &lock).unwrap();
        let info = read_info(File::open(&path).unwrap()).unwrap();
        assert_eq!(
            (info.id.as_str(), info.display.as_str()),
            ("ma2xhhmpt", "wayland/wayland-1")
        );
        // A field more, or one less, is another Quickshell's.
        let mut longer = lock.clone();
        longer.extend(string("more"));
        fs::write(&path, &longer).unwrap();
        assert!(read_info(File::open(&path).unwrap()).is_none());
        fs::write(&path, &lock[..lock.len() - 2]).unwrap();
        assert!(read_info(File::open(&path).unwrap()).is_none());
        fs::remove_file(&path).unwrap();
    }
}
