//! "Set as Background" in Files, the image viewer and any other app: the
//! desktop portal's Wallpaper, on Nova's portal object (filechooser.rs).
//!
//! SetWallpaperURI answers 0 when the picture is the background, 1 when the
//! user said no, 2 otherwise. One request at a time.
//!
//! An app, sandboxed or not, may name any file the user can read, and
//! xdg-desktop-portal hands the name on unchecked. So every request is asked
//! about on the shell's card, which says where the file really is, and nothing
//! is set without a yes. The file is opened first, once, with no link
//! followed, and must be a picture nova-theme would copy, or no card asks
//! about it, so that an app learns nothing of what else is there. That open
//! file, and no other, is copied into ~/Pictures/Wallpapers and set from
//! there: what an app hands over may be a download or a sandbox's own, gone
//! later.
//!
//! Nova's lock screen shows the desktop's background, and has no picture of
//! its own: `set-on` "lockscreen" alone is refused.

use std::ffi::{c_int, c_long, CString, OsString};
use std::fs::{self, File, OpenOptions};
use std::io::ErrorKind;
use std::os::fd::{AsRawFd, FromRawFd};
use std::os::unix::ffi::{OsStrExt, OsStringExt};
use std::os::unix::fs::{FileExt, OpenOptionsExt};
use std::path::{Path, PathBuf};
use std::sync::Mutex;
use std::time::Duration;

use nova_sd::Value;

use crate::common::Context;
use crate::kind;
use crate::prompt::{Ask, Dialog, Ender, Glyph};

pub const INTERFACE: &str = "org.freedesktop.impl.portal.Wallpaper";

pub const SET: u32 = 0;
pub const CANCELLED: u32 = 1;
pub const ENDED: u32 = 2;

/// What an app asked for.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Request {
    pub path: PathBuf,
    pub app_id: String,
}

/// The call's arguments, read: none for a picture that is not a local file,
/// or that is for the lock screen alone.
pub fn read(args: &[Value]) -> Option<Request> {
    let text = |value: Option<&Value>| value.and_then(Value::as_str).unwrap_or("").to_owned();
    let set_on = args.get(4).and_then(|options| options.get("set-on"));
    if text(set_on) == "lockscreen" {
        return None;
    }
    Some(Request {
        path: path_of(&text(args.get(3)))?,
        app_id: text(args.get(1)),
    })
}

/// A file:// URI's path, its %XX undone into the bytes they are (a name
/// need not be UTF-8); none for any other URI, and for a path with a "." or
/// ".." in it, which says one place and is another.
pub fn path_of(uri: &str) -> Option<PathBuf> {
    let rest = uri.strip_prefix("file://")?;
    let rest = rest.strip_prefix("localhost").unwrap_or(rest);
    if !rest.starts_with('/') {
        return None;
    }
    let path = crate::filechooser::unpercent_bytes(rest);
    let roundabout = path
        .split(|&b| b == b'/')
        .any(|step| step == b"." || step == b"..");
    (!path.contains(&0) && !roundabout).then(|| PathBuf::from(OsString::from_vec(path)))
}

/// How long nova-theme may take to copy and set a picture: the adaptive
/// theme is set again with its colours, a few seconds.
const PATIENCE: Duration = Duration::from_secs(60);

/// How long the card waits for a yes: one left open sets nothing, and lets
/// the requests after it be asked.
pub const WAIT: Duration = Duration::from_secs(120);

/// A request's Close, heard on the bus's thread while its answer runs on a
/// thread of its own: the card it may be on, and whether it was closed.
#[derive(Default)]
pub struct Stop {
    state: Mutex<(bool, Option<Ender>)>,
}

impl Stop {
    /// The request was closed: its card goes, and nothing more is done.
    pub fn stop(&self) {
        let mut state = self.state.lock().unwrap();
        state.0 = true;
        if let Some(card) = state.1.take() {
            card.end();
        }
    }

    /// Whether it was closed; the card it is on from now, or none. A closed
    /// one holds no card, whose connection would keep it on the screen.
    fn stopped(&self, card: Option<Ender>) -> bool {
        let mut state = self.state.lock().unwrap();
        state.1 = if state.0 { None } else { card };
        state.0
    }
}

/// The app's picture, open, and where the file opened really is.
struct Opened {
    file: File,
    real: PathBuf,
}

const O_NOCTTY: c_int = 0o400;
const O_NONBLOCK: c_int = 0o4000;
const O_CLOEXEC: c_int = 0o2000000;
const O_PATH: c_int = 0o10000000;
const AT_FDCWD: c_int = -100;
const RESOLVE_NO_SYMLINKS: u64 = 0x04;
/// openat2's number, the same on every architecture since Linux 5.6.
const SYS_OPENAT2: c_long = 437;

#[repr(C)]
struct OpenHow {
    flags: u64,
    mode: u64,
    resolve: u64,
}

extern "C" {
    fn syscall(number: c_long, ...) -> c_long;
}

/// <path>, opened with no link followed anywhere in it, when it is a picture
/// nova-theme would copy: first only as a place (O_PATH), so that opening a
/// device or a pipe does nothing, then, a regular file named as a picture,
/// for reading, by that place, and its first bytes read.
fn open(path: &Path) -> Option<Opened> {
    let name = CString::new(path.as_os_str().as_bytes()).ok()?;
    let how = OpenHow {
        flags: (O_PATH | O_CLOEXEC) as u64,
        mode: 0,
        resolve: RESOLVE_NO_SYMLINKS,
    };
    // SAFETY: a valid name and open_how, of the size given.
    let fd = unsafe {
        syscall(
            SYS_OPENAT2,
            AT_FDCWD as c_long,
            name.as_ptr(),
            &how as *const OpenHow,
            std::mem::size_of::<OpenHow>(),
        )
    };
    if fd < 0 {
        return None;
    }
    // SAFETY: a file descriptor just opened, owned by no one else.
    let place = unsafe { File::from_raw_fd(fd as c_int) };
    if !place.metadata().ok()?.is_file() {
        return None;
    }
    let at = format!("/proc/self/fd/{}", place.as_raw_fd());
    let real = fs::read_link(&at).ok().filter(|p| p.is_absolute())?;
    if !kind::named(&real) {
        return None;
    }
    let file = OpenOptions::new()
        .read(true)
        .custom_flags(O_NONBLOCK | O_NOCTTY)
        .open(&at)
        .ok()?;
    picture(&file).then_some(Opened { file, real })
}

/// Whether <file>, open, is a regular file of `MOST` bytes at most that
/// begins as a picture does. Its first bytes are read where they are, so
/// that nova-theme is given it at its start.
fn picture(file: &File) -> bool {
    let Ok(meta) = file.metadata() else {
        return false;
    };
    if !meta.is_file() || meta.len() > kind::MOST {
        return false;
    }
    let mut head = vec![0; kind::HEAD];
    let mut got = 0;
    while got < head.len() {
        match file.read_at(&mut head[got..], got as u64) {
            Ok(0) => break,
            Ok(n) => got += n,
            Err(e) if e.kind() == ErrorKind::Interrupted => {}
            Err(_) => return false,
        }
    }
    kind::kind(&head[..got]).is_some()
}

/// <text> as the card shows it: what would not show as itself (a control
/// character, a mark that turns text around) as �, and the middle of a long
/// one cut out, to <head> and <tail> characters.
fn shown(text: &str, head: usize, tail: usize) -> String {
    let shown = |c: char| kind::as_shown(c).unwrap_or('\u{FFFD}');
    let chars: Vec<char> = text.chars().map(shown).collect();
    if chars.len() <= head + tail + 1 {
        return chars.into_iter().collect();
    }
    let end = &chars[chars.len() - tail..];
    chars[..head].iter().chain(&['…']).chain(end).collect()
}

/// The card's question: the app, the folder the picture really is in (under
/// <home> said as ~) and its name, each cut to fit the card.
pub fn question(app: &str, real: &Path, home: Option<&Path>) -> Ask {
    let name = real.file_name().unwrap_or_default().to_string_lossy();
    let name = shown(&name, 40, 15);
    let dir = real.parent().unwrap_or(Path::new("/"));
    let dir = match home.and_then(|home| dir.strip_prefix(home).ok()) {
        Some(rest) => Path::new("~")
            .components()
            .chain(rest.components())
            .collect(),
        None => dir.to_path_buf(),
    };
    let folder = shown(&dir.to_string_lossy(), 100, 40);
    let who = match app {
        "" => "An app".to_owned(),
        app => format!("“{}”", shown(app, 40, 0)),
    };
    let mut ask = Ask::new(Glyph::Picture, "Set as Background");
    ask.text = format!("{who} asks to use a picture in {folder} as the background: “{name}”.");
    ask.accept = "Set Background".into();
    // A yes lets the app change the desktop: Cancel is chosen at first.
    ask.grants = true;
    ask
}

/// Answers a request, on a thread of its own: the card, then the picture
/// copied and set; <stop> is its Close.
pub fn answer(ctx: &Context, request: &Request, app: &str, stop: &Stop) -> u32 {
    let home = std::env::var_os("HOME").map(PathBuf::from);
    answer_within(ctx, request, app, stop, home.as_deref(), WAIT)
}

/// answer(), the card waiting <wait> for a yes.
fn answer_within(
    ctx: &Context,
    request: &Request,
    app: &str,
    stop: &Stop,
    home: Option<&Path>,
    wait: Duration,
) -> u32 {
    let Some(picture) = open(&request.path) else {
        return ENDED;
    };
    // No shell to ask on: no answer is no.
    let Ok(mut dialog) = Dialog::open(ctx, &question(app, &picture.real, home)) else {
        return CANCELLED;
    };
    if stop.stopped(dialog.ender().ok()) {
        return CANCELLED;
    }
    // None when it was cancelled, closed, or left: dropped, the card goes.
    let answer = dialog.answer_within(wait);
    if stop.stopped(None) || answer.is_none() {
        return CANCELLED;
    }
    dialog.done();
    let argv = [
        "nova-theme",
        "bg",
        "add",
        "--set",
        "--no-symlinks",
        "--stdin",
    ];
    match ctx.run_for(&argv, Some(picture.file), PATIENCE) {
        Some(0) => SET,
        _ => ENDED,
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::prompt::fake::Card;
    use crate::testing::{calls, context, stub, wait_until};
    use nova_sd::testing::{scratch, Scratch};
    use std::os::unix::fs::symlink;
    use std::thread;

    const JPEG: &[u8] = b"\xff\xd8\xff\xe0\0\x10JFIF\0";

    fn args(uri: &str, set_on: &str) -> Vec<Value> {
        vec![
            Value::path("/org/freedesktop/portal/desktop/request/1_1/w"),
            Value::str("org.example.Photos"),
            Value::str("wayland:abc"),
            Value::str(uri),
            Value::options(vec![("set-on", Value::str(set_on))]),
        ]
    }

    #[test]
    fn reads_the_uri_and_options_as_the_portal_sends_them() {
        let path = |uri: &str| read(&args(uri, "both")).map(|r| r.path);
        for (uri, file) in [
            (
                "file:///home/ann/Sea%20at%20dusk.jpg",
                "/home/ann/Sea at dusk.jpg",
            ),
            ("file://localhost/tmp/a.png", "/tmp/a.png"),
            ("file:///home/ann/..sea.jpg", "/home/ann/..sea.jpg"),
        ] {
            assert_eq!(path(uri).as_deref(), Some(Path::new(file)), "{uri}");
        }
        // A name that is not UTF-8 is the file of that name.
        let cafe = std::ffi::OsStr::from_bytes(b"/caf\xe9.jpg");
        assert_eq!(path("file:///caf%E9.jpg").unwrap(), cafe);
        // A path that goes round about says one folder and is in another.
        for uri in [
            "https://example.com/a.jpg",
            "file://server/share/a.jpg",
            "file:///tmp/a%00b.jpg",
            "file:///home/ann/Pictures/../Documents/passport.jpg",
            "file:///home/ann/Pictures/%2e%2e/Documents/passport.jpg",
            "file:///home/ann/./passport.jpg",
        ] {
            assert_eq!(path(uri), None, "{uri}");
        }
        let lock = args("file:///tmp/a.png", "lockscreen");
        assert_eq!(read(&lock), None);
    }

    /// An app's requests, in a home with files in it, and nova-theme, which
    /// logs what it was run with and the file it was given to read.
    struct Desk {
        ctx: Context,
        home: PathBuf,
        dir: Scratch,
    }

    impl Desk {
        fn new(exit: i32) -> Desk {
            let dir = scratch("wallpaper");
            let ctx = context(&dir);
            let log = dir.join("calls");
            let body = format!("readlink /proc/$$/fd/0 >>'{}'\nexit {exit}", log.display());
            stub(&dir, "nova-theme", &body);
            let home = dir.join("home");
            Desk { ctx, home, dir }
        }

        fn file(&self, name: &str, bytes: &[u8]) -> PathBuf {
            let path = self.home.join(name);
            fs::create_dir_all(path.parent().unwrap()).unwrap();
            fs::write(&path, bytes).unwrap();
            path
        }

        fn ask(&self, path: &Path, stop: &Stop, wait: Duration) -> u32 {
            let request = Request {
                path: path.to_owned(),
                app_id: String::new(),
            };
            answer_within(&self.ctx, &request, "Photos", stop, Some(&self.home), wait)
        }

        fn asked(&self, path: &Path) -> u32 {
            self.ask(path, &Stop::default(), Duration::from_millis(500))
        }
    }

    /// An app may name a private file of the user's: nothing is copied or set
    /// without a yes, and the card says where the file is.
    #[test]
    fn a_picture_waits_for_a_yes_on_a_card_that_says_where_it_is() {
        let desk = Desk::new(0);
        let scan = desk.file("Documents/passport.jpg", JPEG);
        // No shell to ask on.
        assert_eq!(desk.asked(&scan), CANCELLED);
        // A no, a card left unanswered, then a yes.
        let card = Card::listen(&desk.ctx.runtime, &[Some("cancel"), None, Some("{}")]);
        assert_eq!(desk.asked(&scan), CANCELLED);
        assert_eq!(desk.asked(&scan), CANCELLED);
        wait_until("the cards gone", || card.ended().len() == 2);
        assert!(calls(&desk.dir).is_empty());
        assert_eq!(desk.asked(&scan), SET);
        assert_eq!(
            calls(&desk.dir),
            [
                "nova-theme bg add --set --no-symlinks --stdin",
                scan.to_str().unwrap()
            ]
        );
        let (_, line) = &card.lines()[0];
        let said =
            "“Photos” asks to use a picture in ~/Documents as the background: “passport.jpg”.";
        assert!(line.contains(said), "{line}");
        assert!(line.contains(r#""grants":true"#), "{line}");
    }

    #[test]
    fn what_nova_theme_would_not_copy_is_refused_with_no_card() {
        let desk = Desk::new(1);
        let card = Card::listen(&desk.ctx.runtime, &[Some("{}")]);
        let scan = desk.file("Documents/passport.jpg", JPEG);
        let at = |name: &str| desk.home.join(name);
        symlink(&scan, at("link.jpg")).unwrap();
        symlink(at("Documents"), at("folder")).unwrap();
        let pipe = std::process::Command::new("mkfifo")
            .arg(at("pipe.jpg"))
            .status();
        assert!(pipe.unwrap().success());
        let large = File::create(at("large.jpg")).unwrap();
        large.write_at(JPEG, 0).unwrap();
        large.set_len(kind::MOST + 1).unwrap();
        desk.file("key.jpg", b"no picture");
        desk.file("sea", JPEG);
        desk.file("empty.png", b"");
        for name in [
            "link.jpg",
            "folder/passport.jpg",
            "missing.jpg",
            "Documents",
            "pipe.jpg",
            "large.jpg",
            "key.jpg",
            "sea",
            "empty.png",
        ] {
            assert_eq!(desk.asked(&at(name)), ENDED, "{name}");
        }
        assert!(card.lines().is_empty());
        // nova-theme failing is no background set.
        assert_eq!(desk.asked(&scan), ENDED);
        assert_eq!(calls(&desk.dir).len(), 2);
    }

    #[test]
    fn the_card_says_where_the_picture_is_as_it_is_read_and_cut_to_fit() {
        let home = Path::new("/home/ann");
        let text = |path: &str, app: &str| question(app, Path::new(path), Some(home)).text;
        let said = |who: &str, folder: &str, name: &str| {
            format!("{who} asks to use a picture in {folder} as the background: “{name}”.")
        };
        assert_eq!(
            text("/home/ann/sea.jpg", ""),
            said("An app", "~", "sea.jpg")
        );
        assert_eq!(
            text("/home/annex/sea.jpg", "Photos"),
            said("“Photos”", "/home/annex", "sea.jpg")
        );
        assert_eq!(
            text("/tmp/a\nb/\u{1b}]0;\u{202e}gpj.exe\u{200b}.jpg", "Ph\notos"),
            said("“Ph otos”", "/tmp/a b", "�]0;�gpj.exe�.jpg")
        );
        // The start of each, where it is from, and its end, the kind of file.
        let long = text(
            &format!("/{}/{}.jpg", "d".repeat(200), "n".repeat(300)),
            &"A".repeat(90),
        );
        let cut = |c: &str, head, tail| format!("{}…{}", c.repeat(head), c.repeat(tail));
        let (who, folder) = (format!("“{}”", cut("A", 40, 0)), cut("d", 99, 40));
        let name = cut("n", 40, 11) + ".jpg";
        assert_eq!(long, said(&who, &format!("/{folder}"), &name));
    }

    #[test]
    fn a_request_closed_sets_nothing_and_takes_its_card_away() {
        let desk = Desk::new(0);
        let sea = desk.file("sea.jpg", JPEG);
        let card = Card::listen(&desk.ctx.runtime, &[None, None]);
        let stop = Stop::default();
        thread::scope(|scope| {
            let asking = scope.spawn(|| desk.ask(&sea, &stop, Duration::from_secs(5)));
            wait_until("the card asks", || card.lines().len() == 1);
            stop.stop();
            assert_eq!(asking.join().unwrap(), CANCELLED);
        });
        // Closed before its card was up.
        assert_eq!(desk.ask(&sea, &stop, Duration::from_secs(5)), CANCELLED);
        wait_until("no card left", || card.ended().len() == 2);
        assert!(calls(&desk.dir).is_empty());
    }

    #[test]
    fn a_helper_is_given_its_time_and_no_more() {
        let desk = Desk::new(0);
        stub(&desk.dir, "nova-theme", "exec sleep 30");
        let limit = Duration::from_millis(200);
        assert_eq!(desk.ctx.run_for(&["nova-theme"], None, limit), None);
    }
}
