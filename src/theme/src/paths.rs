use std::env;
use std::fs;
use std::os::unix::fs::MetadataExt;
use std::path::{Path, PathBuf};

use crate::error::{Error, Result};

/// Where Nova and the user keep theme data.
pub struct Paths {
    pub home: PathBuf,
    /// Nova's read-only data: themes/, templates/, wordmark/, wallpapers/.
    pub share: PathBuf,
    /// The user's themes/ and templates/.
    pub config: PathBuf,
    /// current/ (the applied theme and background), rendered/, thumbnails/,
    /// and what was picked.
    pub state: PathBuf,
    /// Locks and short-lived files.
    pub runtime: PathBuf,
}

fn var(name: &str) -> Option<PathBuf> {
    env::var_os(name)
        .filter(|v| !v.is_empty())
        .map(PathBuf::from)
}

fn owner(path: impl AsRef<Path>) -> Option<u32> {
    fs::metadata(path).ok().map(|m| m.uid())
}

/// `$XDG_RUNTIME_DIR/nova` when that directory is this user's own; `sudo -u`
/// and `su` keep the caller's. `state/run` stands in then.
fn runtime_dir(xdg: Option<PathBuf>, state: &Path, uid: Option<u32>) -> PathBuf {
    xdg.filter(|dir| uid.is_some() && owner(dir) == uid)
        .map(|dir| dir.join("nova"))
        .unwrap_or_else(|| state.join("run"))
}

impl Paths {
    pub fn from_env() -> Result<Paths> {
        let home = var("HOME").ok_or_else(|| Error::new("HOME is not set"))?;
        let xdg = |name: &str, default: &str| {
            var(name).unwrap_or_else(|| home.join(default)).join("nova")
        };
        let state = xdg("XDG_STATE_HOME", ".local/state");
        Ok(Paths {
            share: var("NOVA_PATH").unwrap_or_else(|| PathBuf::from("/usr/share/nova")),
            config: xdg("XDG_CONFIG_HOME", ".config"),
            runtime: runtime_dir(var("XDG_RUNTIME_DIR"), &state, owner("/proc/self")),
            state,
            home,
        })
    }

    pub fn current(&self) -> PathBuf {
        self.state.join("current")
    }

    /// A symlink to the applied theme's rendered directory.
    pub fn theme(&self) -> PathBuf {
        self.current().join("theme")
    }

    /// A symlink to the background image in use.
    pub fn background(&self) -> PathBuf {
        self.current().join("background")
    }

    pub fn rendered(&self) -> PathBuf {
        self.state.join("rendered")
    }

    /// Nova's wallpapers, some drawn for each of its themes.
    pub fn nova_wallpapers(&self) -> PathBuf {
        self.share.join("wallpapers")
    }

    /// The user's own wallpapers: Wallpapers in their Pictures folder.
    pub fn wallpapers(&self) -> PathBuf {
        let config = self.config.parent().unwrap_or(&self.home);
        let dirs = fs::read_to_string(config.join("user-dirs.dirs")).unwrap_or_default();
        pictures(&self.home, &dirs).join("Wallpapers")
    }
}

/// The Pictures folder that user-dirs.dirs names, read as xdg-user-dirs reads it:
/// `XDG_PICTURES_DIR="$HOME/…"` or an absolute path; ~/Pictures without one.
fn pictures(home: &Path, dirs: &str) -> PathBuf {
    dirs.lines()
        .filter_map(|line| line.trim().strip_prefix("XDG_PICTURES_DIR="))
        .map(|value| value.trim().trim_matches('"'))
        .filter_map(|value| match value.strip_prefix("$HOME") {
            Some(rest) => Some(home.join(rest.trim_start_matches('/'))),
            None => value.starts_with('/').then(|| PathBuf::from(value)),
        })
        // The last one counts. The home itself is no Pictures folder
        // (xdg-user-dirs' "disabled").
        .rfind(|dir| dir != home)
        .unwrap_or_else(|| home.join("Pictures"))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_runtime_dir_must_be_the_users_own() {
        let dir = env::temp_dir();
        let uid = owner(&dir);
        let state = Path::new("/state/nova");
        assert_eq!(runtime_dir(Some(dir.clone()), state, uid), dir.join("nova"));
        let run = state.join("run");
        assert_eq!(runtime_dir(Some(dir), state, uid.map(|u| u + 1)), run);
        assert_eq!(runtime_dir(Some("/nonexistent".into()), state, uid), run);
        assert_eq!(runtime_dir(None, state, uid), run);
    }

    #[test]
    fn the_pictures_folder_is_the_one_user_dirs_names() {
        let home = Path::new("/home/a");
        for (dirs, folder) in [
            ("", "/home/a/Pictures"),
            (
                "# made by xdg-user-dirs\nXDG_PICTURES_DIR=\"$HOME/Bilder\"\n",
                "/home/a/Bilder",
            ),
            ("XDG_PICTURES_DIR=\"/data/photos\"\n", "/data/photos"),
            ("XDG_PICTURES_DIR=\"$HOME/\"\n", "/home/a/Pictures"),
        ] {
            assert_eq!(pictures(home, dirs), Path::new(folder));
        }
    }
}
