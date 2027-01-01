//! What is made of a picture, once for as long as its file does not change,
//! and kept in ~/.local/state/nova/thumbnails:
//!
//! ```text
//! <mark>.jpg        1536x864, a picker's open slice on a 2x screen
//! <mark>.tile.jpg   640x360, a tile in Settings › Appearance
//! <mark>.ppm        the whole picture, 384 pixels a side at most: what
//!                   nova-theme itself looks at (sample)
//! ```
//!
//! The shell decodes the first two as they are, only by these names in that
//! folder (Commons/ThemeThumbnails.js). A picture may be anything a person or
//! an app downloaded, so libvips reads it in nova-sandboxed, for so long and
//! with so much memory at most; one it cannot read is listed without.

use std::env;
use std::fs::{self, File};
use std::path::{Path, PathBuf};
use std::process::{self, Command, Stdio};
use std::sync::Mutex;
use std::thread;
use std::time::{Duration, Instant, SystemTime};

use crate::error::{bail, Context, Result};
use crate::fsutil;
use crate::image::Pixels;
use crate::paths::Paths;

/// What nothing used for this long is removed.
const UNUSED: Duration = Duration::from_secs(60 * 24 * 60 * 60);

/// How long a listing makes what is missing: a folder of thousands of photos
/// is listed with what there is by then, and the rest is made the next times.
const PATIENCE: Duration = Duration::from_secs(5);

/// vipsthumbnail's words for each: how large, and how it is cut.
const THUMBNAIL: [&str; 4] = ["--size", "1536x864", "--smartcrop", "centre"];
const TILE: [&str; 4] = ["--size", "640x360", "--smartcrop", "centre"];
const SAMPLE: [&str; 2] = ["--size", "384x384"];

/// What a picture is shown by, where it could be made.
pub struct Shown {
    pub thumbnail: Option<PathBuf>,
    pub tile: Option<PathBuf>,
}

fn folder(paths: &Paths) -> PathBuf {
    paths.state.join("thumbnails")
}

/// `image` as a few thousand pixels, upright.
pub fn sample(paths: &Paths, image: &Path) -> Result<Pixels> {
    let image = fs::canonicalize(image).context(image.display())?;
    let [_, _, file] = files(&folder(paths), &image);
    if let Ok(pixels) = Pixels::read(&file) {
        return Ok(pixels);
    }
    draw(&image, &file, &SAMPLE)?;
    Pixels::read(&file)
}

/// The thumbnail of `image` if it is made already.
pub fn made(paths: &Paths, image: &Path) -> Option<PathBuf> {
    let [thumbnail, _, _] = files(&folder(paths), image);
    used(&thumbnail).then_some(thumbnail)
}

/// A thumbnail for each of `images`, made side by side where missing, as far
/// as PATIENCE goes; with `all`, a tile and a sample too, so that whichever is
/// picked comes in at once.
pub fn of(paths: &Paths, images: &[PathBuf], all: bool) -> Vec<Shown> {
    let folder = folder(paths);
    let todo = Mutex::new(images.iter());
    let started = Instant::now();
    let next = || {
        let mut todo = todo.lock().ok()?;
        if started.elapsed() > PATIENCE {
            return None;
        }
        todo.next()
    };
    let workers = thread::available_parallelism().map_or(4, |n| n.get());
    thread::scope(|scope| {
        for _ in 0..workers.min(images.len()) {
            scope.spawn(|| {
                while let Some(image) = next() {
                    // A failure shows as a picture without a thumbnail.
                    let _ = make(&folder, image, all);
                }
            });
        }
    });
    if all {
        clear(&folder);
    }
    images
        .iter()
        .map(|image| {
            let [thumbnail, tile, _] = files(&folder, image);
            Shown {
                thumbnail: Some(thumbnail).filter(|f| f.is_file()),
                tile: Some(tile).filter(|f| all && f.is_file()),
            }
        })
        .collect()
}

/// Where the thumbnail, the tile and the sample of `image` are kept.
fn files(folder: &Path, image: &Path) -> [PathBuf; 3] {
    let image = fs::canonicalize(image).unwrap_or_else(|_| image.to_owned());
    let mark = fsutil::mark(&image);
    ["jpg", "tile.jpg", "ppm"].map(|end| folder.join(format!("{mark}.{end}")))
}

fn make(folder: &Path, image: &Path, all: bool) -> Result<()> {
    let [thumbnail, tile, sample] = files(folder, image);
    if !used(&thumbnail) {
        draw(image, &thumbnail, &THUMBNAIL)?;
    }
    if all && !used(&tile) {
        // From the thumbnail, a fifth of the pixels to read.
        draw(&thumbnail, &tile, &TILE)?;
    }
    if all && !used(&sample) {
        draw(image, &sample, &SAMPLE)?;
    }
    Ok(())
}

/// `image` drawn as <out> by vipsthumbnail with <options>, whole or not at
/// all: the sandbox writes in a folder of its own, beside <out>.
fn draw(image: &Path, out: &Path, options: &[&str]) -> Result<()> {
    let image = std::path::absolute(image).context(image.display())?;
    let name = out.file_name().and_then(|n| n.to_str()).unwrap_or_default();
    let work = out.with_file_name(format!(".{}.{name}", process::id()));
    let made = work.join(name);
    fs::create_dir_all(&work).context(work.display())?;
    let save = if name.ends_with(".jpg") {
        "[Q=82,strip]"
    } else {
        ""
    };
    let sandboxed =
        env::var_os("NOVA_SANDBOXED").unwrap_or("/usr/lib/nova/bin/nova-sandboxed".into());
    let status = Command::new("timeout")
        .args(["-k", "1", "10"])
        .arg(sandboxed)
        .args([&image, &work])
        .args(["env", "VIPS_CONCURRENCY=1"])
        .args(["prlimit", "--as=2147483648", "--core=0"])
        .arg("vipsthumbnail")
        .arg(&image)
        .args(options)
        .arg("--path")
        .arg(format!("{}{save}", made.display()))
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .status();
    let drawn = status.is_ok_and(|s| s.success()) && fs::rename(&made, out).is_ok();
    let _ = fs::remove_dir_all(&work);
    if !drawn {
        bail!("{}: this picture cannot be read", image.display());
    }
    Ok(())
}

fn age(file: &Path) -> Option<Duration> {
    let time = fs::metadata(file).and_then(|m| m.modified()).ok()?;
    Some(time.elapsed().unwrap_or_default())
}

/// Whether <file> is there; its time is when it was last used, by the month.
fn used(file: &Path) -> bool {
    let Some(age) = age(file) else {
        return false;
    };
    if age > UNUSED / 2 {
        let _ = File::open(file).and_then(|f| f.set_modified(SystemTime::now()));
    }
    true
}

fn clear(folder: &Path) {
    for entry in fs::read_dir(folder).into_iter().flatten().flatten() {
        let path = entry.path();
        if age(&path).is_some_and(|age| age > UNUSED) {
            let _ = fs::remove_file(&path).or_else(|_| fs::remove_dir_all(&path));
        }
    }
}
