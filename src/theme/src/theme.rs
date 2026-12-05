//! Rendering and switching themes.
//!
//! A theme is rendered into a fresh directory under rendered/, then
//! current/theme is pointed at it with one rename, so every reader sees either
//! the old theme or the new one. Nothing here needs root: the greeter and Chrome
//! follow through the user-owned mirror that nova-theme-apply keeps.

use std::ffi::{OsStr, OsString};
use std::fs;
use std::os::unix::fs::MetadataExt;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::time::{SystemTime, UNIX_EPOCH};

use crate::adaptive::{self, Mode};
use crate::backdrop;
use crate::background;
use crate::error::{bail, Context, Error, Result};
use crate::fsutil::{self, base64, copy_tree, replace_symlink, write_atomic};
use crate::image::Pixels;
use crate::palette::Palette;
use crate::paths::Paths;
use crate::picker;
use crate::picture::{self, Folder, Links};
use crate::sharp;
use crate::template;

/// The longest name a theme may have, in bytes (its letters are ASCII).
/// Files are named after a theme: its preview, `<theme>.svg`, and the copies
/// of Nova's wallpaper drawn for it, some 55 bytes longer as they are
/// written; a file's name is 255 bytes at most, and one theme's preview
/// that could not be written stopped the picker for every theme.
const NAME_MOST: usize = 128;

/// "Tokyo Night" and "tokyo-night" name the same theme.
pub fn slug(name: &str) -> Result<String> {
    let slug = name.trim().to_lowercase().replace(' ', "-");
    let mut chars = slug.chars();
    let valid = chars
        .next()
        .is_some_and(|c| c.is_ascii_lowercase() || c.is_ascii_digit())
        && chars
            .all(|c| c.is_ascii_lowercase() || c.is_ascii_digit() || matches!(c, '.' | '_' | '-'));
    if !valid {
        return Err(Error::usage(format!("invalid theme name '{name}'")));
    }
    if slug.len() > NAME_MOST {
        return Err(Error::usage(format!(
            "a theme's name is {NAME_MOST} characters at most, not {}",
            slug.len()
        )));
    }
    Ok(slug)
}

/// Nova's copy of a theme, then the user's, which wins file by file.
fn sources(paths: &Paths, name: &str) -> Vec<PathBuf> {
    [
        paths.share.join("themes").join(name),
        paths.config.join("themes").join(name),
    ]
    .into_iter()
    .filter(|d| d.is_dir())
    .collect()
}

/// The palette a theme renders with: the user's colors.toml if they have one.
fn colors_file(paths: &Paths, name: &str) -> Option<PathBuf> {
    sources(paths, name)
        .into_iter()
        .rev()
        .map(|d| d.join("colors.toml"))
        .find(|f| f.is_file())
}

/// A theme's colors.toml that is a link (home-manager's, or stow's with
/// --no-folding: each file of the user's theme a link into their dotfiles)
/// is read through it, as `list` and `list --colors` read it, and what is
/// staged is the palette as nova-theme reads it (Palette::to_toml), each
/// value of its key's shape, never the bytes the link names: copy_tree
/// leaves a link out, as one could name any file of the user's, and of such
/// a file no more than the colors in it reaches the theme. A colors.toml
/// that is a regular file is copied as it is.
fn stage_linked_colors(paths: &Paths, name: &str, stage: &Path) -> Result<()> {
    for dir in sources(paths, name) {
        has_colors(&dir.join("colors.toml"));
    }
    let Some(file) = colors_file(paths, name) else {
        return Ok(());
    };
    if !fs::symlink_metadata(&file).is_ok_and(|m| m.file_type().is_symlink()) {
        return Ok(());
    }
    let palette = Palette::load(&file)?;
    write_atomic(
        &stage.join("colors.toml"),
        format!(
            "# The theme's colors.toml, a link, as nova-theme reads it.\n{}",
            palette.to_toml()
        ),
    )
}

/// Whether a theme's colors.toml <file> is there, a regular file, its links
/// followed. One that is a link to anything else (a link left by a dotfile
/// manager whose file moved, a pipe, a folder) is said to be left out, as a
/// theme of Nova's then draws in its own colors without a word otherwise.
fn has_colors(file: &Path) -> bool {
    let regular = file.is_file();
    if !regular && fs::symlink_metadata(file).is_ok_and(|m| m.file_type().is_symlink()) {
        eprintln!(
            "nova-theme: {}: a link to no regular file, so no colors are read from it",
            file.display()
        );
    }
    regular
}

pub fn list(paths: &Paths) -> Vec<String> {
    let mut names: Vec<String> = [paths.share.join("themes"), paths.config.join("themes")]
        .iter()
        .filter_map(|dir| fs::read_dir(dir).ok())
        .flatten()
        .filter_map(|e| e.ok())
        .filter(|e| has_colors(&e.path().join("colors.toml")))
        .filter_map(|e| e.file_name().into_string().ok())
        .filter(|n| match slug(n) {
            Ok(s) => &s == n,
            Err(e) => {
                // Left out with a word, as the folder is named as a theme's
                // could be: only too long.
                if n.len() > NAME_MOST {
                    eprintln!("nova-theme: themes/{n}: left out: {e}");
                }
                false
            }
        })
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
            let palette = palette_of(paths, &name);
            let color = |key| palette.as_ref().and_then(|p| p.get(key)).unwrap_or("");
            format!(
                "{name}\t{}\t{}\t{}",
                color("background"),
                color("foreground"),
                color("accent")
            )
        })
        .collect()
}

pub fn current(paths: &Paths) -> Option<String> {
    let name = fs::read_to_string(paths.current().join("theme.name")).ok()?;
    Some(name.trim().to_owned()).filter(|n| !n.is_empty())
}

/// The user's templates come first, so they win over Nova's of the same name.
fn templates(paths: &Paths) -> Vec<PathBuf> {
    let in_dir = |dir: PathBuf| {
        let mut found: Vec<PathBuf> = fs::read_dir(dir)
            .into_iter()
            .flatten()
            .filter_map(|e| e.ok().map(|e| e.path()))
            .filter(|p| p.extension().is_some_and(|e| e == "tpl"))
            .collect();
        found.sort();
        found
    };
    let mut all = in_dir(paths.config.join("templates"));
    all.extend(in_dir(paths.share.join("templates")));
    all.push(paths.share.join("wordmark/nova.svg.tpl"));
    all.retain(|t| t.is_file());
    all
}

/// The most a template may hold: Nova's largest, VS Code's, is some 30 KB.
const TEMPLATE_MOST: u64 = 1 << 20;

/// Renders each `<name>.tpl` into `dir/<name>` with `dir/colors.toml`, unless
/// `dir` already has `<name>`: a file the theme ships, or an earlier template.
/// Then each `shell.<section>.toml` the theme ships replaces that section of
/// shell.toml.
pub fn render_dir(dir: &Path, templates: &[PathBuf]) -> Result<()> {
    let palette = Palette::load(&dir.join("colors.toml"))?;
    for tpl in templates {
        let Some(name) = tpl
            .file_name()
            .and_then(|n| n.to_str())
            .and_then(|n| n.strip_suffix(".tpl"))
        else {
            bail!("{}: not a .tpl file", tpl.display());
        };
        let out = dir.join(name);
        if out.exists() {
            continue;
        }
        // As the regular file it is now (a user's template is looked at as a
        // file when listed, and could be a pipe by now), of a template's
        // size.
        let text = fsutil::read_regular(tpl, TEMPLATE_MOST)
            .and_then(|bytes| {
                String::from_utf8(bytes).map_err(|_| {
                    std::io::Error::new(std::io::ErrorKind::InvalidData, "not UTF-8 text")
                })
            })
            .context(tpl.display())?;
        fs::write(&out, template::render(&text, &palette)).context(out.display())?;
    }

    let shell = dir.join("shell.toml");
    if !shell.is_file() {
        return Ok(());
    }
    let mut overrides: Vec<(String, PathBuf)> = fs::read_dir(dir)
        .context(dir.display())?
        .filter_map(|e| e.ok())
        .filter_map(|e| {
            let name = e.file_name().into_string().ok()?;
            let section = name.strip_prefix("shell.")?.strip_suffix(".toml")?;
            let valid = !section.is_empty()
                && section
                    .chars()
                    .all(|c| c.is_ascii_alphanumeric() || c == '_' || c == '-');
            valid.then(|| (section.to_owned(), e.path()))
        })
        .collect();
    if overrides.is_empty() {
        return Ok(());
    }
    overrides.sort();
    let mut text = fs::read_to_string(&shell).context(shell.display())?;
    for (section, path) in overrides {
        text = template::replace_section(
            &text,
            &section,
            &fs::read_to_string(&path).context(path.display())?,
        );
    }
    fs::write(&shell, text).context(shell.display())
}

/// How large the adaptive theme reads a background: enough pixels for its
/// hues, few enough to weigh in a few milliseconds.
const SAMPLE_SIZE: u32 = 160;

/// Counted up when the adaptive theme's colors change for the same photo,
/// so that palettes kept from before are not used.
const ADAPTIVE_VERSION: u8 = 1;

/// Where the choice made in Settings is kept: "auto", "dark" or "light".
fn adaptive_choice(paths: &Paths) -> PathBuf {
    paths.state.join("adaptive")
}

/// "auto" is no mode: the photo's own.
fn parse_setting(word: &str) -> Option<Option<Mode>> {
    match word.trim() {
        "auto" => Some(None),
        other => Mode::parse(other).map(Some),
    }
}

/// A theme is adaptive when its colors.toml says `adaptive`: "auto", for
/// dark or light as the photo is, or one of the two to stay that. Then its
/// colors are taken from the background, and those in the file are for when
/// there is no photo to take them from. A choice made with `nova theme
/// adaptive` (Settings → Appearance) comes before the file's.
fn adaptive_setting(paths: &Paths, palette: &Palette) -> Option<Option<Mode>> {
    let written = palette.get("adaptive")?;
    let chosen = fs::read_to_string(adaptive_choice(paths))
        .ok()
        .and_then(|word| parse_setting(&word));
    Some(chosen.unwrap_or_else(|| parse_setting(written).unwrap_or(None)))
}

/// Whether the theme in use takes its colors from the background.
pub fn is_adaptive(paths: &Paths) -> bool {
    Palette::load(&paths.theme().join("colors.toml")).is_ok_and(|p| p.get("adaptive").is_some())
}

/// `nova theme adaptive`: prints whether the adaptive theme in use is dark,
/// light or as its photo is ("auto"); with one of those words, makes it so,
/// for every adaptive theme, and sets the one in use again.
pub fn adaptive(paths: &Paths, choice: Option<&str>) -> Result<()> {
    let Some(choice) = choice else {
        let palette = Palette::load(&paths.theme().join("colors.toml"))?;
        let Some(setting) = adaptive_setting(paths, &palette) else {
            bail!("the theme in use is not adaptive");
        };
        println!("{}", setting.map_or("auto", Mode::name));
        return Ok(());
    };
    if parse_setting(choice).is_none() {
        return Err(Error::usage("adaptive takes auto, dark or light"));
    }
    fs::create_dir_all(&paths.state).context(paths.state.display())?;
    write_atomic(&adaptive_choice(paths), format!("{}\n", choice.trim()))?;
    match current(paths) {
        Some(name) if is_adaptive(paths) => set(paths, &name),
        _ => Ok(()),
    }
}

/// The colors.toml the adaptive theme takes from `image`, which the user
/// names (`nova-theme palette`): its links followed.
pub fn palette_from(paths: &Paths, image: &Path, mode: Option<Mode>) -> Result<String> {
    Ok(palette_text(
        &Pixels::load(paths, image, SAMPLE_SIZE)?,
        image,
        mode,
    ))
}

fn palette_text(pixels: &Pixels, image: &Path, mode: Option<Mode>) -> String {
    let palette = adaptive::Palette::from_reading(&adaptive::read(&pixels.rgb, mode));
    let setting = mode.map_or("auto", Mode::name);
    format!(
        "{}adaptive = \"{setting}\"\n",
        palette.to_toml(&format!(
            "The adaptive theme's colors, taken from\n{}",
            image.display()
        ))
    )
}

/// The colors the adaptive theme takes from its photo, `image`, kept by the
/// photo's path, size and time, so that a photo is read once: Settings shows
/// the theme's colors each time it opens. They are kept in Nova's state
/// folder, not in ~/.cache, which a Flatpak app given `xdg-cache` may write
/// to, in a folder reached through no link (picture::state_folder); and what is
/// read back is used only when it holds colors alone (adaptive::is_kept),
/// and is made again from the photo otherwise. The theme's colors are
/// mirrored for the login screen, which all can read, so the photo is
/// opened as the greeter's copy of the background is (picture::named_by):
/// no link an app could have made is followed to it, and what is read is
/// what was checked.
fn adaptive_colors(paths: &Paths, image: &Path, mode: Option<Mode>) -> Result<String> {
    let picture = picture::named_by(paths, image)?;
    let real = picture.real.clone();
    let (size, mtime, nsec) = picture
        .metadata()
        .map_or((0, 0, 0), |m| (m.size(), m.mtime(), m.mtime_nsec()));
    let hash = fsutil::fnv1a(&[
        real.as_os_str().as_encoded_bytes(),
        &size.to_le_bytes(),
        &mtime.to_le_bytes(),
        &nsec.to_le_bytes(),
        mode.map_or("auto", Mode::name).as_bytes(),
        &[ADAPTIVE_VERSION],
    ]);
    let kept = OsString::from(format!("{hash:016x}.toml"));
    let folder = picture::state_folder(paths, "adaptive-colors")
        .inspect_err(|e| eprintln!("nova-theme: {e}"))
        .ok();
    if let Some(folder) = &folder {
        if let Ok(bytes) = folder.read(&kept, KEPT_MAX) {
            match String::from_utf8(bytes) {
                Ok(text) if adaptive::is_kept(&text) => return Ok(text),
                _ => eprintln!(
                    "nova-theme: {}: not colors alone, so it is made again",
                    folder.path().join(&kept).display()
                ),
            }
        }
    }
    let pixels = Pixels::load_checked(paths, picture, SAMPLE_SIZE)?;
    let text = palette_text(&pixels, image, mode);
    if let Some(folder) = &folder {
        let _ = folder.write(&kept, text.as_bytes());
    }
    Ok(text)
}

/// The most of a kept palette read: one is about 1.5 KB.
const KEPT_MAX: u64 = 64 * 1024;

/// The photo an adaptive theme named `name` would take its colors from: the
/// background chosen for it. The wordmark is not one: it is drawn in the
/// theme's own colors.
fn photo_for(paths: &Paths, name: &str) -> Option<PathBuf> {
    let image = background::for_theme(paths, name)?;
    let rendered = fs::canonicalize(paths.rendered()).ok();
    let inside = image.starts_with(paths.theme())
        || fs::canonicalize(&image)
            .ok()
            .zip(rendered)
            .is_some_and(|(image, rendered)| image.starts_with(rendered));
    (!inside).then_some(image)
}

/// The colors a theme is drawn in: its colors.toml, or for an adaptive
/// theme with a photo behind it, the photo's.
fn palette_of(paths: &Paths, name: &str) -> Option<Palette> {
    let palette = Palette::load(&colors_file(paths, name)?).ok()?;
    let Some(mode) = adaptive_setting(paths, &palette) else {
        return Some(palette);
    };
    let taken = photo_for(paths, name)
        .and_then(|image| adaptive_colors(paths, &image, mode).ok())
        .map(|text| Palette::from_text(&text));
    Some(taken.unwrap_or(palette))
}

/// An adaptive theme staged in `stage` gets its colors from its photo. With
/// no photo, or one that cannot be read, it keeps the colors it came with.
fn adapt(paths: &Paths, name: &str, stage: &Path) -> Result<()> {
    let file = stage.join("colors.toml");
    let Some(mode) = adaptive_setting(paths, &Palette::load(&file)?) else {
        return Ok(());
    };
    let Some(image) = photo_for(paths, name) else {
        return Ok(());
    };
    match adaptive_colors(paths, &image, mode) {
        Ok(text) => fs::write(&file, text).context(file.display()),
        Err(e) => {
            eprintln!("nova-theme: {e}; the theme keeps the colors it came with");
            Ok(())
        }
    }
}

/// A render directory that is deleted unless it is kept.
struct Stage {
    path: PathBuf,
    keep: bool,
}

impl Stage {
    fn create(parent: &Path, name: &str) -> Result<Stage> {
        let stamp = SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .map(|d| d.as_nanos())
            .unwrap_or_default();
        let path = parent.join(format!("{name}.{stamp:x}"));
        fs::create_dir(&path).context(path.display())?;
        Ok(Stage { path, keep: false })
    }
}

impl Drop for Stage {
    fn drop(&mut self) {
        if !self.keep {
            let _ = fs::remove_dir_all(&self.path);
        }
    }
}

pub fn set(paths: &Paths, requested: &str) -> Result<()> {
    let name = slug(requested)?;
    let sources = sources(paths, &name);
    if sources.is_empty() {
        bail!("no theme named '{name}' (see nova theme list)");
    }
    let rendered = paths.rendered();
    for dir in [paths.current(), rendered.clone()] {
        fs::create_dir_all(&dir).context(dir.display())?;
    }
    // The screens' size, asked of Hyprland before the lock is taken and only
    // for one of Nova's wallpapers, for which a copy drawn at that size is
    // shown (crate::sharp).
    let screens =
        background::for_theme(paths, &name).and_then(|image| sharp::screens_for(paths, &image));
    let lock = fsutil::lock(&paths.lock_file())?;

    let mut stage = Stage::create(&rendered, &name)?;
    for src in &sources {
        copy_tree(src, &stage.path, &["colors.toml"])?;
    }
    stage_linked_colors(paths, &name, &stage.path)?;
    if !stage.path.join("colors.toml").is_file() {
        bail!("theme '{name}' has no colors.toml");
    }
    adapt(paths, &name, &stage.path)?;
    render_dir(&stage.path, &templates(paths))?;
    write_atomic(&stage.path.join(MADE_FROM), made_from(paths, &name))?;
    let backgrounds = stage.path.join("backgrounds");
    fs::create_dir_all(&backgrounds).context(backgrounds.display())?;
    let wordmark = stage.path.join("nova.svg");
    if wordmark.exists() {
        let target = backgrounds.join("nova.svg");
        if target.exists() {
            fs::remove_file(&wordmark)
        } else {
            fs::rename(&wordmark, &target)
        }
        .context(wordmark.display())?;
    }

    let previous = hold_previous_background(paths);

    let link = paths.theme();
    if fs::symlink_metadata(&link).is_ok_and(|m| m.is_dir()) {
        fs::remove_dir_all(&link).context(link.display())?;
    }
    replace_symlink(&stage.path, &link)?;
    stage.keep = true;
    write_atomic(&paths.current().join("theme.name"), format!("{name}\n"))?;
    for old in fs::read_dir(&rendered)
        .context(rendered.display())?
        .filter_map(|e| e.ok())
    {
        if old.path() != stage.path {
            let _ = fs::remove_dir_all(old.path());
        }
    }

    // Paths go through current/theme, so they survive the next render. Nova's
    // wallpaper is shown drawn at the screens' size, if it has been already;
    // if not, it is drawn in the background once the switch is done.
    let background =
        background::for_theme(paths, &name).unwrap_or_else(|| link.join("backgrounds/nova.svg"));
    let background = sharp::sharpest(paths, &background, screens.as_deref());
    replace_symlink(&background, &paths.background())?;

    let colors = base64(&fs::read(link.join("colors.toml")).context("colors.toml")?);
    let shell = fs::read(link.join("shell.toml"))
        .map(|b| base64(&b))
        .unwrap_or_default();
    let resolved = fs::canonicalize(&background).unwrap_or_else(|_| background.clone());
    let transition = Command::new("nova-shell")
        .args(["-q", "background", "themeTransition"])
        .arg(previous.unwrap_or_default())
        .args([&resolved, &background])
        .args([colors, shell])
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .spawn();
    // The lock's backdrop, made while the shell brings the new background in
    // and before nova-theme-apply mirrors it for the greeter. One that cannot
    // be made is removed: the lock then draws the background itself.
    let _ = backdrop::make(paths);
    drop(lock);

    let applied = Command::new("nova-theme-apply").status();
    if let Ok(mut child) = transition {
        let _ = child.wait();
    }
    sharp::start(paths, screens, false);
    let _ = Command::new("nova-hook")
        .args(["theme-set", &name])
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .status();
    match applied {
        Ok(status) if status.success() => Ok(()),
        Ok(_) => bail!("theme '{name}' is set, but some apps could not be updated"),
        Err(e) => bail!("theme '{name}' is set, but nova-theme-apply did not run: {e}"),
    }
}

/// The file in a render that says what it was made from (`made_from`).
const MADE_FROM: &str = ".made-from";

/// What a render of the theme `name` is made from, a line for each file with
/// its size and when it last changed: the templates, the user's and Nova's,
/// and the theme's own files, Nova's and the user's. Nova's change with every
/// update of Nova.
fn made_from(paths: &Paths, name: &str) -> String {
    let mut files = templates(paths);
    for dir in sources(paths, name) {
        files_under(&dir, &mut files);
    }
    files
        .iter()
        .map(|file| match fs::metadata(file) {
            Ok(m) => format!(
                "{}\t{}\t{}.{:09}\n",
                file.display(),
                m.len(),
                m.mtime(),
                m.mtime_nsec()
            ),
            Err(_) => format!("{}\n", file.display()),
        })
        .collect()
}

/// Every file under `dir`, in order of name; a folder linked in is not
/// followed.
fn files_under(dir: &Path, out: &mut Vec<PathBuf>) {
    let mut entries: Vec<fs::DirEntry> = fs::read_dir(dir)
        .into_iter()
        .flatten()
        .filter_map(|e| e.ok())
        .collect();
    entries.sort_by_key(|e| e.file_name());
    for entry in entries {
        if entry.file_type().is_ok_and(|t| t.is_dir()) {
            files_under(&entry.path(), out);
        } else {
            out.push(entry.path());
        }
    }
}

/// The theme in use, rendered and applied again when what it is made from
/// has changed since: Nova's templates or the theme after an update of Nova,
/// or the user's own. Run as the session starts (data/hypr/autostart.lua), so
/// that a new template reaches a theme set before it. So is a theme whose
/// background is gone (a picture deleted from ~/Pictures/Wallpapers): set
/// again, it takes the one it would have without that pick, rather than
/// leaving the desktop empty. With no theme set, a theme no longer
/// installed, or a render up to date, nothing is done.
pub fn refresh(paths: &Paths) -> Result<()> {
    let Some(name) = current(paths) else {
        return Ok(());
    };
    let background = paths.background();
    // A copy of Nova's wallpaper gone (or a development build's, in the
    // cache) is not a background gone: the installed picture takes its
    // place, and it is drawn again.
    sharp::mend(paths);
    let gone = fs::symlink_metadata(&background).is_ok() && fs::metadata(&background).is_err();
    let kept = fs::read_to_string(paths.theme().join(MADE_FROM)).unwrap_or_default();
    if sources(paths, &name).is_empty() || (!gone && kept == made_from(paths, &name)) {
        // The render is as it should be; the lock's backdrop is made if it
        // is missing or of another picture (one set by a Nova from before
        // backdrops, or by hand), a moment's work once, and the greeter's
        // mirror then has it too. Nova's wallpaper is drawn for the screens
        // if they are new.
        let _ = backdrop::renew(paths, false);
        if let Ok(shown) = fs::read_link(&background) {
            sharp::start(paths, sharp::screens_for(paths, &shown), false);
        }
        return Ok(());
    }
    set(paths, &name)
}

/// The background in use before a switch, for the shell to cross-fade from.
/// One inside the old render is deleted with it, so it is held in the runtime
/// directory by a hard link, or a copy.
fn hold_previous_background(paths: &Paths) -> Option<PathBuf> {
    if let Ok(entries) = fs::read_dir(&paths.runtime) {
        for e in entries.filter_map(|e| e.ok()) {
            if e.file_name()
                .to_string_lossy()
                .starts_with("background-previous.")
            {
                let _ = fs::remove_file(e.path());
            }
        }
    }
    let old = fs::canonicalize(paths.background())
        .ok()
        .filter(|p| p.is_file())?;
    let rendered = fs::canonicalize(paths.rendered()).ok()?;
    if !old.starts_with(&rendered) {
        return Some(old);
    }
    fs::create_dir_all(&paths.runtime).ok()?;
    let ext = old.extension().and_then(|e| e.to_str()).unwrap_or("img");
    let held = paths.runtime.join(format!("background-previous.{ext}"));
    fs::hard_link(&old, &held)
        .or_else(|_| fs::copy(&old, &held).map(drop))
        .ok()?;
    Some(held)
}

/// One preview per theme: the wordmark in its palette, named `<theme>.svg` so
/// the picker labels it with the theme's name, in Nova's state folder
/// (picture::state_folder: no link followed from it down). Files are
/// rewritten only when they change, which keeps their thumbnails, and only
/// previews are removed: those of themes no longer listed. Where that folder
/// is refused (a link, or no folder), the previews are made the same way in
/// the runtime folder's theme-previews, and the picker opens all the same:
/// nothing is written or removed through the link.
fn previews(paths: &Paths) -> Result<Vec<PathBuf>> {
    let tpl = paths.share.join("wordmark/nova.svg.tpl");
    let wordmark = fs::read_to_string(&tpl).context(tpl.display())?;
    let folder = picture::state_folder(paths, "theme-previews").or_else(|e| {
        eprintln!("nova-theme: {e}; the previews are made in the runtime folder");
        Folder::open(&paths.runtime.join("theme-previews"), Links::Refuse)
    })?;

    let names = list(paths);
    let mut previews = Vec::with_capacity(names.len());
    let mut kept = Vec::with_capacity(names.len());
    for name in &names {
        let Some(palette) = palette_of(paths, name) else {
            continue;
        };
        let svg = template::render(&wordmark, &palette);
        let file = OsString::from(format!("{name}.svg"));
        let on_disk = folder.read(&file, svg.len() as u64).ok();
        if on_disk.as_deref() != Some(svg.as_bytes()) {
            folder
                .write(&file, svg.as_bytes())
                .context(folder.path().join(&file).display())?;
        }
        previews.push(folder.path().join(&file));
        kept.push(file);
    }

    for file in folder.names() {
        if is_preview(&file) && !kept.contains(&file) {
            let _ = folder.remove(&file);
        }
    }
    Ok(previews)
}

/// A name previews gives: `<theme>.svg`, of a name a theme may have.
fn is_preview(file: &OsStr) -> bool {
    file.to_str()
        .and_then(|f| f.strip_suffix(".svg"))
        .is_some_and(|name| slug(name).is_ok_and(|s| s == name))
}

/// The login screen's copy of the theme in use's `file`, printed for
/// nova-theme-apply's mirror, which all can read: colors.toml, shell.toml or
/// chromium.theme, each made from the theme's palette as nova-theme reads it
/// (every value of its key's shape), never copied. colors.toml is its keys,
/// resolved; the other two Nova's own templates, rendered with it. A theme's
/// own file could be a link to a secret of the user's, or hold anything the
/// theme brought: the adaptive theme's colors.toml names its photo.
pub fn greeter_file(paths: &Paths, file: &str) -> Result<String> {
    let palette = Palette::load(&paths.theme().join("colors.toml"))?;
    match file {
        "colors.toml" => Ok(format!(
            "# The login screen's colors: the theme's, as nova-theme reads them.\n{}",
            palette.to_toml()
        )),
        "shell.toml" | "chromium.theme" => {
            let tpl = paths.share.join("templates").join(format!("{file}.tpl"));
            let text = fs::read_to_string(&tpl).context(tpl.display())?;
            Ok(template::render(&text, &palette))
        }
        _ => Err(Error::usage(format!(
            "greeter-file makes colors.toml, shell.toml or chromium.theme, not '{file}'"
        ))),
    }
}

/// Opens the theme picker and applies the choice.
pub fn pick(paths: &Paths) -> Result<()> {
    let previews = previews(paths)?;
    let selected = current(paths).and_then(|n| {
        previews
            .iter()
            .find(|p| p.file_stem().is_some_and(|s| *s == *n))
            .cloned()
    });
    let options = picker::Options {
        labels: true,
        filterable: true,
    };
    let Some(choice) = picker::pick(paths, &previews, selected.as_deref(), options)? else {
        return Ok(());
    };
    match choice.file_stem().and_then(|s| s.to_str()) {
        Some(name) => set(paths, name),
        None => bail!("the picker returned '{}'", choice.display()),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn only_a_previews_own_name_is_removed() {
        assert!(is_preview(OsStr::new("tokyo-night.svg")));
        assert!(is_preview(OsStr::new("retro-82.svg")));
        for other in ["Nord.svg", "notes.md", ".nova.1.0.part", ".svg", "a b.svg"] {
            assert!(!is_preview(OsStr::new(other)), "{other}");
        }
    }

    #[test]
    fn normalises_theme_names() {
        assert_eq!(slug("Tokyo Night").unwrap(), "tokyo-night");
        assert_eq!(slug("retro-82").unwrap(), "retro-82");
        assert!(slug("../etc").is_err());
        assert!(slug("").is_err());
        assert!(slug(".hidden").is_err());
        assert_eq!(slug(&"a".repeat(128)).unwrap(), "a".repeat(128));
        assert!(slug(&"a".repeat(129)).is_err());
    }

    // A wallpaper's name is its theme's and, after the mark, its design's
    // (wallpaper::Design::name): no theme's name may have it, or one theme's
    // wallpaper could be taken for another's.
    #[test]
    fn no_theme_name_has_a_wallpapers_mark() {
        let mark = crate::wallpaper::MARK;
        assert!(slug(&format!("nord{mark}wave")).is_err());
        assert!(slug(&format!("{mark}")).is_err());
        assert!(slug("catppuccin-latte").is_ok() && slug("a.b_c").is_ok());
    }
}
