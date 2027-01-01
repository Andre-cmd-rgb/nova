//! The shell's image picker, driven over IPC. It writes the chosen path to
//! one file, then opens another, a pipe, for writing: what is waited for.

use std::fs::{self, File};
use std::os::unix::fs::MetadataExt;
use std::path::{Path, PathBuf};
use std::process::{self, Command, Stdio};
use std::sync::mpsc::{self, RecvTimeoutError};
use std::thread;
use std::time::Duration;

use crate::error::{bail, Context, Result};
use crate::fsutil::base64;
use crate::paths::Paths;
use crate::thumbnails;

/// The answer's two files, gone however the picker ends.
struct Answer {
    choice: PathBuf,
    done: PathBuf,
}

impl Drop for Answer {
    fn drop(&mut self) {
        let _ = fs::remove_file(&self.choice);
        let _ = fs::remove_file(&self.done);
    }
}

/// Shows `images`, with `selected` highlighted, and returns the one picked, or
/// None when the picker is dismissed. With `named`, each is captioned by its
/// file's name ("tokyo-night.svg" reads "Tokyo Night"), and typing finds it.
pub fn pick(
    paths: &Paths,
    images: &[PathBuf],
    selected: Option<&Path>,
    named: bool,
) -> Result<Option<PathBuf>> {
    if images.is_empty() {
        bail!("there is nothing to pick from");
    }
    let rows: Vec<String> = images
        .iter()
        .zip(thumbnails::of(paths, images, false))
        .map(|(image, shown)| format!("{}\t{}", image.display(), or_none(&shown.thumbnail)))
        .collect();

    fs::create_dir_all(&paths.runtime).context(paths.runtime.display())?;
    let file = |end: &str| {
        paths
            .runtime
            .join(format!("picker.{}.{end}", process::id()))
    };
    let answer = Answer {
        choice: file("choice"),
        done: file("done"),
    };
    let piped = Command::new("mkfifo").arg(&answer.done).status();
    if !piped.context("mkfifo")?.success() {
        bail!("{}: could not be made", answer.done.display());
    }
    let (tell, told) = mpsc::channel();
    let pipe = answer.done.clone();
    thread::spawn(move || tell.send(File::open(pipe).map(drop)));

    let named = if named { "true" } else { "false" };
    let opened = Command::new("nova-shell")
        .args(["image-picker", "open", ""])
        .arg(base64(rows.join("\n").as_bytes()))
        .arg(selected.unwrap_or(Path::new("")))
        .args([&answer.choice, &answer.done])
        .args([named, named])
        .stdin(Stdio::null())
        .stderr(Stdio::inherit())
        .output()
        .context("nova-shell")?;
    if String::from_utf8_lossy(&opened.stdout).trim() != "ok" {
        bail!("the shell did not open the picker");
    }

    while let Err(RecvTimeoutError::Timeout) = told.recv_timeout(Duration::from_secs(5)) {
        if !shell_running() {
            bail!("the shell exited while the picker was open");
        }
    }
    let choice = fs::read_to_string(&answer.choice).unwrap_or_default();
    let choice = choice.trim_end_matches('\n');
    Ok((!choice.is_empty()).then(|| PathBuf::from(choice)))
}

/// A path as a field of a row: nothing for none.
pub fn or_none(path: &Option<PathBuf>) -> String {
    path.as_ref()
        .map(|p| p.display().to_string())
        .unwrap_or_default()
}

/// Whether this user has a Quickshell running.
fn shell_running() -> bool {
    let uid = |path: &Path| fs::metadata(path).map(|m| m.uid()).ok();
    let mine = uid(Path::new("/proc/self"));
    fs::read_dir("/proc")
        .into_iter()
        .flatten()
        .flatten()
        .map(|entry| entry.path())
        .any(|process| {
            uid(&process) == mine
                && fs::read_to_string(process.join("comm"))
                    .is_ok_and(|name| matches!(name.trim_end(), "qs" | "quickshell"))
        })
}
