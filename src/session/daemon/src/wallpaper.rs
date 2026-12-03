//! "Set as Background" in Files, the image viewer and any other app: the
//! desktop portal's Wallpaper, which xdg-desktop-portal-hyprland does not
//! have (apps said `No such interface "org.freedesktop.portal.Wallpaper"`).
//! Nova's portal object serves it beside the file chooser
//! (org.freedesktop.impl.portal.desktop.nova, filechooser.rs; Wallpaper=nova
//! in Nova's hyprland-portals.conf).
//!
//! SetWallpaperURI(handle, app_id, parent_window, uri, options) answers 0 when
//! the picture is the background, 1 when the user said no, 2 otherwise. The
//! picture is copied into ~/Pictures/Wallpapers and set from there
//! (`nova-theme bg add --set --no-symlinks`): the file an app hands over may
//! be a download or a sandbox's own, gone later, and in Wallpapers it is
//! offered in Settings and the background picker with the rest. The app's
//! file is trusted for nothing: it is opened once with no link followed
//! anywhere in its path (a sandboxed app may link to a file it cannot read
//! itself), and copied only as a regular file that begins as a picture does,
//! of at most 256 MB (nova-theme's picture.rs).
//!
//! - `set-on`: Nova's lock screen shows the desktop's background, blurred,
//!   and has no picture of its own. "background" and "both" set the
//!   background, which the lock then shows; "lockscreen" alone is refused.
//! - `show-preview`: xdg-desktop-portal asks the user itself before an app
//!   sets a background without a preview, and leaves it to the backend when
//!   the app asks for one. So an app that asks for one, whatever it is, is
//!   asked about on the shell's card first, with the file's name and its
//!   folder (an app may name any picture the user can read, so where it is
//!   from is said): whether it runs in a sandbox cannot be told for sure
//!   from here.
//! - One request at a time: another while one is under way is answered 2 at
//!   once, so an app cannot pile copies and theme changes up.
//! - The request's Close ends it: the card goes, and nothing is copied or set
//!   unless that had begun already. nova-theme is given a minute.

use std::path::{Path, PathBuf};
use std::sync::Mutex;
use std::time::Duration;

use nova_sd::Value;

use crate::common::Context;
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
    pub preview: bool,
}

/// The call's arguments, read: none for a picture that is not a local file.
pub fn read(args: &[Value]) -> Option<Request> {
    let app_id = args.get(1).and_then(Value::as_str).unwrap_or("").to_owned();
    let uri = args.get(3).and_then(Value::as_str)?;
    let options = args.get(4);
    let option = |key: &str| options.and_then(|o| o.get(key));
    let set_on = match option("set-on").and_then(Value::as_str).unwrap_or("both") {
        "background" => SetOn::Background,
        "lockscreen" => SetOn::Lockscreen,
        _ => SetOn::Both,
    };
    Some(Request {
        path: path_of(uri)?,
        app_id,
        set_on,
        preview: option("show-preview")
            .and_then(Value::as_bool)
            .unwrap_or(false),
    })
}

/// A file:// URI's path, its %XX undone; none for any other URI.
pub fn path_of(uri: &str) -> Option<PathBuf> {
    let rest = uri.strip_prefix("file://")?;
    let rest = rest.strip_prefix("localhost").unwrap_or(rest);
    if !rest.starts_with('/') {
        return None;
    }
    let path = crate::filechooser::unpercent(rest);
    (!path.contains('\0')).then(|| PathBuf::from(path))
}

/// How long nova-theme may take to copy and set a picture: the adaptive
/// theme is set again with its colours, a few seconds.
const PATIENCE: Duration = Duration::from_secs(60);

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

/// The card's question, for an app that asked for a preview: the picture's
/// name and the folder it is in, under <home> said as ~.
pub fn question(app: &str, path: &Path, home: Option<&Path>) -> Ask {
    // Shown as it is read: no line break or other control character.
    let shown = |text: &str| text.chars().filter(|c| !c.is_control()).collect::<String>();
    let name = shown(&path.file_name().unwrap_or_default().to_string_lossy());
    let dir = path.parent().unwrap_or(Path::new("/"));
    let folder = match home.and_then(|home| dir.strip_prefix(home).ok()) {
        Some(rest) if rest.as_os_str().is_empty() => "~".to_owned(),
        Some(rest) => format!("~/{}", rest.display()),
        None => dir.display().to_string(),
    };
    let folder = shown(&folder);
    let mut ask = Ask::new(Glyph::Picture, "Set as Background");
    let who = if app.is_empty() {
        "An app".to_owned()
    } else {
        format!("“{}”", shown(app))
    };
    ask.text = format!("{who} asks to use “{name}” as the background. It is in {folder}.");
    ask.accept = "Set Background".into();
    ask
}

/// Answers a request, on a thread of its own: the card first, when it asks
/// (<ask_first>), then the picture copied and set; <stop> is its Close.
pub fn answer(ctx: &Context, request: &Request, app: &str, ask_first: bool, stop: &Stop) -> u32 {
    if request.set_on == SetOn::Lockscreen {
        return ENDED;
    }
    if ask_first {
        let home = std::env::var_os("HOME").map(PathBuf::from);
        let Ok(mut dialog) = Dialog::open(ctx, &question(app, &request.path, home.as_deref()))
        else {
            // No shell to ask on: no answer is no.
            return CANCELLED;
        };
        if let Ok(card) = dialog.ender() {
            if !stop.opened(card) {
                return CANCELLED;
            }
        }
        let answer = dialog.answer();
        stop.answered();
        if answer.is_none() || stop.stopped() {
            return CANCELLED;
        }
        dialog.done();
    }
    if stop.stopped() {
        return CANCELLED;
    }
    let path = request.path.to_string_lossy();
    let argv = [
        "nova-theme",
        "bg",
        "add",
        "--set",
        "--no-symlinks",
        "--",
        &path,
    ];
    match ctx.run_for(&argv, PATIENCE) {
        Some(0) => SET,
        _ => ENDED,
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::prompt::fake::Card;
    use crate::testing::{calls, context, stub};
    use nova_sd::testing::scratch;

    fn args(uri: &str, options: Vec<(&str, Value)>) -> Vec<Value> {
        vec![
            Value::path("/org/freedesktop/portal/desktop/request/1_1/w"),
            Value::str("org.example.Photos"),
            Value::str("wayland:abc"),
            Value::str(uri),
            Value::options(options),
        ]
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
        assert!(r.preview);
        let plain = read(&args("file://localhost/tmp/a.png", vec![])).unwrap();
        assert_eq!(plain.path, Path::new("/tmp/a.png"));
        assert_eq!(plain.set_on, SetOn::Both);
        assert!(!plain.preview);
        assert!(read(&args("https://example.com/a.jpg", vec![])).is_none());
        assert!(read(&args("file://server/share/a.jpg", vec![])).is_none());
        assert!(read(&args("file:///tmp/a%00b.jpg", vec![])).is_none());
    }

    #[test]
    fn the_picture_is_added_and_set_or_the_lock_screen_alone_refused() {
        let dir = scratch("wallpaper-answer");
        let ctx = context(&dir);
        stub(&dir, "nova-theme", "exit 0");
        let request = read(&args("file:///home/ann/sea.jpg", vec![])).unwrap();
        assert_eq!(
            answer(&ctx, &request, "Photos", false, &Stop::default()),
            SET
        );
        assert_eq!(
            calls(&dir),
            ["nova-theme bg add --set --no-symlinks -- /home/ann/sea.jpg"]
        );

        let lock = Request {
            set_on: SetOn::Lockscreen,
            ..request.clone()
        };
        assert_eq!(
            answer(&ctx, &lock, "Photos", false, &Stop::default()),
            ENDED
        );
        assert_eq!(calls(&dir).len(), 1);

        stub(&dir, "nova-theme", "exit 1");
        assert_eq!(
            answer(&ctx, &request, "Photos", false, &Stop::default()),
            ENDED
        );
    }

    #[test]
    fn a_picture_asked_with_a_preview_waits_for_the_users_yes() {
        let dir = scratch("wallpaper-card");
        let ctx = context(&dir);
        stub(&dir, "nova-theme", "exit 0");
        let request = read(&args("file:///home/ann/sea.jpg", vec![])).unwrap();

        let card = Card::listen(&ctx.runtime, &[Some("cancel"), Some("{}")]);
        assert_eq!(
            answer(&ctx, &request, "Photos", true, &Stop::default()),
            CANCELLED
        );
        assert!(calls(&dir).is_empty());
        assert_eq!(
            answer(&ctx, &request, "Photos", true, &Stop::default()),
            SET
        );
        assert_eq!(
            calls(&dir),
            ["nova-theme bg add --set --no-symlinks -- /home/ann/sea.jpg"]
        );
        let heard = card.heard.lock().unwrap().clone();
        assert!(
            heard[0].1.contains(r#""glyph":"picture""#)
                && heard[0].1.contains(
                    "“Photos” asks to use “sea.jpg” as the background. It is in /home/ann."
                ),
            "{heard:?}"
        );
    }

    #[test]
    fn the_card_says_the_pictures_folder_under_home_as_tilde_and_no_control_characters() {
        let home = Path::new("/home/ann");
        let text = |path: &str, app: &str| question(app, Path::new(path), Some(home)).text;
        assert_eq!(
            text("/home/ann/.var/app/org.example.Photos/cache/x.jpg", "Photos"),
            "“Photos” asks to use “x.jpg” as the background. It is in ~/.var/app/org.example.Photos/cache."
        );
        assert_eq!(
            text("/home/ann/sea.jpg", ""),
            "An app asks to use “sea.jpg” as the background. It is in ~."
        );
        assert_eq!(
            text("/home/annex/sea.jpg", "Photos"),
            "“Photos” asks to use “sea.jpg” as the background. It is in /home/annex."
        );
        assert_eq!(
            text("/tmp/a\nb/\u{1b}]0;x\u{7}.jpg", "Ph\notos"),
            "“Photos” asks to use “]0;x.jpg” as the background. It is in /tmp/ab."
        );
    }

    #[test]
    fn a_request_closed_sets_nothing_and_takes_its_card_away() {
        let dir = scratch("wallpaper-close");
        let ctx = context(&dir);
        stub(&dir, "nova-theme", "exit 0");
        let request = read(&args("file:///home/ann/sea.jpg", vec![])).unwrap();
        // Closed before its answer began.
        let closed = Stop::default();
        closed.stop();
        assert_eq!(answer(&ctx, &request, "Photos", false, &closed), CANCELLED);
        // Closed while the card asks: the card goes.
        let card = Card::listen(&ctx.runtime, &[None]);
        let stop = std::sync::Arc::new(Stop::default());
        let (ctx2, request2, stop2) = (ctx.clone(), request.clone(), stop.clone());
        let asking = std::thread::spawn(move || answer(&ctx2, &request2, "Photos", true, &stop2));
        crate::testing::wait_until("the card asks", || !card.lines().is_empty());
        stop.stop();
        assert_eq!(asking.join().unwrap(), CANCELLED);
        crate::testing::wait_until("the card ended", || card.ended() == [0]);
        assert!(calls(&dir).is_empty());
    }

    #[test]
    fn nova_theme_is_given_a_minute_at_most() {
        let dir = scratch("wallpaper-patience");
        let ctx = context(&dir);
        stub(&dir, "nova-theme", "exec sleep 30");
        let started = std::time::Instant::now();
        assert_eq!(
            ctx.run_for(&["nova-theme"], Duration::from_millis(200)),
            None
        );
        assert!(started.elapsed() < Duration::from_secs(5));
    }
}
