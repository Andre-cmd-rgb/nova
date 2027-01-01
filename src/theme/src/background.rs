//! Backgrounds, and which one each theme uses.
//!
//! Offered are Nova's wallpapers (/usr/share/nova/wallpapers: <theme>.jpg, a
//! theme's own, and <theme>+<design>.jpg, the others drawn in its colors), the
//! theme's own backgrounds (the wordmark among them), and the user's pictures
//! in ~/Pictures/Wallpapers.
//!
//! A theme remembers the background picked for it. Without a pick it uses the
//! latest picture of the user's picked for any, so a photo stays put across
//! theme switches, else Nova's wallpaper for it, else the wordmark. Picking
//! one of Nova's drawn for the theme in use lets go of that photo, so that
//! every theme shows its own again.

use std::collections::HashSet;
use std::fs::{self, File};
use std::path::{Path, PathBuf};

use crate::backdrop;
use crate::error::{bail, Context, Error, Result};
use crate::fsutil::{self, images_in, remove_if_present, replace_symlink};
use crate::kind;
use crate::paths::Paths;
use crate::picker;
use crate::picture::Picture;
use crate::theme::{self, quiet};
use crate::thumbnails;
use crate::wallpaper::MARK;

/// The pick of each theme, a link by its name.
fn by_theme(paths: &Paths) -> PathBuf {
    paths.state.join("backgrounds/by-theme")
}

/// The picture of the user's picked last.
fn shared(paths: &Paths) -> PathBuf {
    paths.state.join("backgrounds/shared")
}

fn current_theme(paths: &Paths) -> Result<String> {
    theme::current(paths).ok_or_else(|| Error::new("no theme is set yet (see nova theme set)"))
}

/// The theme a wallpaper of Nova's is drawn for, and its design, "" for the
/// theme's own.
fn drawn_for(image: &Path) -> (&str, &str) {
    let name = image.file_stem().and_then(|s| s.to_str()).unwrap_or("");
    name.split_once(MARK).unwrap_or((name, ""))
}

/// Nova's wallpapers, each theme's together, its own first.
fn novas(paths: &Paths) -> Vec<PathBuf> {
    let mut all = images_in(&paths.nova_wallpapers());
    all.sort_by(|a, b| drawn_for(a).cmp(&drawn_for(b)));
    all
}

/// The background `theme` shows: its path, which outlives a render, and the
/// picture there, or None for the wordmark, which takes the theme's colors.
/// One of the theme's own is looked for among its files, as current/theme may
/// still be another.
pub fn for_theme(paths: &Paths, theme: &str) -> (PathBuf, Option<PathBuf>) {
    let wordmark = paths.theme().join("backgrounds/nova.svg");
    let picks = [by_theme(paths).join(theme), shared(paths)];
    picks
        .iter()
        .filter_map(|pick| fs::read_link(pick).ok())
        .chain(
            novas(paths)
                .into_iter()
                .filter(|i| drawn_for(i) == (theme, "")),
        )
        .find_map(|path| {
            let picture = match path.strip_prefix(paths.theme()) {
                Ok(inside) => theme::file_of(paths, theme, inside),
                Err(_) => Some(path.clone()).filter(|file| file.is_file()),
            }
            .filter(|file| file.starts_with(&paths.share) || !thumbnails::broken(paths, file));
            (picture.is_some() || path == wordmark).then_some((path, picture))
        })
        .unwrap_or((wordmark, None))
}

/// A background offered: whether it is Nova's, and the file it is, links
/// followed.
struct Offered {
    image: PathBuf,
    nova: bool,
    file: PathBuf,
}

/// Every background offered for the current theme, in display order: Nova's
/// for it, the theme's own, Nova's others, then the user's. A picture reached
/// by two paths is offered once.
fn offered(paths: &Paths) -> Result<Vec<Offered>> {
    let theme = current_theme(paths)?;
    let (own, others): (Vec<_>, Vec<_>) = novas(paths)
        .into_iter()
        .partition(|image| drawn_for(image).0 == theme);
    let nova = own
        .into_iter()
        .chain(images_in(&paths.theme().join("backgrounds")))
        .chain(others)
        .map(|image| (image, true));
    let mine = images_in(&paths.wallpapers())
        .into_iter()
        .map(|image| (image, false));
    let mut all: Vec<Offered> = Vec::new();
    let mut files = HashSet::new();
    for (image, nova) in nova.chain(mine) {
        let file = fs::canonicalize(&image).unwrap_or_else(|_| image.clone());
        if fsutil::printable(&file) && files.insert(file.clone()) {
            all.push(Offered { image, nova, file });
        }
    }
    Ok(all)
}

pub fn list(paths: &Paths) -> Result<Vec<PathBuf>> {
    Ok(offered(paths)?.into_iter().map(|o| o.image).collect())
}

/// `bg list --thumbnails`: each background, its thumbnail (empty where none
/// can be made), "nova" or "user", the file it is, as `bg current` prints the
/// one in use, and its tile; tab-separated.
pub fn list_with_thumbnails(paths: &Paths) -> Result<Vec<String>> {
    let offered = offered(paths)?;
    let images: Vec<PathBuf> = offered.iter().map(|o| o.image.clone()).collect();
    let shown = thumbnails::of(paths, &images, true);
    Ok(offered
        .iter()
        .zip(shown)
        .map(|(offered, shown)| {
            [
                offered.image.display().to_string(),
                picker::or_none(&shown.thumbnail),
                if offered.nova { "nova" } else { "user" }.to_owned(),
                offered.file.display().to_string(),
                picker::or_none(&shown.tile),
            ]
            .join("\t")
        })
        .collect())
}

/// The background in use.
pub fn current(paths: &Paths) -> Option<PathBuf> {
    fs::canonicalize(paths.background()).ok()
}

/// An image path as it is kept: absolute, and through current/theme when it
/// lies inside the applied render, so that it outlives it.
fn kept_path(paths: &Paths, image: &Path) -> Result<PathBuf> {
    let file = fs::canonicalize(image).context(image.display())?;
    if !file.is_file() || !kind::named(&file) {
        bail!("{}: not a picture Nova can show", image.display());
    }
    if thumbnails::broken(paths, &file) {
        bail!(
            "{}: this picture cannot be read (see nova theme bg list for others)",
            image.display()
        );
    }
    let render = fs::canonicalize(paths.theme())?;
    match file.strip_prefix(&render) {
        Ok(inside) => Ok(paths.theme().join(inside)),
        Err(_) => std::path::absolute(image).context(image.display()),
    }
}

pub fn set(paths: &Paths, image: &Path) -> Result<()> {
    // Read, and kept, before its turn comes: a large one takes a while.
    let _ = thumbnails::sample(paths, image);
    apply(paths, image, theme::lock(paths)?)
}

/// Sets the background, holding the lock `one` until it is in place.
fn apply(paths: &Paths, image: &Path, one: File) -> Result<()> {
    let theme = current_theme(paths)?;
    let image = kept_path(paths, image)?;
    let picks = by_theme(paths);
    fs::create_dir_all(&picks).context(picks.display())?;
    replace_symlink(&image, &picks.join(&theme))?;
    if image.starts_with(paths.nova_wallpapers()) {
        if drawn_for(&image).0 == theme {
            remove_if_present(&shared(paths)).context(shared(paths).display())?;
        }
    } else if !image.starts_with(paths.theme()) {
        replace_symlink(&image, &shared(paths))?;
    }
    // An adaptive theme takes its colors from its background: the two come in
    // together.
    if theme::is_adaptive(paths) {
        return theme::apply(paths, &theme, one);
    }
    replace_symlink(&image, &paths.background())?;
    let _ = quiet("nova-shell")
        .args(["-q", "background", "set"])
        .arg(fs::canonicalize(&image).context(image.display())?)
        .status();
    drop(one);
    let _ = backdrop::renew(paths);
    Ok(())
}

/// Copies each picture into ~/Pictures/Wallpapers, once all are found to be
/// pictures, and says where each is now.
pub fn add(paths: &Paths, pictures: Vec<Picture>) -> Result<Vec<PathBuf>> {
    pictures.into_iter().map(|p| p.keep(paths)).collect()
}

/// The position of the background in use within `images`.
fn position(paths: &Paths, images: &[PathBuf]) -> Option<usize> {
    let current = current(paths)?;
    images
        .iter()
        .position(|i| fs::canonicalize(i).is_ok_and(|i| i == current))
}

/// The next one that can be read.
pub fn next(paths: &Paths) -> Result<()> {
    let one = theme::lock(paths)?;
    let images = list(paths)?;
    let after = position(paths, &images).map_or(0, |i| i + 1);
    let mut next = images.iter().cycle().skip(after).take(images.len());
    match next.find(|image| !thumbnails::broken(paths, image)) {
        Some(image) => apply(paths, image, one),
        None => bail!("there are no wallpapers to go through"),
    }
}

/// Opens the background picker and applies the choice.
pub fn pick(paths: &Paths) -> Result<()> {
    let images = list(paths)?;
    let selected = position(paths, &images).map(|i| images[i].as_path());
    match picker::pick(paths, &images, selected)? {
        Some(choice) => set(paths, &choice),
        None => Ok(()),
    }
}
