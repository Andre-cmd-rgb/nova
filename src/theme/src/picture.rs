//! A picture copied into the Wallpapers folder (`bg add`): only what begins
//! as a picture does, under its own name, and never over another.

use std::fs::{self, File};
use std::io::{self, Read, Seek, SeekFrom};
use std::os::fd::AsFd;
use std::path::{Path, PathBuf};

use crate::error::{bail, Context, Result};
use crate::fsutil;
use crate::kind::{self, as_shown, HEAD, MOST};
use crate::paths::Paths;

/// The longest name a file may have, in bytes.
const NAME_MOST: usize = 255;

/// A picture, open.
pub struct Picture {
    file: File,
    path: PathBuf,
    /// What it is, as a file name's extension.
    kind: &'static str,
}

pub fn open(path: &Path) -> Result<Picture> {
    // Looked at first: opening a pipe would wait for who writes to it.
    if fs::metadata(path).context(path.display())?.is_file() {
        checked(File::open(path).context(path.display())?, path)
    } else {
        bail!("{}: not a picture Nova can show", path.display())
    }
}

/// The picture open on the standard input (the desktop portal's), named as
/// the file it is.
pub fn standard_input() -> Result<Picture> {
    let said = "the standard input";
    let file = File::from(io::stdin().as_fd().try_clone_to_owned().context(said)?);
    checked(file, &fs::read_link("/proc/self/fd/0").context(said)?)
}

fn checked(mut file: File, path: &Path) -> Result<Picture> {
    let meta = file.metadata().context(path.display())?;
    if meta.len() > MOST {
        bail!("{}: larger than {} MB", path.display(), MOST >> 20);
    }
    let mut head = Vec::new();
    if meta.is_file() {
        file.seek(SeekFrom::Start(0))
            .and_then(|_| (&file).take(HEAD as u64).read_to_end(&mut head))
            .and_then(|_| file.seek(SeekFrom::Start(0)))
            .context(path.display())?;
    }
    match kind::kind(&head) {
        Some(kind) if kind::named(path) => Ok(Picture {
            file,
            path: fs::canonicalize(path).unwrap_or_else(|_| path.to_path_buf()),
            kind,
        }),
        _ => bail!("{}: not a picture Nova can show", path.display()),
    }
}

impl Picture {
    /// The name its copy takes, and its ending: its own, without what would
    /// not show as itself (a mark that turns text around, a terminal's
    /// escape), cut so that "name (9999).ext" still fits.
    fn name(&self) -> (String, String) {
        let own: String = self
            .path
            .file_name()
            .unwrap_or_default()
            .to_string_lossy()
            .chars()
            .filter_map(as_shown)
            .collect();
        let name = if own.is_empty() || own.starts_with('.') {
            format!("picture.{}", self.kind)
        } else {
            own
        };
        let (stem, ending) = name.split_at(name.rfind('.').unwrap_or(name.len()));
        let mut room = stem
            .len()
            .min(NAME_MOST.saturating_sub(ending.len() + " (9999)".len()));
        while !stem.is_char_boundary(room) {
            room -= 1;
        }
        (stem[..room].to_owned(), ending.to_owned())
    }

    /// Copies it into the Wallpapers folder, and says where it is: under its
    /// own name, or "name (2).ext" and on where another file has that. One
    /// that is there already stays as it is.
    pub fn keep(mut self, paths: &Paths) -> Result<PathBuf> {
        let folder = paths.wallpapers();
        fs::create_dir_all(&folder).context(folder.display())?;
        let here = fs::canonicalize(&folder).context(folder.display())?;
        if let Ok(name) = self.path.strip_prefix(&here) {
            return Ok(folder.join(name));
        }
        // One at a time, so what a killed one left is written over.
        let _one = fsutil::lock(&paths.runtime, "add")?;
        let part = folder.join(".nova-theme.part");
        let kept = self.copy(&folder, &part);
        let _ = fs::remove_file(&part);
        kept
    }

    fn copy(&mut self, folder: &Path, part: &Path) -> Result<PathBuf> {
        File::create(part)
            .and_then(|mut out| io::copy(&mut self.file, &mut out))
            .context(part.display())?;
        let (stem, ending) = self.name();
        let mut number = 1;
        loop {
            let to = match number {
                1 => folder.join(format!("{stem}{ending}")),
                n => folder.join(format!("{stem} ({n}){ending}")),
            };
            // A link never replaces a file; a file system without them (a
            // stick's) is looked at first.
            let named = match fs::hard_link(part, &to) {
                Err(e) if e.kind() != io::ErrorKind::AlreadyExists && !to.exists() => {
                    fs::rename(part, &to)
                }
                named => named,
            };
            match named {
                Ok(()) => return Ok(to),
                Err(_) if same(part, &to) => return Ok(to),
                Err(_) if to.exists() => number += 1,
                Err(e) => return Err(e).context(to.display()),
            }
        }
    }
}

fn same(a: &Path, b: &Path) -> bool {
    let size = |path: &Path| fs::metadata(path).map(|m| (m.is_file(), m.len())).ok();
    size(a) == size(b) && matches!((fs::read(a), fs::read(b)), (Ok(a), Ok(b)) if a == b)
}
