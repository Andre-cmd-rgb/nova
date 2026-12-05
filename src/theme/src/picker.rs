//! The shell's image picker, driven over IPC.
//!
//! The picker shows small JPEG thumbnails, made once per image by vipsthumbnail
//! and kept by path, size and mtime in ~/.local/state/nova/thumbnails, a
//! folder reached through no link (picture::Folder). It reports a choice by
//! writing the chosen path to a selection file and then creating a done file.

use std::ffi::{OsStr, OsString};
use std::fs;
use std::os::unix::fs::MetadataExt;
use std::path::{Path, PathBuf};
use std::process::{self, Command, Stdio};
use std::sync::atomic::{AtomicUsize, Ordering};
use std::thread;
use std::time::{Duration, Instant, SystemTime};

use crate::error::{bail, Context, Result};
use crate::fsutil::{base64, fnv1a, read_decoded, remove_if_present, DECODED_MOST};
use crate::image;
use crate::paths::Paths;
use crate::picture::{Folder, Links};
use crate::sandbox;

pub struct Options {
    /// Captions from file names ("tokyo-night.svg" reads "Tokyo Night").
    pub labels: bool,
    /// Typing filters the images by name.
    pub filterable: bool,
}

/// Thumbnails untouched this long are deleted when they are not in use.
const THUMBNAIL_MAX_AGE: Duration = Duration::from_secs(60 * 24 * 60 * 60);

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

/// A folder <name> in Nova's state folder, the thumbnails, the theme
/// picker's previews or the adaptive theme's colors, opened refusing links
/// from it down (picture::Folder).
/// Nova's state folder itself may be a link, as the folders above it may: a
/// home whose ~/.local/state is kept elsewhere is the user's choice, and
/// whatever could make that link could change the state folder itself. It
/// must never be in a folder apps can write to (~/.cache, ~/Pictures):
/// nothing in it would be Nova's alone then.
/// Not ~/.cache, where they were: a Flatpak app given `xdg-cache` may write
/// there, and could turn the folder into a link to one of the user's, whose
/// files the pruning then deleted, or swap a thumbnail for a picture of its
/// own for the shell to decode.
pub fn state_folder(paths: &Paths, name: &str) -> Result<Folder> {
    Folder::open(&paths.state, Links::Follow)?.folder(name)
}

/// A thumbnail for each image, generated in parallel where missing; none for
/// one whose thumbnail cannot be made, nor for any when the folder is refused
/// (a link, as an app given the cache could make it). The shell then shows
/// the image by its name: it is never shown as itself, for the shell to
/// decode (a picture in Wallpapers may be anything an app that can write to
/// Pictures put there).
pub fn thumbnails(paths: &Paths, images: &[PathBuf]) -> Vec<Option<PathBuf>> {
    let folder = match state_folder(paths, "thumbnails") {
        Ok(folder) => folder,
        Err(e) => {
            eprintln!("nova-theme: {e}");
            return vec![None; images.len()];
        }
    };
    let planned: Vec<OsString> = images.iter().map(|i| thumbnail_name(i)).collect();
    let missing: Vec<(&PathBuf, &OsString)> = images
        .iter()
        .zip(&planned)
        .filter(|(_, t)| !folder.has_file(t))
        .collect();

    if !missing.is_empty() && image::samples_folder(&paths.runtime).is_ok() {
        let next = AtomicUsize::new(0);
        let workers = thread::available_parallelism()
            .map_or(4, |n| n.get())
            .min(missing.len());
        thread::scope(|scope| {
            for _ in 0..workers {
                scope.spawn(|| {
                    while let Some((image, thumb)) =
                        missing.get(next.fetch_add(1, Ordering::Relaxed))
                    {
                        generate(paths, &folder, image, thumb);
                    }
                });
            }
        });
    }

    prune(&folder, &planned);
    planned
        .into_iter()
        .map(|t| folder.has_file(&t).then(|| folder.path().join(t)))
        .collect()
}

/// A thumbnail as a row has it: its path, or nothing for none.
pub fn shown(thumbnail: &Option<PathBuf>) -> String {
    thumbnail
        .as_ref()
        .map(|t| t.display().to_string())
        .unwrap_or_default()
}

/// `<hash>.jpg`, by the image's path, size and time.
fn thumbnail_name(image: &Path) -> OsString {
    let (size, mtime, nsec) =
        fs::metadata(image).map_or((0, 0, 0), |m| (m.size(), m.mtime(), m.mtime_nsec()));
    let hash = fnv1a(&[
        image.as_os_str().as_encoded_bytes(),
        &size.to_le_bytes(),
        &mtime.to_le_bytes(),
        &nsec.to_le_bytes(),
    ]);
    format!("{hash:016x}.jpg").into()
}

/// A name thumbnail_name gives, the only files pruned.
fn is_thumbnail(name: &OsStr) -> bool {
    name.to_str()
        .and_then(|n| n.strip_suffix(".jpg"))
        .is_some_and(|hash| {
            hash.len() == 16 && hash.bytes().all(|b| matches!(b, b'0'..=b'9' | b'a'..=b'f'))
        })
}

/// Each vipsthumbnail runs single-threaded; the callers fan out one per image.
/// It runs in a sandbox (crate::sandbox), writing in a folder of its own in
/// the runtime folder (`sample.<pid>.<thumbnail>`, which image::samples_folder
/// clears when a nova-theme killed midway left it), and the thumbnail is
/// then written into <folder>, whole, as <name>: what it wrote read as a
/// regular file of at most fsutil::DECODED_MOST bytes, never through a link
/// (fsutil::read_decoded).
fn generate(paths: &Paths, folder: &Folder, image: &Path, name: &OsStr) {
    let image = std::path::absolute(image).unwrap_or_else(|_| image.to_path_buf());
    let work = paths.runtime.join(format!(
        "sample.{}.{}",
        process::id(),
        name.to_string_lossy()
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
    let made = sandbox::decoder("vipsthumbnail", &image, &work, &[("VIPS_CONCURRENCY", "1")])
        .arg(&image)
        .args(["--size", "1536x864", "--smartcrop", "centre", "--path"])
        .arg(format!("{}[Q=82,strip]", tmp.display()))
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .status()
        .is_ok_and(|s| s.success());
    if made {
        if let Ok(bytes) = read_decoded(&tmp, DECODED_MOST) {
            let _ = folder.write(name, &bytes);
        }
    }
    let _ = fs::remove_dir_all(&work);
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
        let name = thumbnail_name(Path::new("/nonexistent/sea.jpg"));
        assert!(is_thumbnail(&name), "{name:?}");
        for other in [
            "0123456789ABCDEF.jpg",
            "0123456789abcde.jpg",
            "0123456789abcdef.jpeg",
            "0123456789abcdef.jpg.1.making",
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
