//! The shell's allocator settings, for Quickshell alone.
//!
//! Quickshell allocates with jemalloc, which gives threads arenas of their
//! own, four per CPU: 64 on a 16-thread laptop, more than the shell's
//! twenty-odd threads (Qt's, Mesa's), so each kept the pages of its own. Two
//! arenas for all of them hold the same shell in a third less, and its
//! windows open as fast.
//!
//! Nor are the arenas' pages made huge. With transparent huge pages on for
//! everything, as Arch's kernel has them, the kernel backs a 2 MB stretch of
//! an arena with one huge page as soon as it is touched, and the part of it
//! jemalloc never fills is held all the same: 60 MB of the shell's memory
//! was in huge pages, 8 MB once jemalloc asks for none.
//!
//! What each took, measured on 2026-11-21: the proportional set size of the
//! shell at rest, 40 s after it started, on a nested Hyprland at the P1's
//! 3840x2400 and scale 1.6, adaptive theme, the dusk background, no buses
//! (so no devices); the same each run within 1 MB.
//!
//!     jemalloc's own settings (64 arenas)    218 MB
//!     narenas:2                              150 MB
//!     narenas:2,thp:never                    144 MB
//!
//! Returning freed pages sooner (dirty_decay_ms:1000,muzzy_decay_ms:0) took
//! nothing off at rest, and is not set. Nor did dirty_decay_ms:500 on
//! 2026-12-06 (the installed shell under a headless sway at 3840x2400,
//! Intel's iris, medians of five; docs/performance.md): the same at rest,
//! 3 MiB less 6 s after Settings closed and the same 25 s after, as
//! jemalloc's own decay returns those pages a few seconds later; and one
//! arena (narenas:1, with that decay) held 11 MiB more than two at rest,
//! drawn with the CPU (llvmpipe).
//!
//! The setting is the program's own `malloc_conf`, which jemalloc reads
//! before /etc/malloc.conf and MALLOC_CONF, so either still has the last
//! word. nova-launch-shell preloads this library into Quickshell, whose
//! `malloc_conf` this one becomes, and as it loads it takes itself out of
//! LD_PRELOAD. In MALLOC_CONF the setting would reach every app the shell
//! starts, as they inherit its environment (nova-launch's scope, the menu, a
//! notification's action), and hold to two arenas any of them built on
//! jemalloc, however many threads it runs.
//!
//! The library also has Qt draw the shell's windows without a depth or a
//! stencil buffer. A Qt Quick window gets both by default, a 24-bit depth and
//! an 8-bit stencil buffer the window's size (Mesa has no config with one
//! and not the other), and the shell needs neither: Qt's 2D renderer uses
//! depth only to skip covered pixels of opaque items, and stencil only to
//! clip an item that is rotated, which no clipped item of the shell is
//! (scissors clip the rest). The background's window, the size of the
//! screen, held 58 MiB of them at 3840x2400: its graphics memory went from
//! 238 MiB to 176 MiB, five runs each, every picture of the bar's panels, the
//! menu, Settings and the lock the same but for the clock (same harness as
//! above, Intel's iris driver).
//!
//! Qt reads QSG_NO_DEPTH_BUFFER and QSG_NO_STENCIL_BUFFER once, through
//! getenv(), when the first window is made. In the environment they would
//! reach every app the shell starts, and a Qt app that clips a rotated item
//! or draws 3D into its window needs those buffers. So this library's
//! getenv() answers "1" for those two names when the environment does not
//! have them, and is libc's for everything else: they are the shell's alone.
//! Either name in the environment, even empty, is the environment's:
//! `QSG_NO_STENCIL_BUFFER=` gives the shell its buffers back.
//!
//! Nor does Quickshell catch the shell's crashes. Its crash handler, on a
//! SIGSEGV, SIGABRT or another such signal, had a process of its own write
//! a report and the log's last lines to ~/.cache/quickshell/crashes, where
//! any app could read them (or, with a link put there, have them written
//! where it pointed), and opened a window to say so; and it started the
//! shell again in the same process, with the environment this library left,
//! which no longer preloads it: a shell without these settings, and with no
//! cache. QS_DISABLE_CRASH_HANDLER is answered "1" for the shell, as the
//! buffers are (Quickshell asks only whether it is set, as it launches,
//! before shell.qml's pragmas are applied). The shell then dies of the
//! signal: systemd-coredump records it in the journal (`coredumpctl`, which
//! nova doctor's report lists), and nova-launch-shell, which sees it end by
//! the signal, starts it again, with this library, and says so in the
//! journal too.
//!
//! And the library keeps the code the shell loads out of the user's cache
//! (~/.cache). Qt kept there what it compiled of the shell's QML, a file for
//! each file of a plugin, the lock's and polkit's among them
//! (~/.cache/quickshell/qmlcache), and the programs it built for the
//! graphics card (`qtshadercache-*`, `qtpipelinecache-*`), and Mesa its
//! compiled shaders (~/.cache/mesa_shader_cache*), and the shell loaded each
//! again at its next start. Qt checks only what the file says of itself
//! (its Qt, the source's checksum, which anyone can work out from the
//! shell's files), and Mesa a checksum of the same kind. Every app of the
//! user's can write to ~/.cache, and so can a Flatpak given `xdg-cache`:
//! what it put there would run in the shell, outside any sandbox, where
//! the lock's and polkit's passwords are typed. So, for the shell alone:
//!
//! - Qt's QML cache, Mesa's shader cache and NVIDIA's (when the shell draws
//!   with NVIDIA's driver) are kept in `$XDG_STATE_HOME/nova/shell-cache`
//!   (~/.local/state/nova/shell-cache), which no Flatpak permission reaches
//!   but the whole home or that folder named. The library makes it as it
//!   loads, 0700, and refuses it when it or a folder on the way to it
//!   below the home is a link, is not a folder, is not the user's or can be
//!   written by another user, or when it is not in the home at all: the
//!   three caches are off then, and it says why on its standard error, which
//!   nova-launch-shell sends to the journal.
//! - Qt's own caches of the graphics card's programs are off: Qt keeps them
//!   only in its cache folder, ~/.cache/quickshell, and Mesa's cache, moved,
//!   holds the same compiled shaders.
//!
//! Qt reads QML_DISK_CACHE_PATH, QML_DISK_CACHE and QT_DISABLE_SHADER_DISK_CACHE
//! (which covers both of Qt's caches of programs; QSG_RHI_DISABLE_DISK_CACHE
//! is the pipelines' alone) through getenv(), and Mesa its
//! MESA_SHADER_CACHE_DIR through secure_getenv(), which this library answers
//! as it does getenv(). Set in the environment they would reach every app
//! the shell starts, so these are answered here, and only here. Unlike the
//! buffers', the caches' answers come before the environment's, and a path
//! the library has none for is none: the session points every program's
//! Mesa and NVIDIA shaders at a folder of its own
//! (~/.local/state/nova/shader-cache, data/session/uwsm/10-nova), which
//! every app of the session writes to, and the shell keeps to the one only
//! it writes to. A cache's variable in the environment changes nothing for
//! the shell, and its apps get the environment's.
//!
//! A Quickshell started without the library keeps no cache at all: by hand,
//! or again by its crash handler, which is on in it. `shell.qml`'s
//! DefaultEnv pragmas turn each cache off, and
//! Quickshell sets such a variable only where getenv() gives none, which
//! this library always gives: a switch on, or off where the folder was
//! refused. Quickshell sets them after it took the environment its apps get,
//! so they stay the shell's.
//!
//! The QML cache is moved rather than turned off because it is worth keeping.
//! Measured on 2026-12-05: Nova's shell from the source tree, started sealed
//! under a headless sway drawing with the CPU (llvmpipe), with this library,
//! until it had used under 3% of a CPU for a second; medians of nine runs of
//! each, turn and turn about, on the P1 among other agents' builds:
//!
//!     QML cache off                          1026 ms, 1200 ms of CPU
//!     cold: compiled, and 116 files written  1947 ms, 1300 ms of CPU
//!     warm: read from shell-cache             861 ms, 1010 ms of CPU
//!
//! Off, every start would take about 165 ms and 190 ms of CPU more; a cold
//! start comes once after each update (written at the idle I/O priority the
//! harness ran at, which drew it out). Qt's own caches of programs, on beside
//! Mesa's warm one, made no difference the runs could tell from their noise.
//! The harness is not in the tree.
//!
//! What older releases left in ~/.cache/quickshell is neither read nor
//! removed: removing files in a folder every app can write to is itself
//! what an app could turn against the user, with a link in a file's place.

use std::ffi::{c_char, c_ulong, CStr, CString, OsStr, OsString};
use std::io::ErrorKind;
use std::os::unix::ffi::{OsStrExt, OsStringExt};
use std::os::unix::fs::{DirBuilderExt, MetadataExt, PermissionsExt};
use std::path::{Component, Path, PathBuf};
use std::sync::OnceLock;

/// A C string, as jemalloc reads it.
#[repr(transparent)]
pub struct Conf(*const c_char);

// SAFETY: it points at a string in the library's own read-only data, which
// nothing writes.
unsafe impl Sync for Conf {}

/// jemalloc's options for the program, in MALLOC_CONF's syntax.
#[allow(non_upper_case_globals)]
#[no_mangle]
pub static malloc_conf: Conf = Conf(c"narenas:2,thp:never".as_ptr());

/// The library's file name, as it is built and installed.
const OWN: &str = "libnova_shell_alloc.so";

// Runs as the library loads, before Quickshell's main() and before any
// thread, so nothing else is reading the environment as it changes. Not in
// the unit tests, whose program would make the folder in the home of
// whoever runs them.
#[cfg(not(test))]
#[used]
#[link_section = ".init_array"]
static ON_LOAD: extern "C" fn() = on_load;

#[cfg(not(test))]
extern "C" fn on_load() {
    leave_preload();
    // SAFETY: neither can fail, and both only read the process's ids.
    let (uid, gid) = unsafe { (geteuid(), getegid()) };
    let home = std::env::var_os("HOME");
    let state = std::env::var_os("XDG_STATE_HOME");
    let folder = cache_folder(home.as_deref(), state.as_deref(), uid, gid)
        .map_err(|why| eprintln!("nova-shell: the shell keeps no cache: {why}"))
        .ok();
    // Set once, here; getenv() reads it, and before this it has nothing.
    let _ = CACHES.set(cache_answers(folder.as_deref()));
}

// Run by on_load() alone, which the unit tests leave out.
#[cfg_attr(test, allow(dead_code))]
fn leave_preload() {
    let Some(list) = std::env::var_os("LD_PRELOAD") else {
        return;
    };
    match without_own(&list) {
        None => {}
        Some(rest) if rest.is_empty() => std::env::remove_var("LD_PRELOAD"),
        Some(rest) => std::env::set_var("LD_PRELOAD", rest),
    }
}

/// What the shell's getenv() answers where the environment does not have
/// them, always: Qt's buffers, and Quickshell's crash handler, off.
const SETTINGS: [(&CStr, &CStr); 3] = [
    (c"QSG_NO_DEPTH_BUFFER", c"1"),
    (c"QSG_NO_STENCIL_BUFFER", c"1"),
    (c"QS_DISABLE_CRASH_HANDLER", c"1"),
];

/// The caches' answers: a name, and its value or none.
type Answers = Vec<(&'static CStr, Option<CString>)>;

/// What getenv() answers for the caches, as on_load() found their folder.
static CACHES: OnceLock<Answers> = OnceLock::new();

/// The names getenv() answers for the caches, whatever the environment has,
/// with the folder for them (`<folder>`) or without one: a cache's switch,
/// on or off, and its path, or none without the folder. Each switch off is
/// what shell.qml's DefaultEnv pragmas set for a shell without this library.
/// Qt's caches of the graphics card's programs, which it keeps only in its
/// cache folder, are off either way.
///
/// QML_DISK_CACHE lists what Qt may load: `aot`, the QML compiled ahead of
/// time into Qt's and Quickshell's own modules, and `qmlc`, the cache's
/// files, read and written (unset is both). Mesa takes its folder as the
/// one to make its own in (mesa_shader_cache_db, as it names it), and so
/// does NVIDIA (GLCache).
fn cache_answers(folder: Option<&Path>) -> Answers {
    let path = |path: &Path| CString::new(path.as_os_str().as_bytes()).ok();
    let off = || Some(CString::from(c"1"));
    let answers: [(&'static CStr, Option<CString>); 6] = match folder {
        Some(folder) => [
            (c"QML_DISK_CACHE", Some(c"aot,qmlc".into())),
            (c"QML_DISK_CACHE_PATH", path(&folder.join("qmlcache"))),
            (c"MESA_SHADER_CACHE_DISABLE", Some(c"false".into())),
            (c"MESA_SHADER_CACHE_DIR", path(folder)),
            (c"__GL_SHADER_DISK_CACHE", Some(c"1".into())),
            (c"__GL_SHADER_DISK_CACHE_PATH", path(folder)),
        ],
        None => [
            (c"QML_DISK_CACHE", Some(c"aot".into())),
            (c"QML_DISK_CACHE_PATH", None),
            (c"MESA_SHADER_CACHE_DISABLE", Some(c"true".into())),
            (c"MESA_SHADER_CACHE_DIR", None),
            (c"__GL_SHADER_DISK_CACHE", Some(c"0".into())),
            (c"__GL_SHADER_DISK_CACHE_PATH", None),
        ],
    };
    let mut answers = Vec::from(answers);
    answers.push((c"QT_DISABLE_SHADER_DISK_CACHE", off()));
    answers.push((c"QSG_RHI_DISABLE_DISK_CACHE", off()));
    answers
}

/// The folder the shell keeps its caches in: `<state>/nova/shell-cache`,
/// <state> being <xdg_state> ($XDG_STATE_HOME) when it is a whole path,
/// as the XDG spec has it, and `<home>/.local/state` otherwise. Each folder
/// on the way from <home> down is made where it is missing, the last one
/// 0700, and the last one made 0700 where others could read it. Refused,
/// with why, where one of them is a link, not a folder or not <uid>'s, where
/// others can write to one (its group too, unless that is <gid>, the user's
/// own), or where the folder is not in <home>. <home> itself is not asked:
/// a home that is a link is the system's.
fn cache_folder(
    home: Option<&OsStr>,
    xdg_state: Option<&OsStr>,
    uid: u32,
    gid: u32,
) -> Result<PathBuf, String> {
    let home = Path::new(
        home.filter(|home| !home.is_empty())
            .ok_or("HOME is not set")?,
    );
    if !home.is_absolute() {
        return Err(format!("HOME is not a whole path: {}", home.display()));
    }
    let state = match xdg_state.map(Path::new) {
        Some(state) if state.is_absolute() => state.to_path_buf(),
        _ => home.join(".local/state"),
    };
    let folder = state.join("nova/shell-cache");
    let inside = folder
        .strip_prefix(home)
        .map_err(|_| format!("{} is not in the home", folder.display()))?;
    let parts: Vec<Component> = inside.components().collect();
    let mut at = home.to_path_buf();
    for (index, part) in parts.iter().enumerate() {
        let Component::Normal(name) = part else {
            return Err(format!("{} goes up or around", folder.display()));
        };
        at.push(name);
        let last = index + 1 == parts.len();
        match std::fs::symlink_metadata(&at) {
            Err(error) if error.kind() == ErrorKind::NotFound => {
                let made = std::fs::DirBuilder::new()
                    .mode(if last { 0o700 } else { 0o755 })
                    .create(&at);
                match made {
                    Err(error) if error.kind() != ErrorKind::AlreadyExists => {
                        return Err(format!("{} cannot be made: {error}", at.display()));
                    }
                    _ => {}
                }
            }
            Err(error) => return Err(format!("{}: {error}", at.display())),
            Ok(_) => {}
        }
        // Asked again: what was made, or was made meanwhile, is what counts.
        let found =
            std::fs::symlink_metadata(&at).map_err(|error| format!("{}: {error}", at.display()))?;
        if found.file_type().is_symlink() {
            return Err(format!("{} is a link", at.display()));
        }
        if !found.is_dir() {
            return Err(format!("{} is not a folder", at.display()));
        }
        if found.uid() != uid {
            return Err(format!("{} is not the user's", at.display()));
        }
        let group_writes = found.mode() & 0o020 != 0 && found.gid() != gid;
        if found.mode() & 0o002 != 0 || group_writes {
            return Err(format!("{} can be written by others", at.display()));
        }
        if last && found.mode() & 0o077 != 0 {
            std::fs::set_permissions(&at, std::fs::Permissions::from_mode(0o700))
                .map_err(|error| format!("{} cannot be made private: {error}", at.display()))?;
        }
    }
    Ok(folder)
}

extern "C" {
    #[cfg_attr(test, allow(dead_code))]
    fn geteuid() -> u32;
    #[cfg_attr(test, allow(dead_code))]
    fn getegid() -> u32;
    fn getauxval(kind: c_ulong) -> c_ulong;
}

/// getauxval()'s AT_SECURE: nonzero in a program run with more rights than
/// its user's (setuid, setgid, file capabilities).
const AT_SECURE: c_ulong = 23;

extern "C" {
    // glibc's setenv()/unsetenv() (including leave_preload) can reassign
    // `environ`, so it must be `static mut` and read through a raw pointer.
    static mut environ: *const *const c_char;
}

/// The value of <name> in <env> ("NAME=value" entries), or None.
fn lookup<'a>(env: impl IntoIterator<Item = &'a CStr>, name: &[u8]) -> Option<&'a CStr> {
    env.into_iter().find_map(|entry| {
        let bytes = entry.to_bytes();
        (bytes.len() > name.len() && bytes.starts_with(name) && bytes[name.len()] == b'=')
            // SAFETY: what is after the '=' is the rest of a C string.
            .then(|| unsafe { CStr::from_ptr(entry.as_ptr().add(name.len() + 1)) })
    })
}

/// The shell's value of <name>: the caches' answer (<caches>, CACHES) where
/// <name> is a cache's, whatever <env> has; else <env>'s; else SETTINGS'.
fn answer<'a>(
    env: impl IntoIterator<Item = &'a CStr>,
    name: &[u8],
    caches: &'a [(&'static CStr, Option<CString>)],
) -> Option<&'a CStr> {
    match caches.iter().find(|(key, _)| key.to_bytes() == name) {
        Some((_, value)) => value.as_deref(),
        None => lookup(env, name).or_else(|| {
            SETTINGS
                .iter()
                .find(|(key, _)| key.to_bytes() == name)
                .map(|(_, value)| *value)
        }),
    }
}

/// libc's getenv(), with answer()'s values for the caches' names and
/// SETTINGS'. It reads `environ` itself, as libc's does, and allocates
/// nothing: the first calls come before main(), jemalloc's among them, and
/// before on_load() has found the caches' folder, when only SETTINGS are
/// answered.
///
/// # Safety
///
/// As libc's: <name> is a C string, and nothing changes the environment
/// meanwhile. The string returned is not to be written to.
#[no_mangle]
pub unsafe extern "C" fn getenv(name: *const c_char) -> *mut c_char {
    if name.is_null() {
        return std::ptr::null_mut();
    }
    // SAFETY: the caller's C string; environ is libc's, a list of C strings
    // ended by a null, or null itself. Read through a raw pointer rather
    // than taking a reference to a static mut.
    let name = unsafe { CStr::from_ptr(name) }.to_bytes();
    let mut entries = unsafe { std::ptr::addr_of!(environ).read() };
    let env = std::iter::from_fn(|| {
        // SAFETY: as above; the walk stops at the null.
        let entry = unsafe { entries.as_ref().map(|first| *first) }?;
        if entry.is_null() {
            return None;
        }
        entries = unsafe { entries.add(1) };
        Some(unsafe { CStr::from_ptr(entry) })
    });
    let caches = CACHES.get().map_or(&[][..], |caches| caches.as_slice());
    match answer(env, name, caches) {
        Some(value) => value.as_ptr() as *mut c_char,
        None => std::ptr::null_mut(),
    }
}

/// libc's secure_getenv(), which Mesa reads its folder with: nothing in a
/// program run with more rights than its user's, as glibc's, and getenv()'s
/// answer otherwise. jemalloc reads MALLOC_CONF with it too.
///
/// # Safety
///
/// As getenv().
#[no_mangle]
pub unsafe extern "C" fn secure_getenv(name: *const c_char) -> *mut c_char {
    // SAFETY: getauxval() reads the process's own auxiliary vector.
    if unsafe { getauxval(AT_SECURE) } != 0 {
        return std::ptr::null_mut();
    }
    // SAFETY: the caller's promise, passed on.
    unsafe { getenv(name) }
}

/// LD_PRELOAD without this library, or None when it is not in it. ld.so
/// splits the list at spaces and colons; what is left is joined by colons.
fn without_own(list: &OsStr) -> Option<OsString> {
    let entries = list
        .as_bytes()
        .split(|b| *b == b' ' || *b == b':')
        .filter(|entry| !entry.is_empty());
    let (own, rest): (Vec<&[u8]>, Vec<&[u8]>) = entries.partition(|entry| {
        Path::new(OsStr::from_bytes(entry)).file_name() == Some(OsStr::new(OWN))
    });
    if own.is_empty() {
        return None;
    }
    Some(OsString::from_vec(rest.join(&b':')))
}

#[cfg(test)]
mod tests {
    use super::*;

    fn strip(list: &str) -> Option<String> {
        without_own(OsStr::new(list)).map(|rest| rest.into_string().unwrap())
    }

    #[test]
    fn alone_it_leaves_nothing() {
        assert_eq!(
            strip("/usr/lib/nova/libnova_shell_alloc.so").as_deref(),
            Some("")
        );
    }

    #[test]
    fn another_library_stays_for_the_apps() {
        assert_eq!(
            strip("/usr/lib/nova/libnova_shell_alloc.so:/opt/other.so").as_deref(),
            Some("/opt/other.so")
        );
        assert_eq!(
            strip("/opt/a.so /usr/lib/nova/libnova_shell_alloc.so  /opt/b.so").as_deref(),
            Some("/opt/a.so:/opt/b.so")
        );
    }

    #[test]
    fn a_list_without_it_is_left_as_it_was() {
        assert_eq!(strip("/opt/a.so /opt/b.so"), None);
        assert_eq!(strip("/opt/libnova_shell_alloc.so.old"), None);
        assert_eq!(strip(""), None);
    }

    fn env(entries: &[&'static CStr]) -> Vec<&'static CStr> {
        entries.to_vec()
    }

    fn value(found: Option<&CStr>) -> Option<&str> {
        found.map(|v| v.to_str().unwrap())
    }

    #[test]
    fn a_name_is_found_whole_and_not_by_its_start() {
        let e = env(&[c"QSG_NO_DEPTH_BUFFER_X=7", c"PATH=/usr/bin", c"EMPTY="]);
        assert_eq!(value(lookup(e.iter().copied(), b"PATH")), Some("/usr/bin"));
        assert_eq!(value(lookup(e.iter().copied(), b"EMPTY")), Some(""));
        assert_eq!(
            value(lookup(e.iter().copied(), b"QSG_NO_DEPTH_BUFFER")),
            None
        );
        assert_eq!(value(lookup(e.iter().copied(), b"PAT")), None);
    }

    #[test]
    fn qt_is_told_no_depth_and_no_stencil_buffer_unless_the_environment_says() {
        assert_eq!(value(answer([], b"QSG_NO_DEPTH_BUFFER", &[])), Some("1"));
        assert_eq!(value(answer([], b"QSG_NO_STENCIL_BUFFER", &[])), Some("1"));
        assert_eq!(value(answer([], b"QSG_INFO", &[])), None);
        // Either in the environment, even empty, is the environment's.
        let e = env(&[c"QSG_NO_STENCIL_BUFFER="]);
        assert_eq!(value(answer(e, b"QSG_NO_STENCIL_BUFFER", &[])), Some(""));
        // Through the getenv() itself: the test's environment has neither
        // name unless someone set it, and has PATH.
        let read = |name: &CStr| {
            // SAFETY: a C string; the tests change no environment.
            let found = unsafe { getenv(name.as_ptr()) };
            (!found.is_null()).then(|| {
                unsafe { CStr::from_ptr(found) }
                    .to_str()
                    .unwrap()
                    .to_owned()
            })
        };
        if std::env::var_os("QSG_NO_STENCIL_BUFFER").is_none() {
            assert_eq!(read(c"QSG_NO_STENCIL_BUFFER").as_deref(), Some("1"));
        }
        assert_eq!(read(c"PATH"), std::env::var("PATH").ok());
        assert_eq!(read(c"NOVA_SURELY_UNSET_NAME"), None);
    }

    #[test]
    fn quickshells_crash_handler_is_off_unless_the_environment_names_it() {
        assert_eq!(
            value(answer([], b"QS_DISABLE_CRASH_HANDLER", &[])),
            Some("1")
        );
        let e = env(&[c"QS_DISABLE_CRASH_HANDLER=yes"]);
        assert_eq!(
            value(answer(e, b"QS_DISABLE_CRASH_HANDLER", &[])),
            Some("yes")
        );
    }

    #[test]
    fn the_setting_is_what_jemalloc_is_given() {
        // SAFETY: the pointer is the literal's, which lives for the program.
        let conf = unsafe { std::ffi::CStr::from_ptr(malloc_conf.0) };
        assert_eq!(conf.to_str().unwrap(), "narenas:2,thp:never");
    }

    /// What getenv() answers for each of <names>, given the caches' answers,
    /// with nothing in the environment.
    fn answers<'a>(
        names: &[&str],
        caches: &'a [(&'static CStr, Option<CString>)],
    ) -> Vec<(String, Option<&'a str>)> {
        names
            .iter()
            .map(|name| (name.to_string(), value(answer([], name.as_bytes(), caches))))
            .collect()
    }

    /// Whether <name> is one the caches' answers have, a value or none.
    fn answered(name: &str, caches: &[(&'static CStr, Option<CString>)]) -> bool {
        caches
            .iter()
            .any(|(key, _)| key.to_bytes() == name.as_bytes())
    }

    fn pairs(expected: &[(&str, Option<&'static str>)]) -> Vec<(String, Option<&'static str>)> {
        expected
            .iter()
            .map(|(name, value)| (name.to_string(), *value))
            .collect()
    }

    /// Every name the library answers for a cache, and nothing else of the
    /// caches': a name dropped, renamed or added fails here.
    const CACHE_NAMES: [&str; 8] = [
        "QML_DISK_CACHE",
        "QML_DISK_CACHE_PATH",
        "QT_DISABLE_SHADER_DISK_CACHE",
        "QSG_RHI_DISABLE_DISK_CACHE",
        "MESA_SHADER_CACHE_DISABLE",
        "MESA_SHADER_CACHE_DIR",
        "__GL_SHADER_DISK_CACHE",
        "__GL_SHADER_DISK_CACHE_PATH",
    ];

    #[test]
    fn with_its_folder_the_shell_keeps_its_qml_and_shaders_there_and_no_programs_of_qt() {
        let caches = cache_answers(Some(Path::new("/home/u/.local/state/nova/shell-cache")));
        assert_eq!(
            answers(&CACHE_NAMES, &caches),
            pairs(&[
                ("QML_DISK_CACHE", Some("aot,qmlc")),
                (
                    "QML_DISK_CACHE_PATH",
                    Some("/home/u/.local/state/nova/shell-cache/qmlcache")
                ),
                ("QT_DISABLE_SHADER_DISK_CACHE", Some("1")),
                ("QSG_RHI_DISABLE_DISK_CACHE", Some("1")),
                ("MESA_SHADER_CACHE_DISABLE", Some("false")),
                (
                    "MESA_SHADER_CACHE_DIR",
                    Some("/home/u/.local/state/nova/shell-cache")
                ),
                ("__GL_SHADER_DISK_CACHE", Some("1")),
                (
                    "__GL_SHADER_DISK_CACHE_PATH",
                    Some("/home/u/.local/state/nova/shell-cache")
                ),
            ])
        );
        assert_eq!(caches.len(), CACHE_NAMES.len());
    }

    #[test]
    fn without_its_folder_every_cache_is_off_and_none_has_a_place() {
        let caches = cache_answers(None);
        assert_eq!(
            answers(&CACHE_NAMES, &caches),
            pairs(&[
                ("QML_DISK_CACHE", Some("aot")),
                ("QML_DISK_CACHE_PATH", None),
                ("QT_DISABLE_SHADER_DISK_CACHE", Some("1")),
                ("QSG_RHI_DISABLE_DISK_CACHE", Some("1")),
                ("MESA_SHADER_CACHE_DISABLE", Some("true")),
                ("MESA_SHADER_CACHE_DIR", None),
                ("__GL_SHADER_DISK_CACHE", Some("0")),
                ("__GL_SHADER_DISK_CACHE_PATH", None),
            ])
        );
        assert!(CACHE_NAMES.iter().all(|name| answered(name, &caches)));
    }

    #[test]
    fn a_caches_setting_in_the_environment_changes_nothing_for_the_shell() {
        // The session's folder for every program's shaders, a path into
        // ~/.cache and Qt's caches of programs on: the shell's answers hold.
        let e = env(&[
            c"MESA_SHADER_CACHE_DIR=/home/u/.local/state/nova/shader-cache",
            c"__GL_SHADER_DISK_CACHE_PATH=/home/u/.local/state/nova/shader-cache",
            c"QML_DISK_CACHE_PATH=/home/u/.cache/quickshell/qmlcache",
            c"QT_DISABLE_SHADER_DISK_CACHE=0",
            c"PATH=/usr/bin",
        ]);
        let caches = cache_answers(Some(Path::new("/home/u/.local/state/nova/shell-cache")));
        let read = |name: &str| value(answer(e.iter().copied(), name.as_bytes(), &caches));
        assert_eq!(
            read("MESA_SHADER_CACHE_DIR"),
            Some("/home/u/.local/state/nova/shell-cache")
        );
        assert_eq!(
            read("__GL_SHADER_DISK_CACHE_PATH"),
            Some("/home/u/.local/state/nova/shell-cache")
        );
        assert_eq!(
            read("QML_DISK_CACHE_PATH"),
            Some("/home/u/.local/state/nova/shell-cache/qmlcache")
        );
        assert_eq!(read("QT_DISABLE_SHADER_DISK_CACHE"), Some("1"));
        assert_eq!(read("PATH"), Some("/usr/bin"));
        // Without its folder, a path is none, not the environment's.
        let off = cache_answers(None);
        let read = |name: &str| value(answer(e.iter().copied(), name.as_bytes(), &off));
        assert_eq!(read("MESA_SHADER_CACHE_DIR"), None);
        assert_eq!(read("QML_DISK_CACHE_PATH"), None);
        assert_eq!(read("MESA_SHADER_CACHE_DISABLE"), Some("true"));
    }

    /// shell.qml's DefaultEnv pragmas, as Quickshell reads them: the lines
    /// before the first import, a name and a value each.
    fn default_env_pragmas() -> Vec<(String, String)> {
        include_str!("../../shell.qml")
            .lines()
            .map(str::trim)
            .take_while(|line| !line.starts_with("import"))
            .filter_map(|line| line.strip_prefix("//@ pragma DefaultEnv "))
            .map(|pragma| {
                let (name, value) = pragma.split_once('=').expect("NAME = VALUE");
                (name.trim().to_owned(), value.trim().to_owned())
            })
            .collect()
    }

    #[test]
    fn a_shell_without_the_library_has_each_cache_off_and_one_with_it_never_takes_the_pragma() {
        let mut pragmas = default_env_pragmas();
        pragmas.sort();
        // Each switch, as the library turns it off where it has no folder.
        let off = cache_answers(None);
        let mut switches: Vec<(String, String)> = CACHE_NAMES
            .iter()
            .filter_map(|name| {
                let found = answer([], name.as_bytes(), &off)?;
                Some((name.to_string(), found.to_str().ok()?.to_owned()))
            })
            .collect();
        switches.sort();
        assert_eq!(pragmas, switches);
        // Quickshell sets a DefaultEnv only where getenv() has nothing, and
        // the library has an answer for each, its folder found or not.
        let on = cache_answers(Some(Path::new("/h/.local/state/nova/shell-cache")));
        for (name, _) in &pragmas {
            assert!(answer([], name.as_bytes(), &on).is_some(), "{name}");
            assert!(answer([], name.as_bytes(), &off).is_some(), "{name}");
        }
    }

    /// A folder of the test's own, for a home, gone at the end.
    struct Scratch(PathBuf);

    impl Scratch {
        fn new(name: &str) -> Scratch {
            let path = std::env::temp_dir()
                .join(format!("nova-shell-alloc-{}-{name}", std::process::id()));
            let _ = std::fs::remove_dir_all(&path);
            std::fs::DirBuilder::new()
                .mode(0o700) // lint-patterns: runnable a folder, no file to run
                .recursive(true)
                .create(path.join("home"))
                .unwrap();
            Scratch(path)
        }

        fn home(&self) -> PathBuf {
            self.0.join("home")
        }

        /// The test's own user and group, the home's.
        fn ids(&self) -> (u32, u32) {
            let home = std::fs::metadata(self.home()).unwrap();
            (home.uid(), home.gid())
        }

        fn folder(&self, xdg_state: Option<&Path>) -> Result<PathBuf, String> {
            let (uid, gid) = self.ids();
            let home = self.home();
            cache_folder(
                Some(home.as_os_str()),
                xdg_state.map(Path::as_os_str),
                uid,
                gid,
            )
        }
    }

    impl Drop for Scratch {
        fn drop(&mut self) {
            let _ = std::fs::remove_dir_all(&self.0);
        }
    }

    /// Gives <path>, a folder, <mode>.
    fn set_mode(path: &Path, mode: u32) {
        // lint-patterns: runnable a folder's mode, no file to run
        std::fs::set_permissions(path, std::fs::Permissions::from_mode(mode)).unwrap();
    }

    fn mode(path: &Path) -> u32 {
        std::fs::symlink_metadata(path).unwrap().mode() & 0o7777
    }

    #[test]
    fn the_folder_is_made_in_the_users_state_and_kept_to_the_user() {
        let scratch = Scratch::new("made");
        let home = scratch.home();
        let folder = scratch.folder(None).unwrap();
        assert_eq!(folder, home.join(".local/state/nova/shell-cache"));
        assert_eq!(mode(&folder), 0o700);
        // A folder of Nova's already there, readable by others, is made the
        // user's alone; the folders on the way are left as they are.
        set_mode(&folder, 0o755);
        assert_eq!(scratch.folder(None).unwrap(), folder);
        assert_eq!(mode(&folder), 0o700);
        assert_eq!(mode(&home.join(".local/state/nova")) & 0o022, 0);
    }

    #[test]
    fn xdg_state_home_counts_when_it_is_a_whole_path_in_the_home() {
        let scratch = Scratch::new("xdg");
        let home = scratch.home();
        let state = home.join("state");
        assert_eq!(
            scratch.folder(Some(&state)).unwrap(),
            state.join("nova/shell-cache")
        );
        // A path that is not whole is not one, as the XDG spec has it.
        assert_eq!(
            scratch.folder(Some(Path::new("state"))).unwrap(),
            home.join(".local/state/nova/shell-cache")
        );
        // Out of the home, or up out of it, is refused.
        let out = scratch.0.join("elsewhere");
        let refused = scratch.folder(Some(&out)).unwrap_err();
        assert!(refused.contains("is not in the home"), "{refused}");
        assert!(!out.exists());
        let refused = scratch
            .folder(Some(&home.join("../elsewhere")))
            .unwrap_err();
        assert!(refused.contains("goes up or around"), "{refused}");
        assert!(!out.exists());
    }

    #[test]
    fn a_link_on_the_way_is_refused_and_nothing_is_made_where_it_leads() {
        let scratch = Scratch::new("link");
        let home = scratch.home();
        let elsewhere = scratch.0.join("an-apps-folder");
        std::fs::create_dir(&elsewhere).unwrap();
        std::fs::create_dir_all(home.join(".local/state")).unwrap();
        std::os::unix::fs::symlink(&elsewhere, home.join(".local/state/nova")).unwrap();
        let refused = scratch.folder(None).unwrap_err();
        assert!(
            refused.ends_with("/.local/state/nova is a link"),
            "{refused}"
        );
        assert_eq!(std::fs::read_dir(&elsewhere).unwrap().count(), 0);
        // The folder itself, a link.
        std::fs::remove_file(home.join(".local/state/nova")).unwrap();
        std::fs::create_dir(home.join(".local/state/nova")).unwrap();
        std::os::unix::fs::symlink(&elsewhere, home.join(".local/state/nova/shell-cache")).unwrap();
        let refused = scratch.folder(None).unwrap_err();
        assert!(refused.ends_with("/shell-cache is a link"), "{refused}");
        assert_eq!(std::fs::read_dir(&elsewhere).unwrap().count(), 0);
    }

    #[test]
    fn a_file_another_users_folder_or_one_others_write_to_is_refused() {
        let scratch = Scratch::new("refused");
        let home = scratch.home();
        let (uid, gid) = scratch.ids();
        std::fs::create_dir_all(home.join(".local/state")).unwrap();
        std::fs::write(home.join(".local/state/nova"), "").unwrap();
        let refused = scratch.folder(None).unwrap_err();
        assert!(refused.ends_with("/nova is not a folder"), "{refused}");
        std::fs::remove_file(home.join(".local/state/nova")).unwrap();

        let refused = cache_folder(Some(home.as_os_str()), None, uid + 1, gid).unwrap_err();
        assert!(refused.ends_with("/.local is not the user's"), "{refused}");

        let state = home.join(".local/state");
        set_mode(&state, 0o757);
        let refused = scratch.folder(None).unwrap_err();
        assert!(
            refused.ends_with("/state can be written by others"),
            "{refused}"
        );
        // Its group may write to it where the group is the user's own, not
        // where it is another.
        set_mode(&state, 0o775);
        assert!(scratch.folder(None).is_ok());
        let refused = cache_folder(Some(home.as_os_str()), None, uid, gid + 1).unwrap_err();
        assert!(
            refused.ends_with("/state can be written by others"),
            "{refused}"
        );
    }

    #[test]
    fn without_a_whole_home_there_is_no_folder() {
        assert_eq!(
            cache_folder(None, None, 0, 0).unwrap_err(),
            "HOME is not set"
        );
        assert_eq!(
            cache_folder(Some(OsStr::new("")), None, 0, 0).unwrap_err(),
            "HOME is not set"
        );
        assert!(cache_folder(Some(OsStr::new("home")), None, 0, 0)
            .unwrap_err()
            .starts_with("HOME is not a whole path"));
    }

    #[test]
    fn secure_getenv_answers_as_getenv_in_an_ordinary_program() {
        // SAFETY: C strings; the tests change no environment.
        let path = unsafe { secure_getenv(c"PATH".as_ptr()) };
        assert_eq!(path, unsafe { getenv(c"PATH".as_ptr()) });
        if std::env::var_os("QSG_NO_DEPTH_BUFFER").is_none() {
            let found = unsafe { secure_getenv(c"QSG_NO_DEPTH_BUFFER".as_ptr()) };
            assert_eq!(
                value((!found.is_null()).then(|| unsafe { CStr::from_ptr(found) })),
                Some("1")
            );
        }
    }

    #[test]
    fn environ_is_mutable_as_libc_changes_it() {
        // Fails to compile if `environ` is declared immutable (UB when glibc's
        // setenv/unsetenv, including leave_preload, updates it).
        let slot: *mut *const *const c_char = std::ptr::addr_of_mut!(environ);
        assert!(!slot.is_null());
    }
}
