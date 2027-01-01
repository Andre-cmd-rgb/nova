//! The apps the menu lists: desktop entries, Steam's games, AppImages.
//!
//! An entry's ID is its path under its applications folder, with `/` as `-`,
//! and the first folder to have an ID wins, whatever the later ones say: the
//! user's own, then XDG_DATA_DIRS in order. Left out are the entries
//!
//! - that say so themselves: Hidden, NoDisplay, or for other desktops;
//! - whose program is not installed;
//! - of KDE's settings modules, which its System Settings has, and Plasma
//!   lists each as an app of its own;
//! - of launcher.hides, unless the user has a copy of it: tools that came
//!   with something else.
//!
//! Two entries that run the same command are one app.

use std::collections::{BTreeSet, HashMap};
use std::env;
use std::fs;
use std::hash::Hash;
use std::os::unix::fs::PermissionsExt;
use std::path::Path;

use crate::steam;
use crate::walk::{self, Kind};
use crate::Places;

/// An entry is read no further than this; the longest, with every language's
/// keywords, are 20 kB.
const ENTRY_BYTES: u64 = 1 << 20;

/// The most letters of a name or a word, and the most words of an app: the
/// menu goes through them all at every key.
const LETTERS: usize = 120;
const WORDS: usize = 200;

/// One app: `id` is what the menu knows it by, `line` says what it is, `icon`
/// is a file or an icon's name, `words` are what else a search finds it by,
/// and `run` is the command that starts it.
#[derive(Default, Debug, Clone)]
pub struct App {
    pub id: String,
    pub name: String,
    pub line: String,
    pub icon: String,
    pub words: Vec<String>,
    pub run: Vec<String>,
}

#[derive(Default)]
pub struct Library {
    /// By name.
    pub apps: Vec<App>,
    /// The entries left out, and those that ask for the discrete GPU, by ID.
    pub hidden: Vec<String>,
    pub discrete: Vec<String>,
    /// Every icon name the entries give, those left out among them.
    pub icons: BTreeSet<String>,
}

pub fn read(places: &Places, desktops: &str) -> Library {
    let reader = Reader {
        desktops: desktops
            .split(':')
            .filter(|name| !name.is_empty())
            .collect(),
        languages: languages(),
        hides: hides(&walk::read(&places.hides, ENTRY_BYTES).unwrap_or_default()),
        own: format!("{}/", places.data[0]),
    };
    let mut library = Library::default();
    // Each app's command, and where it is from, for the two steps below.
    let mut found: Vec<(App, Vec<String>, &str)> = Vec::new();
    for (path, id) in entries(&places.data) {
        let Some(entry) = walk::read(&path, ENTRY_BYTES).map(|text| Entry::parse(&text)) else {
            continue;
        };
        let icon = entry.icon();
        if !icon.is_empty() && !icon.contains('/') {
            library.icons.insert(icon.clone());
        }
        if entry.is("PrefersNonDefaultGPU") || entry.is("X-KDE-RunOnDiscreteGpu") {
            library.discrete.push(id.clone());
        }
        let exec = command(entry.get("Exec"));
        if reader.hides(&entry, &exec, &path, &id) {
            library.hidden.push(id);
            continue;
        }
        let from = if exec[0].ends_with("flatpak") {
            "Flatpak"
        } else {
            ""
        };
        found.push((reader.app(&entry, &exec, icon, id), exec, from));
    }
    let games = steam::games(&places.home, &|id| {
        found.iter().any(|(app, ..)| app.id == id)
    });
    for (app, game) in games {
        if !found.iter().any(|(_, exec, _)| exec.contains(&game)) {
            found.push((app, vec![game], "Steam"));
        }
    }
    for path in app_images(&places.home) {
        if !found.iter().any(|(_, exec, _)| exec.contains(&path)) {
            found.push((app_image(&path), vec![path], "AppImage"));
        }
    }

    let mut kept: Vec<(App, Vec<String>, &str)> = Vec::new();
    for one in found {
        // Of two that run the same, the one with an icon, then with a line.
        let worth = |app: &App| (!app.icon.is_empty(), !app.line.is_empty());
        match kept.iter_mut().find(|(_, exec, _)| *exec == one.1) {
            Some(other) if worth(&one.0) > worth(&other.0) => *other = one,
            Some(_) => {}
            None => kept.push(one),
        }
    }
    for (app, ..) in &mut kept {
        app.name = shown(&app.name);
        app.line = shown(&app.line);
    }
    kept.sort_by_cached_key(|(app, ..)| (app.name.to_lowercase(), app.id.clone()));
    // Two apps of one name are told apart by where they are from, and two that
    // still read the same by their IDs.
    let from: Vec<&str> = kept.iter().map(|(.., from)| *from).collect();
    library.apps = kept.into_iter().map(|(app, ..)| app).collect();
    let named = |app: &App| app.name.to_lowercase();
    tell_apart(&mut library.apps, named, &|at, _| from[at].to_owned());
    tell_apart(
        &mut library.apps,
        |app| (named(app), app.line.clone()),
        &|_, app| shown(app.id.rsplit('/').next().unwrap_or_default()),
    );
    library
}

/// Adds to the line of each of `apps` with the `same` as another what `more`
/// says of it, unless that is nothing, or the line already.
fn tell_apart<K: Eq + Hash>(
    apps: &mut [App],
    same: impl Fn(&App) -> K,
    more: &dyn Fn(usize, &App) -> String,
) {
    let mut count = HashMap::new();
    for app in apps.iter() {
        *count.entry(same(app)).or_insert(0) += 1;
    }
    for (at, app) in apps.iter_mut().enumerate() {
        let more = more(at, app);
        if count[&same(app)] < 2 || more.is_empty() || app.line == more {
            continue;
        }
        if !app.line.is_empty() {
            app.line.push_str(" · ");
        }
        app.line.push_str(&more);
    }
}

/// A text of an entry's, or a file's name, as the menu shows it: one line, not
/// endless, and with none of the characters that turn round those after them.
fn shown(text: &str) -> String {
    let plain: String = text
        .chars()
        .take(LETTERS * 4)
        .filter(|c| !matches!(c, '\u{202a}'..='\u{202e}' | '\u{2066}'..='\u{2069}'))
        .map(|c| if c.is_control() { ' ' } else { c })
        .collect();
    let words: Vec<&str> = plain.split_whitespace().collect();
    words.join(" ").chars().take(LETTERS).collect()
}

/// The path and ID of each entry, files and links to files (Flatpak's are
/// links), at any depth.
fn entries(data: &[String]) -> Vec<(String, String)> {
    let mut seen = BTreeSet::new();
    let mut entries = Vec::new();
    for dir in data {
        let folder = format!("{dir}/applications");
        walk::walk(&folder, &|_| true, &mut |path, _, _| {
            let Some(id) = path[folder.len() + 1..].strip_suffix(".desktop") else {
                return;
            };
            let id = id.replace('/', "-");
            if Path::new(path).is_file() && seen.insert(id.clone()) {
                entries.push((path.to_owned(), id));
            }
        });
    }
    entries
}

/// The `[Desktop Entry]` group of an entry, the last copy of a key the one
/// that counts, as for GLib and so for nova-launch.
struct Entry(HashMap<String, String>);

impl Entry {
    fn parse(text: &str) -> Entry {
        let mut keys = HashMap::new();
        let mut inside = false;
        for line in text.lines().map(str::trim_start) {
            if line.starts_with('[') {
                inside = line.trim_end() == "[Desktop Entry]";
            } else if let Some((key, value)) = line.split_once('=').filter(|_| inside) {
                keys.insert(key.trim_end().to_owned(), value.trim().to_owned());
            }
        }
        Entry(keys)
    }

    fn get(&self, key: &str) -> &str {
        self.0.get(key).map_or("", String::as_str)
    }

    fn is(&self, key: &str) -> bool {
        self.get(key) == "true"
    }

    /// A text shown, in the first of `languages` that has it.
    fn text(&self, key: &str, languages: &[String]) -> String {
        let translated = languages
            .iter()
            .filter_map(|language| self.0.get(&format!("{key}[{language}]")))
            .find(|text| !text.is_empty());
        unescape(translated.map_or(self.get(key), String::as_str))
    }

    /// A file, or an icon's name, which some give with its file's ending.
    fn icon(&self) -> String {
        let icon = self.get("Icon");
        let name = [".png", ".svg", ".xpm"]
            .iter()
            .find_map(|ending| icon.strip_suffix(ending));
        match name {
            Some(name) if !icon.contains('/') => name.to_owned(),
            _ => icon.to_owned(),
        }
    }
}

fn unescape(text: &str) -> String {
    let mut out = String::new();
    let mut chars = text.chars();
    while let Some(c) = chars.next() {
        out.push(match c {
            '\\' => match chars.next() {
                Some('\\') | None => '\\',
                Some(';') => ';',
                Some(_) => ' ',
            },
            c => c,
        });
    }
    out
}

struct Reader<'a> {
    desktops: Vec<&'a str>,
    languages: Vec<String>,
    hides: Vec<String>,
    /// The user's own data folder.
    own: String,
}

impl Reader<'_> {
    fn hides(&self, entry: &Entry, exec: &[String], path: &str, id: &str) -> bool {
        let named = |key| {
            entry
                .get(key)
                .split(';')
                .any(|name| self.desktops.contains(&name))
        };
        let kind = entry.get("Type");
        let program = exec.first().map_or("", String::as_str);
        let base = program.rsplit('/').next().unwrap_or_default();
        entry.is("Hidden")
            || entry.is("NoDisplay")
            || !entry.get("OnlyShowIn").is_empty() && !named("OnlyShowIn")
            || named("NotShowIn")
            || !kind.is_empty() && kind != "Application"
            || shown(entry.get("Name")).is_empty()
            || !runs(program, entry.get("Path"))
            || !entry.get("TryExec").is_empty() && !runs(entry.get("TryExec"), "")
            || !entry.get("X-KDE-AliasFor").is_empty()
            || exec.len() > 1 && (base.starts_with("kcmshell") || base == "systemsettings")
            || !path.starts_with(&self.own) && self.hides.iter().any(|hide| matches(hide, id))
    }

    fn app(&self, entry: &Entry, exec: &[String], icon: String, id: String) -> App {
        let name = entry.text("Name", &self.languages);
        let line = entry.text("GenericName", &self.languages);
        // Also found by its name as the developer wrote it ("Files" where it
        // is "Dateien"), by its keywords, by its program (nvim), and by the
        // end of its ID (org.mozilla.firefox).
        let mut words = vec![shown(entry.get("Name")), shown(entry.get("GenericName"))];
        for keywords in [
            entry.text("Keywords", &self.languages).as_str(),
            entry.get("Keywords"),
        ] {
            words.extend(keywords.split(';').take(WORDS).map(shown));
        }
        let program = exec[0].rsplit('/').next().unwrap_or_default();
        const WRAPPERS: [&str; 8] = [
            "env",
            "sh",
            "bash",
            "flatpak",
            "python",
            "python3",
            "java",
            "gapplication",
        ];
        if !WRAPPERS.contains(&program) {
            words.push(shown(program));
        }
        words.push(shown(id.rsplit('.').next().unwrap_or_default()));
        let mut seen = BTreeSet::from([String::new(), name.to_lowercase(), line.to_lowercase()]);
        words.retain(|word| seen.insert(word.to_lowercase()));
        App {
            run: launch(&id, &[]),
            id,
            name,
            line,
            icon,
            words,
        }
    }
}

/// What starts the entry `id` with `files`: nova-launch, or for an ID it does
/// not take (a file's name with a space in it) gtk-launch.
pub fn launch(id: &str, files: &[&str]) -> Vec<String> {
    let plain = |c: char| c.is_ascii_alphanumeric() || "_.+-".contains(c);
    let entry = format!("{id}.desktop");
    let mut run = vec!["nova-launch", "--"];
    if !id.chars().all(plain) {
        run.push("gtk-launch");
    }
    run.push(&entry);
    run.extend(files);
    run.into_iter().map(str::to_owned).collect()
}

/// Whether `id` is what a line of launcher.hides names, a * in it any text.
fn matches(hide: &str, id: &str) -> bool {
    match hide.split_once('*') {
        Some((start, end)) => {
            id.len() >= start.len() + end.len() && id.starts_with(start) && id.ends_with(end)
        }
        None => hide == id,
    }
}

fn hides(text: &str) -> Vec<String> {
    text.lines()
        .map(|line| line.split('#').next().unwrap_or_default().trim())
        .filter(|line| !line.is_empty())
        .map(str::to_owned)
        .collect()
}

/// Whether `program` can be run: a path, one from `folder` if it is not
/// whole, or a name in PATH.
fn runs(program: &str, folder: &str) -> bool {
    let runnable = |path: &Path| {
        fs::metadata(path)
            .is_ok_and(|meta| meta.is_file() && meta.permissions().mode() & 0o111 != 0)
    };
    if program.is_empty() {
        return false;
    }
    if program.contains('/') {
        return runnable(&Path::new(folder).join(program));
    }
    let path = env::var_os("PATH").unwrap_or_default();
    env::split_paths(&path).any(|dir| runnable(&dir.join(program)))
}

/// An Exec line's words as it runs them: quotes and backslashes undone, and
/// without the field codes (%U) and Flatpak's marks (@@u), which only say
/// where the files opened go.
fn command(exec: &str) -> Vec<String> {
    let exec = unescape_exec(exec);
    let mut words = Vec::new();
    let mut word = None::<String>;
    let mut quote = None;
    let mut chars = exec.chars();
    while let Some(c) = chars.next() {
        match (quote, c) {
            (Some(q), c) if c == q => quote = None,
            (None, '"' | '\'') => {
                quote = Some(c);
                word.get_or_insert_default();
            }
            (None | Some('"'), '\\') => word.get_or_insert_default().extend(chars.next()),
            (None, ' ' | '\t') => words.extend(word.take()),
            (_, c) => word.get_or_insert_default().push(c),
        }
    }
    words.extend(word);
    let code = |word: &String| word.len() == 2 && word.starts_with('%') && word != "%%";
    let mark = |word: &String| word.starts_with("@@") && word.len() <= 3;
    words.retain(|word| !code(word) && !mark(word));
    words
}

/// A value's own escapes, before Exec's quoting: \\ is one backslash.
fn unescape_exec(text: &str) -> String {
    text.replace("\\s", " ").replace("\\\\", "\\")
}

/// The languages to look for a text in, as gettext does: $LANGUAGE, unless
/// the locale is C, then the locale, each with its country and without.
fn languages() -> Vec<String> {
    let var = |name: &str| env::var(name).ok().filter(|value| !value.is_empty());
    let locale = var("LC_ALL")
        .or_else(|| var("LC_MESSAGES"))
        .or_else(|| var("LANG"))
        .unwrap_or_default();
    if matches!(locale.split('.').next(), Some("" | "C" | "POSIX")) {
        return Vec::new();
    }
    let mut languages = Vec::new();
    for one in var("LANGUAGE")
        .unwrap_or_default()
        .split(':')
        .chain([locale.as_str()])
    {
        let (one, modifier) = one.split_once('@').unwrap_or((one, ""));
        let full = one.split('.').next().unwrap_or_default();
        let short = full.split('_').next().unwrap_or_default();
        for name in [full, short].into_iter().filter(|name| !name.is_empty()) {
            if !modifier.is_empty() {
                languages.push(format!("{name}@{modifier}"));
            }
            languages.push(name.to_owned());
        }
    }
    languages
}

/// The folders people keep AppImages in.
pub fn app_image_folders(home: &str) -> Vec<String> {
    [
        "Applications",
        "AppImages",
        ".local/bin",
        "Downloads",
        "Desktop",
    ]
    .iter()
    .map(|folder| format!("{home}/{folder}"))
    .collect()
}

/// The AppImages that can be run: one just downloaded cannot, until it is
/// allowed to.
fn app_images(home: &str) -> Vec<String> {
    let mut images = Vec::new();
    for folder in app_image_folders(home) {
        for (name, kind) in walk::list(&folder) {
            let path = format!("{folder}/{name}");
            if kind != Kind::Folder && name.to_lowercase().ends_with(".appimage") && runs(&path, "")
            {
                images.push(path);
            }
        }
    }
    images
}

fn app_image(path: &str) -> App {
    let file = path.rsplit('/').next().unwrap_or_default();
    App {
        id: format!("appimage:{path}"),
        name: image_name(&file[..file.len() - ".appimage".len()]),
        line: "AppImage".into(),
        run: ["nova-launch", "--", path].map(str::to_owned).to_vec(),
        ..App::default()
    }
}

/// "krita-5.2.2-x86_64" is Krita: the words before the first that is a
/// version or says what computer it is for.
fn image_name(stem: &str) -> String {
    let extra = |word: &str| {
        let word = word.to_lowercase();
        let version = word.strip_prefix('v').unwrap_or(&word);
        version.starts_with(|c: char| c.is_ascii_digit())
            || [
                "x86", "x64", "amd64", "aarch64", "arm64", "linux", "latest", "stable",
            ]
            .iter()
            .any(|start| word.starts_with(start))
    };
    let words: Vec<&str> = stem
        .split(['-', '_', ' '])
        .filter(|word| !word.is_empty())
        .collect();
    let plain = words.iter().take_while(|word| !extra(word)).count();
    let name = if plain > 0 {
        words[..plain].join(" ")
    } else {
        stem.to_owned()
    };
    let mut chars = name.chars();
    chars.next().map_or_else(String::new, |first| {
        first.to_uppercase().chain(chars).collect()
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::testing::Scratch;

    /// The library of `scratch`, whose home is home/ and system is usr/.
    fn library(scratch: &Scratch, hides: &str) -> Library {
        let places = Places {
            home: scratch.path("home"),
            data: vec![scratch.path("home/.local/share"), scratch.path("usr")],
            hides: scratch.write("launcher.hides", hides),
        };
        read(&places, "Nova:Hyprland")
    }

    /// An entry of the system's, which runs `sh -c <id>` unless told.
    fn entry(scratch: &Scratch, id: &str, lines: &str) {
        let text =
            format!("[Desktop Entry]\nType=Application\nName={id}\nExec=sh -c {id}\n{lines}\n");
        scratch.write(&format!("usr/applications/{id}.desktop"), &text);
    }

    fn names(library: &Library) -> Vec<&str> {
        library.apps.iter().map(|app| app.name.as_str()).collect()
    }

    #[test]
    fn what_is_no_app_here_is_left_out() {
        let scratch = Scratch::new("hidden");
        entry(&scratch, "app", "");
        entry(&scratch, "here", "OnlyShowIn=GNOME;Hyprland;");
        entry(&scratch, "action", "[Desktop Action x]\nNoDisplay=true");
        entry(&scratch, "nodisplay", "NoDisplay=true");
        entry(&scratch, "gone", "Hidden=true");
        entry(&scratch, "elsewhere", "OnlyShowIn=GNOME;KDE;");
        entry(&scratch, "not-here", "NotShowIn=Hyprland;");
        entry(&scratch, "link", "Type=Link");
        entry(&scratch, "left-over", "Exec=/nowhere/left-over %U");
        entry(&scratch, "trial", "TryExec=nova-no-such-program");
        entry(&scratch, "kcm_mouse", "X-KDE-AliasFor=systemsettings");
        entry(&scratch, "tool-1.2", "");
        entry(&scratch, "tool", "");
        scratch.write(
            "home/.local/share/applications/tool.desktop",
            "[Desktop Entry]\nName=My tool\nExec=sh",
        );
        let library = library(&scratch, "# a comment\ntool*\n");
        // The user's own copy of an entry Nova hides is shown.
        assert_eq!(names(&library), ["action", "app", "here", "My tool"]);
        assert_eq!(
            library.hidden,
            [
                "elsewhere",
                "gone",
                "kcm_mouse",
                "left-over",
                "link",
                "nodisplay",
                "not-here",
                "tool-1.2",
                "trial"
            ]
        );
    }

    #[test]
    fn two_entries_of_one_command_are_one_app_and_two_of_one_name_say_where_from() {
        let scratch = Scratch::new("same");
        entry(&scratch, "a", "Exec=sh \"-c\" editor %U");
        entry(
            &scratch,
            "b",
            "Exec=sh -c editor\nIcon=editor.png\nName=Editor",
        );
        entry(&scratch, "notes", "Name=Notes");
        scratch.write("bin/flatpak", "");
        let flatpak = scratch.path("bin/flatpak");
        // lint-patterns: runnable it is only looked at
        fs::set_permissions(&flatpak, fs::Permissions::from_mode(0o755)).unwrap();
        entry(
            &scratch,
            "org.x.Notes",
            &format!("Name=Notes\nGenericName=Notebook\nExec={flatpak} run org.x.Notes @@u %U @@"),
        );
        let library = library(&scratch, "");
        let lines: Vec<(&str, &str)> = library
            .apps
            .iter()
            .map(|app| (app.id.as_str(), app.line.as_str()))
            .collect();
        assert_eq!(
            lines,
            [
                ("b", ""),
                ("notes", ""),
                ("org.x.Notes", "Notebook · Flatpak")
            ]
        );
        assert_eq!(library.icons, BTreeSet::from(["editor".to_owned()]));
        assert_eq!(
            library.apps[2].run,
            ["nova-launch", "--", "org.x.Notes.desktop"]
        );
    }

    #[test]
    fn two_apps_that_read_the_same_show_their_ids() {
        let scratch = Scratch::new("alike");
        entry(
            &scratch,
            "one.Files",
            "Name=Files\nGenericName=File Manager",
        );
        entry(&scratch, "two", "Name=files\nGenericName=File Manager");
        entry(&scratch, "three", "Name=Files\nGenericName=Folders");
        let library = library(&scratch, "");
        let mut lines: Vec<&str> = library.apps.iter().map(|app| app.line.as_str()).collect();
        lines.sort_unstable();
        assert_eq!(
            lines,
            ["File Manager · one.Files", "File Manager · two", "Folders"]
        );
    }

    #[test]
    fn a_name_is_one_short_line_whatever_the_entry_says() {
        let scratch = Scratch::new("odd");
        entry(
            &scratch,
            "long",
            &format!(
                "Name={}\nKeywords={}",
                "a\\nb \u{202e}c ".repeat(50_000),
                "word;".repeat(1000) + &"x;".repeat(1000)
            ),
        );
        entry(&scratch, "blank", "Name=\u{202e}\u{7}");
        let library = library(&scratch, "");
        assert_eq!(library.apps.len(), 1);
        let app = &library.apps[0];
        assert!(app.name.starts_with("a b c a b c") && app.name.chars().count() == LETTERS);
        assert!(!app.words.contains(&"x".to_owned()) && app.words.contains(&"word".to_owned()));
    }

    #[test]
    fn steam_games_and_app_images_are_apps() {
        let scratch = Scratch::new("games");
        let steam = "home/.local/share/Steam";
        let other = scratch.path("disk/Steam");
        scratch.write(&format!("{steam}/steamapps/libraryfolders.vdf"), &format!("\"libraryfolders\"\n{{\n\t\"0\"\n\t{{\n\t\t\"path\"\t\t\"{}\"\n\t}}\n\t\"1\"\n\t{{\n\t\t\"path\"\t\t\"{other}\"\n\t}}\n}}\n", scratch.path(steam)));
        let game = |at: &str, id: &str, name: &str, state: &str| {
            scratch.write(&format!("{at}/steamapps/appmanifest_{id}.acf"), &format!("\"AppState\"\n{{\n\t\"appid\"\t\t\"{id}\"\n\t\"name\"\t\t\"{name}\"\n\t\"StateFlags\"\t\t\"{state}\"\n\t\"UserConfig\"\n\t{{\n\t\t\"name\"\t\t\"no\"\n\t}}\n}}\n"));
        };
        game(steam, "10", "Half \\\"Life\\\"", "4");
        game(steam, "11", "Proton 10.0", "4");
        game(steam, "12", "Downloading", "1026");
        game("disk/Steam", "20", "Portal", "6");
        let icon = scratch.write(
            &format!("{steam}/appcache/librarycache/20/{}.jpg", "a1".repeat(20)),
            "",
        );
        for image in [
            "Downloads/krita-5.2.2-x86_64.appimage",
            "Applications/Cool_App-v2.AppImage",
        ] {
            let path = scratch.write(&format!("home/{image}"), "");
            // lint-patterns: runnable it is only looked at
            fs::set_permissions(path, fs::Permissions::from_mode(0o755)).unwrap();
        }
        scratch.write("home/Downloads/new.AppImage", "");
        // No game without Steam itself.
        assert_eq!(names(&library(&scratch, "")), ["Cool App", "Krita"]);
        entry(&scratch, "steam", "Name=Steam");
        let all = library(&scratch, "");
        assert_eq!(
            names(&all),
            ["Cool App", "Half \"Life\"", "Krita", "Portal", "Steam"]
        );
        assert_eq!(all.apps[3].icon, icon);
        assert_eq!(
            all.apps[3].run,
            ["nova-launch", "--", "steam.desktop", "steam://rungameid/20"]
        );
        // A game's shortcut made by Steam is that game.
        entry(&scratch, "Portal", "Exec=sh steam://rungameid/20");
        assert_eq!(
            names(&library(&scratch, ""))
                .iter()
                .filter(|name| **name == "Portal")
                .count(),
            1
        );
    }

    #[test]
    fn an_exec_line_is_read_as_it_runs() {
        assert_eq!(
            command("\"/opt/My App/app\" --name='a b' %U"),
            ["/opt/My App/app", "--name=a b"]
        );
        assert_eq!(
            command("sh -c \"a \\\\\"b\\\\\"\" %%"),
            ["sh", "-c", "a \"b\"", "%%"]
        );
        assert!(command("").is_empty());
    }

    #[test]
    fn an_app_image_is_called_what_it_is() {
        assert_eq!(image_name("Obsidian-1.5.3"), "Obsidian");
        assert_eq!(image_name("LM_Studio-linux-x64"), "LM Studio");
        assert_eq!(image_name("7zip"), "7zip");
    }
}
