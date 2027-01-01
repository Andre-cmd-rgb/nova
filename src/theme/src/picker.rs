//! The shell's image picker, driven over IPC. What it shows is a file of rows:
//! thousands of them are more than a command line takes. It writes the chosen
//! path to a second, then opens a third, a pipe, for writing: what is waited
//! for.

use std::fs::{self, File};
use std::os::unix::fs::MetadataExt;
use std::path::{Path, PathBuf};
use std::process::{self, Command, Stdio};
use std::sync::mpsc::{self, RecvTimeoutError};
use std::thread;
use std::time::Duration;

use crate::error::{bail, Context, Result};
use crate::paths::Paths;
use crate::thumbnails;

/// The request's files, gone however the picker ends.
struct Answer {
    rows: PathBuf,
    choice: PathBuf,
    done: PathBuf,
}

impl Drop for Answer {
    fn drop(&mut self) {
        let _ = fs::remove_file(&self.rows);
        let _ = fs::remove_file(&self.choice);
        let _ = fs::remove_file(&self.done);
    }
}

/// Shows `images`, with `selected` highlighted, and returns the one picked, or
/// None when the picker is dismissed. It opens with the thumbnails there are:
/// one not made yet the shell draws as it comes to it.
pub fn pick(paths: &Paths, images: &[PathBuf], selected: Option<&Path>) -> Result<Option<PathBuf>> {
    if images.is_empty() {
        bail!("there is nothing to pick from");
    }
    let rows: Vec<String> = images
        .iter()
        .map(|image| match thumbnails::made(paths, image) {
            Some(thumbnail) => format!("{}\t{}\n", image.display(), thumbnail.display()),
            None => format!("{}\n", image.display()),
        })
        .collect();

    fs::create_dir_all(&paths.runtime).context(paths.runtime.display())?;
    let file = |end: &str| {
        paths
            .runtime
            .join(format!("picker.{}.{end}", process::id()))
    };
    let answer = Answer {
        rows: file("rows"),
        choice: file("choice"),
        done: file("done"),
    };
    fs::write(&answer.rows, rows.concat()).context(answer.rows.display())?;
    let piped = Command::new("mkfifo").arg(&answer.done).status();
    if !piped.context("mkfifo")?.success() {
        bail!("{}: could not be made", answer.done.display());
    }
    let (tell, told) = mpsc::channel();
    let pipe = answer.done.clone();
    thread::spawn(move || tell.send(File::open(pipe).map(drop)));

    let opened = Command::new("nova-shell")
        .args(["image-picker", "open"])
        .arg(&answer.rows)
        .arg(selected.unwrap_or(Path::new("")))
        .args([&answer.choice, &answer.done])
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
