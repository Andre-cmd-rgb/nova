//! nova-app-library: the menu's apps and files, read for the shell.
//!
//!     nova-app-library [<desktops>]   the apps, as one line of JSON
//!     nova-app-library files          a line of JSON for each search on stdin
//!
//! The apps (apps.rs) are every desktop entry a person would open, for
//! `<desktops>` (a colon-separated list, as XDG_CURRENT_DESKTOP is), Steam's
//! games and the AppImages in the home folder:
//!
//!     {"apps":[{"id","name","line","icon","words":[…],"run":[…]},…],
//!      "icons":{"<name>":"<file>",…},"watch":["<path>",…],
//!      "hidden":["<id>",…],"discrete":["<id>",…]}
//!
//! `icons` is the file of each icon the entries name (icons.rs); `watch` what
//! to watch to hear of an app that comes or goes; `hidden` the entries left
//! out; `discrete` those that ask for the discrete GPU.
//!
//! The folders are anyone's to fill (`~/.local/share`, Flatpak's exports), so
//! they are read as a stranger's (walk.rs).

mod apps;
mod files;
mod icons;
mod steam;
mod walk;

use std::collections::BTreeMap;
use std::env;
use std::fmt::Write as _;
use std::io::{self, Write as _};
use std::path::Path;
use std::process::ExitCode;

const USAGE: &str = "Usage: nova-app-library [<desktops>]
       nova-app-library files

The menu's apps for the shell, as JSON; or, with files, a line of JSON with
the files of the home folder for each search read from stdin.";

fn main() -> ExitCode {
    let args: Vec<String> = env::args().skip(1).collect();
    let args: Vec<&str> = args.iter().map(String::as_str).collect();
    let home = env::var("HOME").unwrap_or_default();
    match args[..] {
        ["-h" | "--help"] => println!("{USAGE}"),
        ["files"] => return files::serve(&home),
        [] | [_] => {
            let places = Places::from_environment(home);
            let desktops = args.first().copied().unwrap_or_default();
            let library = apps::read(&places, desktops);
            let icons = icons::find(&places.icon_roots(), &library.icons);
            let answer = answer(&library, &icons, &places.watch());
            if io::stdout().write_all(answer.as_bytes()).is_err() {
                return ExitCode::FAILURE;
            }
        }
        _ => {
            eprintln!("{USAGE}");
            return ExitCode::from(2);
        }
    }
    ExitCode::SUCCESS
}

/// Where the apps are.
pub struct Places {
    pub home: String,
    /// The data folders, first first: the user's, then XDG_DATA_DIRS.
    pub data: Vec<String>,
    /// Nova's list of entries to leave out (data/defaults/launcher.hides).
    pub hides: String,
}

impl Places {
    fn from_environment(home: String) -> Places {
        let var = |name: &str| env::var(name).ok().filter(|value| !value.is_empty());
        let mut data = vec![var("XDG_DATA_HOME").unwrap_or_else(|| format!("{home}/.local/share"))];
        for dir in var("XDG_DATA_DIRS")
            .unwrap_or_else(|| "/usr/local/share:/usr/share".into())
            .split(':')
            .map(|dir| dir.trim_end_matches('/'))
        {
            if dir.starts_with('/') && !data.iter().any(|known| known == dir) {
                data.push(dir.to_owned());
            }
        }
        let hides = var("NOVA_PATH").unwrap_or_else(|| "/usr/share/nova".into());
        Places {
            home,
            data,
            hides: format!("{hides}/default/launcher.hides"),
        }
    }

    /// The folders of icon themes.
    fn icon_roots(&self) -> Vec<String> {
        let mut roots = vec![format!("{}/.icons", self.home)];
        roots.extend(self.data.iter().map(|dir| format!("{dir}/icons")));
        roots
    }

    /// What to watch: each folder apps come from, with the folders right in
    /// it, as "<folder>/.", which watches that folder and not the one it is
    /// in; for one that is not there, the first part of its path that is
    /// missing, which is told of once it is made.
    fn watch(&self) -> Vec<String> {
        let mut folders = Vec::new();
        for dir in &self.data {
            let entries = format!("{dir}/applications");
            folders.extend(walk::folders_in(&entries));
            folders.push(entries);
        }
        folders.push("/usr/share/icons".into());
        folders.extend(steam::libraries(&self.home).into_iter().map(|(dir, _)| dir));
        folders.extend(apps::app_image_folders(&self.home));
        let mut watch: Vec<String> = folders.iter().map(|dir| watched(dir)).collect();
        watch.sort_unstable();
        watch.dedup();
        watch
    }
}

fn watched(folder: &str) -> String {
    let mut missing = None;
    for path in Path::new(folder).ancestors() {
        if path.is_dir() {
            break;
        }
        missing = Some(path);
    }
    missing.map_or_else(
        || format!("{folder}/."),
        |path| path.to_string_lossy().into_owned(),
    )
}

fn answer(library: &apps::Library, icons: &BTreeMap<String, String>, watch: &[String]) -> String {
    let mut out = String::from("{\"apps\":[");
    for (at, app) in library.apps.iter().enumerate() {
        out.push_str(if at > 0 { ",{" } else { "{" });
        for (key, value) in [
            ("\"id\":", &app.id),
            (",\"name\":", &app.name),
            (",\"line\":", &app.line),
            (",\"icon\":", &app.icon),
        ] {
            out.push_str(key);
            quote(&mut out, value);
        }
        list(&mut out, ",\"words\":", &app.words);
        list(&mut out, ",\"run\":", &app.run);
        out.push('}');
    }
    out.push_str("],\"icons\":{");
    for (at, (name, file)) in icons.iter().enumerate() {
        if at > 0 {
            out.push(',');
        }
        quote(&mut out, name);
        out.push(':');
        quote(&mut out, file);
    }
    out.push('}');
    list(&mut out, ",\"watch\":", watch);
    list(&mut out, ",\"hidden\":", &library.hidden);
    list(&mut out, ",\"discrete\":", &library.discrete);
    out.push_str("}\n");
    out
}

/// A list of strings as JSON, after `key`.
fn list(out: &mut String, key: &str, texts: &[String]) {
    out.push_str(key);
    out.push('[');
    for (at, text) in texts.iter().enumerate() {
        if at > 0 {
            out.push(',');
        }
        quote(out, text);
    }
    out.push(']');
}

/// `text` as a JSON string: whatever a file's name holds (a quote, a newline,
/// any control character) is only ever the text of it, and on one line.
pub fn quote(out: &mut String, text: &str) {
    out.push('"');
    for c in text.chars() {
        match c {
            '"' | '\\' => out.extend(['\\', c]),
            c if c.is_control() || c == '\u{2028}' || c == '\u{2029}' => {
                let _ = write!(out, "\\u{:04x}", c as u32);
            }
            c => out.push(c),
        }
    }
    out.push('"');
}

#[cfg(test)]
pub mod testing {
    use std::fs;
    use std::path::PathBuf;

    /// A new folder of the test's own, gone when dropped.
    pub struct Scratch(PathBuf);

    impl Scratch {
        pub fn new(name: &str) -> Scratch {
            let dir = std::env::temp_dir().join(format!("nova-apps-{}-{name}", std::process::id()));
            let _ = fs::remove_dir_all(&dir);
            fs::create_dir_all(&dir).unwrap();
            Scratch(dir)
        }

        pub fn path(&self, below: &str) -> String {
            self.0.join(below).to_str().unwrap().to_owned()
        }

        /// A file with `text`, and the folders above it.
        pub fn write(&self, below: &str, text: &str) -> String {
            let path = self.0.join(below);
            fs::create_dir_all(path.parent().unwrap()).unwrap();
            fs::write(&path, text).unwrap();
            self.path(below)
        }
    }

    impl Drop for Scratch {
        fn drop(&mut self) {
            let _ = fs::remove_dir_all(&self.0);
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_name_is_only_text_on_one_line() {
        let mut out = String::new();
        quote(&mut out, "a\"b\\c\nd\u{1}e\u{7f}f\u{2028}é");
        assert_eq!(out, r#""a\"b\\c\u000ad\u0001e\u007ff\u2028é""#);
    }

    #[test]
    fn a_folder_is_watched_alone_and_a_missing_one_where_it_will_begin() {
        let scratch = testing::Scratch::new("watch");
        scratch.write("share/applications/a.desktop", "");
        assert_eq!(
            watched(&scratch.path("share/applications")),
            scratch.path("share/applications/.")
        );
        assert_eq!(
            watched(&scratch.path("flatpak/exports/share/applications")),
            scratch.path("flatpak")
        );
    }
}
