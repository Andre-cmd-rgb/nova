//! "Set as Background" in Files, the image viewer and any other app: the
//! desktop portal's Wallpaper, which xdg-desktop-portal-hyprland does not
//! have (apps said `No such interface "org.freedesktop.portal.Wallpaper"`).
//! Nova's portal object serves it beside the file chooser
//! (org.freedesktop.impl.portal.desktop.nova, filechooser.rs; Wallpaper=nova
//! in Nova's hyprland-portals.conf).
//!
//! SetWallpaperURI(handle, app_id, parent_window, uri, options) answers 0 when
//! the picture is the background, 1 when the user said no, 2 otherwise.
//!
//! The app's file is trusted for nothing. xdg-desktop-portal hands its URI on
//! unchecked, so an app, sandboxed or not, may name any file the user can
//! read: a scan in ~/Documents, another app's data. So every request is asked
//! about on the shell's card, whatever the app and whether or not it asked
//! for a preview, and nothing is set without a yes: a no, a card closed, a
//! card left unanswered for two minutes and no shell to ask on all refuse.
//! The file is opened first, once, with no link followed anywhere in its path
//! and no "." or ".." in it, and it must be a picture nova-theme would copy:
//! a regular file named as a picture, of at most 256 MB, that begins as one
//! does (nova-theme's kind.rs, built in here), or no card asks about it, so
//! that an app learns nothing of what else is there. The card says the folder
//! the file opened is really in (read from the open file, not from the app's
//! words) and its name, each with a space of another kind (a no-break
//! space, a line break) as a space and what else would not show as itself (a
//! terminal's escape, a mark that turns text around) as �. Then that open file,
//! and no other, is copied into ~/Pictures/Wallpapers and set from there
//! (`nova-theme bg add --set --no-symlinks --stdin`, given it as its
//! standard input): the file an app hands over may be a download or a
//! sandbox's own, gone later, and in Wallpapers it is offered in Settings
//! and the background picker with the rest. nova-theme checks it again, and
//! copies it into a Wallpapers folder that is no link (its picture.rs).
//!
//! - `set-on`: Nova's lock screen shows the desktop's background, blurred,
//!   and has no picture of its own. "background" and "both" set the
//!   background, which the lock then shows; "lockscreen" alone is refused.
//! - `show-preview`: not heeded. xdg-desktop-portal leaves the asking to the
//!   backend when an app asks for a preview, and without one keeps a yes for
//!   each app, once, which says nothing of the picture.
//! - One request at a time: another while one is under way is answered 2 at
//!   once, so an app cannot pile cards, copies and theme changes up.
//! - A picture not open, its first bytes read, within five seconds (on a
//!   network folder that hangs) is refused, its open left to end on a thread
//!   of its own, and the next request is taken; with four such under way,
//!   every request is refused until one ends.
//! - After a no, a card left unanswered or a request the app closed, the
//!   same app's requests are answered 1 for half a minute, with no card: it
//!   cannot put the card up again at once, nor flash it up and take it away
//!   over and over.
//! - The request's Close ends it: the card goes, and nothing is copied or set
//!   unless that had begun already. nova-theme is given a minute.

use std::ffi::{c_int, c_long, CString, OsString};
use std::fs::{self, File, OpenOptions};
use std::io::ErrorKind;
use std::os::fd::{AsRawFd, FromRawFd};
use std::os::unix::ffi::{OsStrExt, OsStringExt};
use std::os::unix::fs::{FileExt, OpenOptionsExt};
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicUsize, Ordering};
use std::sync::{mpsc, Arc, LazyLock, Mutex};
use std::thread;
use std::time::{Duration, Instant};

use nova_sd::Value;

use crate::common::Context;
use crate::kind;
use crate::prompt::{Ask, Dialog, Ender, Glyph};

pub const INTERFACE: &str = "org.freedesktop.impl.portal.Wallpaper";

pub const SET: u32 = 0;
pub const CANCELLED: u32 = 1;
pub const ENDED: u32 = 2;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum SetOn {
    Background,
    Lockscreen,
    Both,
}

/// What an app asked for.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Request {
    pub path: PathBuf,
    pub app_id: String,
    pub set_on: SetOn,
}

/// The call's arguments, read: none for a picture that is not a local file.
pub fn read(args: &[Value]) -> Option<Request> {
    let app_id = args.get(1).and_then(Value::as_str).unwrap_or("").to_owned();
    let uri = args.get(3).and_then(Value::as_str)?;
    let set_on = match args
        .get(4)
        .and_then(|o| o.get("set-on"))
        .and_then(Value::as_str)
        .unwrap_or("both")
    {
        "background" => SetOn::Background,
        "lockscreen" => SetOn::Lockscreen,
        _ => SetOn::Both,
    };
    Some(Request {
        path: path_of(uri)?,
        app_id,
        set_on,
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

/// How long the picture may take to open and to have its first bytes read.
const OPENING: Duration = Duration::from_secs(5);

/// The opens that may be under way at once, past OPENING's on threads stuck
/// in a file system that hangs: with as many, a request is refused at once.
const OPENS: usize = 4;

/// How long an app's requests are refused, with no card, after a no.
const COOL: Duration = Duration::from_secs(30);

/// What the session's requests share: the apps said no to (or whose card
/// was left unanswered), by app id, and when, each refused at once until
/// <cool> has passed; and how many opens are under way (open_within's), on
/// threads that may outlast the request that gave up on them. A test has
/// one of its own, so that tests run side by side count none of another's.
struct Shared {
    cool: Duration,
    said: Mutex<Vec<(String, Instant)>>,
    opens: Arc<AtomicUsize>,
}

impl Shared {
    fn new(cool: Duration) -> Shared {
        Shared {
            cool,
            said: Mutex::new(Vec::new()),
            opens: Arc::default(),
        }
    }

    fn cooling(&self, app_id: &str) -> bool {
        let mut said = self.said.lock().unwrap_or_else(|e| e.into_inner());
        said.retain(|(_, at)| at.elapsed() < self.cool);
        said.iter().any(|(app, _)| app == app_id)
    }

    fn said_no(&self, app_id: &str) {
        let mut said = self.said.lock().unwrap_or_else(|e| e.into_inner());
        said.retain(|(app, _)| app != app_id);
        said.push((app_id.to_owned(), Instant::now()));
    }
}

/// The session's: one for every request.
static SHARED: LazyLock<Shared> = LazyLock::new(|| Shared::new(COOL));

/// A request's Close, heard on the bus's thread while its answer runs on a
/// thread of its own: the card it may be on, and whether it was closed.
#[derive(Default)]
pub struct Stop {
    state: Mutex<(bool, Option<Ender>)>,
}

impl Stop {
    /// The request was closed: its card goes, and nothing more is done.
    pub fn stop(&self) {
        let mut state = self.state.lock().unwrap_or_else(|e| e.into_inner());
        state.0 = true;
        if let Some(card) = state.1.take() {
            card.end();
        }
    }

    fn stopped(&self) -> bool {
        self.state.lock().unwrap_or_else(|e| e.into_inner()).0
    }

    /// The card is open: ended at once if the request was closed meanwhile.
    /// Whether it stays.
    fn opened(&self, card: Ender) -> bool {
        let mut state = self.state.lock().unwrap_or_else(|e| e.into_inner());
        if state.0 {
            card.end();
            return false;
        }
        state.1 = Some(card);
        true
    }

    fn answered(&self) {
        self.state.lock().unwrap_or_else(|e| e.into_inner()).1 = None;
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

/// open(<path>) by <open>, on a thread of its own, if it is done within
/// <limit>; none after that, the open left to end on its thread. <under_way>
/// counts the opens not ended yet: with `OPENS` of them, none at once.
fn open_within(
    path: &Path,
    limit: Duration,
    open: fn(&Path) -> Option<Opened>,
    under_way: &Arc<AtomicUsize>,
) -> Option<Opened> {
    if under_way.fetch_add(1, Ordering::SeqCst) >= OPENS {
        under_way.fetch_sub(1, Ordering::SeqCst);
        return None;
    }
    let (sender, opened) = mpsc::channel();
    let path = path.to_owned();
    let counted = Arc::clone(under_way);
    let spawned = thread::Builder::new()
        .name("wallpaper-open".into())
        .stack_size(64 * 1024)
        .spawn(move || {
            let picture = open(&path);
            counted.fetch_sub(1, Ordering::SeqCst);
            // Sent too late, it is dropped: the file is closed.
            let _ = sender.send(picture);
        });
    if spawned.is_err() {
        under_way.fetch_sub(1, Ordering::SeqCst);
        return None;
    }
    opened.recv_timeout(limit).ok().flatten()
}

/// <text> as the card shows it: a space of another kind (a no-break space,
/// a line break) as a space, as a copy's name has it, and what else would
/// not show as itself (a control character, a mark that turns text around, a
/// zero width) as � (kind.rs's as_shown()), and, longer than <head> and <tail>, cut in the middle to
/// them, … between. Lengths are in UTF-16 units, as the shell counts the 300
/// it shows: a character past U+FFFF (an emoji, 𝐀) is two.
fn shown(text: &str, head: usize, tail: usize) -> String {
    let chars: Vec<char> = text
        .chars()
        .map(|c| kind::as_shown(c).unwrap_or('\u{FFFD}'))
        .collect();
    if chars.iter().map(|c| c.len_utf16()).sum::<usize>() <= head + tail + 1 {
        return chars.into_iter().collect();
    }
    // How many whole characters of <chars> fit in <n> units.
    fn fit<'a>(chars: impl Iterator<Item = &'a char>, n: usize) -> usize {
        let mut used = 0;
        chars
            .take_while(|c| {
                used += c.len_utf16();
                used <= n
            })
            .count()
    }
    let start = fit(chars.iter(), head);
    let end = fit(chars.iter().rev(), tail);
    let mut cut: String = chars[..start].iter().collect();
    cut.push('…');
    cut.extend(&chars[chars.len() - end..]);
    cut
}

/// The card's question: the app, the folder the picture really is in (under
/// <home> said as ~) and its name. The shell shows 300 UTF-16 units of it,
/// so each is cut to fit, and the folder comes before the name.
pub fn question(app: &str, real: &Path, home: Option<&Path>) -> Ask {
    let name = shown(
        &real.file_name().unwrap_or_default().to_string_lossy(),
        40,
        15,
    );
    let dir = real.parent().unwrap_or(Path::new("/"));
    let folder = match home.and_then(|home| dir.strip_prefix(home).ok()) {
        Some(rest) if rest.as_os_str().is_empty() => "~".to_owned(),
        Some(rest) => format!("~/{}", rest.display()),
        None => dir.display().to_string(),
    };
    let folder = shown(&folder, 100, 40);
    let mut ask = Ask::new(Glyph::Picture, "Set as Background");
    let who = if app.is_empty() {
        "An app".to_owned()
    } else {
        format!("“{}”", shown(app, 40, 0))
    };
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
    answer_within(ctx, request, app, stop, home.as_deref(), WAIT, &SHARED)
}

/// answer(), the card waiting <wait> for a yes, with what <shared> says of
/// the apps said no to and the opens under way.
fn answer_within(
    ctx: &Context,
    request: &Request,
    app: &str,
    stop: &Stop,
    home: Option<&Path>,
    wait: Duration,
    shared: &Shared,
) -> u32 {
    if request.set_on == SetOn::Lockscreen {
        return ENDED;
    }
    if shared.cooling(&request.app_id) {
        return CANCELLED;
    }
    let Some(picture) = open_within(&request.path, OPENING, open, &shared.opens) else {
        return ENDED;
    };
    // A request the app closed is a no too (recheck134's nit 6): else it
    // could flash the card up, take it away and ask again, over and over.
    let closed = || {
        shared.said_no(&request.app_id);
        CANCELLED
    };
    if stop.stopped() {
        return closed();
    }
    let Ok(mut dialog) = Dialog::open(ctx, &question(app, &picture.real, home)) else {
        // No shell to ask on: no answer is no.
        return CANCELLED;
    };
    if let Ok(card) = dialog.ender() {
        if !stop.opened(card) {
            return closed();
        }
    }
    // None when it was cancelled, closed, or left: dropped, the card goes.
    let answer = dialog.answer_within(wait);
    stop.answered();
    if stop.stopped() {
        return closed();
    }
    if answer.is_none() {
        shared.said_no(&request.app_id);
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
    use nova_sd::testing::scratch;
    use std::os::unix::fs::PermissionsExt;

    fn args(uri: &str, options: Vec<(&str, Value)>) -> Vec<Value> {
        vec![
            Value::path("/org/freedesktop/portal/desktop/request/1_1/w"),
            Value::str("org.example.Photos"),
            Value::str("wayland:abc"),
            Value::str(uri),
            Value::options(options),
        ]
    }

    /// A picture at <home>/<name>, the user's own and private to them.
    fn picture(home: &Path, name: &str) -> PathBuf {
        let path = home.join(name);
        fs::create_dir_all(path.parent().unwrap()).unwrap();
        fs::write(&path, b"\xff\xd8\xff\xe0\0\x10JFIF\0").unwrap();
        fs::set_permissions(&path, fs::Permissions::from_mode(0o600)).unwrap();
        path
    }

    fn request(path: &Path, preview: bool) -> Request {
        let uri = format!("file://{}", path.display());
        read(&args(&uri, vec![("show-preview", Value::Bool(preview))])).unwrap()
    }

    /// nova-theme as the portal runs it: what it was run with, then the file
    /// it was given to read, logged.
    fn nova_theme(dir: &Path, exit: i32) {
        let log = dir.join("calls");
        stub(
            dir,
            "nova-theme",
            &format!("readlink /proc/$$/fd/0 >>'{}'\nexit {exit}", log.display()),
        );
    }

    #[test]
    fn reads_the_uri_and_options_as_the_portal_sends_them() {
        let r = read(&args(
            "file:///home/ann/Pictures/Sea%20at%20dusk.jpg",
            vec![
                ("show-preview", Value::Bool(true)),
                ("set-on", Value::str("background")),
            ],
        ))
        .unwrap();
        assert_eq!(r.path, Path::new("/home/ann/Pictures/Sea at dusk.jpg"));
        assert_eq!(r.app_id, "org.example.Photos");
        assert_eq!(r.set_on, SetOn::Background);
        let plain = read(&args("file://localhost/tmp/a.png", vec![])).unwrap();
        assert_eq!(plain.path, Path::new("/tmp/a.png"));
        assert_eq!(plain.set_on, SetOn::Both);
        assert!(read(&args("https://example.com/a.jpg", vec![])).is_none());
        assert!(read(&args("file://server/share/a.jpg", vec![])).is_none());
        assert!(read(&args("file:///tmp/a%00b.jpg", vec![])).is_none());
        // A path that goes round about says one folder and is in another.
        for uri in [
            "file:///home/ann/Pictures/../Documents/passport.jpg",
            "file:///home/ann/Pictures/%2e%2e/Documents/passport.jpg",
            "file:///home/ann/./passport.jpg",
            "file:///home/ann/..",
        ] {
            assert!(read(&args(uri, vec![])).is_none(), "{uri}");
        }
        assert!(read(&args("file:///home/ann/..sea.jpg", vec![])).is_some());
        // A name that is not UTF-8 is the file of that name.
        assert_eq!(
            read(&args("file:///home/ann/caf%E9.jpg", vec![]))
                .unwrap()
                .path,
            Path::new(std::ffi::OsStr::from_bytes(b"/home/ann/caf\xe9.jpg"))
        );
    }

    // recheck97's attack: an app names a private file of the user's, or
    // another app's, with a preview asked for or not. Nothing is copied or
    // set without a yes, and the card says where the file is.
    #[test]
    fn every_picture_waits_for_a_yes_on_a_card_that_says_where_it_is() {
        let dir = scratch("wallpaper-every");
        let ctx = context(&dir);
        let home = dir.join("home");
        nova_theme(&dir, 0);
        let wait = Duration::from_millis(300);
        let files = [
            (
                picture(&home, "Documents/passport.jpg"),
                "a picture in ~/Documents as the background: “passport.jpg”.",
            ),
            (
                picture(&home, ".var/app/org.other.App/data/chat.jpg"),
                "a picture in ~/.var/app/org.other.App/data as the background: “chat.jpg”.",
            ),
        ];
        for (file, said) in &files {
            for preview in [false, true] {
                let _ = fs::remove_file(ctx.runtime.join(crate::prompt::SOCKET));
                let _ = fs::remove_file(dir.join("calls"));
                // A no, a card left unanswered, then a yes.
                let card = Card::listen(&ctx.runtime, &[Some("cancel"), None, Some("{}")]);
                let request = request(file, preview);
                let asked = |code| {
                    let got = answer_within(
                        &ctx,
                        &request,
                        "Photos",
                        &Stop::default(),
                        Some(&home),
                        wait,
                        &Shared::new(Duration::ZERO),
                    );
                    assert_eq!(got, code, "{} preview {preview}", file.display());
                };
                asked(CANCELLED);
                assert!(calls(&dir).is_empty());
                asked(CANCELLED);
                wait_until("the card left unanswered ended", || {
                    card.ended().contains(&1)
                });
                assert!(calls(&dir).is_empty());
                asked(SET);
                assert_eq!(
                    calls(&dir),
                    [
                        "nova-theme bg add --set --no-symlinks --stdin".to_owned(),
                        file.display().to_string()
                    ]
                );
                let lines = card.lines();
                let asks: Vec<&String> = lines
                    .iter()
                    .filter(|(_, l)| l.starts_with(r#"{"type":"ask""#))
                    .map(|(_, l)| l)
                    .collect();
                assert_eq!(asks.len(), 3, "{lines:?}");
                for ask in asks {
                    assert!(
                        ask.contains(r#""glyph":"picture""#)
                            && ask.contains(r#""grants":true"#)
                            && ask.contains(&format!("“Photos” asks to use {said}")),
                        "{ask}"
                    );
                }
            }
        }
    }

    #[test]
    fn what_cannot_be_opened_as_a_file_is_refused_and_no_card_shown() {
        let dir = scratch("wallpaper-refused");
        let ctx = context(&dir);
        let home = dir.join("home");
        nova_theme(&dir, 0);
        let card = Card::listen(&ctx.runtime, &[]);
        let sea = picture(&home, "Pictures/sea.jpg");
        let secret = picture(&home, "Documents/passport.jpg");
        std::os::unix::fs::symlink(&secret, home.join("Pictures/link.jpg")).unwrap();
        std::os::unix::fs::symlink(home.join("Documents"), home.join("Pictures/folder")).unwrap();
        let fifo = home.join("Pictures/pipe.jpg");
        let made = std::process::Command::new("mkfifo").arg(&fifo).status();
        assert!(made.unwrap().success());
        let refused = |path: PathBuf| {
            let got = answer_within(
                &ctx,
                &request(&path, true),
                "Photos",
                &Stop::default(),
                Some(&home),
                Duration::from_secs(5),
                &Shared::new(Duration::ZERO),
            );
            assert_eq!(got, ENDED, "{}", path.display());
        };
        refused(home.join("Pictures/link.jpg"));
        refused(home.join("Pictures/folder/passport.jpg"));
        refused(home.join("Pictures/missing.jpg"));
        refused(home.join("Pictures"));
        refused(fifo);
        // Nova's lock screen has no picture of its own.
        let lock = Request {
            set_on: SetOn::Lockscreen,
            ..request(&sea, true)
        };
        assert_eq!(
            answer_within(
                &ctx,
                &lock,
                "Photos",
                &Stop::default(),
                Some(&home),
                Duration::from_secs(5),
                &Shared::new(Duration::ZERO),
            ),
            ENDED
        );
        assert!(card.lines().is_empty());
        assert!(calls(&dir).is_empty());
    }

    #[test]
    fn no_shell_to_ask_on_is_a_no_and_nova_theme_failing_is_not_set() {
        let dir = scratch("wallpaper-answer");
        let ctx = context(&dir);
        let home = dir.join("home");
        let sea = picture(&home, "sea.jpg");
        nova_theme(&dir, 1);
        let ask = |ctx: &Context| {
            answer_within(
                ctx,
                &request(&sea, false),
                "",
                &Stop::default(),
                Some(&home),
                Duration::from_secs(5),
                &Shared::new(Duration::ZERO),
            )
        };
        assert_eq!(ask(&ctx), CANCELLED);
        assert!(calls(&dir).is_empty());
        let card = Card::listen(&ctx.runtime, &[Some("{}")]);
        assert_eq!(ask(&ctx), ENDED);
        assert_eq!(calls(&dir).len(), 2);
        let heard = card.lines_when_done();
        assert!(
            heard[0]
                .1
                .contains("An app asks to use a picture in ~ as the background: “sea.jpg”."),
            "{heard:?}"
        );
    }

    #[test]
    fn the_card_says_where_the_picture_is_as_it_is_read_and_cut_to_fit() {
        let home = Path::new("/home/ann");
        let text = |path: &str, app: &str| question(app, Path::new(path), Some(home)).text;
        assert_eq!(
            text("/home/ann/.var/app/org.example.Photos/cache/x.jpg", "Photos"),
            "“Photos” asks to use a picture in ~/.var/app/org.example.Photos/cache as the background: “x.jpg”."
        );
        assert_eq!(
            text("/home/annex/sea.jpg", "Photos"),
            "“Photos” asks to use a picture in /home/annex as the background: “sea.jpg”."
        );
        // A terminal's escape, a mark that turns the text around and a zero
        // width are shown, as �; a line break as a space.
        assert_eq!(
            text(
                "/tmp/a\nb/\u{1b}]0;x\u{7}\u{202e}gpj.exe\u{200b}.jpg",
                "Ph\notos"
            ),
            "“Ph otos” asks to use a picture in /tmp/a b as the background: “�]0;x��gpj.exe�.jpg”."
        );
        // A macOS screenshot's no-break spaces as spaces, as its copy is
        // named (recheck158: "1.00.00�PM").
        assert_eq!(
            text("/home/ann/Shot at 1.00.00\u{202f}PM\u{a0}x.png", "Photos"),
            "“Photos” asks to use a picture in ~ as the background: “Shot at 1.00.00 PM x.png”."
        );
        // The folder's start, where it is from, and its end; the name's
        // start and its end, the kind of file.
        let deep = format!("/home/ann/Documents/{}/{}", "d".repeat(150), "e".repeat(50));
        let long = text(&format!("{deep}/{}.jpg", "n".repeat(300)), &"A".repeat(90));
        assert_eq!(
            long,
            format!(
                "“{}…” asks to use a picture in ~/Documents/{}…{} as the background: “{}…{}.jpg”.",
                "A".repeat(40),
                "d".repeat(88),
                "e".repeat(40),
                "n".repeat(40),
                "n".repeat(11)
            )
        );
        // All of it within what the shell shows, the folder first.
        assert!(long.encode_utf16().count() <= 300, "{}", long.len());
        // Cut in UTF-16 units, as the shell counts its 300: a character past
        // U+FFFF is two, and the name's end is still shown.
        let wide = text(
            &format!("/home/ann/{}/{}.jpg", "📁".repeat(120), "🌊".repeat(60)),
            &"😀".repeat(50),
        );
        assert_eq!(
            wide,
            format!(
                "“{}…” asks to use a picture in ~/{}…{} as the background: “{}…{}.jpg”.",
                "😀".repeat(20),
                "📁".repeat(49),
                "📁".repeat(20),
                "🌊".repeat(20),
                "🌊".repeat(5)
            )
        );
        assert!(wide.encode_utf16().count() <= 300);
    }

    // A request closed, by the app or as it leaves: the card goes, nothing is
    // set, and the app is refused with no card for a while, as after a no
    // (recheck134's nit 6: else the card could flash up again and again).
    #[test]
    fn a_request_closed_sets_nothing_takes_its_card_away_and_is_a_no() {
        let dir = scratch("wallpaper-close");
        let ctx = context(&dir);
        let home = dir.join("home");
        nova_theme(&dir, 0);
        let sea = picture(&home, "sea.jpg");
        let card = Card::listen(&ctx.runtime, &[None, Some("{}")]);
        let asks = || {
            card.lines()
                .iter()
                .filter(|(_, l)| l.starts_with(r#"{"type":"ask""#))
                .count()
        };
        // Closed before its answer began: no card.
        let closed = Stop::default();
        closed.stop();
        let early = Request {
            app_id: "org.example.Early".into(),
            ..request(&sea, false)
        };
        assert_eq!(answer(&ctx, &early, "Early", &closed), CANCELLED);
        assert_eq!(asks(), 0);
        let shared = Shared::new(Duration::from_secs(30));
        let asked = |app_id: &str, stop: &Stop| {
            let request = Request {
                app_id: app_id.to_owned(),
                ..request(&sea, false)
            };
            answer_within(
                &ctx,
                &request,
                "Photos",
                stop,
                Some(&home),
                Duration::from_secs(5),
                &shared,
            )
        };
        assert_eq!(asked("org.example.Early", &closed), CANCELLED);
        assert_eq!(asks(), 0);
        // Closed while the card asks: the card goes.
        let stop = Stop::default();
        thread::scope(|scope| {
            let asking = scope.spawn(|| asked("org.example.Photos", &stop));
            wait_until("the card asks", || asks() == 1);
            stop.stop();
            assert_eq!(asking.join().unwrap(), CANCELLED);
        });
        wait_until("the card ended", || card.ended() == [0]);
        // Asked again at once, each is refused with no card; another app is
        // asked.
        for app_id in ["org.example.Photos", "org.example.Early"] {
            assert_eq!(asked(app_id, &Stop::default()), CANCELLED, "{app_id}");
        }
        assert_eq!(asks(), 1);
        assert!(calls(&dir).is_empty());
        assert_eq!(asked("org.example.Viewer", &Stop::default()), SET);
        assert_eq!(asks(), 2);
    }

    // recheck116's W2: a file nova-theme would refuse is refused with no
    // card, so that an app learns nothing from one of what else is there;
    // one it would copy is asked about, and given to it from its start.
    #[test]
    fn a_file_that_is_no_picture_nova_theme_copies_is_refused_with_no_card() {
        let dir = scratch("wallpaper-no-picture");
        let ctx = context(&dir);
        let home = dir.join("home");
        let log = dir.join("calls");
        stub(
            &dir,
            "nova-theme",
            &format!(
                "readlink /proc/$$/fd/0 >>'{0}'\n/usr/bin/head -c 3 | /usr/bin/od -An -tx1 | /usr/bin/tr -d ' ' >>'{0}'",
                log.display()
            ),
        );
        let card = Card::listen(&ctx.runtime, &[Some("{}"), Some("cancel")]);
        let file = |name: &str, bytes: &[u8]| {
            let path = home.join(name);
            fs::create_dir_all(path.parent().unwrap()).unwrap();
            fs::write(&path, bytes).unwrap();
            path
        };
        let key = b"-----BEGIN OPENSSH PRIVATE KEY-----\n"; // made up (nova-ci: fake)
        let jpeg = b"\xff\xd8\xff\xe0\0\x10JFIF\0";
        let large = picture(&home, "Pictures/large.jpg");
        File::options()
            .write(true)
            .open(&large)
            .unwrap()
            .set_len(kind::MOST + 1)
            .unwrap();
        let asked = |path: &Path| {
            answer_within(
                &ctx,
                &request(path, false),
                "Photos",
                &Stop::default(),
                Some(&home),
                Duration::from_secs(5),
                &Shared::new(Duration::ZERO),
            )
        };
        for path in [
            file(".ssh/id_ed25519", key),
            file("Documents/key.jpg", key),
            file("Pictures/sea", jpeg),
            file("Pictures/sea.bmp", jpeg),
            file("Pictures/empty.png", b""),
            file("Pictures/page.svg", b"<!DOCTYPE html><html><svg/></html>"),
            large,
        ] {
            assert_eq!(asked(&path), ENDED, "{}", path.display());
        }
        assert!(card.lines().is_empty());
        assert!(calls(&dir).is_empty());
        // 256 MB at most, named in capitals: asked about, and copied.
        let most = file("Pictures/SEA.JPG", jpeg);
        File::options()
            .write(true)
            .open(&most)
            .unwrap()
            .set_len(kind::MOST)
            .unwrap();
        assert_eq!(asked(&most), SET);
        assert_eq!(
            calls(&dir),
            [
                "nova-theme bg add --set --no-symlinks --stdin".to_owned(),
                most.display().to_string(),
                "ffd8ff".to_owned()
            ]
        );
        // A name that is not UTF-8 is the file's own, shown with �.
        let odd = home.join(std::ffi::OsStr::from_bytes(b"Pictures/caf\xe9.jpg"));
        fs::write(&odd, jpeg).unwrap();
        let uri = format!("file://{}/Pictures/caf%E9.jpg", home.display());
        assert_eq!(
            answer_within(
                &ctx,
                &read(&args(&uri, vec![])).unwrap(),
                "Photos",
                &Stop::default(),
                Some(&home),
                Duration::from_secs(5),
                &Shared::new(Duration::ZERO),
            ),
            CANCELLED
        );
        let lines = card.lines();
        assert!(
            lines
                .last()
                .unwrap()
                .1
                .contains("in ~/Pictures as the background: “caf\u{fffd}.jpg”."),
            "{lines:?}"
        );
    }

    #[test]
    fn after_a_no_the_app_is_refused_a_while_with_no_card() {
        let dir = scratch("wallpaper-cool");
        let ctx = context(&dir);
        let home = dir.join("home");
        nova_theme(&dir, 0);
        let sea = picture(&home, "Pictures/sea.jpg");
        let card = Card::listen(
            &ctx.runtime,
            &[Some("cancel"), Some("{}"), None, Some("{}")],
        );
        let shared = Shared::new(Duration::from_millis(500));
        let asked = |app_id: &str, wait: Duration| {
            let request = Request {
                app_id: app_id.to_owned(),
                ..request(&sea, false)
            };
            answer_within(
                &ctx,
                &request,
                "Photos",
                &Stop::default(),
                Some(&home),
                wait,
                &shared,
            )
        };
        let asks = || {
            card.lines()
                .iter()
                .filter(|(_, l)| l.starts_with(r#"{"type":"ask""#))
                .count()
        };
        let long = Duration::from_secs(5);
        assert_eq!(asked("org.example.Photos", long), CANCELLED);
        let said_no = Instant::now();
        assert_eq!(asks(), 1);
        // Asked again at once: no, with no card.
        assert_eq!(asked("org.example.Photos", long), CANCELLED);
        assert_eq!(asks(), 1);
        // Another app is asked.
        assert_eq!(asked("org.example.Viewer", long), SET);
        assert_eq!(asks(), 2);
        // A card left unanswered is a no too.
        assert_eq!(
            asked("org.example.Left", Duration::from_millis(200)),
            CANCELLED
        );
        assert_eq!(asked("org.example.Left", long), CANCELLED);
        assert_eq!(asks(), 3);
        // Once the while is over, the app is asked again.
        wait_until("the first app's while over", || {
            !shared.cooling("org.example.Photos")
        });
        assert!(said_no.elapsed() >= Duration::from_millis(500));
        assert_eq!(asked("org.example.Photos", long), SET);
        assert_eq!(asks(), 4);
    }

    // A network folder that hangs: the request is refused once the open has
    // taken five seconds (here 100 ms), and the next is taken meanwhile; with
    // four such under way, the next is refused at once, until one ends. The
    // count is the caller's (recheck134's W5: one of the session's made the
    // tests run side by side refuse each other's pictures).
    #[test]
    fn a_picture_that_does_not_open_in_time_is_refused_and_the_next_is_taken() {
        let dir = scratch("wallpaper-hangs");
        let sea = picture(&dir.join("home"), "sea.jpg");
        fn hangs(path: &Path) -> Option<Opened> {
            thread::sleep(Duration::from_secs(2));
            open(path)
        }
        let under_way = Arc::default();
        let started = Instant::now();
        assert!(open_within(&sea, Duration::from_millis(100), hangs, &under_way).is_none());
        assert!(started.elapsed() < Duration::from_secs(1));
        let opened = open_within(&sea, Duration::from_secs(5), open, &under_way).unwrap();
        assert_eq!(opened.real, sea);
        for _ in 0..3 {
            assert!(open_within(&sea, Duration::from_millis(10), hangs, &under_way).is_none());
        }
        assert_eq!(under_way.load(Ordering::SeqCst), OPENS);
        let started = Instant::now();
        assert!(open_within(&sea, Duration::from_secs(5), open, &under_way).is_none());
        assert!(started.elapsed() < Duration::from_millis(500));
        // Another count is its own.
        assert!(open_within(&sea, Duration::from_secs(5), open, &Arc::default()).is_some());
        wait_until("the opens that hung ended", || {
            under_way.load(Ordering::SeqCst) == 0
        });
        assert!(open_within(&sea, Duration::from_secs(5), open, &under_way).is_some());
    }

    #[test]
    fn nova_theme_is_given_a_minute_at_most() {
        let dir = scratch("wallpaper-patience");
        let ctx = context(&dir);
        stub(&dir, "nova-theme", "exec sleep 30");
        let started = std::time::Instant::now();
        assert_eq!(
            ctx.run_for(&["nova-theme"], None, Duration::from_millis(200)),
            None
        );
        assert!(started.elapsed() < Duration::from_secs(5));
    }
}
