//! Backgrounds, and which one each theme uses.
//!
//! Offered: Nova's wallpapers (/usr/share/nova/wallpapers/, three drawn for
//! each theme: <theme>.jpg, its own, and <theme>+wave.jpg and
//! <theme>+depth.jpg, wallpaper::Design; the theme's three first), the
//! theme's own backgrounds
//! (the wordmark rendered in its palette), and the user's pictures in
//! ~/Pictures/Wallpapers, where `bg add` and the desktop portal's "Set as
//! Background" copy them. Pictures in ~/.config/nova/backgrounds/<theme>/ (for
//! that theme) and ~/.config/nova/backgrounds/ (for every theme), the places of
//! Nova before, are offered too.
//!
//! A theme remembers the background picked for it. A theme with no pick of its
//! own uses the latest shared picture picked, so a photo stays put across theme
//! switches; failing that, Nova's wallpaper drawn for it (<theme>.jpg), or
//! its wordmark. Picking one of Nova's wallpapers is a pick for the theme
//! alone; picking one of the three drawn for the theme in use also lets go of
//! the shared picture, so that every theme shows its own again. Nova's
//! wallpaper is shown drawn again at the screens' size where it has been
//! (crate::sharp), and picked as itself.

use std::env;
use std::fs;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};

use crate::backdrop;
use crate::error::{bail, Context, Error, Result};
use crate::fsutil::{self, images_in, is_image, remove_if_present, replace_symlink};
use crate::kind;
use crate::paths::Paths;
use crate::picker;
use crate::picture::{self, Links, Picture};
use crate::sharp;
use crate::theme;
use crate::wallpaper::{self, Design};

fn by_theme(paths: &Paths) -> PathBuf {
    paths.state.join("backgrounds/by-theme")
}

fn shared(paths: &Paths) -> PathBuf {
    paths.state.join("backgrounds/shared")
}

fn current_theme(paths: &Paths) -> Result<String> {
    theme::current(paths).ok_or_else(|| Error::new("no theme is set yet (see nova theme set)"))
}

/// The background last picked for `theme`, else the latest shared pick.
fn chosen(paths: &Paths, theme: &str) -> Option<PathBuf> {
    [by_theme(paths).join(theme), shared(paths)]
        .iter()
        .filter_map(|link| fs::read_link(link).ok())
        .find(|target| target.is_file())
}

/// The wallpaper of Nova's named `name` (wallpaper::Design::name), if there
/// is one.
pub fn nova_wallpaper(paths: &Paths, name: &str) -> Option<PathBuf> {
    images_in(&paths.nova_wallpapers())
        .into_iter()
        .find(|image| image.file_stem().is_some_and(|stem| *stem == *name))
}

/// Nova's wallpaper drawn for `theme`, its own, if it has one.
pub fn made_for(paths: &Paths, theme: &str) -> Option<PathBuf> {
    nova_wallpaper(paths, theme)
}

/// The wallpapers of Nova's drawn for `theme`, one for each design it has,
/// its own first.
fn all_made_for(paths: &Paths, theme: &str) -> Vec<PathBuf> {
    Design::ALL
        .iter()
        .filter_map(|design| nova_wallpaper(paths, &design.name(theme)))
        .collect()
}

/// Nova's wallpapers, each theme's together, its own first (by name, a +
/// would come before it).
fn nova_wallpapers(paths: &Paths) -> Vec<PathBuf> {
    let mut all = images_in(&paths.nova_wallpapers());
    all.sort_by_cached_key(|image| {
        let name = image
            .file_stem()
            .and_then(|stem| stem.to_str())
            .unwrap_or_default();
        match wallpaper::named(name) {
            Some((theme, design)) => {
                let place = Design::ALL.iter().position(|d| *d == design);
                (theme.to_owned(), place.unwrap_or(0), String::new())
            }
            None => (name.to_owned(), usize::MAX, name.to_owned()),
        }
    });
    all
}

/// The background `theme` shows: its pick, the shared pick, or Nova's
/// wallpaper drawn for it. None leaves it the wordmark.
pub fn for_theme(paths: &Paths, theme: &str) -> Option<PathBuf> {
    chosen(paths, theme).or_else(|| made_for(paths, theme))
}

/// Who a background offered is from.
#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum Origin {
    Nova,
    User,
}

impl Origin {
    pub fn word(self) -> &'static str {
        match self {
            Origin::Nova => "nova",
            Origin::User => "user",
        }
    }
}

/// A background offered: the path it is offered by, whose it is, and the
/// file it is, links followed.
pub struct Offered {
    pub image: PathBuf,
    pub origin: Origin,
    pub file: PathBuf,
}

/// Every background offered for the current theme, in display order: Nova's
/// three wallpapers for it, its own first, the theme's own backgrounds,
/// Nova's others, then the user's. A picture reached by two paths is offered
/// once. One whose path or file holds a control character is not offered
/// (fsutil::printable): a link an app put in Wallpapers names any file it
/// likes, and a tab or a line break in that file's path would add columns
/// or rows of the app's to `bg list --thumbnails`, which the shell decodes.
pub fn offered(paths: &Paths) -> Result<Vec<Offered>> {
    let theme = current_theme(paths)?;
    let user = paths.config.join("backgrounds");
    let own = all_made_for(paths, &theme);
    let mut all: Vec<(PathBuf, Origin)> = Vec::new();
    all.extend(own.iter().map(|image| (image.clone(), Origin::Nova)));
    let nova = images_in(&paths.theme().join("backgrounds"))
        .into_iter()
        .chain(
            nova_wallpapers(paths)
                .into_iter()
                .filter(|image| !own.contains(image)),
        );
    all.extend(nova.map(|image| (image, Origin::Nova)));
    let mine = [user.join(&theme), user, paths.wallpapers()]
        .into_iter()
        .flat_map(|dir| images_in(&dir));
    all.extend(mine.map(|image| (image, Origin::User)));
    let mut seen: Vec<PathBuf> = Vec::new();
    Ok(all
        .into_iter()
        .filter_map(|(image, origin)| {
            let file = fs::canonicalize(&image).unwrap_or_else(|_| image.clone());
            if !fsutil::printable(&image) || !fsutil::printable(&file) || seen.contains(&file) {
                return None;
            }
            seen.push(file.clone());
            Some(Offered {
                image,
                origin,
                file,
            })
        })
        .collect())
}

pub fn list(paths: &Paths) -> Result<Vec<PathBuf>> {
    Ok(offered(paths)?
        .into_iter()
        .map(|offered| offered.image)
        .collect())
}

/// `bg list --thumbnails`: each background, its thumbnail (made where it is
/// missing; empty where none can be), whose it is ("nova" or
/// "user"), the file it is, as `bg current` prints the one in use, and its
/// tile's thumbnail, smaller, for Settings' tiles (picker::with_tiles);
/// tab-separated.
pub fn list_with_thumbnails(paths: &Paths) -> Result<Vec<String>> {
    let offered = offered(paths)?;
    let images: Vec<PathBuf> = offered.iter().map(|o| o.image.clone()).collect();
    let shown = picker::with_tiles(paths, &images);
    Ok(offered
        .iter()
        .zip(shown)
        .map(|(offered, shown)| {
            format!(
                "{}\t{}\t{}\t{}\t{}",
                offered.image.display(),
                picker::shown(&shown.thumbnail),
                offered.origin.word(),
                offered.file.display(),
                picker::shown(&shown.tile)
            )
        })
        .collect())
}

/// The background in use. A copy of Nova's wallpaper drawn for the screens
/// (crate::sharp) is that wallpaper: the one offered and picked, also when
/// the copy is gone.
pub fn current(paths: &Paths) -> Option<PathBuf> {
    sharp::behind(paths, &paths.background()).or_else(|| fs::canonicalize(paths.background()).ok())
}

/// An image path as it should be stored: absolute, and through current/theme
/// when it lies inside the applied render, so it survives the next one.
fn stored_path(paths: &Paths, image: &Path) -> Result<PathBuf> {
    let absolute = if image.is_absolute() {
        image.to_path_buf()
    } else {
        env::current_dir()?.join(image)
    };
    let resolved = fs::canonicalize(&absolute).context(image.display())?;
    if !resolved.is_file() || !is_image(&resolved) {
        bail!("{}: not an image Nova can show", image.display());
    }
    if let Ok(render) = fs::canonicalize(paths.theme()) {
        if let Ok(inside) = resolved.strip_prefix(&render) {
            return Ok(paths.theme().join(inside));
        }
    }
    Ok(absolute)
}

pub fn set(paths: &Paths, image: &Path) -> Result<()> {
    let theme = current_theme(paths)?;
    let image = stored_path(paths, image)?;
    let image = sharp::original(paths, &image).unwrap_or(image);
    // Shown, Nova's wallpaper drawn for the screens if it has been; picked,
    // the wallpaper itself. Hyprland is asked for the screens only for one
    // of Nova's wallpapers, and before the lock is taken.
    let screens = sharp::screens_for(paths, &image);
    let shown = sharp::sharpest(paths, &image, screens.as_deref());
    // An adaptive theme takes its colors from its background, so a new one
    // is the theme set again: the pick is kept here, and `theme::set` brings
    // the photo and its colors in together.
    let adaptive = theme::is_adaptive(paths);
    {
        let _lock = fsutil::lock(&paths.lock_file())?;
        if !adaptive {
            replace_symlink(&shown, &paths.background())?;
        }
        let picks = by_theme(paths);
        fs::create_dir_all(&picks).context(picks.display())?;
        replace_symlink(&image, &picks.join(&theme))?;
        let novas = image.starts_with(paths.nova_wallpapers());
        let theme_specific = novas
            || image.starts_with(paths.theme())
            || image.starts_with(paths.config.join("backgrounds").join(&theme));
        if !theme_specific {
            replace_symlink(&image, &shared(paths))?;
        } else if novas && all_made_for(paths, &theme).contains(&image) {
            remove_if_present(&shared(paths)).context(shared(paths).display())?;
        }
    }
    if adaptive {
        return theme::set(paths, &theme);
    }

    let resolved = fs::canonicalize(&shown).context(shown.display())?;
    let _ = Command::new("nova-shell")
        .args(["-q", "background", "set"])
        .arg(&resolved)
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .status();
    // The lock's backdrop, then the greeter, which shows the same background
    // and mirrors the backdrop with it.
    {
        let _lock = fsutil::lock(&paths.lock_file())?;
        let _ = backdrop::make(paths);
    }
    let _ = Command::new("nova-theme-apply").arg("greeter").status();
    sharp::start(paths, screens, false);
    Ok(())
}

/// The position of the background in use within `images`.
fn position(paths: &Paths, images: &[PathBuf]) -> Option<usize> {
    let current = current(paths)?;
    images
        .iter()
        .position(|i| fs::canonicalize(i).is_ok_and(|i| i == current))
}

/// `bg add [--set] [--no-symlinks] <image>...`: copies each picture into
/// ~/Pictures/Wallpapers, where the pickers offer it, under its own name; one
/// there already is left where it is, a file of the same name and bytes is
/// taken for the same picture, and another of the same name is never written
/// over (the copy is "name (2).jpg"). Returns where each one is now. Each is
/// opened once and copied from that open file: a regular file that begins as
/// a picture does, of at most 256 MB, and with `Links::Refuse` (an app's,
/// through the desktop portal) one reached through no link, into a
/// Wallpapers folder that is no link either (picture.rs). Nothing is copied
/// unless every one is such a picture.
pub fn add(paths: &Paths, images: &[&Path], links: Links) -> Result<Vec<PathBuf>> {
    let mut opened = Vec::with_capacity(images.len());
    for image in images {
        if !kind::named(image) {
            bail!("{}: not a picture Nova can show", image.display());
        }
        opened.push(picture::open(image, links)?);
    }
    keep(paths, opened, links)
}

/// `bg add --stdin`: as add(), for a picture open already (the desktop
/// portal's, opened once, whose folder its card named), under the name of
/// the file it is.
pub fn add_open(paths: &Paths, picture: Picture, links: Links) -> Result<PathBuf> {
    if !kind::named(&picture.real) {
        bail!("{}: not a picture Nova can show", picture.real.display());
    }
    let mut kept = keep(paths, vec![picture], links)?;
    Ok(kept.remove(0))
}

/// The pictures, open, in the Wallpapers folder: copied there, or left
/// where they are when they are in it already.
fn keep(paths: &Paths, opened: Vec<Picture>, links: Links) -> Result<Vec<PathBuf>> {
    let dir = paths.wallpapers();
    let folder = picture::Folder::open(&dir, links)?;
    let mut kept = Vec::with_capacity(opened.len());
    for picture in opened {
        if fs::canonicalize(&dir).is_ok_and(|dir| picture.real.parent() == Some(&dir)) {
            kept.push(dir.join(picture.real.file_name().unwrap_or_default()));
            continue;
        }
        kept.push(picture.copy_into(&folder)?);
    }
    Ok(kept)
}

pub fn next(paths: &Paths) -> Result<()> {
    let images = list(paths)?;
    if images.is_empty() {
        bail!("no backgrounds to switch between");
    }
    let next = position(paths, &images).map_or(0, |i| (i + 1) % images.len());
    set(paths, &images[next])
}

/// Opens the background picker and applies the choice.
pub fn pick(paths: &Paths) -> Result<()> {
    let images = list(paths)?;
    let selected = position(paths, &images).map(|i| images[i].clone());
    let options = picker::Options {
        labels: false,
        filterable: false,
    };
    match picker::pick(paths, &images, selected.as_deref(), options)? {
        Some(choice) => set(paths, &choice),
        None => Ok(()),
    }
}
