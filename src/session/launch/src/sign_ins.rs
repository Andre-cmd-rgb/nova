//! Sign-ins that hold in KDE too. Chromium, and every app built on it or on
//! Electron, seals its cookies and tokens with a key of its own, and picks
//! where to keep that key by the desktop it runs in: KWallet in Plasma, the
//! Secret Service in Nova. With the other key all of it is lost, so a person
//! was signed out at every change of desktop, and Signal did not open at all.
//! --password-store names the place.

use std::collections::HashSet;
use std::env;
use std::ffi::{OsStr, OsString};
use std::fs;
use std::io::{self, Read};
use std::os::unix::ffi::OsStrExt;
use std::os::unix::fs::PermissionsExt;
use std::path::{Path, PathBuf};
use std::process::Command;

use nova_sd::keyfile::{tokenize, unescape};

use crate::{desktop, flatpak};

const OPTION: &str = "--password-store";

/// An Electron app that ends at an option it does not know.
const TAKES_NONE: &str = "mongodb-compass";

/// Gives <command>, which runs in <workdir>, the option where it starts such
/// an app.
pub fn keep(command: &mut Vec<OsString>, workdir: Option<&Path>) {
    if let Some((at, option)) = option(command, workdir) {
        command.insert(at, option.into());
    }
}

/// The option for <command>, and where in it that goes. None for any other
/// program, for one that picks the right place by itself, and where a person
/// has chosen one.
fn option(command: &[OsString], workdir: Option<&Path>) -> Option<(usize, String)> {
    let named = |word: &OsString| word.as_bytes().starts_with(OPTION.as_bytes());
    if command.iter().any(named) {
        return None;
    }
    let at = program(command)?;
    let (at, store) = if let Some((app, id)) = flatpak::app(&command[at..]) {
        (at + app, flatpak_store(id)?)
    } else {
        let word = command[at].to_str()?;
        let name = Path::new(word).file_name()?.to_str()?;
        let path = desktop::which_in(word, workdir)?;
        // An AppImage does not show what is in it, but Electron's are started
        // with this.
        let image = name.to_lowercase().ends_with(".appimage")
            && command.iter().any(|word| word == "--no-sandbox");
        if !(image || is_chromium(&path)) || name == TAKES_NONE || chosen(name) {
            return None;
        }
        (at, remembered(name, &config()).or_else(plasmas)?)
    };
    Some((at + 1, format!("{OPTION}={store}")))
}

/// Which word of <command> is the program: what `env` sets comes before it.
fn program(command: &[OsString]) -> Option<usize> {
    if Path::new(command.first()?).file_name() != Some(OsStr::new("env")) {
        return Some(0);
    }
    let sets = |word: &&OsString| word.as_bytes().contains(&b'=');
    let at = 1 + command[1..].iter().take_while(sets).count();
    (!command.get(at)?.as_bytes().starts_with(b"-")).then_some(at)
}

fn flatpak_store(id: &str) -> Option<&'static str> {
    let config = home().join(".var/app").join(id).join("config");
    if id == "org.signal.Signal" {
        // Its package chooses for it, the same place in every desktop.
        return remembered(id, &config);
    }
    let base = ["org.electronjs.Electron2.BaseApp", "org.chromium.Chromium"];
    flatpak::said(&[format!("app/{id}/current/active/metadata")])
        .any(|said| base.iter().any(|base| said.contains(base)))
        .then(plasmas)?
}

/// Signal writes down where its key is, and opens with no other place.
fn remembered(name: &str, config: &Path) -> Option<&'static str> {
    let name = name.to_lowercase();
    if !name.contains("signal") {
        return None;
    }
    let beta = name.contains("beta");
    let folder = config.join(if beta { "Signal Beta" } else { "Signal" });
    let said = fs::read_to_string(folder.join("config.json")).ok()?;
    let (_, after) = said.split_once("\"safeStorageBackend\"")?;
    match after.split('"').nth(1)? {
        "basic_text" => Some("basic"),
        "gnome_libsecret" => Some("gnome-libsecret"),
        // From Plasma 5's it moves to Plasma 6's by itself.
        "kwallet5" | "kwallet6" => Some("kwallet6"),
        _ => None,
    }
}

/// Where they keep it in Plasma, on a computer that has Plasma. The other
/// desktops with a place for passwords have the Secret Service, as Nova has.
fn plasmas() -> Option<&'static str> {
    let there = |variable: &str, folder: &str, file: &str| {
        let folder = env::var_os(variable).unwrap_or_else(|| folder.into());
        Path::new(&folder).join(file).exists()
    };
    let sessions = "/usr/share/wayland-sessions";
    let services = "/usr/share/dbus-1/services";
    (there("NOVA_SESSIONS", sessions, "plasma.desktop")
        && there("NOVA_DBUS_SERVICES", services, "org.kde.kwalletd6.service"))
    .then_some("kwallet6")
}

/// Whether a person chose a place in a file of options that Arch's packages
/// read: chromium-flags.conf, chrome-flags.conf, electron37-flags.conf.
fn chosen(name: &str) -> bool {
    let says = |file: PathBuf| {
        fs::read_to_string(file).is_ok_and(|said| {
            said.lines()
                .any(|line| line.trim_start().starts_with(OPTION))
        })
    };
    fs::read_dir(config()).is_ok_and(|files| {
        files.flatten().any(|file| {
            let of = file.file_name();
            let of = of.to_str().and_then(|of| of.strip_suffix("-flags.conf"));
            of.is_some_and(|of| name.contains(of) || of.starts_with("electron"))
                && says(file.path())
        })
    })
}

/// Whether <program> is Chromium or built on it, or a script that starts one.
fn is_chromium(program: &Path) -> bool {
    let Ok(real) = fs::canonicalize(program) else {
        return false;
    };
    if real.parent().is_some_and(has_chromium) {
        return true;
    }
    // /usr/bin/chromium starts the one in /usr/lib/chromium.
    let library = |path: &Path| Some(path.parent()?.parent()?.join("lib").join(path.file_name()?));
    let libraries = [library(program), library(&real)];
    if libraries.iter().flatten().any(|dir| has_chromium(dir)) {
        return true;
    }
    script(&real).is_some_and(|text| {
        text.lines()
            .filter(|line| !line.trim_start().starts_with('#'))
            .flat_map(|line| line.split(|c: char| c.is_whitespace() || "\"'`;()=".contains(c)))
            .any(|word| starts_chromium(Path::new(word)))
    })
}

/// Whether <word> of a script is a program in such a folder, or in the bin of
/// one, or the Electron that the computer's apps share.
fn starts_chromium(word: &Path) -> bool {
    let name = word.file_name().and_then(OsStr::to_str);
    let version = name.and_then(|name| name.strip_prefix("electron"));
    version.is_some_and(|version| version.bytes().all(|b| b.is_ascii_digit()))
        || word.is_absolute() && word.ancestors().skip(1).take(2).any(has_chromium)
}

/// The pictures of Chromium's own buttons, which every one of them brings:
/// chrome_100_percent.pak, or with the browser's own name.
fn has_chromium(dir: &Path) -> bool {
    // Folders of everybody's, with thousands of files.
    let shared = ["bin", "lib", "lib64", "share"];
    if shared.iter().any(|name| dir.ends_with(name)) {
        return false;
    }
    fs::read_dir(dir).is_ok_and(|files| {
        files
            .flatten()
            .any(|file| file.file_name().as_bytes().ends_with(b"_100_percent.pak"))
    })
}

/// The text of <file>, where it is a script.
fn script(file: &Path) -> Option<String> {
    let mut file = fs::File::open(file).ok()?;
    let mut start = [0; 2];
    file.read_exact(&mut start).ok()?;
    let mut text = Vec::new();
    if &start == b"#!" {
        file.take(1 << 16).read_to_end(&mut text).ok()?;
    }
    Some(String::from_utf8_lossy(&text).into_owned())
}

fn home() -> PathBuf {
    PathBuf::from(env::var_os("HOME").unwrap_or_default())
}

fn config() -> PathBuf {
    env::var_os("XDG_CONFIG_HOME")
        .filter(|dir| !dir.is_empty())
        .map_or_else(|| home().join(".config"), PathBuf::from)
}

/// What nova-sign-ins.service and nova-launch --sign-ins make for the starts
/// nova-launch has no part in, on a computer with Plasma. All of it is in the
/// session's own folder of /run/user, and goes with the session:
///
/// - nova/sign-ins/share/applications: these apps' entries, for a link opened
///   in another app; env-nova has the folder first on XDG_DATA_DIRS;
/// - nova/sign-ins/bin: their programs, for a terminal; first on PATH;
/// - systemd/user/app-….d: for those of them that start with the session.
pub struct HandedOut {
    folder: PathBuf,
    units: PathBuf,
    generated: PathBuf,
}

const DROP_IN: &str = "nova-sign-ins.conf";

impl HandedOut {
    pub fn new() -> Option<HandedOut> {
        let run = env::var_os("XDG_RUNTIME_DIR").filter(|dir| !dir.is_empty())?;
        let run = Path::new(&run);
        Some(HandedOut {
            folder: run.join("nova/sign-ins"),
            units: run.join("systemd/user"),
            generated: run.join("systemd/generator.late"),
        })
    }

    /// Makes it, in place of what an earlier call made.
    pub fn make(&self) -> io::Result<()> {
        // What is installed, not what this made of it.
        for name in ["PATH", "XDG_DATA_DIRS"] {
            if let Some(list) = env::var_os(name) {
                let others = env::split_paths(&list).filter(|dir| !dir.starts_with(&self.folder));
                env::set_var(name, env::join_paths(others).unwrap_or_default());
            }
        }
        let _ = fs::remove_dir_all(&self.folder);
        if plasmas().is_none() {
            return Ok(());
        }
        let bin = self.folder.join("bin");
        let entries = self.folder.join("share/applications");
        fs::create_dir_all(&bin)?;
        fs::create_dir_all(&entries)?;
        // VS Code's entry may start it by another name than a person types.
        let mut programs = HashSet::from([OsString::from("code")]);
        // The first entry of a name is the one that counts.
        let mut seen = HashSet::new();
        for dir in desktop::application_dirs() {
            // /usr/bin, or the folder where Flatpak has a program for each app.
            let installed = dir.ancestors().nth(2).unwrap_or(&dir).join("bin");
            for file in fs::read_dir(&dir).into_iter().flatten().flatten() {
                let id = file.file_name();
                if !id.as_bytes().ends_with(b".desktop") || !seen.insert(id.clone()) {
                    continue;
                }
                let text = fs::read_to_string(file.path()).unwrap_or_default();
                if let Some((text, started)) = entry(&text, &installed) {
                    fs::write(entries.join(id), text)?;
                    programs.extend(started);
                }
            }
        }
        for name in programs {
            let Some(path) = name.to_str().and_then(desktop::which) else {
                continue;
            };
            let option = option(&[path.clone().into()], None);
            if let (Some((_, option)), Some(path)) = (option, path.to_str()) {
                let path = path.replace('\'', r"'\''");
                let to = bin.join(name);
                let text = format!("#!/bin/sh\nexec '{path}' {option} \"$@\"\n");
                fs::write(&to, text)?;
                fs::set_permissions(&to, fs::Permissions::from_mode(0o755))?;
            }
        }
        self.with_the_session()
    }

    /// systemd starts an autostart entry by a unit it makes of it, which takes
    /// a line of its own in /run for this login.
    fn with_the_session(&self) -> io::Result<()> {
        let mut news = false;
        for file in fs::read_dir(&self.generated)
            .into_iter()
            .flatten()
            .flatten()
        {
            let unit = file.file_name();
            if !unit.as_bytes().ends_with(b"@autostart.service") {
                continue;
            }
            let text = fs::read_to_string(file.path()).unwrap_or_default();
            let starts = text
                .lines()
                .find_map(|line| line.strip_prefix("ExecStart=:"));
            let Some((line, _)) = starts.and_then(|line| longer(line, None)) else {
                continue;
            };
            let dir = self.drop_ins(&unit);
            let text = format!("[Service]\nExecStart=\nExecStart=:{line}\n");
            if fs::read_to_string(dir.join(DROP_IN)).is_ok_and(|there| there == text) {
                continue;
            }
            fs::create_dir_all(&dir)?;
            fs::write(dir.join(DROP_IN), text)?;
            news = true;
        }
        if news {
            reload()?;
        }
        Ok(())
    }

    fn drop_ins(&self, unit: &OsStr) -> PathBuf {
        let mut name = unit.to_owned();
        name.push(".d");
        self.units.join(name)
    }

    /// Takes all of it away again: another desktop reads the units as well.
    pub fn take_back(&self) -> io::Result<()> {
        let _ = fs::remove_dir_all(&self.folder);
        let mut news = false;
        for dir in fs::read_dir(&self.units).into_iter().flatten().flatten() {
            if fs::remove_file(dir.path().join(DROP_IN)).is_ok() {
                let _ = fs::remove_dir(dir.path());
                news = true;
            }
        }
        if news {
            reload()?;
        }
        Ok(())
    }
}

fn reload() -> io::Result<()> {
    Command::new("systemctl")
        .args(["--user", "daemon-reload"])
        .status()
        .map(|_| ())
}

/// The text of an entry with the option in each of its Exec lines, and the
/// programs they start. None where no line of it takes one.
fn entry(text: &str, installed: &Path) -> Option<(String, Vec<OsString>)> {
    let mut programs = Vec::new();
    let mut lines = Vec::new();
    for line in text.lines() {
        let exec = line.split_once('=');
        let exec = exec.filter(|(key, _)| key.trim_end() == "Exec");
        match exec.and_then(|(_, exec)| longer(exec.trim(), None)) {
            Some((exec, program)) => {
                lines.push(format!("Exec={exec}"));
                programs.push(program);
            }
            None => lines.push(line.to_owned()),
        }
    }
    // An app that is uninstalled leaves the menu, though this stays.
    let program = installed.join(programs.first()?);
    let header = lines.iter().position(|line| line == "[Desktop Entry]")?;
    if program.exists() && !lines.iter().any(|line| line.starts_with("TryExec")) {
        lines.insert(header + 1, format!("TryExec={}", program.display()));
    }
    Some((lines.join("\n") + "\n", programs))
}

/// The <exec> of an entry with the option in it, as it was written but for
/// that, and the name of the program.
fn longer(exec: &str, workdir: Option<&Path>) -> Option<(String, OsString)> {
    let words = |line: &str| -> Option<Vec<OsString>> {
        let words = tokenize(&unescape(line)?).ok()?;
        Some(words.iter().map(OsString::from).collect())
    };
    let mut command = words(exec)?;
    let (at, option) = option(&command, workdir)?;
    let name = Path::new(&command[at - 1]).file_name()?.to_owned();
    command.insert(at, option.clone().into());
    // The space it goes before is the one that leaves these words.
    let spaces = exec.match_indices(' ').map(|(space, _)| space);
    let line = spaces
        .chain([exec.len()])
        .map(|space| format!("{} {option}{}", &exec[..space], &exec[space..]))
        .find(|line| words(line).as_ref() == Some(&command))?;
    Some((line, name))
}
