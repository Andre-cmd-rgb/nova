//! Rendering and switching themes.
//!
//! A theme is rendered whole into a folder of its own under rendered/, then
//! current/theme is pointed at it with one rename, so every reader sees the
//! old theme or the new one. The shell and the apps (nova-theme-apply) are
//! then told at the same time.

use std::fs::{self, File};
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::time::{SystemTime, UNIX_EPOCH};

use crate::adaptive::{self, Mode};
use crate::backdrop;
use crate::background;
use crate::daylight;
use crate::error::{bail, Context, Error, Result};
use crate::fsutil::{
    self, base64, copy_tree, images_in, remove_if_present, replace_symlink, replace_symlinks,
    write_atomic,
};
use crate::palette::{Palette, Rgb};
use crate::paths::Paths;
use crate::picker;
use crate::template;
use crate::thumbnails;

/// The theme a home starts with.
const FIRST: &str = "catppuccin";

/// In a render, written last: what it was made from (made_from).
const MADE_FROM: &str = ".made-from";

/// In a render made before the session began: a hook of the user's has still
/// to hear of it.
const UNTOLD: &str = ".untold";

/// "Tokyo Night" and "tokyo-night" name the same theme. Files are named after
/// it, so it is no longer than half of what a file's name may be.
pub fn slug(name: &str) -> Result<String> {
    let slug = name.trim().to_lowercase().replace(' ', "-");
    let letter = |c: char| c.is_ascii_lowercase() || c.is_ascii_digit();
    let valid = slug.starts_with(letter)
        && slug.len() <= 128
        && slug
            .chars()
            .all(|c| letter(c) || matches!(c, '.' | '_' | '-'));
    if !valid {
        return Err(Error::usage(format!("invalid theme name '{name}'")));
    }
    Ok(slug)
}

/// Nova's copy of a theme, then the user's, which wins file by file.
fn sources(paths: &Paths, name: &str) -> Vec<PathBuf> {
    [&paths.share, &paths.config]
        .map(|dir| dir.join("themes").join(name))
        .into_iter()
        .filter(|dir| dir.is_dir())
        .collect()
}

/// What a render of `name` has as `inside`, before it is made.
pub fn file_of(paths: &Paths, name: &str, inside: &Path) -> Option<PathBuf> {
    sources(paths, name)
        .into_iter()
        .rev()
        .map(|dir| dir.join(inside))
        .find(|file| file.is_file())
}

pub fn list(paths: &Paths) -> Vec<String> {
    let mut names: Vec<String> = [&paths.share, &paths.config]
        .iter()
        .filter_map(|dir| fs::read_dir(dir.join("themes")).ok())
        .flatten()
        .flatten()
        .filter(|entry| entry.path().join("colors.toml").is_file())
        .filter_map(|entry| entry.file_name().into_string().ok())
        .filter(|name| slug(name).is_ok_and(|slug| slug == *name))
        .collect();
    names.sort();
    names.dedup();
    names
}

/// "name\tbackground\tforeground\taccent" for each theme, for swatches. A
/// palette that does not load still lists its name, with empty colors.
pub fn list_colors(paths: &Paths) -> Vec<String> {
    list(paths)
        .into_iter()
        .map(|name| {
            let palette = palette_of(paths, &name).ok();
            let color = |key| palette.as_ref().and_then(|p| p.get(key)).unwrap_or("");
            ["background", "foreground", "accent"]
                .iter()
                .fold(name, |line, key| format!("{line}\t{}", color(key)))
        })
        .collect()
}

/// The theme in use. Its render is a folder named for it, which a power cut
/// that empties the files in it leaves as it is.
pub fn current(paths: &Paths) -> Option<String> {
    let render = fs::read_link(paths.theme()).ok()?;
    let (name, _stamp) = render.file_name()?.to_str()?.rsplit_once('.')?;
    Some(name.to_owned())
}

// ---- the adaptive theme -------------------------------------------------------

/// What makes a theme adaptive: `adaptive` in its colors.toml, "auto" (dark or
/// light as the picture is), "dark", "light" or "daylight" (light while the
/// sun is up). Its colors are then the background's, and those in the file are
/// for when there is no picture.
struct Adaptive {
    /// None to leave it to the picture.
    mode: Option<Mode>,
    picture: Option<PathBuf>,
}

const WORDS: [&str; 4] = ["auto", "dark", "light", "daylight"];

/// Where the word chosen with `nova theme adaptive` is kept, for every
/// adaptive theme and over what its file says.
fn chosen(paths: &Paths) -> PathBuf {
    paths.state.join("adaptive")
}

/// The word in use for <palette>'s theme, if it is adaptive.
fn word(paths: &Paths, palette: &Palette) -> Option<&'static str> {
    let written = palette.get("adaptive")?;
    let chosen = fs::read_to_string(chosen(paths)).unwrap_or_default();
    [chosen.trim(), written]
        .iter()
        .find_map(|word| WORDS.into_iter().find(|w| w == word))
        .or(Some("auto"))
}

fn adaptive_of(paths: &Paths, name: &str, palette: &Palette) -> Option<Adaptive> {
    Some(Adaptive {
        mode: match word(paths, palette)? {
            "daylight" if daylight::now().up => Some(Mode::Light),
            "daylight" => Some(Mode::Dark),
            word => Mode::parse(word),
        },
        picture: background::for_theme(paths, name).1,
    })
}

/// The word the theme in use goes by, if it is adaptive.
fn current_word(paths: &Paths) -> Option<&'static str> {
    let palette = Palette::load(&paths.theme().join("colors.toml")).ok()?;
    word(paths, &palette)
}

pub fn is_adaptive(paths: &Paths) -> bool {
    current_word(paths).is_some()
}

/// `nova theme adaptive`: prints the word in use, or takes another and sets
/// the theme again.
pub fn adaptive(paths: &Paths, choice: Option<&str>) -> Result<()> {
    let Some(choice) = choice else {
        match current_word(paths) {
            Some(word) => println!("{word}"),
            None => bail!("the theme in use is not adaptive (nova theme set adaptive)"),
        }
        return Ok(());
    };
    if !WORDS.contains(&choice) {
        return Err(Error::usage("adaptive takes auto, dark, light or daylight"));
    }
    fs::create_dir_all(&paths.state).context(paths.state.display())?;
    let one = lock(paths)?;
    write_atomic(&chosen(paths), format!("{choice}\n"))?;
    match current(paths) {
        Some(name) if is_adaptive(paths) => apply(paths, &name, one),
        _ => Ok(()),
    }
}

/// With "daylight", the theme is looked at again when the sun next rises or
/// sets.
fn follow_the_sun(paths: &Paths) {
    if current_word(paths) == Some("daylight") {
        daylight::refresh_at(daylight::now().until);
    }
}

// ---- the accent ---------------------------------------------------------------

/// The accent picked with `nova theme accent`: a link to its name, as a power
/// cut may empty a file just written.
fn picked_link(paths: &Paths) -> PathBuf {
    paths.state.join("accent")
}

/// The accent picked, which every theme is drawn in instead of its own.
fn picked(paths: &Paths) -> Option<Rgb> {
    Rgb::parse(fs::read_link(picked_link(paths)).ok()?.to_str()?)
}

/// <palette> as it is drawn: in the accent picked, or else its own.
pub fn in_accent(paths: &Paths, palette: Palette) -> Palette {
    match picked(paths) {
        Some(accent) => palette.with_accent(accent),
        None => palette,
    }
}

/// `nova theme accent`: prints the accent picked, "theme" for each theme's
/// own, or takes another and sets the theme again.
pub fn accent(paths: &Paths, choice: Option<&str>) -> Result<()> {
    let Some(choice) = choice else {
        match picked(paths) {
            Some(accent) => println!("{accent}"),
            None => println!("theme"),
        }
        return Ok(());
    };
    // Also without its #, which begins a comment in most shells.
    let accent = Rgb::parse(choice).or_else(|| Rgb::parse(&format!("#{choice}")));
    if accent.is_none() && choice != "theme" {
        return Err(Error::usage("accent takes a #rrggbb color, or theme"));
    }
    fs::create_dir_all(&paths.state).context(paths.state.display())?;
    let one = lock(paths)?;
    let link = picked_link(paths);
    match accent {
        Some(accent) => replace_symlink(Path::new(&accent.to_string()), &link)?,
        None => remove_if_present(&link).context(link.display())?,
    }
    match current(paths) {
        Some(name) => apply(paths, &name, one),
        None => Ok(()),
    }
}

// ---- rendering ----------------------------------------------------------------

/// A theme's own colors: its colors.toml's, the user's before Nova's, or its
/// picture's.
fn palette_of(paths: &Paths, name: &str) -> Result<Palette> {
    let file = file_of(paths, name, Path::new("colors.toml"))
        .ok_or_else(|| Error::new(format!("no theme named '{name}' (see nova theme list)")))?;
    let palette = Palette::load(&file)?;
    let Some(Adaptive {
        mode,
        picture: Some(picture),
    }) = adaptive_of(paths, name, &palette)
    else {
        return Ok(palette);
    };
    match thumbnails::sample(paths, &picture) {
        Ok(pixels) => Ok(Palette::from_text(&format!(
            "adaptive = \"{}\"\n{}",
            palette.get("adaptive").unwrap_or("auto"),
            adaptive::colors(&pixels.rgb, mode)
        ))),
        Err(e) => {
            eprintln!("nova-theme: {e}; the theme keeps the colors it came with");
            Ok(palette)
        }
    }
}

/// The user's templates come first, so they win over Nova's of the same name.
fn templates(paths: &Paths) -> Vec<PathBuf> {
    let mut all = Vec::new();
    for dir in [&paths.config, &paths.share] {
        let mut found: Vec<PathBuf> = fs::read_dir(dir.join("templates"))
            .into_iter()
            .flatten()
            .filter_map(|e| e.ok().map(|e| e.path()))
            .filter(|p| p.extension().is_some_and(|e| e == "tpl") && p.is_file())
            .collect();
        found.sort();
        all.extend(found);
    }
    all
}

/// Renders each `<name>.tpl` into `dir/<name>` with `dir/colors.toml`, unless
/// `dir` already has `<name>`: a file the theme ships, or an earlier template.
pub fn render_dir(dir: &Path, templates: &[PathBuf]) -> Result<()> {
    let palette = Palette::load(&dir.join("colors.toml"))?;
    for tpl in templates {
        let name = tpl.file_name().and_then(|n| n.to_str());
        let Some(name) = name.and_then(|n| n.strip_suffix(".tpl")) else {
            bail!("{}: not a .tpl file", tpl.display());
        };
        render(tpl, &dir.join(name), &palette)?;
    }
    Ok(())
}

fn render(tpl: &Path, out: &Path, palette: &Palette) -> Result<()> {
    if out.exists() {
        return Ok(());
    }
    let text = fs::read_to_string(tpl).context(tpl.display())?;
    fs::write(out, template::render(&text, palette)).context(out.display())
}

/// The login screen's copy of a file of the theme in use, made afresh from its
/// colors by Nova's own template: a theme's own file may hold anything.
pub fn greeter_file(paths: &Paths, file: &str) -> Result<String> {
    let palette = Palette::load(&paths.theme().join("colors.toml"))?;
    if file == "colors.toml" {
        return Ok(palette.to_toml());
    }
    let tpl = paths.share.join("templates").join(format!("{file}.tpl"));
    let text = fs::read_to_string(&tpl).context(tpl.display())?;
    Ok(template::render(&text, &palette))
}

fn wordmark(paths: &Paths) -> PathBuf {
    paths.share.join("wordmark/nova.svg.tpl")
}

/// `name` rendered whole into `stage`.
fn fill(paths: &Paths, name: &str, stage: &Path) -> Result<()> {
    let made = made_from(paths, name);
    let palette = in_accent(paths, palette_of(paths, name)?);
    let backgrounds = stage.join("backgrounds");
    fs::create_dir_all(&backgrounds).context(backgrounds.display())?;
    for dir in sources(paths, name) {
        copy_tree(&dir, stage)?;
    }
    let write = |file: &str, text: String| {
        let file = stage.join(file);
        fs::write(&file, text).context(file.display())
    };
    write("colors.toml", palette.to_toml())?;
    render_dir(stage, &templates(paths))?;
    render(&wordmark(paths), &backgrounds.join("nova.svg"), &palette)?;
    write(MADE_FROM, made)
}

/// What a render of `name` is made from, a line each: the templates and the
/// theme's files, Nova's and the user's, with their marks, what an adaptive
/// theme goes by, and the accent picked.
fn made_from(paths: &Paths, name: &str) -> String {
    let mut files = templates(paths);
    files.push(wordmark(paths));
    for dir in sources(paths, name) {
        files_under(&dir, &mut files);
    }
    let palette = files
        .iter()
        .rfind(|f| f.ends_with("colors.toml"))
        .and_then(|f| Palette::load(f).ok());
    let mut lines = String::new();
    if let Some(adaptive) = palette.and_then(|p| adaptive_of(paths, name, &p)) {
        lines = format!("{:?}\n", adaptive.mode);
        files.extend(adaptive.picture);
    }
    if let Some(accent) = picked(paths) {
        lines += &format!("accent {accent}\n");
    }
    for file in files {
        lines += &format!("{} {}\n", fsutil::mark(&file), file.display());
    }
    lines
}

/// Every file under `dir` that is not hidden, in order of name.
fn files_under(dir: &Path, out: &mut Vec<PathBuf>) {
    let mut entries: Vec<PathBuf> = fs::read_dir(dir)
        .into_iter()
        .flatten()
        .filter_map(|e| e.ok().map(|e| e.path()))
        .filter(|path| !fsutil::hidden(path))
        .collect();
    entries.sort();
    for path in entries {
        if path.is_dir() && !path.is_symlink() {
            files_under(&path, out);
        } else {
            out.push(path);
        }
    }
}

// ---- switching ----------------------------------------------------------------

/// One change of the theme or its background at a time. What a change goes by,
/// the theme in use first of all, is read once it has the lock, as the change
/// before it left it.
pub fn lock(paths: &Paths) -> Result<File> {
    fsutil::lock(&paths.runtime, "theme")
}

pub fn set(paths: &Paths, requested: &str) -> Result<()> {
    let name = slug(requested)?;
    apply(paths, &name, lock(paths)?)
}

/// What `place` put in place, and the picture there before, its links followed.
struct Placed {
    stage: PathBuf,
    background: PathBuf,
    shown: PathBuf,
}

/// Renders the theme `name`, and points current/ at it and its background.
fn place(paths: &Paths, name: &str) -> Result<Placed> {
    let shown = fs::canonicalize(paths.background()).unwrap_or_default();
    let stamp = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap_or_default()
        .as_nanos();
    let stage = paths.rendered().join(format!("{name}.{stamp:x}"));
    fill(paths, name, &stage).inspect_err(|_| {
        let _ = fs::remove_dir_all(&stage);
    })?;

    fs::create_dir_all(paths.current()).context(paths.current().display())?;
    let before = fs::canonicalize(paths.theme()).unwrap_or_default();
    let (background, _) = background::for_theme(paths, name);
    replace_symlinks(&[(&stage, &paths.theme()), (&background, &paths.background())])?;
    // The render before this one stays: the shell fades from its
    // background, and an app may still be reading it.
    let kept = [stage.file_name(), before.file_name()];
    for old in fs::read_dir(paths.rendered())
        .into_iter()
        .flatten()
        .flatten()
    {
        if !kept.contains(&Some(&old.file_name())) {
            let _ = fs::remove_dir_all(old.path());
        }
    }
    Ok(Placed {
        stage,
        background,
        shown,
    })
}

/// Sets the theme `name`, holding the lock `one` until it is in place.
pub fn apply(paths: &Paths, name: &str, one: File) -> Result<()> {
    let Placed {
        stage,
        background,
        shown,
    } = place(paths, name)?;
    let file = fs::canonicalize(&background).unwrap_or_else(|_| background.clone());

    let read = |file: &str| base64(&fs::read(stage.join(file)).unwrap_or_default());
    let shell = quiet("nova-shell")
        .args(["-q", "background", "themeTransition"])
        .args([&shown, &file, &background])
        .args([read("colors.toml"), read("shell.toml")])
        .spawn();
    let apps = Command::new("nova-theme-apply")
        .stdin(Stdio::null())
        .spawn();
    if let Ok(mut shell) = shell {
        let _ = shell.wait();
    }
    drop(one);

    let _ = backdrop::renew(paths);
    follow_the_sun(paths);
    let applied = apps.and_then(|mut apps| apps.wait());
    let _ = quiet("nova-hook").args(["theme-set", name]).status();
    match applied {
        Ok(_) => Ok(()),
        Err(e) => bail!("theme '{name}' is set, but nova-theme-apply did not run: {e}"),
    }
}

/// A command that reads nothing and whose words nobody waits for.
pub fn quiet(program: &str) -> Command {
    let mut command = Command::new(program);
    command
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null());
    command
}

/// Run as the session starts, and at sunrise and sunset for a theme that
/// follows them: sets the theme again when what it is made from has changed (an
/// update of Nova, a template or theme of the user's, day or night) or its
/// background is not the one in place (it is gone, a switch was cut short);
/// the first time, sets the theme a home starts with.
///
/// With `files` only the theme's own files are made, which takes a moment: for
/// a login, before there is a desktop to tell. The refresh in the session does
/// what is left.
pub fn refresh(paths: &Paths, files: bool) -> Result<()> {
    let one = lock(paths)?;
    let name = current(paths).unwrap_or_else(|| FIRST.to_owned());
    let made = fs::read_to_string(paths.theme().join(MADE_FROM)).unwrap_or_default();
    let gone = sources(paths, &name).is_empty();
    let name = if gone && made.is_empty() {
        FIRST.to_owned()
    } else {
        name
    };
    let (background, _) = background::for_theme(paths, &name);
    let shown = fs::read_link(paths.background()).is_ok_and(|link| link == background);
    let right = !made.is_empty() && (gone || (shown && made == made_from(paths, &name)));
    if files {
        if !right {
            let placed = place(paths, &name)?;
            let _ = fs::write(placed.stage.join(UNTOLD), "");
        }
        return Ok(());
    }
    if !right {
        return apply(paths, &name, one);
    }
    let untold = fs::remove_file(paths.theme().join(UNTOLD)).is_ok();
    drop(one);
    let _ = backdrop::renew(paths);
    follow_the_sun(paths);
    if untold {
        let _ = quiet("nova-hook").args(["theme-set", &name]).status();
    }
    Ok(())
}

// ---- the picker ---------------------------------------------------------------

/// The desktop in each theme, named `<theme>.svg`, as the picker shows it: its
/// wallpaper and a window over it, or the wordmark where it has none.
fn previews(paths: &Paths) -> Result<Vec<PathBuf>> {
    let tpl = wordmark(paths);
    let wordmark = fs::read_to_string(&tpl).context(tpl.display())?;
    let tpl = tpl.with_file_name("preview.svg.tpl");
    let desktop = fs::read_to_string(&tpl).context(tpl.display())?;
    let folder = paths.state.join("theme-previews");
    fs::create_dir_all(&folder).context(folder.display())?;
    let mut previews = Vec::new();
    for name in list(paths) {
        let Ok(palette) = palette_of(paths, &name) else {
            continue;
        };
        let file = folder.join(format!("{name}.svg"));
        let mut svg = template::render(&wordmark, &palette);
        if let Some(wallpaper) = wallpaper_of(paths, &name) {
            let letters: Vec<&str> = svg.lines().filter(|l| l.starts_with("<path")).collect();
            svg = template::render(&desktop, &palette)
                .replace("WORDMARK", &letters.concat())
                .replace("PICTURE", &base64(&wallpaper));
        }
        // One that is the same keeps its time, and with it its thumbnail.
        if fs::read_to_string(&file).ok().as_ref() != Some(&svg) {
            write_atomic(&file, svg)?;
        }
        previews.push(file);
    }
    for old in images_in(&folder) {
        if !previews.contains(&old) {
            let _ = fs::remove_file(old);
        }
    }
    Ok(previews)
}

/// The thumbnail of the picture `theme` has as its background.
fn wallpaper_of(paths: &Paths, theme: &str) -> Option<Vec<u8>> {
    let (_, picture) = background::for_theme(paths, theme);
    let shown = thumbnails::of(paths, &[picture?], false).pop()?;
    fs::read(shown.thumbnail?).ok()
}

/// Opens the theme picker and applies the choice.
pub fn pick(paths: &Paths) -> Result<()> {
    let previews = previews(paths)?;
    let current = current(paths).unwrap_or_default();
    let selected = previews
        .iter()
        .find(|p| p.file_stem().is_some_and(|s| *s == *current));
    thumbnails::of(paths, &previews, false);
    let choice = picker::pick(paths, &previews, selected.map(PathBuf::as_path))?;
    match choice.as_deref().and_then(Path::file_stem) {
        Some(name) => set(paths, &name.to_string_lossy()),
        None => Ok(()),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn normalises_theme_names() {
        assert_eq!(slug("Tokyo Night").unwrap(), "tokyo-night");
        assert_eq!(slug("retro-82").unwrap(), "retro-82");
        for bad in ["../etc", "", ".hidden", "nord+folds", "a/b"] {
            assert!(slug(bad).is_err(), "{bad}");
        }
        assert!(slug(&"a".repeat(128)).is_ok());
        assert!(slug(&"a".repeat(129)).is_err());
    }
}
