//! Which app is which: the desktop entries, and the app a process is part of
//! by the systemd unit it runs in.

use std::collections::HashSet;
use std::fs;
use std::path::{Path, PathBuf};

use nova_sd::keyfile::{tokenize, KeyFile};

/// XDG's data folders, the user's first.
pub fn data_dirs() -> Vec<PathBuf> {
    let set = |name: &str| std::env::var_os(name).filter(|v| !v.is_empty());
    let home = set("XDG_DATA_HOME").map(PathBuf::from).unwrap_or_else(|| {
        PathBuf::from(std::env::var_os("HOME").unwrap_or_default()).join(".local/share")
    });
    let dirs = set("XDG_DATA_DIRS").unwrap_or_else(|| "/usr/local/share:/usr/share".into());
    let dirs = std::env::split_paths(&dirs).filter(|d| !d.as_os_str().is_empty());
    std::iter::once(home).chain(dirs).collect()
}

/// The desktop entries' folders in <data_dirs>.
pub fn folders(data_dirs: &[PathBuf]) -> Vec<PathBuf> {
    data_dirs.iter().map(|d| d.join("applications")).collect()
}

/// Every desktop entry in <folders>, sorted within a folder. An entry stands
/// for those of its name in the folders after it: one the user changed or hid
/// is the only one.
fn files(folders: &[PathBuf]) -> Vec<PathBuf> {
    let mut names = HashSet::new();
    let mut all = Vec::new();
    for folder in folders {
        let mut files: Vec<PathBuf> = fs::read_dir(folder)
            .into_iter()
            .flatten()
            .flatten()
            .map(|e| e.path())
            .filter(|p| p.extension().is_some_and(|e| e == "desktop") && p.is_file())
            .collect();
        files.sort();
        files.retain(|f| f.file_name().is_some_and(|n| names.insert(n.to_owned())));
        all.extend(files);
    }
    all
}

/// A key's value in an entry's [Desktop Entry] group, as GLib reads it.
pub fn value(file: &Path, key: &str) -> Option<String> {
    KeyFile::read(file)?.string("Desktop Entry", key)
}

fn is(file: &Path, key: &str) -> bool {
    value(file, key).as_deref() == Some("true")
}

/// An entry's id: its file's name without .desktop.
pub fn id(file: &Path) -> String {
    file.file_stem()
        .map(|s| s.to_string_lossy().into_owned())
        .unwrap_or_default()
}

/// The entry for a window's class or a program's name: the one named so (any
/// case), the one whose StartupWMClass it is, or a reverse-DNS one that ends
/// in it (com.bambulab.BambuStudio for BambuStudio). Hidden entries are none.
pub fn entry_of(class: &str, folders: &[PathBuf]) -> Option<PathBuf> {
    if class.is_empty() {
        return None;
    }
    let lower = class.to_lowercase();
    let listed = files(folders);
    let find = |fits: &dyn Fn(&Path) -> bool| {
        let found = listed.iter().find(|f| fits(f) && !is(f, "Hidden"));
        found.cloned()
    };
    find(&|f| id(f).to_lowercase() == lower)
        .or_else(|| find(&|f| value(f, "StartupWMClass").as_deref() == Some(class)))
        .or_else(|| find(&|f| id(f).to_lowercase().ends_with(&format!(".{lower}"))))
}

/// What a person calls the app of this id or class; the word itself where no
/// entry says.
pub fn name(app: &str, data_dirs: &[PathBuf]) -> String {
    entry_of(app, &folders(data_dirs))
        .and_then(|file| value(&file, "Name"))
        .filter(|name| !name.is_empty())
        .unwrap_or_else(|| app.to_owned())
}

/// The entry of the app a unit is named for: entry_of's, or the one that
/// starts the program of that name and nothing more (google-chrome-stable is
/// google-chrome's), one the menu shows before one it hides.
pub fn entry_of_unit(app: &str, folders: &[PathBuf]) -> Option<PathBuf> {
    entry_of(app, folders).or_else(|| {
        let starts: Vec<PathBuf> = files(folders)
            .into_iter()
            .filter(|f| !is(f, "Hidden") && starts_only(f, app))
            .collect();
        let shown = starts.iter().find(|f| !is(f, "NoDisplay"));
        shown.or(starts.first()).cloned()
    })
}

/// Whether an entry's Exec is <program>, field codes (%U) aside.
fn starts_only(file: &Path, program: &str) -> bool {
    let Some(exec) = value(file, "Exec").and_then(|e| tokenize(&e).ok()) else {
        return false;
    };
    let mut words = exec.iter().filter(|w| !w.starts_with('%') && *w != "--");
    words
        .next()
        .and_then(|w| w.rsplit('/').next())
        .is_some_and(|w| w.eq_ignore_ascii_case(program))
        && words.next().is_none()
}

/// Whether an entry is a terminal's: its unit holds what was started in it.
pub fn is_terminal(file: &Path) -> bool {
    value(file, "Categories").is_some_and(|c| c.split(';').any(|c| c == "TerminalEmulator"))
}

/// An app's unit, by the name systemd's desktop integration gives it.
#[derive(Debug, PartialEq)]
pub struct Unit {
    pub app: String,
    /// A Flatpak's sandbox: Flatpak names its scope, and nothing in the
    /// sandbox can change that.
    pub flatpak: bool,
}

/// The app whose unit a process of <cgroup> (v2) is in:
/// app[-<launcher>]-<id>-<random>.scope, app[-<launcher>]-<id>[@<n>].service
/// or dbus-:<bus>-<id>@<n>.service, in the user's app.slice.
pub fn unit_of(cgroup: &str) -> Option<Unit> {
    let (_, below) = cgroup.split_once("/user@")?;
    let mut parts = below.split('/').skip(1);
    if parts.next()? != "app.slice" {
        return None;
    }
    let unit = parts.find(|p| !p.ends_with(".slice"))?;
    let named = if let Some(scope) = unit.strip_suffix(".scope") {
        scope.strip_prefix("app-")?.rsplit_once('-')?.0
    } else {
        let service = unit.strip_suffix(".service")?.split('@').next()?;
        service
            .strip_prefix("app-")
            .or_else(|| service.strip_prefix("dbus-:"))?
    };
    let app = unescape(named.split_once('-').map_or(named, |(_, id)| id));
    (!app.is_empty()).then(|| Unit {
        app,
        flatpak: unit.starts_with("app-flatpak-") && unit.ends_with(".scope"),
    })
}

/// A unit name's \xNN escapes as the bytes they stand for.
fn unescape(text: &str) -> String {
    let mut out = Vec::with_capacity(text.len());
    let mut rest = text.as_bytes();
    while let Some((&first, after)) = rest.split_first() {
        let byte = rest
            .strip_prefix(b"\\x")
            .and_then(|hex| std::str::from_utf8(hex.get(..2)?).ok())
            .and_then(|hex| u8::from_str_radix(hex, 16).ok());
        out.push(byte.unwrap_or(first));
        rest = if byte.is_some() { &rest[4..] } else { after };
    }
    String::from_utf8_lossy(&out).into_owned()
}

/// The cgroup of <pid> under <proc>, from the root: /user.slice/….
pub fn cgroup_of(proc: &Path, pid: u32) -> Option<String> {
    fs::read_to_string(proc.join(pid.to_string()).join("cgroup"))
        .ok()?
        .lines()
        .find_map(|l| l.strip_prefix("0::"))
        .map(str::to_owned)
}

/// The name <pid> was started by: its command's file name, or else the
/// kernel's short name for it.
pub fn command_of(proc: &Path, pid: u32) -> Option<String> {
    let dir = proc.join(pid.to_string());
    let line = fs::read(dir.join("cmdline")).unwrap_or_default();
    let first = line.split(|b| *b == 0).next().unwrap_or_default();
    let name = String::from_utf8_lossy(first);
    let name = name.rsplit('/').next().unwrap_or_default().trim();
    if !name.is_empty() {
        return Some(name.to_owned());
    }
    let comm = fs::read_to_string(dir.join("comm")).ok()?;
    Some(comm.trim().to_owned()).filter(|c| !c.is_empty())
}

#[cfg(test)]
mod tests {
    use super::*;
    use nova_sd::testing::scratch;

    const APPS: &str = "/user.slice/user-1000.slice/user@1000.service/app.slice";

    fn entry(folder: &Path, id: &str, lines: &str) {
        fs::create_dir_all(folder).unwrap();
        let text = format!("[Desktop Entry]\nType=Application\n{lines}\n");
        fs::write(folder.join(format!("{id}.desktop")), text).unwrap();
    }

    #[test]
    fn a_unit_says_which_app_it_is() {
        for (cgroup, app) in [
            ("/app-Hyprland-firefox-0a1b.scope", "firefox"),
            (
                "/app-graphical.slice/app-Hyprland-org.example.No\\x2dDash-0a1b.scope",
                "org.example.No-Dash",
            ),
            ("/app-mpv-7.scope", "mpv"),
            ("/app-steam@autostart.service", "steam"),
            (
                "/dbus.slice/dbus-:1.2-org.example.Notes@0.service",
                "org.example.Notes",
            ),
        ] {
            let unit = unit_of(&format!("{APPS}{cgroup}")).expect(cgroup);
            assert_eq!((unit.app.as_str(), unit.flatpak), (app, false));
        }
        assert_eq!(
            unit_of(&format!("{APPS}/app-flatpak-us.zoom.Zoom-12345.scope/sub")),
            Some(Unit {
                app: "us.zoom.Zoom".into(),
                flatpak: true
            })
        );
        for none in [
            "/user.slice/user-1000.slice/user@1000.service/session.slice/pipewire.service",
            "/user.slice/user-1000.slice/session-2.scope",
            "/",
        ] {
            assert_eq!(unit_of(none), None, "{none}");
        }
        assert_eq!(unit_of(&format!("{APPS}/app-.scope")), None);
        assert_eq!(unescape("a\\x2"), "a\\x2");
    }

    #[test]
    fn an_entry_is_found_by_its_id_its_class_the_end_of_its_id_or_what_it_starts() {
        let dir = scratch("entries");
        let dirs = [dir.join("user"), dir.join("system")];
        let folders = folders(&dirs);
        let (user, system) = (folders[0].clone(), folders[1].clone());
        entry(&system, "com.bambulab.BambuStudio", "Name=Bambu Studio");
        entry(&system, "obs-studio", "Name=OBS\nStartupWMClass=obs");
        entry(&system, "kitty", "Name=kitty");
        entry(&user, "Kitty", "Name=My Kitty");
        entry(&system, "gone", "Name=Gone");
        entry(&user, "gone", "Name=Gone\nHidden=true");
        entry(&system, "a-web", "NoDisplay=true\nExec=/opt/web-stable %U");
        entry(&system, "b-web", "Exec=/usr/bin/web-stable -- %U");
        entry(&system, "a-page", "Exec=web-stable https://example.org");
        let found = |name: &str| entry_of(name, &folders);
        let bambu = system.join("com.bambulab.BambuStudio.desktop");
        assert_eq!(found("BambuStudio"), Some(bambu));
        assert_eq!(found("obs"), Some(system.join("obs-studio.desktop")));
        assert_eq!(found("KITTY"), Some(user.join("Kitty.desktop")));
        // The user's copy hides the one under it.
        assert_eq!(found("gone"), None);
        assert_eq!(found("web-stable"), None);
        assert_eq!(name("BambuStudio", &dirs), "Bambu Studio");
        assert_eq!(name("gone", &dirs), "gone");
        let web = system.join("b-web.desktop");
        assert_eq!(entry_of_unit("web-stable", &folders), Some(web));
    }
}
