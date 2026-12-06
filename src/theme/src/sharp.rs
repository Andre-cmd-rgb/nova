//! Nova's wallpapers drawn again at the size of the screens, where the
//! installed picture cannot be shown as it is.
//!
//! The nova-wallpapers package draws each theme's three wallpapers at
//! 3840x2400 (`wallpaper::SHIPPED`), and the shell shows a picture scaled to
//! fill each screen and cropped to its shape, decoded at the screen's own
//! pixels and scaled down smoothly (Desktop.qml). So screens that need no
//! more pixels than the installed picture has, and see the row whole in it,
//! are shown it as it is (`Frame::shows_installed`): 1080p, 1440p, 4K, a P1
//! with an ultrawide. A copy drawn at their size looks the same: on 12-06,
//! the shell's decoding of the 3840x2400 picture at 2560x1440 and a copy
//! drawn at that size differed by 0.55 of 255 on average, and their rims by
//! under 2% in contrast, as vips's Lanczos scaling does; each copy took
//! 2-2.7 s of CPU and swapped the picture a second after a pick.
//!
//! When one of them is the background and a screen needs more pixels (5K,
//! 6K, 8K, 5120x1440) or has a shape the installed picture shows the row cut
//! off in (wider than 21:9, or turned on its side), the same picture is
//! drawn again at their size, in the background, by a `nova-theme sharpen`
//! that `set`, `bg set`, `refresh`, the session's display watch (a screen
//! plugged in or out, Hyprland reloading) and Settings → Displays (a
//! screen's mode or turn changed) start, and then shown in its place, in
//! the same design. Only the sharpness changes: the copy frames the row as
//! the shell shows the installed picture on that screen, scaled to fill it
//! and cropped (`wallpaper::Frame`), so the row is as large and in the same
//! place. On a screen wider than 21:9 or narrower than the row, where the
//! installed picture shows the row cut off, the copy draws it smaller,
//! whole.
//!
//! The shell shows one picture on every screen, each scaled to fill it and
//! cropped to its own shape. So the copy is drawn at the scale the screen
//! that needs the most pixels needs, as large as every screen's view of it
//! (`Frame::screens`): each shows the row as it would alone, and none scales
//! the picture up, up to `LARGEST` pixels (an 8K screen with a 16:10 one
//! beside it); screens that would need more get a copy that large, which
//! they scale up a little. Until it is drawn, the screens show whichever of
//! the installed picture and the copies drawn before is closest to it
//! (`stand_in`): on an 8K screen, a copy drawn for a 5K one rather than the
//! installed picture; on a 5K screen, the installed picture rather than a
//! copy drawn for a smaller one.
//!
//! The copies are kept in Nova's state folder, $XDG_STATE_HOME/nova/wallpapers/
//! (`picture::state_folder`: no link followed from it down), as
//!
//! ```text
//! <wallpaper>-<width>x<height>-<design height>-v<renderer version>-<colors>.jpg
//! ```
//!
//! not in ~/.cache, where they were: a Flatpak app given `xdg-cache` could
//! make ~/.cache/nova a link to a folder of the user's, which copies were
//! then drawn into and pruned from, or put a file at the next copy's name,
//! shown as the background with no card asking. Nothing under ~/.cache is
//! read, written or removed now. Copies left there by a development build
//! (until 12-05; no release kept them there) stay, as ~/.cache/nova may be
//! such a link: a background that still names one is
//! known by its name as a copy of Nova's wallpaper, never drawn, so the
//! installed picture is shown at once and the next `sharpen` draws it again
//! here.
//!
//! <wallpaper> the installed picture's name (`wallpaper::Design::name`: its
//! theme's, and its design's after a +), drawn again when the screens
//! change, when an update changes the renderer (`wallpaper::VERSION`) or
//! when the theme's colors change (`Look::fingerprint`). Each of Nova's
//! wallpapers keeps the copy in use, the picture shown before it, which the
//! shell may still be reading as it moves to the new one, and the copy
//! drawn last before it in the same colors, shown again at once when the
//! screens go back (a dock and undock), until the next copy is shown. A
//! copy that could not be saved (a full
//! disk, a folder that cannot be written to) is not tried again until the
//! next login.
//!
//! The drawing runs at the lowest priority there is, in a scope of its own in
//! background.slice, where systemd-oomd can end it if memory runs short and
//! the session's own services are not charged for it.
//!
//! Only current/background points at a copy. The picks keep the installed
//! picture, `bg current` names it, the lock's backdrop is made of it and the
//! greeter shows it, so that Settings and the pickers see Nova's wallpaper as
//! the one in use, and a copy removed gives way to it at once (the shell
//! told, as it reads the picture again when the screens change).

use std::env;
use std::fs::{self, OpenOptions};
use std::io::Write;
use std::os::unix::process::CommandExt;
use std::path::{Path, PathBuf};
use std::process::{Child, Command, Stdio};
use std::thread;
use std::time::{Duration, SystemTime};

use crate::background;
use crate::error::{Error, Result};
use crate::fsutil::{self, replace_symlink};
use crate::palette::Palette;
use crate::paths::Paths;
use crate::picture::{state_folder, Folder};
use crate::wallpaper::{self, Design, Frame, Look, Size};

/// The most pixels a copy is drawn with: as many as an 8K screen (7680x4320)
/// with a 16:10 one beside it needs, 7680x4800 (37 Mpx), or an 8K screen
/// alone either way round. Drawing and saving that took 15 s of CPU (4 s
/// on 4 threads) and 144 MB at most on the P1 (12-06; 8K alone, 14 s and
/// 132 MB). Screens that would need more (past 8K, or 8K with a screen
/// wider than 21:9 or turned beside it) get a copy this large that frames
/// the row as theirs would, and scale it up a little (`Frame::within`).
const LARGEST: u64 = 7680 * 4800;

/// A copy waits this long after the background last changed before it is
/// shown, so that it does not cut short the shell's cross-fade to it.
const AFTER_A_CHANGE: Duration = Duration::from_millis(900);

fn copies(paths: &Paths) -> PathBuf {
    paths.state.join("wallpapers")
}

/// Where development builds kept the copies: a background that names a file
/// there is known as a copy by its path alone, which is never looked at.
fn old_copies(paths: &Paths) -> PathBuf {
    paths.cache.join("wallpapers")
}

/// The copies' folder, open (`picture::state_folder`): everything done in it
/// is done through it, a link planted in it never followed, and a folder
/// that is a link itself refused.
fn copies_folder(paths: &Paths) -> Result<Folder> {
    state_folder(paths, "wallpapers")
}

/// Whether the copy `file` is drawn: a regular file in the copies' folder,
/// neither a link nor in a folder reached through one.
fn drawn(paths: &Paths, file: &Path) -> bool {
    // A file there first: a copy not drawn makes no folder.
    file.parent() == Some(copies(paths).as_path())
        && fs::symlink_metadata(file).is_ok_and(|m| m.is_file())
        && file
            .file_name()
            .is_some_and(|name| copies_folder(paths).is_ok_and(|folder| folder.has_file(name)))
}

/// The copies that could not be saved in this login.
fn failed(paths: &Paths) -> PathBuf {
    paths.runtime.join("sharpen.failed")
}

fn palette_of(paths: &Paths, theme: &str) -> PathBuf {
    paths.share.join("themes").join(theme).join("colors.toml")
}

/// The screens' sizes as they stand, from Hyprland; None outside a Hyprland
/// session.
fn screens() -> Option<Vec<Size>> {
    env::var_os("HYPRLAND_INSTANCE_SIGNATURE")?;
    let out = Command::new("hyprctl")
        .args(["monitors", "-j"])
        .stdin(Stdio::null())
        .stderr(Stdio::null())
        .output()
        .ok()
        .filter(|out| out.status.success())?;
    Some(sizes(&String::from_utf8_lossy(&out.stdout))).filter(|found| !found.is_empty())
}

/// The screens' sizes, when `image` is one of Nova's wallpapers or a copy of
/// one (Hyprland is not asked otherwise).
pub fn screens_for(paths: &Paths, image: &Path) -> Option<Vec<Size>> {
    let image = original(paths, image).unwrap_or_else(|| image.to_path_buf());
    drawn_for(paths, &image)?;
    screens()
}

/// The screens `hyprctl monitors -j` lists: each one's "width" and "height"
/// in pixels, swapped by an odd "transform" (turned by 90 or 270 degrees).
fn sizes(json: &str) -> Vec<Size> {
    let mut found = Vec::new();
    let (mut depth, mut key) = (0, String::new());
    let mut fields: Vec<(String, u32)> = Vec::new();
    let mut chars = json.chars().peekable();
    while let Some(c) = chars.next() {
        match c {
            '"' => {
                let mut text = String::new();
                while let Some(c) = chars.next() {
                    match c {
                        '\\' => {
                            chars.next();
                        }
                        '"' => break,
                        _ => text.push(c),
                    }
                }
                key = text;
            }
            '{' | '[' => depth += 1,
            '}' | ']' => {
                depth -= 1;
                // A screen's object has ended.
                if c == '}' && depth == 1 {
                    let field =
                        |name: &str| fields.iter().find(|(k, _)| k == name).map(|(_, v)| *v);
                    if let (Some(w), Some(h)) = (field("width"), field("height")) {
                        if w > 0 && h > 0 {
                            found.push(if field("transform").unwrap_or(0) % 2 == 1 {
                                (h, w)
                            } else {
                                (w, h)
                            });
                        }
                    }
                    fields.clear();
                }
            }
            ':' if depth == 2 => {
                while chars.peek().is_some_and(|c| c.is_whitespace()) {
                    chars.next();
                }
                let mut number = String::new();
                while let Some(&c) = chars.peek().filter(|c| c.is_ascii_digit()) {
                    number.push(c);
                    chars.next();
                }
                if let Ok(n) = number.parse() {
                    fields.push((std::mem::take(&mut key), n));
                }
            }
            _ => {}
        }
    }
    found
}

/// The name of the wallpaper of Nova's a picture is (`Design::name`): an
/// installed wallpaper named after a theme Nova has colors for, and one of
/// its designs.
fn drawn_for(paths: &Paths, image: &Path) -> Option<String> {
    let real = fs::canonicalize(image).ok()?;
    let wallpapers = fs::canonicalize(paths.nova_wallpapers()).ok()?;
    if real.parent()? != wallpapers {
        return None;
    }
    let name = real.file_stem()?.to_str()?.to_owned();
    let (theme, _) = wallpaper::named(&name)?;
    palette_of(paths, theme).is_file().then_some(name)
}

/// A copy's file name, for the wallpaper named `wallpaper`.
fn name(wallpaper: &str, frame: Frame, look: &Look) -> String {
    let (width, height) = frame.size;
    format!(
        "{wallpaper}-{width}x{height}-{}-{}.jpg",
        frame.full,
        tag(look)
    )
}

/// What a copy is drawn from: the renderer's version and the colors.
fn tag(look: &Look) -> String {
    format!("v{}-{:016x}", wallpaper::VERSION, look.fingerprint())
}

/// The wallpaper's name, the frame and the tag a copy's file name gives.
fn parse(name: &str) -> Option<(&str, Frame, &str)> {
    let stem = name.strip_suffix(".jpg")?;
    let mut parts = stem.rsplitn(5, '-');
    let (colors, version, full, size, wallpaper) = (
        parts.next()?,
        parts.next()?,
        parts.next()?,
        parts.next()?,
        parts.next()?,
    );
    let numbered = |s: &str| !s.is_empty() && s.bytes().all(|b| b.is_ascii_digit());
    if colors.len() != 16
        || !colors.bytes().all(|b| b.is_ascii_hexdigit())
        || !version.strip_prefix('v').is_some_and(numbered)
        || !numbered(full)
        || wallpaper.is_empty()
    {
        return None;
    }
    let (w, h) = size.split_once('x')?;
    let frame = Frame {
        size: (w.parse().ok()?, h.parse().ok()?),
        full: full.parse().ok()?,
    };
    let tag = &stem[stem.len() - colors.len() - version.len() - 1..];
    Some((wallpaper, frame, tag))
}

/// The copy of one of Nova's wallpapers that screens show.
struct Redrawn {
    look: Look,
    design: Design,
    frame: Frame,
    file: PathBuf,
}

/// The frame the copy for `screens` is drawn at, or None where they show the
/// installed picture as it is: where each one shows it as a copy drawn for
/// it would be, at no more than its own pixels (`Frame::shows_installed`).
/// Past `LARGEST` pixels the copy is drawn smaller (`Frame::within`).
fn copy_frame(screens: &[Size]) -> Option<Frame> {
    if screens.iter().all(|&screen| Frame::shows_installed(screen)) {
        return None;
    }
    Frame::screens(screens).map(|frame| frame.within(LARGEST))
}

/// The copy of the wallpaper named `wallpaper` for screens framed so.
fn copy_of(paths: &Paths, wallpaper: &str, frame: Frame) -> Option<Redrawn> {
    // A palette that cannot be read draws no copy: the installed picture,
    // drawn from it when it could be, is shown.
    let (theme, design) = wallpaper::named(wallpaper)?;
    let look = Palette::load(&palette_of(paths, theme))
        .ok()
        .and_then(|palette| Look::from_palette(&palette).ok())?;
    let file = copies(paths).join(name(wallpaper, frame, &look));
    Some(Redrawn {
        look,
        design,
        frame,
        file,
    })
}

/// The Nova wallpaper `shown` is a copy of, if it is one: by its folder and
/// its name, so also when the copy is gone, and for a copy a development
/// build kept in the cache (`old_copies`, by its path alone).
pub fn original(paths: &Paths, shown: &Path) -> Option<PathBuf> {
    let folder = shown.parent()?;
    let ours = copies(paths);
    if folder != ours
        && folder != old_copies(paths)
        && fs::canonicalize(folder)
            .ok()
            .zip(fs::canonicalize(&ours).ok())
            .is_none_or(|(a, b)| a != b)
    {
        return None;
    }
    let (wallpaper, _, _) = parse(shown.file_name()?.to_str()?)?;
    fs::canonicalize(background::nova_wallpaper(paths, wallpaper)?).ok()
}

/// What to show for the background `image` on `screens`: when it is one of
/// Nova's wallpapers that they are shown a copy of, that copy if it is drawn
/// already, else what stands in for it until it is (`stand_in`); else
/// `image` itself.
pub fn sharpest(paths: &Paths, image: &Path, screens: Option<&[Size]>) -> PathBuf {
    screens
        .zip(drawn_for(paths, image))
        .and_then(|(screens, wallpaper)| {
            let copy = copy_of(paths, &wallpaper, copy_frame(screens)?)?;
            Some(if drawn(paths, &copy.file) {
                copy.file
            } else {
                stand_in(paths, image, &copy, screens)
            })
        })
        .unwrap_or_else(|| image.to_path_buf())
}

/// How far the picture framed `picture` is from the copy for `screens`, on
/// the screen it suits least: how much that screen scales it up (1 for not
/// at all) times how much larger or smaller it shows the row there than a
/// copy for that screen alone would (`Frame::screen`). The copy for them is
/// 1, or a little more where it is drawn smaller (`LARGEST`).
fn apart(picture: Frame, screens: &[Size]) -> f64 {
    let (width, height) = (f64::from(picture.size.0), f64::from(picture.size.1));
    screens
        .iter()
        .map(|&(w, h)| {
            let scale = (f64::from(w) / width).max(f64::from(h) / height);
            let row =
                f64::from(picture.full) * scale / f64::from(Frame::screen((w, h)).full.max(1));
            scale.max(1.0) * row.max(1.0 / row)
        })
        .fold(1.0, f64::max)
}

/// What the screens show while `copy`, the copy of the installed picture
/// `image` for them, is drawn: of that picture and the copies of it drawn
/// already in the same colors by the same renderer (for other screens), the
/// one closest to `copy` (`apart`, to a hundredth); of those as close, the
/// one with the fewest pixels, the installed picture before a copy as
/// large. So a newly plugged 8K screen keeps a copy drawn for a 5K one
/// rather than the installed picture, scaled up 2x, and a 5K screen is
/// shown the installed picture rather than a copy drawn for a smaller one.
fn stand_in(paths: &Paths, image: &Path, copy: &Redrawn, screens: &[Size]) -> PathBuf {
    let mut pictures = vec![(Frame::SHIPPED, image.to_path_buf())];
    let wanted = copy
        .file
        .file_name()
        .and_then(|n| n.to_str())
        .and_then(parse);
    // No folder is made for this: with none, no copy is drawn.
    let folder = Some(copies(paths))
        .filter(|folder| folder.is_dir())
        .and_then(|_| copies_folder(paths).ok());
    if let (Some((wallpaper, _, tag)), Some(folder)) = (wanted, folder) {
        let mut names: Vec<String> = folder
            .names()
            .into_iter()
            .filter_map(|n| n.into_string().ok())
            .collect();
        names.sort();
        for name in names {
            if let Some((of, frame, drawn_tag)) = parse(&name) {
                if of == wallpaper && drawn_tag == tag && folder.has_file(name.as_ref()) {
                    pictures.push((frame, copies(paths).join(&name)));
                }
            }
        }
    }
    pictures
        .into_iter()
        .min_by_key(|(frame, _)| {
            (
                (apart(*frame, screens) * 100.0).round() as u64,
                u64::from(frame.size.0) * u64::from(frame.size.1),
            )
        })
        .map_or_else(|| image.to_path_buf(), |(_, file)| file)
}

/// What current/background should be for the screens.
enum Wanted {
    /// Not one of Nova's wallpapers: nothing to do.
    Other,
    /// The installed picture.
    Installed(PathBuf),
    /// A copy of the installed picture `image`.
    Copy { copy: Redrawn, image: PathBuf },
}

/// Nova's wallpaper in use, copy or not, and its name.
fn in_use(paths: &Paths) -> Option<(PathBuf, String)> {
    let shown = fs::read_link(paths.background()).ok()?;
    let image = original(paths, &shown).unwrap_or(shown);
    let wallpaper = drawn_for(paths, &image)?;
    Some((image, wallpaper))
}

fn wanted(paths: &Paths, screens: &[Size]) -> Wanted {
    let Some((image, wallpaper)) = in_use(paths) else {
        return Wanted::Other;
    };
    match copy_frame(screens).and_then(|frame| copy_of(paths, &wallpaper, frame)) {
        Some(copy) => Wanted::Copy { copy, image },
        None => Wanted::Installed(image),
    }
}

/// Whether drawing the copy `file` failed earlier in this login.
fn failed_before(paths: &Paths, file: &Path) -> bool {
    let name = file
        .file_name()
        .and_then(|n| n.to_str())
        .unwrap_or_default();
    fs::read_to_string(failed(paths)).is_ok_and(|list| list.lines().any(|l| l == name))
}

/// The installed picture the link `link` shows a copy of, if it shows one.
pub fn behind(paths: &Paths, link: &Path) -> Option<PathBuf> {
    fs::read_link(link)
        .ok()
        .and_then(|shown| original(paths, &shown))
}

/// A copy of Nova's wallpaper that is gone, or is no longer a file of the
/// copies' folder (a link put in its place, the folder made a link, a copy
/// a development build kept in the cache), gives way to the installed
/// picture at once, until it is drawn again. The shell is told: it reads
/// the picture again when the screens change, and a file that is gone
/// would leave them black.
pub fn mend(paths: &Paths) {
    let Ok(shown) = fs::read_link(paths.background()) else {
        return;
    };
    let Some(image) = original(paths, &shown) else {
        return;
    };
    if drawn(paths, &shown) {
        return;
    }
    show_instead(paths, &shown, &image);
}

/// Shows `picture` now in place of `shown`, if current/background still
/// names that, and tells the shell, waiting for it.
fn show_instead(paths: &Paths, shown: &Path, picture: &Path) {
    let told = {
        let Ok(_lock) = fsutil::lock(&paths.lock_file()) else {
            return;
        };
        if !fs::read_link(paths.background()).is_ok_and(|now| now == shown)
            || replace_symlink(picture, &paths.background()).is_err()
        {
            return;
        }
        tell_shell(picture)
    };
    if let Some(mut shell) = told {
        let _ = shell.wait();
    }
}

/// Tells the shell to show `picture` in place of the picture it is drawn
/// from, or the other way round, without waiting for it: at once, with no
/// band, as the same picture. Called with the theme's lock held, so that a
/// switch made after this reaches the shell after it, as `theme::set` does.
fn tell_shell(picture: &Path) -> Option<Child> {
    Command::new("nova-shell")
        .args(["-q", "background", "swap"])
        .arg(picture)
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .spawn()
        .ok()
}

/// Starts a `nova-theme sharpen` for `screens`, on its own, when the
/// background in use is one of Nova's wallpapers that is not yet shown drawn
/// for them, showing meanwhile what is closest to the copy for them
/// (`stand_in`). It outlives this command, which does not wait for it. Says
/// why nothing was started, when `say`.
pub fn start(paths: &Paths, screens: Option<Vec<Size>>, say: bool) {
    let tell = |what: &str| {
        if say {
            println!("{what}");
        }
    };
    mend(paths);
    let Some(screens) = screens.filter(|s| !s.is_empty()) else {
        tell("not in a Hyprland session, or the background is not one of Nova's wallpapers");
        return;
    };
    let shown = fs::read_link(paths.background()).ok();
    let (target, drawn) = match wanted(paths, &screens) {
        Wanted::Other => {
            return tell("the background is not one of Nova's wallpapers");
        }
        Wanted::Installed(image) => {
            if shown.as_ref() == Some(&image) {
                return tell("the screens show the installed picture as it is");
            }
            (image, true)
        }
        Wanted::Copy { copy, image } => {
            if shown.as_ref() == Some(&copy.file) {
                return tell(&format!("{} is shown already", copy.file.display()));
            }
            let drawn = drawn(paths, &copy.file);
            if let (false, Some(shown)) = (drawn, &shown) {
                let meanwhile = stand_in(paths, &image, &copy, &screens);
                if meanwhile != *shown {
                    show_instead(paths, shown, &meanwhile);
                    tell(&format!("showing {} meanwhile", meanwhile.display()));
                }
            }
            if failed_before(paths, &copy.file) {
                return tell(&format!(
                    "{} could not be saved earlier: not tried again until the next login",
                    copy.file.display()
                ));
            }
            (copy.file, drawn)
        }
    };
    let Ok(engine) = env::current_exe() else {
        return;
    };
    let mut sharpen = in_background_slice(&engine);
    sharpen.arg("sharpen");
    sharpen.args(screens.iter().map(|(w, h)| format!("{w}x{h}")));
    let started = sharpen
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .process_group(0)
        .spawn();
    match started {
        Ok(_) if drawn => tell(&format!("showing {}", target.display())),
        Ok(_) => tell(&format!("drawing {} in the background", target.display())),
        Err(e) => tell(&format!("could not start nova-theme sharpen: {e}")),
    }
}

/// `engine`, to run in a scope of its own in background.slice (systemd-run
/// makes it and then runs the command in it, as itself), or as it is where
/// systemd makes no scope, which a first, empty scope tells.
fn in_background_slice(engine: &Path) -> Command {
    const RUN: [&str; 6] = [
        "--user",
        "--scope",
        "--quiet",
        "--collect",
        "--slice=background.slice",
        "--description=Nova's wallpaper drawn at the screens' size",
    ];
    let scoped = Command::new("systemd-run")
        .args(RUN)
        .args(["--", "true"])
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .status()
        .is_ok_and(|status| status.success());
    if !scoped {
        return Command::new(engine);
    }
    let mut run = Command::new("systemd-run");
    run.args(RUN).arg("--").arg(engine);
    run
}

/// `sharpen <width>x<height>...`: the Nova wallpaper in use drawn for the
/// screens if it has not been yet, and shown in place of the one shown;
/// with the background no longer that wallpaper by then, nothing. The
/// screens are Hyprland's as they are when its turn comes, and Hyprland is
/// asked again once the copy is drawn: screens changed meanwhile have it
/// drawn for them instead, or the installed picture shown, never a copy for
/// screens that are gone. The sizes given stand for them outside Hyprland.
/// While one draws, one more waits; any other started then ends at once,
/// leaving it to the one waiting. The drawing runs at the lowest priority:
/// the session never waits for it.
pub fn sharpen(paths: &Paths, given: &[Size]) -> Result<()> {
    // Screens that keep changing (a dock's displays waking one by one)
    // have it drawn a few times at most: the `sharpen` their last change
    // starts draws it for them.
    const MOST_DRAWS: u32 = 3;
    // One drawing at a time, and one waiting for its turn: it reads the
    // screens and the background once its turn comes, so another started
    // meanwhile (quick switches, screens waking one by one, while a drawing
    // starves at idle priority) would draw nothing that one does not, and
    // leaves it to it.
    let Some(waiting) = fsutil::try_lock(&paths.runtime.join("sharpen.waiting"))? else {
        println!(
            "another sharpen is waiting for its turn: it draws for the screens as they are then"
        );
        return Ok(());
    };
    let _turn = fsutil::lock(&paths.runtime.join("sharpen.lock"))?;
    drop(waiting);
    if in_use(paths).is_none() {
        println!("the background is not one of Nova's wallpapers: nothing to draw");
        return Ok(());
    }
    let screens_now = || {
        Some(screens().unwrap_or_else(|| given.to_vec()))
            .filter(|screens| !screens.is_empty())
            .ok_or_else(|| Error::new("no screens"))
    };
    let mut screens = screens_now()?;
    let mut draws = 0;
    let target = loop {
        let target = match wanted(paths, &screens) {
            Wanted::Other => {
                println!("the background is not one of Nova's wallpapers: nothing to draw");
                return Ok(());
            }
            Wanted::Installed(image) => image,
            Wanted::Copy { copy, .. } => {
                if !drawn(paths, &copy.file) {
                    if failed_before(paths, &copy.file) {
                        println!(
                            "{} could not be saved earlier: not tried again until the next login",
                            copy.file.display()
                        );
                        return Ok(());
                    }
                    if draws == MOST_DRAWS {
                        println!("the screens keep changing: nothing to show");
                        return Ok(());
                    }
                    draws += 1;
                    if let Err(e) = at_idle(|| draw(paths, &copy)) {
                        remember_failed(paths, &copy.file);
                        return Err(e);
                    }
                }
                copy.file
            }
        };
        if let Some(age) = fs::symlink_metadata(paths.background())
            .and_then(|m| m.modified())
            .ok()
            .and_then(|changed| SystemTime::now().duration_since(changed).ok())
        {
            thread::sleep(AFTER_A_CHANGE.saturating_sub(age));
        }
        let now = screens_now()?;
        if copy_frame(&now) == copy_frame(&screens) {
            break target;
        }
        screens = now;
    };

    let told = {
        let _lock = fsutil::lock(&paths.lock_file())?;
        let still = match wanted(paths, &screens) {
            Wanted::Other => None,
            Wanted::Installed(image) => Some(image),
            Wanted::Copy { copy, .. } => Some(copy.file),
        };
        if still.as_ref() != Some(&target) {
            println!("the background changed meanwhile: nothing to show");
            return Ok(());
        }
        let before = fs::read_link(paths.background()).ok();
        if before.as_ref() == Some(&target) {
            println!("{} is shown already", target.display());
            return Ok(());
        }
        replace_symlink(&target, &paths.background())?;
        // The copy shown until now stays until the next one is shown: the
        // shell reads it again until it has moved to this one.
        prune(paths, &target, before.as_deref());
        tell_shell(&target)
    };
    if let Some(mut shell) = told {
        let _ = shell.wait();
    }
    // The greeter and the lock's backdrop show the installed picture, a copy
    // shown or not (`behind`), so they stay as they are.
    println!("showing {}", target.display());
    Ok(())
}

/// Draws a copy and saves it, in the copies' folder opened first.
fn draw(paths: &Paths, copy: &Redrawn) -> Result<()> {
    let folder = copies_folder(paths)?;
    let name = copy.file.file_name().unwrap_or_default();
    let pixels = wallpaper::render(&copy.look, copy.frame, copy.design);
    wallpaper::save(
        &folder,
        name,
        copy.frame.size,
        pixels,
        copy.look.jpeg_quality(),
        wallpaper::Saving::Leanest,
    )
}

/// Notes a copy that could not be saved, so that it is not tried again on
/// every switch until the next login (the runtime folder goes with it).
fn remember_failed(paths: &Paths, file: &Path) {
    let name = file
        .file_name()
        .and_then(|n| n.to_str())
        .unwrap_or_default();
    let _ = fs::create_dir_all(&paths.runtime);
    if let Ok(mut list) = OpenOptions::new()
        .create(true)
        .append(true)
        .open(failed(paths))
    {
        let _ = writeln!(list, "{name}");
    }
}

#[repr(C)]
struct SchedParam {
    priority: i32,
}

extern "C" {
    fn sched_setscheduler(pid: i32, policy: i32, param: *const SchedParam) -> i32;
    fn syscall(number: i64, ...) -> i64;
}

const SCHED_IDLE: i32 = 5;
#[cfg(target_arch = "x86_64")]
const SYS_IOPRIO_SET: Option<i64> = Some(251);
#[cfg(target_arch = "aarch64")]
const SYS_IOPRIO_SET: Option<i64> = Some(30);
#[cfg(not(any(target_arch = "x86_64", target_arch = "aarch64")))]
const SYS_IOPRIO_SET: Option<i64> = None;
/// ioprio_set's "this thread", and the idle class (3) as its value has it.
const IOPRIO_WHO_PROCESS: i64 = 1;
const IOPRIO_IDLE: i64 = 3 << 13;

/// Runs `work` at the lowest priority there is, for the processor
/// (SCHED_IDLE) and for the disk (the idle I/O class), in a thread of its
/// own: the threads it starts and the programs it runs (vips) take that
/// priority from it, while this thread keeps its own, so that it never holds
/// the theme's lock at the lowest priority (a switch would wait on it under
/// load).
fn at_idle<T: Send>(work: impl FnOnce() -> T + Send) -> T {
    thread::scope(|scope| {
        scope
            .spawn(|| {
                // SAFETY: plain calls on this thread (0 is the caller); at
                // worst they change nothing.
                unsafe {
                    sched_setscheduler(0, SCHED_IDLE, &SchedParam { priority: 0 });
                    if let Some(number) = SYS_IOPRIO_SET {
                        syscall(number, IOPRIO_WHO_PROCESS, 0i64, IOPRIO_IDLE);
                    }
                }
                work()
            })
            .join()
    })
    .unwrap_or_else(|panic| std::panic::resume_unwind(panic))
}

/// Removes the copies that will not be shown again: the other copies of
/// `shown`'s wallpaper (for other screens, other colors, another renderer),
/// and those of wallpapers Nova no longer has. Never the one in use, nor the
/// one shown `before` it, nor, when a copy is shown, the copy of it drawn
/// last before that one in the same colors: the screens it was drawn for
/// may come back (a dock and undock), and another picture may have stood
/// in for it while this one was drawn (`stand_in`), so that it was not the
/// one shown before.
fn prune(paths: &Paths, shown: &Path, before: Option<&Path>) {
    let Ok(folder) = copies_folder(paths) else {
        return;
    };
    let shown_name = shown
        .file_name()
        .and_then(|n| n.to_str())
        .filter(|_| shown.parent() == Some(copies(paths).as_path()));
    let current = shown_name.and_then(parse);
    let mut names: Vec<String> = folder
        .names()
        .into_iter()
        .filter_map(|n| n.into_string().ok())
        .collect();
    names.sort();
    let last = current.and_then(|(wallpaper, _, tag)| {
        names
            .iter()
            .filter(|name| {
                Some(name.as_str()) != shown_name
                    && parse(name).is_some_and(|(of, _, t)| of == wallpaper && t == tag)
            })
            .filter_map(|name| {
                let meta = folder.look(name.as_ref()).ok()??;
                meta.is_file()
                    .then_some((meta.modified().ok()?, name.as_str()))
            })
            .max()
            .map(|(_, name)| name)
    });
    let wallpaper_shown = current
        .map(|(wallpaper, _, _)| wallpaper.to_owned())
        .or_else(|| {
            // The installed picture is shown again: its copies go.
            drawn_for(paths, shown)
        });
    for name in stale(&names, wallpaper_shown.as_deref(), |wallpaper| {
        background::nova_wallpaper(paths, wallpaper).is_some()
    }) {
        let file = copies(paths).join(name);
        if file != shown && Some(file.as_path()) != before && Some(name) != last {
            let _ = folder.remove(name.as_ref());
        }
    }
}

/// Of the files `names`, those not to keep: the copies of `wallpaper` (the
/// picture in use, whose copies in use and shown before are kept by the
/// caller), copies of a wallpaper Nova `has` not now, and what a
/// drawing cut short left (`wallpaper::save`'s hidden `.<copy>.<number>.jpg`,
/// or `.ppm` of an older Nova's; one drawing at a time, so none is still
/// being written). No other file: one put there is not Nova's to remove.
fn stale<'a>(
    names: &'a [String],
    wallpaper: Option<&str>,
    has: impl Fn(&str) -> bool,
) -> Vec<&'a str> {
    let cut_short = |name: &str| {
        name.strip_prefix('.')
            .and_then(|n| n.strip_suffix(".ppm").or_else(|| n.strip_suffix(".jpg")))
            .and_then(|n| n.rsplit_once('.'))
            .is_some_and(|(copy, number)| {
                !number.is_empty()
                    && number.bytes().all(|b| b.is_ascii_digit())
                    && parse(copy).is_some()
            })
    };
    names
        .iter()
        .filter_map(|name| {
            if cut_short(name) {
                return Some(name.as_str());
            }
            let (of, _, _) = parse(name)?;
            (wallpaper == Some(of) || !has(of)).then_some(name.as_str())
        })
        .collect()
}

/// `sharpen` with no size: the screens' size from Hyprland, and a `sharpen`
/// for it started on its own, saying what it does. With no background set
/// (before the first theme is) there is nothing to draw, which is no error.
pub fn sharpen_now(paths: &Paths) -> Result<()> {
    let Ok(shown) = fs::read_link(paths.background()) else {
        println!("no background is set (see nova theme set): nothing to draw");
        return Ok(());
    };
    start(paths, screens_for(paths, &shown), true);
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    const HYPRCTL: &str = r#"[{
    "id": 0,
    "name": "eDP-1",
    "width": 3840,
    "height": 2400,
    "activeWorkspace": {"id": 2, "name": "2"},
    "reserved": [0, 26, 0, 0],
    "scale": 1.6,
    "transform": 0,
    "availableModes": ["3840x2400@60.00Hz"]
},{
    "id": 1,
    "name": "DP-2",
    "description": "a \"quoted\" {name}",
    "width": 3440,
    "height": 1440,
    "transform": 0
}]"#;

    #[test]
    fn the_screens_are_read_from_hyprctl() {
        assert_eq!(sizes(HYPRCTL), [(3840, 2400), (3440, 1440)]);
        let laptop = HYPRCTL.split(",{").next().unwrap().to_owned() + "]";
        assert_eq!(sizes(&laptop), [(3840, 2400)]);
        // Turned on its side, it is taller than wide.
        let turned = laptop.replace("\"transform\": 0", "\"transform\": 1");
        assert_eq!(sizes(&turned), [(2400, 3840)]);
        assert_eq!(sizes("[]"), []);
        assert_eq!(sizes("not json"), []);
    }

    fn look(colors: &str) -> Look {
        Look::from_palette(&Palette::from_text(colors)).unwrap()
    }

    #[test]
    fn a_copys_name_says_what_it_is_drawn_from() {
        let night = look("mode = \"dark\"\nbackground = \"#1a1b26\"\naccent = \"#7aa2f7\"\n");
        let frame = Frame::screen((2560, 1600));
        let name = name("tokyo-night", frame, &night);
        let (wallpaper, read, tag) = parse(&name).unwrap();
        assert_eq!((wallpaper, read), ("tokyo-night", frame));
        assert_eq!(tag, super::tag(&night));
        assert!(tag.starts_with(&format!("v{}-", wallpaper::VERSION)));
        // Other colors, other screens: another copy.
        let other = look("mode = \"dark\"\nbackground = \"#1a1b26\"\naccent = \"#bb9af7\"\n");
        assert_ne!(super::name("tokyo-night", frame, &other), name);
        assert_ne!(
            super::name("tokyo-night", Frame::screen((1920, 1080)), &night),
            name
        );
        // The same size, framed for other screens.
        let wider = Frame {
            size: (2560, 1600),
            full: 2150,
        };
        assert_ne!(super::name("tokyo-night", wider, &night), name);
        assert_eq!(
            parse(&super::name("tokyo-night", wider, &night)).unwrap().1,
            wider
        );
        // Each design's copy is a copy of its own wallpaper, a theme with a -
        // in its name included.
        for design in Design::ALL {
            let wallpaper = design.name("catppuccin-latte");
            let copy = super::name(&wallpaper, frame, &night);
            assert_eq!(parse(&copy).unwrap().0, wallpaper);
            assert_eq!(
                wallpaper::named(parse(&copy).unwrap().0),
                Some(("catppuccin-latte", design))
            );
        }
        // The same colors, the same copy.
        assert_eq!(
            super::name(
                "tokyo-night",
                frame,
                &look("mode = \"dark\"\nbackground = \"#1a1b26\"\naccent = \"#7aa2f7\"\n")
            ),
            name
        );
        for odd in [
            "nord.jpg",
            "nord-2560x1600.jpg",
            "nord-2560x1600-v2-0123456789abcdef.jpg",
            "nord-axb-1600-v2-0123456789abcdef.jpg",
            "nord-1x1-1-v2-0123.jpg",
            "nord-1x1-x-v2-0123456789abcdef.jpg",
            "-1x1-1-v2-0123456789abcdef.jpg",
            "nord-1x1-1-2-0123456789abcdef.jpg",
            ".nord-1x1-1-v2-0123456789abcdef.jpg.4242.jpg",
        ] {
            assert_eq!(parse(odd), None, "{odd}");
        }
    }

    #[test]
    fn a_copy_is_kept_for_each_wallpaper_and_only_the_one_in_use_for_its_own() {
        let names: Vec<String> = [
            "nord-2560x1600-1600-v2-00000000000000aa.jpg",
            "nord+wave-2560x1600-1600-v2-00000000000000aa.jpg",
            "nord-1920x1080-1200-v2-00000000000000aa.jpg",
            "nord-2560x1600-1600-v1-00000000000000bb.jpg",
            "white-2560x1600-1600-v1-00000000000000cc.jpg",
            "gone-2560x1600-1600-v2-00000000000000dd.jpg",
            ".nord-2560x1600-1600-v2-00000000000000ee.jpg.77.jpg",
            ".white-2560x1600-1600-v2-00000000000000ff.jpg.78.ppm",
            // The user's own, the folder linked to one of theirs: kept.
            ".bashrc",
            ".nord.jpg.77.jpg",
            ".nord-2560x1600-1600-v2-00000000000000ee.jpg.x.jpg",
            ".nord-2560x1600-1600-v2-00000000000000ee.jpg.77.png",
            "notes.txt",
        ]
        .map(String::from)
        .to_vec();
        let has = |wallpaper: &str| wallpaper != "gone";
        // Nord's copies go (the caller keeps the one in use), Nord's wave's
        // and White's stay for when they are set again.
        assert_eq!(
            stale(&names, Some("nord"), has),
            [
                "nord-2560x1600-1600-v2-00000000000000aa.jpg",
                "nord-1920x1080-1200-v2-00000000000000aa.jpg",
                "nord-2560x1600-1600-v1-00000000000000bb.jpg",
                "gone-2560x1600-1600-v2-00000000000000dd.jpg",
                ".nord-2560x1600-1600-v2-00000000000000ee.jpg.77.jpg",
                ".white-2560x1600-1600-v2-00000000000000ff.jpg.78.ppm",
            ]
        );
        assert_eq!(
            stale(&names, None, has),
            [
                "gone-2560x1600-1600-v2-00000000000000dd.jpg",
                ".nord-2560x1600-1600-v2-00000000000000ee.jpg.77.jpg",
                ".white-2560x1600-1600-v2-00000000000000ff.jpg.78.ppm",
            ]
        );
    }

    #[test]
    fn screens_the_installed_picture_serves_get_no_copy() {
        // Each screen shows it at no more than its own pixels, the row whole.
        for screens in [
            &[wallpaper::SHIPPED][..],
            &[(3840, 2160)],
            &[(3840, 2400), (3440, 1440)],
            &[(2560, 1440)],
            &[(2560, 1600), (1920, 1080)],
            &[(1920, 1200), (1920, 1200)],
            &[(3440, 1440)],
            &[(2560, 1080)],
            &[(1600, 1200)],
            &[(1366, 768)],
        ] {
            assert_eq!(copy_frame(screens), None, "{screens:?}");
        }
        // More pixels than it has, or a shape it shows the row cut off in.
        for (screens, size, full) in [
            (&[(5120, 2880)][..], (5120, 2880), 3200),
            (&[(6016, 3384)], (6016, 3384), 3760),
            (&[(7680, 4320)], (7680, 4320), 4800),
            (&[(5120, 1440)], (5120, 1440), 2160),
            (&[(3840, 1080)], (3840, 1080), 1620),
            (&[(2560, 1440), (5120, 2880)], (5120, 2880), 3200),
        ] {
            assert_eq!(
                copy_frame(screens),
                Some(Frame { size, full }),
                "{screens:?}"
            );
        }
        let turned = copy_frame(&[(1080, 1920)]).unwrap();
        assert_eq!(turned.size, (1080, 1920));
        assert!(turned.full < 1920);
    }

    #[test]
    fn an_8k_screen_with_a_16_10_one_has_its_copy_drawn_at_their_size() {
        // The P1 beside it sees the copy as tall as 8K is wide at 16:10: it
        // was 7680x4800, past the 7680x4320 the cap allowed, and the 8K
        // screen showed the installed picture scaled up 2x.
        for beside in [(3840, 2400), (2560, 1600), (1920, 1200), (1280, 800)] {
            assert_eq!(
                copy_frame(&[(7680, 4320), beside]),
                Some(Frame {
                    size: (7680, 4800),
                    full: 4800
                }),
                "{beside:?}"
            );
        }
        // Screens that would need more: a copy as large as the cap allows,
        // framed as theirs would be, which they scale up a little.
        for screens in [
            &[(15360, 8640)][..],
            &[(7680, 4320), (5120, 1440)],
            &[(7680, 4320), (2400, 3840)],
        ] {
            let full = Frame::screens(screens).unwrap();
            let drawn = copy_frame(screens).unwrap();
            let (w, h) = drawn.size;
            assert!(u64::from(w) * u64::from(h) <= LARGEST, "{screens:?}");
            assert!(
                u64::from(w) * u64::from(h) > LARGEST * 99 / 100,
                "{screens:?}"
            );
            let k = f64::from(drawn.full) / f64::from(full.full);
            assert!((f64::from(w) / f64::from(full.size.0) - k).abs() < 0.01);
            assert!((f64::from(h) / f64::from(full.size.1) - k).abs() < 0.01);
        }
    }
}
