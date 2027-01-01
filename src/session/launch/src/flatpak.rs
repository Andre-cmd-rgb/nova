//! What a Flatpak app is let see of Nova's look. From its sandbox it knows
//! light or dark and the accent alone: GTK 3 finds no theme of Nova's there,
//! and libadwaita none of its colours.

use std::env;
use std::ffi::{OsStr, OsString};
use std::fs;
use std::os::unix::ffi::OsStrExt;
use std::path::{Path, PathBuf};

/// Gives <command> the options for it, where it is `flatpak run`. They open
/// nothing of a person's, and nothing to write to: of ~/.config/gtk-4.0 the
/// one file, as Files keeps there which network servers it was connected to.
pub fn show_look(command: &mut Vec<OsString>) {
    let flatpak = Path::new(&command[0]).file_name() == Some(OsStr::new("flatpak"));
    if !flatpak || command.get(1).is_none_or(|word| word != "run") {
        return;
    }
    let look = env::var_os("XDG_RUNTIME_DIR").map(|dir| Path::new(&dir).join("nova/look"));
    let Some(look) = look.filter(|look| look.is_dir()) else {
        return;
    };
    let app = command[2..]
        .iter()
        .find(|word| !word.as_bytes().starts_with(b"-"));
    let Some(app) = app.and_then(|app| app.to_str()) else {
        return;
    };
    // A link: Flatpak opens the folder it leads to with it, read-only too.
    let mut options = vec![OsString::from("--filesystem=xdg-run/nova/look:ro")];
    let mut prefix = OsString::from("--env=GTK_DATA_PREFIX=");
    prefix.push(look);
    options.push(prefix);
    if !has_a_say(app) {
        options.push("--filesystem=xdg-config/gtk-4.0/gtk.css:ro".into());
    }
    command.splice(2..2, options);
}

/// Whether <app>, or somebody for it, settled what it sees of GTK 4's
/// settings: a theme editor writes them, an override can keep them from it,
/// and it can have a gtk.css of its own, which Nova's would hide. (Flatpak
/// leaves an empty one where it showed Nova's.)
fn has_a_say(app: &str) -> bool {
    let id = app.split('/').next().unwrap_or(app);
    let home = PathBuf::from(env::var_os("HOME").unwrap_or_default());
    let own = home.join(".var/app").join(id).join("config/gtk-4.0");
    let css = fs::symlink_metadata(own.join("gtk.css"));
    if own.is_symlink() || css.is_ok_and(|css| !css.is_file() || css.len() > 0) {
        return true;
    }
    let folder = |name: &str| env::var_os(name).filter(|dir| !dir.is_empty());
    let data = folder("XDG_DATA_HOME").map_or_else(|| home.join(".local/share"), PathBuf::from);
    let user = folder("FLATPAK_USER_DIR").map_or_else(|| data.join("flatpak"), PathBuf::from);
    let system = folder("FLATPAK_SYSTEM_DIR").unwrap_or_else(|| "/var/lib/flatpak".into());
    let files = [
        format!("app/{id}/current/active/metadata"),
        format!("overrides/{id}"),
        "overrides/global".to_owned(),
    ];
    for dir in [user, PathBuf::from(system)] {
        for file in &files {
            let said = fs::read_to_string(dir.join(file));
            if said.is_ok_and(|said| said.contains("gtk-4.0")) {
                return true;
            }
        }
    }
    false
}
