//! What a Flatpak app is let see of Nova's look. From its sandbox it knows
//! light or dark and the accent alone: GTK 3 finds no theme of Nova's there,
//! and libadwaita none of its colours.

use std::env;
use std::ffi::{OsStr, OsString};
use std::fs;
use std::os::unix::ffi::OsStrExt;
use std::path::{Path, PathBuf};

/// Which word of <command> is the app, and its id, where that is `flatpak run`.
pub fn app(command: &[OsString]) -> Option<(usize, &str)> {
    let flatpak = Path::new(command.first()?).file_name() == Some(OsStr::new("flatpak"));
    if !flatpak || command.get(1)? != "run" {
        return None;
    }
    let is_option = |word: &&OsString| word.as_bytes().starts_with(b"-");
    let at = 2 + command[2..].iter().take_while(is_option).count();
    Some((at, command.get(at)?.to_str()?.split('/').next()?))
}

/// Gives <command> the options for it, where it is `flatpak run`. They open
/// nothing of a person's, and nothing to write to: of ~/.config/gtk-4.0 the
/// one file, as Files keeps there which network servers it was connected to.
pub fn show_look(command: &mut Vec<OsString>) {
    let Some((_, app)) = app(command) else {
        return;
    };
    let look = env::var_os("XDG_RUNTIME_DIR").map(|dir| Path::new(&dir).join("nova/look"));
    let Some(look) = look.filter(|look| look.is_dir()) else {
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

/// Whether <id>, or somebody for it, settled what it sees of GTK 4's
/// settings: a theme editor writes them, an override can keep them from it,
/// and it can have a gtk.css of its own, which Nova's would hide. (Flatpak
/// leaves an empty one where it showed Nova's.)
fn has_a_say(id: &str) -> bool {
    let home = PathBuf::from(env::var_os("HOME").unwrap_or_default());
    let own = home.join(".var/app").join(id).join("config/gtk-4.0");
    let css = fs::symlink_metadata(own.join("gtk.css"));
    if own.is_symlink() || css.is_ok_and(|css| !css.is_file() || css.len() > 0) {
        return true;
    }
    said(&[
        format!("app/{id}/current/active/metadata"),
        format!("overrides/{id}"),
        "overrides/global".to_owned(),
    ])
    .any(|said| said.contains("gtk-4.0"))
}

/// What is in each of <files> of the account's Flatpak and of the computer's.
pub fn said(files: &[String]) -> impl Iterator<Item = String> + '_ {
    let home = PathBuf::from(env::var_os("HOME").unwrap_or_default());
    let folder = |name: &str| env::var_os(name).filter(|dir| !dir.is_empty());
    let data = folder("XDG_DATA_HOME").map_or_else(|| home.join(".local/share"), PathBuf::from);
    let user = folder("FLATPAK_USER_DIR").map_or_else(|| data.join("flatpak"), PathBuf::from);
    let system = folder("FLATPAK_SYSTEM_DIR").unwrap_or_else(|| "/var/lib/flatpak".into());
    [user, PathBuf::from(system)]
        .into_iter()
        .flat_map(move |dir| files.iter().map(move |file| dir.join(file)))
        .filter_map(|file| fs::read_to_string(file).ok())
}
