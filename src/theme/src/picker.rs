//! The shell's image picker, driven over IPC.
//!
//! The picker shows JPEG thumbnails, made once per image by vipsthumbnail and
//! kept by path, size and mtime in ~/.local/state/nova/thumbnails, a folder
//! reached through no link (picture::Folder): `<hash>.jpg`, 1536x864, for the
//! pickers' open slice on a 2x screen, and for a background's tile in
//! Settings › Appearance `<hash>.tile.jpg`, 640x360, made from it, which has a
//! fifth of its pixels to decode. The shell shows both as they are, as files
//! nova-theme made (plugins/image-picker/ImagePickerModel.js). It reports a
//! choice by writing the chosen path to a selection file and then creating a
//! done file.

use std::ffi::{OsStr, OsString};
use std::fs;
use std::os::unix::fs::MetadataExt;
use std::path::{Path, PathBuf};
use std::process::{self, Command, Stdio};
use std::sync::atomic::{AtomicUsize, Ordering};
use std::thread;
use std::time::{Duration, Instant, SystemTime};

use crate::error::{bail, Context, Result};
use crate::fsutil::{base64, fnv1a, printable, read_decoded, remove_if_present, DECODED_MOST};
use crate::image;
use crate::paths::Paths;
use crate::picture::{state_folder, Folder};
use crate::sandbox;

pub struct Options {
    /// Captions from file names ("tokyo-night.svg" reads "Tokyo Night").
    pub labels: bool,
    /// Typing filters the images by name.
    pub filterable: bool,
}

/// Thumbnails untouched this long are deleted when they are not in use.
const THUMBNAIL_MAX_AGE: Duration = Duration::from_secs(60 * 24 * 60 * 60);

/// A picker's thumbnail: the open slice of the image picker, 768x475 at
/// most, on a 2x screen (plugins/image-picker/ImagePicker.qml).
const THUMBNAIL_SIZE: &str = "1536x864";

/// A tile's: Settings' background tile, 118x70, drawn from a picture twice
/// its size, on a 2x screen with text a quarter larger (ThemeView.qml).
const TILE_SIZE: (u32, u32) = (640, 360);

/// Removes the request files however the picker ends.
struct Request {
    selection: PathBuf,
    done: PathBuf,
}

impl Drop for Request {
    fn drop(&mut self) {
        let _ = fs::remove_file(&self.selection);
        let _ = fs::remove_file(&self.done);
    }
}

/// Shows `images`, with `selected` highlighted, and returns the one picked, or
/// None when the picker is dismissed.
pub fn pick(
    paths: &Paths,
    images: &[PathBuf],
    selected: Option<&Path>,
    options: Options,
) -> Result<Option<PathBuf>> {
    if images.is_empty() {
        bail!("there is nothing to pick from");
    }
    let rows: Vec<String> = images
        .iter()
        .zip(thumbnails(paths, images))
        .map(|(image, thumb)| format!("{}\t{}", image.display(), shown(&thumb)))
        .collect();

    fs::create_dir_all(&paths.runtime).context(paths.runtime.display())?;
    let id = format!("picker.{}", process::id());
    let request = Request {
        selection: paths.runtime.join(format!("{id}.selection")),
        done: paths.runtime.join(format!("{id}.done")),
    };
    remove_if_present(&request.selection).context(request.selection.display())?;
    remove_if_present(&request.done).context(request.done.display())?;

    let flag = |on: bool| if on { "true" } else { "false" };
    let opened = Command::new("nova-shell")
        .args(["image-picker", "open", ""])
        .arg(base64(rows.join("\n").as_bytes()))
        .arg(selected.unwrap_or(Path::new("")))
        .args([&request.selection, &request.done])
        .args([flag(options.labels), flag(options.filterable)])
        .stdin(Stdio::null())
        .stderr(Stdio::inherit())
        .output()
        .context("nova-shell")?;
    if String::from_utf8_lossy(&opened.stdout).trim() != "ok" {
        bail!("the shell did not open the picker");
    }

    let mut checked = Instant::now();
    while !request.done.exists() {
        thread::sleep(Duration::from_millis(15));
        if checked.elapsed() > Duration::from_secs(2) {
            if !shell_running() {
                bail!("the shell exited while the picker was open");
            }
            checked = Instant::now();
        }
    }
    let choice = fs::read_to_string(&request.selection).unwrap_or_default();
    let choice = choice.trim_end_matches('\n');
    Ok((!choice.is_empty()).then(|| PathBuf::from(choice)))
}

/// Whether a Quickshell process is alive in this session: this user's,
/// started with this home and runtime folder, as nova-session-pgrep has it.
/// Another session's shell (a test's) is not the one that opened the picker.
fn shell_running() -> bool {
    let Ok(entries) = fs::read_dir("/proc") else {
        return true;
    };
    let uid = fs::metadata("/proc/self").map(|m| m.uid()).ok();
    let session = session_of(&std::env::vars_os().collect::<Vec<_>>());
    entries.filter_map(|e| e.ok()).any(|e| {
        let ours = e.metadata().is_ok_and(|m| Some(m.uid()) == uid);
        ours && fs::read_to_string(e.path().join("comm"))
            .is_ok_and(|c| matches!(c.trim_end(), "qs" | "quickshell"))
            && fs::read(e.path().join("environ")).is_ok_and(|env| session_in(&env) == session)
    })
}

/// HOME and XDG_RUNTIME_DIR, the two that tell one session from another.
type Session = (Option<std::ffi::OsString>, Option<std::ffi::OsString>);

fn session_of(vars: &[(std::ffi::OsString, std::ffi::OsString)]) -> Session {
    let get = |name: &str| vars.iter().find(|(k, _)| k == name).map(|(_, v)| v.clone());
    (get("HOME"), get("XDG_RUNTIME_DIR"))
}

/// The session in a process's environ: NUL-separated NAME=value entries.
fn session_in(environ: &[u8]) -> Session {
    use std::os::unix::ffi::OsStrExt;
    let vars: Vec<_> = environ
        .split(|&b| b == 0)
        .filter_map(|entry| {
            let at = entry.iter().position(|&b| b == b'=')?;
            Some((
                std::ffi::OsStr::from_bytes(&entry[..at]).to_owned(),
                std::ffi::OsStr::from_bytes(&entry[at + 1..]).to_owned(),
            ))
        })
        .collect();
    session_of(&vars)
}

/// A thumbnail for each image, generated in parallel where missing; none for
/// one whose thumbnail cannot be made, nor for any when the folder is refused
/// (a link, as an app given the cache could make it). The shell then shows
/// the image by its name: it is never shown as itself, for the shell to
/// decode (a picture in Wallpapers may be anything an app that can write to
/// Pictures put there).
pub fn thumbnails(paths: &Paths, images: &[PathBuf]) -> Vec<Option<PathBuf>> {
    made(paths, images, false)
        .into_iter()
        .map(|shown| shown.thumbnail)
        .collect()
}

/// What an image is shown by: its thumbnail, and its tile's.
pub struct Shown {
    pub thumbnail: Option<PathBuf>,
    pub tile: Option<PathBuf>,
}

/// As thumbnails(), with each one's tile too, made with it, or from it where
/// it was made before.
pub fn with_tiles(paths: &Paths, images: &[PathBuf]) -> Vec<Shown> {
    made(paths, images, true)
}

fn made(paths: &Paths, images: &[PathBuf], tiles: bool) -> Vec<Shown> {
    let none = || {
        images
            .iter()
            .map(|_| Shown {
                thumbnail: None,
                tile: None,
            })
            .collect()
    };
    let folder = match state_folder(paths, "thumbnails") {
        Ok(folder) => folder,
        Err(e) => {
            eprintln!("nova-theme: {e}");
            return none();
        }
    };
    let planned: Vec<Names> = images.iter().map(|i| names(i)).collect();
    let missing: Vec<(&PathBuf, &Names)> = images
        .iter()
        .zip(&planned)
        .filter(|(_, n)| !folder.has_file(&n.thumbnail) || (tiles && !folder.has_file(&n.tile)))
        .collect();

    if !missing.is_empty() && image::samples_folder(&paths.runtime).is_ok() {
        let next = AtomicUsize::new(0);
        let workers = thread::available_parallelism()
            .map_or(4, |n| n.get())
            .min(missing.len());
        thread::scope(|scope| {
            for _ in 0..workers {
                scope.spawn(|| {
                    while let Some((image, names)) =
                        missing.get(next.fetch_add(1, Ordering::Relaxed))
                    {
                        generate(paths, &folder, image, names, tiles);
                    }
                });
            }
        });
    }

    // A listed image's tile is in use whether or not this list shows it.
    let in_use: Vec<OsString> = planned
        .iter()
        .flat_map(|n| [n.thumbnail.clone(), n.tile.clone()])
        .collect();
    prune(&folder, &in_use);
    let kept = |name: &OsStr| folder.has_file(name).then(|| folder.path().join(name));
    planned
        .iter()
        .map(|n| Shown {
            thumbnail: kept(&n.thumbnail),
            tile: if tiles { kept(&n.tile) } else { None },
        })
        .collect()
}

/// A thumbnail as a row has it: its path, or nothing for none, and for one
/// whose path a row cannot carry (fsutil::printable: a state folder named
/// with a tab).
pub fn shown(thumbnail: &Option<PathBuf>) -> String {
    thumbnail
        .as_ref()
        .filter(|t| printable(t))
        .map(|t| t.display().to_string())
        .unwrap_or_default()
}

/// An image's thumbnail and tile, by name in the thumbnails folder.
struct Names {
    thumbnail: OsString,
    tile: OsString,
}

/// `<hash>.jpg` and `<hash>.tile.jpg`, by the image's path, size and time.
fn names(image: &Path) -> Names {
    let (size, mtime, nsec) =
        fs::metadata(image).map_or((0, 0, 0), |m| (m.size(), m.mtime(), m.mtime_nsec()));
    let hash = fnv1a(&[
        image.as_os_str().as_encoded_bytes(),
        &size.to_le_bytes(),
        &mtime.to_le_bytes(),
        &nsec.to_le_bytes(),
    ]);
    Names {
        thumbnail: format!("{hash:016x}.jpg").into(),
        tile: format!("{hash:016x}.tile.jpg").into(),
    }
}

/// A name names() gives, the only files pruned.
fn is_thumbnail(name: &OsStr) -> bool {
    name.to_str()
        .and_then(|n| n.strip_suffix(".jpg"))
        .map(|n| n.strip_suffix(".tile").unwrap_or(n))
        .is_some_and(|hash| {
            hash.len() == 16 && hash.bytes().all(|b| matches!(b, b'0'..=b'9' | b'a'..=b'f'))
        })
}

/// Each vipsthumbnail runs single-threaded; the callers fan out one per image.
/// It runs in a sandbox (crate::sandbox), writing in a folder of its own in
/// the runtime folder (`sample.<pid>.<thumbnail>`, which image::samples_folder
/// clears when a nova-theme killed midway left it), and the thumbnail is
/// then written into <folder>, whole, as its name: what it wrote read as a
/// regular file of at most fsutil::DECODED_MOST bytes, never through a link
/// (fsutil::read_decoded). With <tiles>, its tile is drawn from it the same
/// way, in the sandbox: from the thumbnail just made, or from the one made
/// before, copied into that folder from <folder>, through no link.
fn generate(paths: &Paths, folder: &Folder, image: &Path, names: &Names, tiles: bool) {
    let image = std::path::absolute(image).unwrap_or_else(|_| image.to_path_buf());
    let work = paths.runtime.join(format!(
        "sample.{}.{}",
        process::id(),
        names.thumbnail.to_string_lossy()
    ));
    let tmp = work.join("thumbnail.jpg");
    // vipsthumbnail puts the image's name where its output path has a %s.
    if tmp.to_string_lossy().contains('%') {
        return;
    }
    let _ = fs::remove_dir_all(&work);
    if fs::create_dir(&work).is_err() {
        return;
    }
    let made = if folder.has_file(&names.thumbnail) {
        folder
            .read(&names.thumbnail, DECODED_MOST)
            .and_then(|bytes| fs::write(&tmp, bytes))
            .is_ok()
    } else {
        shrink(&image, &work, &tmp, THUMBNAIL_SIZE)
            && read_decoded(&tmp, DECODED_MOST)
                .and_then(|bytes| folder.write(&names.thumbnail, &bytes))
                .is_ok()
    };
    if made && tiles && !folder.has_file(&names.tile) {
        let tile = work.join("tile.jpg");
        let (width, height) = TILE_SIZE;
        if shrink(&tmp, &work, &tile, &format!("{width}x{height}")) {
            if let Ok(bytes) = read_decoded(&tile, DECODED_MOST) {
                let _ = folder.write(&names.tile, &bytes);
            }
        }
    }
    let _ = fs::remove_dir_all(&work);
}

/// <from> drawn as the JPEG <to>, <size> (WxH) cut from its middle, by
/// vipsthumbnail in the sandbox, which may write in <work> alone.
fn shrink(from: &Path, work: &Path, to: &Path, size: &str) -> bool {
    sandbox::decoder("vipsthumbnail", from, work, &[("VIPS_CONCURRENCY", "1")])
        .arg(from)
        .args(["--size", size, "--smartcrop", "centre", "--path"])
        .arg(format!("{}[Q=82,strip]", to.display()))
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .status()
        .is_ok_and(|s| s.success())
}

/// Thumbnails not in use and untouched for THUMBNAIL_MAX_AGE go; nothing in
/// the folder but a thumbnail is ever removed.
fn prune(folder: &Folder, in_use: &[OsString]) {
    let now = SystemTime::now();
    for name in folder.names() {
        if !is_thumbnail(&name) || in_use.contains(&name) {
            continue;
        }
        let old = folder
            .look(&name)
            .ok()
            .flatten()
            .filter(|m| m.is_file())
            .and_then(|m| m.modified().ok())
            .is_some_and(|t| now.duration_since(t).unwrap_or_default() > THUMBNAIL_MAX_AGE);
        if old {
            let _ = folder.remove(&name);
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn reads_the_session_from_an_environ() {
        let env = b"PATH=/usr/bin\0HOME=/home/a\0XDG_RUNTIME_DIR=/run/user/1000\0EMPTY=\0";
        let (home, runtime) = session_in(env);
        assert_eq!(home.as_deref(), Some(std::ffi::OsStr::new("/home/a")));
        assert_eq!(
            runtime.as_deref(),
            Some(std::ffi::OsStr::new("/run/user/1000"))
        );
    }

    #[test]
    fn only_a_thumbnails_own_name_is_pruned() {
        let names = names(Path::new("/nonexistent/sea.jpg"));
        assert!(is_thumbnail(&names.thumbnail), "{:?}", names.thumbnail);
        assert!(is_thumbnail(&names.tile), "{:?}", names.tile);
        assert_eq!(
            names.tile.to_str().unwrap(),
            names
                .thumbnail
                .to_str()
                .unwrap()
                .replace(".jpg", ".tile.jpg")
        );
        for other in [
            "0123456789ABCDEF.jpg",
            "0123456789abcde.jpg",
            "0123456789abcdef.jpeg",
            "0123456789abcdef.jpg.1.making",
            "0123456789abcdef.tile.tile.jpg",
            "0123456789abcdef.small.jpg",
            "0123456789ABCDEF.tile.jpg",
            ".nova.1.0.part",
            "thesis.odt",
        ] {
            assert!(!is_thumbnail(OsStr::new(other)), "{other}");
        }
    }

    #[test]
    fn a_test_home_is_another_session() {
        let ours = session_in(b"HOME=/home/a\0XDG_RUNTIME_DIR=/run/user/1000\0");
        let test = session_in(b"HOME=/tmp/x/home\0XDG_RUNTIME_DIR=/run/user/1000\0");
        assert_ne!(ours, test);
    }
}
