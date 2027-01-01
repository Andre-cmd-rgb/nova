//! What is made of a picture, once for as long as its file does not change,
//! and kept in ~/.local/state/nova/thumbnails:
//!
//! ```text
//! <mark>.jpg        1536x864, a picker's open slice on a 2x screen
//! <mark>.tile.jpg   640x360, a tile in Settings › Appearance
//! <mark>.ppm        the whole picture, 384 pixels a side at most: what
//!                   nova-theme itself looks at (sample)
//! <mark>.broken     empty: libvips could not read it (broken)
//! ```
//!
//! Nova's own wallpapers bring the first two with them (theme/wallpapers/render):
//! made here, they would take a laptop's whole processor for seconds after the
//! first login.
//!
//! The shell decodes the first two as they are, only by these names in these
//! folders (Commons/ThemeThumbnails.js). A picture may be anything a person or
//! an app downloaded, so libvips reads it in nova-sandboxed, for so long and
//! with so much memory at most; one it cannot read is listed without.

use std::env;
use std::fs::{self, File};
use std::path::{Path, PathBuf};
use std::process;
use std::sync::Mutex;
use std::thread;
use std::time::{Duration, Instant, SystemTime};

use crate::error::{Context, Error, Result};
use crate::fsutil;
use crate::image::Pixels;
use crate::paths::Paths;
use crate::theme::quiet;

/// What nothing used for this long is removed.
const UNUSED: Duration = Duration::from_secs(60 * 24 * 60 * 60);

/// How long a listing makes what is missing: a folder of thousands of photos
/// is listed with what there is by then, and the rest is made the next times.
const PATIENCE: Duration = Duration::from_secs(5);

/// A picture that could not be read is not tried again for this long: one made
/// to keep its reader busy would cost seconds at every login and every list.
const BROKEN: Duration = Duration::from_secs(60 * 60);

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
    let [_, _, file] = files(paths, &image);
    if let Ok(pixels) = Pixels::read(&file) {
        return Ok(pixels);
    }
    draw(&image, &file, &SAMPLE)?;
    Pixels::read(&file)
}

/// Whether `image` is no picture, or one that would keep the shell busy for
/// good, as far as can be told: not where the sandbox does not run.
pub fn broken(paths: &Paths, image: &Path) -> bool {
    let [_, _, file] = files(paths, image);
    sample(paths, image).is_err() && file.with_extension("broken").exists()
}

/// The thumbnail of `image` if it is made already.
pub fn made(paths: &Paths, image: &Path) -> Option<PathBuf> {
    let [thumbnail, _, _] = files(paths, image);
    used(&thumbnail).then_some(thumbnail)
}

/// A thumbnail for each of `images`, made side by side where missing, as far
/// as PATIENCE goes; with `all`, a tile and a sample too, so that whichever is
/// picked comes in at once. One of Nova's has its sample made as it is picked.
pub fn of(paths: &Paths, images: &[PathBuf], all: bool) -> Vec<Shown> {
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
                    let _ = make(paths, image, all);
                }
            });
        }
    });
    if all {
        clear(&folder(paths));
    }
    images
        .iter()
        .map(|image| {
            let [thumbnail, tile, _] = files(paths, image);
            Shown {
                thumbnail: Some(thumbnail).filter(|f| f.is_file()),
                tile: Some(tile).filter(|f| all && f.is_file()),
            }
        })
        .collect()
}

/// Where the thumbnail, the tile and the sample of `image` are kept.
fn files(paths: &Paths, image: &Path) -> [PathBuf; 3] {
    let image = fs::canonicalize(image).unwrap_or_else(|_| image.to_owned());
    let (folder, mark) = (folder(paths), fsutil::mark(&image));
    let [thumbnail, tile, sample] =
        ["jpg", "tile.jpg", "ppm"].map(|end| folder.join(format!("{mark}.{end}")));
    let [thumbnail, tile] = brought(paths, &image).unwrap_or([thumbnail, tile]);
    [thumbnail, tile, sample]
}

/// The thumbnail and the tile that came with `image`, one of Nova's wallpapers.
fn brought(paths: &Paths, image: &Path) -> Option<[PathBuf; 2]> {
    let folder = paths.nova_wallpapers();
    let name = image.strip_prefix(&folder).ok()?.to_str()?;
    let name = name.strip_suffix(".jpg")?;
    let small = ["jpg", "tile.jpg"].map(|end| folder.join(format!("small/{name}.{end}")));
    small.iter().all(|file| file.is_file()).then_some(small)
}

fn make(paths: &Paths, image: &Path, all: bool) -> Result<()> {
    if brought(paths, image).is_some() {
        return Ok(());
    }
    let [thumbnail, tile, sample] = files(paths, image);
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
    let mark = name.split('.').next().unwrap_or_default();
    let broken = out.with_file_name(format!("{mark}.broken"));
    let unread = || Error::new(format!("{}: this picture cannot be read", image.display()));
    if age(&broken).is_some_and(|age| age < BROKEN) {
        return Err(unread());
    }
    let work = out.with_file_name(format!(".{}.{name}", process::id()));
    let made = work.join(name);
    fs::create_dir_all(&work).context(work.display())?;
    let save = if name.ends_with(".jpg") {
        "[Q=82,strip]"
    } else {
        ""
    };
    let sandbox =
        env::var_os("NOVA_SANDBOXED").unwrap_or("/usr/lib/nova/bin/nova-sandboxed".into());
    let sandboxed = |command: &[&str]| {
        let mut run = quiet("timeout");
        run.args(["-k", "1", "10"])
            .arg(&sandbox)
            .args([&image, &work])
            .args(command);
        run
    };
    let status = sandboxed(&["env", "VIPS_CONCURRENCY=1"])
        .args(["prlimit", "--as=2147483648", "--core=0"])
        .arg("vipsthumbnail")
        .arg(&image)
        .args(options)
        .arg("--path")
        .arg(format!("{}{save}", made.display()))
        .status();
    // A file, and not what would keep us waiting: the reader may have been
    // taken over by the picture.
    let drawn = status.is_ok_and(|s| s.success())
        && fs::symlink_metadata(&made).is_ok_and(|m| m.is_file())
        && (!name.ends_with(".ppm") || Pixels::read(&made).is_ok())
        && fs::rename(&made, out).is_ok();
    // The picture's fault only where the sandbox itself runs.
    if !drawn && sandboxed(&["true"]).status().is_ok_and(|s| s.success()) {
        let _ = fs::write(&broken, "");
    }
    let _ = fs::remove_dir_all(&work);
    drawn.then_some(()).ok_or_else(unread)
}

fn age(file: &Path) -> Option<Duration> {
    let time = fs::metadata(file).and_then(|m| m.modified()).ok()?;
    Some(time.elapsed().unwrap_or_default())
}

/// Whether <file> is there, and not as a power cut leaves one just written,
/// empty; its time is when it was last used, by the month.
fn used(file: &Path) -> bool {
    if fs::metadata(file).is_ok_and(|m| m.len() == 0) {
        return false;
    }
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
