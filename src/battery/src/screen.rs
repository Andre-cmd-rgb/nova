//! Whether any screen is on. Under a shut lid, or a lock gone dark, a
//! computer draws a fraction of what it does in use.

use std::fs;
use std::path::{Path, PathBuf};

/// <displays> is /sys/class/drm, a folder for each socket a screen can be in.
/// A screen in use is "enabled", and "On" while it is lit; a socket nothing
/// was ever in can say "On" too. Where the kernel has none, nobody knows.
pub fn dark(displays: &Path) -> bool {
    let says = |socket: &Path, file: &str, word: &str| {
        fs::read_to_string(socket.join(file)).is_ok_and(|text| text.trim() == word)
    };
    let sockets: Vec<PathBuf> = fs::read_dir(displays)
        .into_iter()
        .flatten()
        .flatten()
        .map(|entry| entry.path())
        .filter(|path| path.join("dpms").exists())
        .collect();
    let lit = |socket: &PathBuf| says(socket, "enabled", "enabled") && says(socket, "dpms", "On");
    !sockets.is_empty() && !sockets.iter().any(lit)
}

#[cfg(test)]
mod tests {
    use super::*;
    use nova_sd::testing::scratch;

    #[test]
    fn dark_is_every_screen_in_use_off() {
        let root = scratch("screen");
        assert!(!dark(&root), "a computer that does not say");
        let socket = |name: &str, enabled: &str, dpms: &str| {
            let dir = root.join(name);
            fs::create_dir_all(&dir).unwrap();
            fs::write(dir.join("enabled"), format!("{enabled}\n")).unwrap();
            fs::write(dir.join("dpms"), format!("{dpms}\n")).unwrap();
        };
        fs::create_dir_all(root.join("card1")).unwrap();
        socket("card1-Writeback-1", "disabled", "On");
        socket("card1-eDP-1", "enabled", "On");
        assert!(!dark(&root));
        socket("card1-eDP-1", "enabled", "Off");
        assert!(dark(&root), "the lock turned it off");
        socket("card1-DP-2", "enabled", "On");
        socket("card1-eDP-1", "disabled", "Off");
        assert!(!dark(&root), "the lid shut, and work going on beside it");
    }
}
