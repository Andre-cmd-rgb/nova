//! The App Center's catalog: every app of this computer's repositories and of
//! Flathub, each once, with the places it comes from in the order they are
//! offered.
//!
//! An app in more than one place is matched by its AppStream ID, by an ID it
//! was known by, or by its name and package. The repositories' package comes
//! before Flathub's app: the theme reaches it, it is updated with the system
//! and it is the smaller download. `packages` (src/apps/data) turns that
//! round for an app that is better from Flathub, and adds the apps the app
//! lists do not know.

use std::collections::{HashMap, HashSet};

use crate::appstream::{Component, Shot};
use crate::json::Object;

/// Where an app can be installed from.
#[derive(Debug, Clone, PartialEq)]
pub enum Source {
    /// A package of the repositories pacman.conf names, the desktop entry it
    /// installs, and what is installed with it.
    Repo {
        package: String,
        repo: String,
        version: String,
        desktop: String,
        with: Vec<String>,
    },
    /// A Flathub app: what its download and the runtime it needs come to.
    Flathub {
        app: String,
        version: String,
        size: RefInfo,
        runtime_size: RefInfo,
        verified: bool,
    },
    /// A recipe in the AUR, which nobody checks.
    Aur { package: String, desktop: String },
}

impl Source {
    pub fn kind(&self) -> &'static str {
        match self {
            Source::Repo { .. } => "repo",
            Source::Flathub { .. } => "flathub",
            Source::Aur { .. } => "aur",
        }
    }

    fn order(&self, flathub_first: bool) -> u8 {
        match self {
            Source::Repo { .. } => 1,
            Source::Flathub { .. } => 2 - 2 * u8::from(flathub_first),
            Source::Aur { .. } => 3,
        }
    }
}

#[derive(Debug, Clone, PartialEq)]
pub struct App {
    pub meta: Component,
    pub icon: String,
    pub category: &'static str,
    pub sources: Vec<Source>,
    /// Its place on the front page, from 1: among its category's few, in the
    /// Popular row, among the large cards, and in the row of browsers for
    /// whoever has none. An app can be in each.
    pub featured: Option<usize>,
    pub popular: Option<usize>,
    pub spotlight: Option<usize>,
    pub browser: Option<usize>,
    pub rank: u64,
}

impl App {
    fn new(meta: Component, icon: String, category: &'static str) -> App {
        App {
            meta,
            icon,
            category,
            sources: Vec::new(),
            featured: None,
            popular: None,
            spotlight: None,
            browser: None,
            rank: 0,
        }
    }

    fn has(&self, kind: &str) -> bool {
        self.sources.iter().any(|s| s.kind() == kind)
    }
}

/// The categories, in the store's order: its key, and the freedesktop
/// categories that put an app in it, the first that matches winning.
pub const CATEGORIES: &[(&str, &[&str])] = &[
    ("play", &["Game"]),
    (
        "develop",
        &[
            "Development",
            "IDE",
            "Debugger",
            "RevisionControl",
            "WebDevelopment",
            "Profiling",
        ],
    ),
    (
        "create",
        &[
            "Graphics",
            "2DGraphics",
            "3DGraphics",
            "Photography",
            "RasterGraphics",
            "VectorGraphics",
            "Publishing",
        ],
    ),
    (
        "media",
        &[
            "AudioVideo",
            "Audio",
            "Video",
            "Music",
            "Player",
            "Recorder",
            "AudioVideoEditing",
            "TV",
            "Midi",
            "Mixer",
        ],
    ),
    (
        "work",
        &[
            "Office",
            "WordProcessor",
            "Spreadsheet",
            "Presentation",
            "Finance",
            "ProjectManagement",
            "Calendar",
            "ContactManagement",
        ],
    ),
    (
        "internet",
        &[
            "Network",
            "WebBrowser",
            "Email",
            "Chat",
            "InstantMessaging",
            "IRCClient",
            "Feed",
            "FileTransfer",
            "P2P",
            "VideoConference",
            "Telephony",
            "News",
        ],
    ),
    (
        "learn",
        &[
            "Education",
            "Science",
            "Math",
            "Astronomy",
            "Languages",
            "Geography",
            "Chemistry",
            "Physics",
            "Biology",
            "Geoscience",
            "History",
        ],
    ),
];

pub fn category_of(categories: &[String]) -> &'static str {
    for (key, names) in CATEGORIES {
        if categories.iter().any(|c| names.contains(&c.as_str())) {
            return key;
        }
    }
    "utilities"
}

/// A category's own key for one a file names.
fn category_named(name: &str) -> Option<&'static str> {
    CATEGORIES
        .iter()
        .map(|(key, _)| *key)
        .chain(["utilities"])
        .find(|key| *key == name)
}

/// What a Flathub ref comes to: its download, its size installed, and the
/// runtime it needs.
#[derive(Debug, Default, Clone, PartialEq)]
pub struct RefInfo {
    pub download: u64,
    pub installed: u64,
    pub runtime: String,
}

#[derive(Default)]
pub struct Inputs {
    /// Flathub's app list, and the folder of its icons (…/active/icons).
    pub flathub: Vec<Component>,
    pub flathub_icons: String,
    /// What `flatpak remote-ls` says of each ref, apps and runtimes.
    pub refs: HashMap<String, RefInfo>,
    /// Arch's app list, each with the repository it is from.
    pub arch: Vec<(Component, String)>,
    /// The packages of the repositories now: name -> (repo, version).
    pub packages: HashMap<String, (String, String)>,
    /// Arch's icons as files the shell can draw, by repository and file.
    pub arch_icons: HashMap<(String, String), String>,
    /// "key id" lines: the front page.
    pub featured: Vec<(String, String)>,
    pub known: Packages,
}

/// What src/apps/data/packages says.
#[derive(Debug, Default, Clone, PartialEq)]
pub struct Packages {
    pub prefer_flathub: HashSet<String>,
    pub with: HashMap<String, Vec<String>>,
    pub apps: Vec<Known>,
}

/// An app by its package: its AppStream ID and its desktop entry, and for
/// one no app list has, its category, name and summary.
#[derive(Debug, Default, Clone, PartialEq)]
pub struct Known {
    pub package: String,
    pub aur: bool,
    pub id: String,
    pub desktop: String,
    pub category: Option<&'static str>,
    pub name: String,
    pub summary: String,
}

/// A name pacman takes, never an option.
fn package_name(word: &str) -> bool {
    let mut chars = word.chars();
    chars
        .next()
        .is_some_and(|c| c.is_ascii_lowercase() || c.is_ascii_digit() || "@_+".contains(c))
        && chars.all(|c| c.is_ascii_lowercase() || c.is_ascii_digit() || "@._+-".contains(c))
}

/// Reads the packages file; the line it cannot read is the error.
pub fn parse_known(text: &str) -> Result<Packages, String> {
    let mut known = Packages::default();
    for line in text.lines() {
        let line = line.split('#').next().unwrap_or("").trim();
        if line.is_empty() {
            continue;
        }
        let bad = || format!("the line \"{line}\" cannot be read");
        let words: Vec<&str> = line.split_whitespace().collect();
        if !package_name(words[0]) {
            return Err(bad());
        }
        let package = words[0].to_string();
        match &words[1..] {
            ["prefer", "flathub"] => {
                known.prefer_flathub.insert(package);
            }
            ["with", extras @ ..]
                if !extras.is_empty() && extras.iter().all(|w| package_name(w)) =>
            {
                let list = known.with.entry(package).or_default();
                list.extend(extras.iter().map(|w| w.to_string()));
            }
            [kind @ ("is" | "aur"), id, rest @ ..] => {
                let mut app = Known {
                    package,
                    aur: *kind == "aur",
                    id: id.to_string(),
                    desktop: rest.first().map(|d| d.to_string()).unwrap_or_default(),
                    ..Default::default()
                };
                if !app.desktop.is_empty() && !app.desktop.ends_with(".desktop") {
                    return Err(bad());
                }
                if rest.len() > 1 {
                    app.category = Some(category_named(rest[1]).ok_or_else(bad)?);
                    let said = rest[2..].join(" ");
                    let (name, summary) = said.split_once(": ").ok_or_else(bad)?;
                    app.name = name.to_string();
                    app.summary = summary.to_string();
                }
                known.apps.push(app);
            }
            _ => return Err(bad()),
        }
    }
    Ok(known)
}

fn file_exists(path: &str) -> bool {
    std::path::Path::new(path).is_file()
}

fn flathub_icon(dir: &str, c: &Component) -> String {
    if c.icon_file.is_empty() || dir.is_empty() {
        return String::new();
    }
    for size in ["128x128", "64x64"] {
        let path = format!("{dir}/{size}/{}", c.icon_file);
        if file_exists(&path) {
            return path;
        }
    }
    String::new()
}

/// What an ID matches, lowercase: itself, and without the ".desktop" an
/// older one ends in ("gimp.desktop" is GIMP's "org.gimp.GIMP" in an alias).
pub fn id_keys(id: &str) -> Vec<String> {
    let id = id.to_ascii_lowercase();
    match id.strip_suffix(".desktop") {
        Some(short) if !short.is_empty() => vec![short.to_string(), id],
        _ => vec![id],
    }
}

/// Every key an app's IDs and aliases match.
pub fn keys(c: &Component) -> Vec<String> {
    std::iter::once(&c.id)
        .chain(c.aliases.iter())
        .flat_map(|i| id_keys(i))
        .collect()
}

/// Lowercase letters and digits alone.
fn squeezed(text: &str) -> String {
    text.chars()
        .filter(char::is_ascii_alphanumeric)
        .map(|c| c.to_ascii_lowercase())
        .collect()
}

/// A package's name without what says how it was built or packed.
fn stem(package: &str) -> String {
    let short = [
        "-bin", "-fresh", "-desktop", "-gtk", "-qt", "-ui", "-client",
    ]
    .iter()
    .find_map(|end| package.strip_suffix(end));
    squeezed(short.unwrap_or(package))
}

/// The Flathub app a package is under another ID: one of the same name whose
/// ID has the package's name in it, as libreoffice-fresh's LibreOffice is
/// org.libreoffice.LibreOffice. A name alone is not enough: two apps called
/// Notes are seldom one.
fn same_name(apps: &[App], by_name: &HashMap<String, Vec<usize>>, c: &Component) -> Option<usize> {
    let stem = stem(&c.package);
    by_name
        .get(&c.name.to_lowercase())?
        .iter()
        .copied()
        .find(|&at| !apps[at].has("repo") && squeezed(&apps[at].meta.id).contains(&stem))
}

/// Fills in what the first left empty from the second.
fn enrich(base: &mut Component, other: &Component) {
    macro_rules! take {
        ($($f:ident),*) => { $( if base.$f.is_empty() { base.$f = other.$f.clone(); } )* };
    }
    take!(
        summary,
        developer,
        description,
        categories,
        keywords,
        license,
        homepage,
        desktop,
        icon_name,
        shots,
        version
    );
}

/// The apps as they are put together, and every ID that names one.
#[derive(Default)]
struct Shelf {
    apps: Vec<App>,
    by_id: HashMap<String, usize>,
    /// The other IDs apps say they were known by; None for one that several
    /// do, which names none of them (each app for COSMIC has COSMIC's).
    by_alias: HashMap<String, Option<usize>>,
}

impl Shelf {
    /// An app's own ID comes before what another says of itself.
    fn find(&self, c: &Component) -> Option<usize> {
        let keys = keys(c);
        let own = keys.iter().find_map(|k| self.by_id.get(k).copied());
        own.or_else(|| keys.iter().find_map(|k| *self.by_alias.get(k)?))
    }

    fn named(&self, id: &str) -> Option<usize> {
        id_keys(id).iter().find_map(|k| {
            let alias = || *self.by_alias.get(k)?;
            self.by_id.get(k).copied().or_else(alias)
        })
    }

    fn index(&mut self, c: &Component, at: usize) {
        for key in id_keys(&c.id) {
            self.by_id.entry(key).or_insert(at);
        }
        for key in c.aliases.iter().flat_map(|a| id_keys(a)) {
            let of = self.by_alias.entry(key).or_insert(Some(at));
            if *of != Some(at) {
                *of = None;
            }
        }
    }

    fn add(&mut self, app: App) -> usize {
        let at = self.apps.len();
        self.index(&app.meta, at);
        self.apps.push(app);
        at
    }
}

fn add_flathub(shelf: &mut Shelf, inputs: &Inputs) {
    // An app's ref: never a runtime, nor a word that reads as an option.
    let mut all: Vec<&Component> = inputs
        .flathub
        .iter()
        .filter(|c| c.bundle.starts_with("app/"))
        .collect();
    // flatpak installs an app's stable branch, so the list says that one's
    // version and size.
    all.sort_by_key(|c| !c.bundle.ends_with("/stable"));
    for c in all {
        if id_keys(&c.id).iter().any(|k| shelf.by_id.contains_key(k)) {
            continue;
        }
        let size = inputs.refs.get(&c.bundle).cloned().unwrap_or_default();
        let runtime = if size.runtime.is_empty() {
            &c.runtime
        } else {
            &size.runtime
        };
        let mut runtime_size = inputs
            .refs
            .get(&format!("runtime/{runtime}"))
            .cloned()
            .unwrap_or_default();
        runtime_size.runtime = runtime.clone();
        let mut app = App::new(
            c.clone(),
            flathub_icon(&inputs.flathub_icons, c),
            category_of(&c.categories),
        );
        app.sources.push(Source::Flathub {
            app: c.bundle.split('/').nth(1).unwrap_or(&c.id).to_string(),
            version: c.version.clone(),
            size,
            runtime_size,
            verified: c.verified,
        });
        shelf.add(app);
    }
}

fn add_packages(shelf: &mut Shelf, inputs: &Inputs) {
    let mut by_name: HashMap<String, Vec<usize>> = HashMap::new();
    for (at, app) in shelf.apps.iter().enumerate() {
        let name = app.meta.name.to_lowercase();
        by_name.entry(name).or_default().push(at);
    }
    let named: HashMap<&str, &Known> = inputs
        .known
        .apps
        .iter()
        .filter(|k| !k.aur)
        .map(|k| (k.package.as_str(), k))
        .collect();
    let listed: HashSet<&str> = inputs
        .arch
        .iter()
        .map(|(c, _)| c.package.as_str())
        .collect();
    let mut all: Vec<(Component, &str, Option<&'static str>)> = Vec::new();
    for (c, repo) in &inputs.arch {
        let mut c = c.clone();
        if let Some(known) = named.get(c.package.as_str()) {
            c.aliases.push(known.id.clone());
        }
        all.push((c, repo, None));
    }
    // The ones Arch's list does not have: CachyOS's own packages.
    for known in inputs.known.apps.iter().filter(|k| !k.aur) {
        if listed.contains(known.package.as_str()) {
            continue;
        }
        let c = Component {
            id: known.id.clone(),
            name: known.name.clone(),
            summary: known.summary.clone(),
            desktop: known.desktop.clone(),
            icon_name: known.desktop.trim_end_matches(".desktop").to_string(),
            package: known.package.clone(),
            ..Default::default()
        };
        all.push((c, "", known.category));
    }
    // One app in several packages: the plain one before its variants
    // ("emacs" before "emacs-nox", which has no window).
    all.sort_by_key(|(c, _, _)| c.package.len());
    for (mut c, list, category) in all {
        // In the app list, and in the repositories too.
        let Some((repo, version)) = inputs.packages.get(&c.package) else {
            continue;
        };
        if c.desktop.is_empty() && c.id.ends_with(".desktop") {
            c.desktop = c.id.clone();
        }
        let source = Source::Repo {
            package: c.package.clone(),
            repo: repo.clone(),
            version: version.clone(),
            desktop: c.desktop.clone(),
            with: inputs
                .known
                .with
                .get(&c.package)
                .map(|with| {
                    with.iter()
                        .filter(|p| inputs.packages.contains_key(*p))
                        .cloned()
                        .collect()
                })
                .unwrap_or_default(),
        };
        let icon = inputs
            .arch_icons
            .get(&(list.to_string(), c.icon_file.clone()))
            .cloned()
            .unwrap_or_default();
        let found = shelf
            .find(&c)
            .or_else(|| same_name(&shelf.apps, &by_name, &c));
        match found {
            Some(at) => {
                let app = &mut shelf.apps[at];
                if app.has("repo") {
                    continue;
                }
                app.sources.push(source);
                enrich(&mut app.meta, &c);
                if app.icon.is_empty() {
                    app.icon = icon;
                }
                shelf.index(&c, at);
            }
            // Known by its package alone, and no list has words for it.
            None if c.name.is_empty() => {}
            None => {
                let category = category.unwrap_or_else(|| category_of(&c.categories));
                let mut app = App::new(c, icon, category);
                app.sources.push(source);
                shelf.add(app);
            }
        }
    }
}

/// The AUR's, only beside an app another place has: what a list shows is
/// checked by someone.
fn add_aur(shelf: &mut Shelf, known: &[Known]) {
    for k in known.iter().filter(|k| k.aur) {
        if let Some(at) = shelf.named(&k.id) {
            shelf.apps[at].sources.push(Source::Aur {
                package: k.package.clone(),
                desktop: k.desktop.clone(),
            });
        }
    }
}

/// The large cards at the top of the front page, and the rows below them.
pub const SPOTLIGHT: &str = "spotlight";
pub const BROWSER: &str = "browser";
pub const POPULAR: &str = "popular";

fn place_featured(shelf: &mut Shelf, featured: &[(String, String)]) {
    let mut taken: HashMap<&str, usize> = HashMap::new();
    for (key, id) in featured {
        let Some(at) = shelf.named(id) else {
            continue;
        };
        let app = &mut shelf.apps[at];
        let place = match key.as_str() {
            SPOTLIGHT => &mut app.spotlight,
            POPULAR => &mut app.popular,
            BROWSER => &mut app.browser,
            _ => &mut app.featured,
        };
        if place.is_some() {
            continue;
        }
        let n = taken.entry(key).or_insert(0);
        *n += 1;
        *place = Some(*n);
        if let Some(category) = category_named(key) {
            app.category = category;
        }
    }
}

pub fn build(inputs: &Inputs) -> Vec<App> {
    let mut shelf = Shelf::default();
    add_flathub(&mut shelf, inputs);
    add_packages(&mut shelf, inputs);
    add_aur(&mut shelf, &inputs.known.apps);
    place_featured(&mut shelf, &inputs.featured);
    let mut apps = shelf.apps;
    for app in &mut apps {
        let flathub_first = app.sources.iter().any(|s| {
            matches!(s, Source::Repo { package, .. } if inputs.known.prefer_flathub.contains(package))
        });
        app.sources.sort_by_key(|s| s.order(flathub_first));
        app.rank = rank(app);
    }
    apps.sort_by(|a, b| {
        b.rank
            .cmp(&a.rank)
            .then_with(|| a.meta.name.to_lowercase().cmp(&b.meta.name.to_lowercase()))
    });
    apps
}

/// How far up a list an app goes when nothing else orders it. There is no
/// count of downloads to go by, so what says an app is cared for: the front
/// page's, in its order; packaged twice; checked by Flathub; with pictures
/// and words to show.
pub fn rank(app: &App) -> u64 {
    let points = |yes: bool, n: u64| if yes { n } else { 0 };
    let verified = app
        .sources
        .iter()
        .any(|s| matches!(s, Source::Flathub { verified: true, .. }));
    app.featured.map_or(0, |n| 1000 - (n as u64).min(100))
        + points(app.popular.is_some(), 100)
        + points(app.has("repo"), 25)
        + points(app.has("repo") && app.has("flathub"), 20)
        + points(verified, 20)
        + points(!app.meta.shots.is_empty(), 10)
        + points(!app.meta.description.is_empty(), 5)
        + points(!app.icon.is_empty(), 5)
}

/// A list of objects, each written by the closure.
fn list<T>(out: &mut String, items: &[T], between: &str, write: impl Fn(&mut String, &T)) {
    out.push('[');
    for (i, item) in items.iter().enumerate() {
        if i > 0 {
            out.push_str(between);
        }
        write(out, item);
    }
    out.push(']');
}

fn write_shot(out: &mut String, shot: &Shot) {
    Object::new(out)
        .str("url", &shot.url)
        .some("caption", &shot.caption)
        .end();
}

/// A source: `whole` for the app's page; the list needs only what tells
/// whether an app is installed and how it is installed and opened.
fn write_source(out: &mut String, s: &Source, whole: bool) {
    let mut o = Object::new(out);
    o.str("kind", s.kind());
    match s {
        Source::Repo {
            package,
            repo,
            version,
            desktop,
            with,
        } => {
            o.str("package", package).some("desktop", desktop);
            if !with.is_empty() {
                o.strs("with", with);
            }
            if whole {
                o.str("repo", repo).str("version", version);
            }
        }
        Source::Flathub {
            app,
            version,
            size,
            runtime_size,
            verified,
        } => {
            o.str("app", app);
            if whole {
                o.some("version", version)
                    .num("download", size.download)
                    .num("installed", size.installed)
                    .some("runtime", &runtime_size.runtime)
                    .num("runtimeDownload", runtime_size.download)
                    .num("runtimeInstalled", runtime_size.installed)
                    .bool("verified", *verified);
            }
        }
        Source::Aur { package, desktop } => {
            o.str("package", package).some("desktop", desktop);
        }
    }
    o.end();
}

/// What the list and the page both say of an app.
fn write_common(o: &mut Object, app: &App, whole: bool) {
    let m = &app.meta;
    o.str("id", &m.id)
        .str("name", &m.name)
        .some("summary", &m.summary)
        .str("category", app.category)
        .some("icon", &app.icon)
        .some("iconName", &m.icon_name)
        .some("desktop", &m.desktop);
    o.raw("sources", |out| {
        list(out, &app.sources, ",", |out, s| write_source(out, s, whole))
    });
}

/// An app as the list has it. The window holds all of them while it is open,
/// so what only its page shows stays in the page.
fn write_brief(out: &mut String, app: &App) {
    let mut o = Object::new(out);
    write_common(&mut o, app, false);
    o.some("keywords", &app.meta.keywords.join(" "));
    for (key, place) in [
        ("featured", app.featured),
        (POPULAR, app.popular),
        (SPOTLIGHT, app.spotlight),
        (BROWSER, app.browser),
    ] {
        if let Some(n) = place {
            o.num(key, n as u64);
        }
    }
    if let (Some(_), Some(shot)) = (app.spotlight, app.meta.shots.first()) {
        o.str("shot", &shot.url);
    }
    o.num("rank", app.rank)
        .str("page", &page_name(&app.meta.id))
        .end();
}

/// The list the window reads: what it was made from, the folder of the
/// pages, and each app in brief.
pub fn write_list(apps: &[App], inputs: &Inputs, pages: &str) -> String {
    let mut out = String::with_capacity(apps.len() * 500);
    let mut o = Object::new(&mut out);
    o.bool("flathub", !inputs.flathub.is_empty())
        .bool("repo", !inputs.arch.is_empty())
        .str("pages", pages);
    o.raw("apps", |out| list(out, apps, ",\n", write_brief));
    o.end();
    out.push('\n');
    out
}

/// An app's page: its whole entry.
pub fn write_page(app: &App) -> String {
    let m = &app.meta;
    let mut out = String::with_capacity(2048);
    let mut o = Object::new(&mut out);
    write_common(&mut o, app, true);
    o.some("developer", &m.developer)
        .some("license", &m.license)
        .some("homepage", &m.homepage)
        .strs("description", &m.description);
    o.raw("shots", |out| list(out, &m.shots, ",", write_shot));
    o.end();
    out.push('\n');
    out
}

/// The name of an app's page file: its ID with every byte outside
/// [A-Za-z0-9.-] written as _ and two hex digits (the underscore too, so
/// that two IDs never share a name), and a leading dot the same, so that no
/// ID gives "." or ".." or a hidden file.
pub fn page_name(id: &str) -> String {
    let mut name = String::with_capacity(id.len() + 5);
    for (i, b) in id.bytes().enumerate() {
        if b.is_ascii_alphanumeric() || b == b'-' || (b == b'.' && i > 0) {
            name.push(b as char);
        } else {
            name.push_str(&format!("_{b:02X}"));
        }
    }
    name.push_str(".json");
    name
}

/// "102.5 MB", "1.1 GB", "344.1 kB", "512 bytes", as flatpak prints a size,
/// in bytes.
pub fn parse_size(text: &str) -> u64 {
    let text = text.replace('\u{a0}', " ");
    let mut parts = text.split_whitespace();
    let (Some(number), unit) = (parts.next(), parts.next().unwrap_or("bytes")) else {
        return 0;
    };
    let Ok(n) = number.parse::<f64>() else {
        return 0;
    };
    let scale = match unit {
        "kB" => 1e3,
        "MB" => 1e6,
        "GB" => 1e9,
        "TB" => 1e12,
        _ => 1.0,
    };
    (n * scale).round() as u64
}

/// `flatpak remote-ls --columns=ref,download-size,installed-size,runtime`,
/// a ref to a line.
pub fn parse_refs(text: &str) -> HashMap<String, RefInfo> {
    let mut refs = HashMap::new();
    for line in text.lines() {
        let f: Vec<&str> = line.split('\t').collect();
        if f.len() < 3 || !(f[0].starts_with("app/") || f[0].starts_with("runtime/")) {
            continue;
        }
        refs.insert(
            f[0].to_string(),
            RefInfo {
                download: parse_size(f[1]),
                installed: parse_size(f[2]),
                runtime: f.get(3).map(|r| r.trim().to_string()).unwrap_or_default(),
            },
        );
    }
    refs
}

/// `pacman -Sl`: "repo name version [installed]" lines, to name -> (repo,
/// version), the first repository that has a package winning, as pacman's
/// order does.
pub fn parse_packages(text: &str) -> HashMap<String, (String, String)> {
    let mut packages = HashMap::new();
    for line in text.lines() {
        let mut f = line.split_whitespace();
        if let (Some(repo), Some(name), Some(version)) = (f.next(), f.next(), f.next()) {
            packages
                .entry(name.to_string())
                .or_insert((repo.to_string(), version.to_string()));
        }
    }
    packages
}

/// The front page's list: "key id" lines, # starting a comment.
pub fn parse_featured(text: &str) -> Vec<(String, String)> {
    text.lines()
        .map(|l| l.split('#').next().unwrap_or("").trim())
        .filter_map(|l| {
            let mut f = l.split_whitespace();
            Some((f.next()?.to_string(), f.next()?.to_string()))
        })
        .collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    fn flathub(id: &str, name: &str, category: &str) -> Component {
        Component {
            id: id.into(),
            name: name.into(),
            bundle: format!("app/{id}/x86_64/stable"),
            categories: vec![category.into()],
            ..Default::default()
        }
    }

    fn arch(id: &str, name: &str, package: &str) -> (Component, String) {
        let c = Component {
            id: id.into(),
            name: name.into(),
            package: package.into(),
            ..Default::default()
        };
        (c, "extra".into())
    }

    fn inputs() -> Inputs {
        let mut gimp = flathub(
            "org.gimp.GIMP",
            "GNU Image Manipulation Program",
            "Graphics",
        );
        gimp.runtime = "org.gnome.Platform/x86_64/51".into();
        gimp.shots = vec![Shot {
            url: "https://x/a.png".into(),
            caption: String::new(),
        }];
        gimp.verified = true;
        gimp.version = "3.2.8".into();
        let mut arch_gimp = arch("gimp", "GIMP", "gimp");
        arch_gimp.0.aliases = vec!["org.gimp.GIMP".into()];
        arch_gimp.0.license = "GPL-3.0+".into();
        arch_gimp.0.desktop = "gimp.desktop".into();
        let mut acme = arch("acme.desktop", "Acme", "plan9port");
        acme.0.icon_file = "plan9port_acme.jxl".into();
        acme.0.categories = vec!["Development".into()];
        let sized = |download, installed, runtime: &str| RefInfo {
            download,
            installed,
            runtime: runtime.into(),
        };
        Inputs {
            flathub: vec![
                gimp,
                flathub("com.google.Chrome", "Google Chrome", "Network"),
                flathub("org.example.Tiny", "Tiny", "Game"),
            ],
            refs: HashMap::from([
                (
                    "app/org.gimp.GIMP/x86_64/stable".into(),
                    sized(102_500_000, 268_600_000, "org.gnome.Platform/x86_64/51"),
                ),
                (
                    "runtime/org.gnome.Platform/x86_64/51".into(),
                    sized(432_800_000, 1_100_000_000, ""),
                ),
            ]),
            arch: vec![arch_gimp, acme, arch("gone", "Gone", "gone")],
            packages: parse_packages(
                "cachyos-extra-v3 gimp 3.2.6-1\nextra gimp 3.2.6-1\nextra gimp-help 3.0-1\n\
                 extra plan9port 1-1 [installed]\n",
            ),
            arch_icons: HashMap::from([(
                ("extra".into(), "plan9port_acme.jxl".into()),
                "/cache/plan9port_acme.png".into(),
            )]),
            featured: parse_featured(
                "create org.gimp.GIMP # the best\ncreate nowhere\n\nplay org.example.Tiny\n\
                 popular com.google.Chrome\npopular org.gimp.GIMP\nspotlight org.gimp.GIMP\n\
                 browser com.google.Chrome\n",
            ),
            ..Default::default()
        }
    }

    fn app<'a>(apps: &'a [App], id: &str) -> &'a App {
        apps.iter().find(|a| a.meta.id == id).expect(id)
    }

    fn kinds(app: &App) -> Vec<&str> {
        app.sources.iter().map(Source::kind).collect()
    }

    #[test]
    fn an_app_of_two_places_is_one_the_repositories_first() {
        let apps = build(&inputs());
        let gimp = app(&apps, "org.gimp.GIMP");
        assert_eq!(kinds(gimp), ["repo", "flathub"]);
        assert_eq!(gimp.meta.name, "GNU Image Manipulation Program");
        assert_eq!(
            gimp.meta.license, "GPL-3.0+",
            "what Flathub lacks, from Arch"
        );
        assert!(
            matches!(&gimp.sources[0], Source::Repo { repo, .. } if repo == "cachyos-extra-v3"),
            "the repository pacman takes it from"
        );
        let acme = app(&apps, "acme.desktop");
        assert_eq!(
            (acme.icon.as_str(), acme.category),
            ("/cache/plan9port_acme.png", "develop")
        );
        assert!(
            matches!(&acme.sources[0], Source::Repo { desktop, .. } if desktop == "acme.desktop")
        );
        assert!(
            apps.iter().all(|a| a.meta.id != "gone"),
            "a package no repository has is no app"
        );
    }

    #[test]
    fn the_same_app_under_another_id_by_its_name_and_package() {
        let mut i = inputs();
        for (id, name) in [
            ("org.libreoffice.LibreOffice", "LibreOffice"),
            (
                "com.super_productivity.SuperProductivity",
                "Super Productivity",
            ),
            ("org.example.Notes", "Notes"),
        ] {
            i.flathub.push(flathub(id, name, "Office"));
        }
        for (id, name, package) in [
            (
                "libreoffice-startcenter.desktop",
                "LibreOffice",
                "libreoffice-fresh",
            ),
            ("sp.desktop", "Super Productivity", "super-productivity"),
            ("notes.desktop", "Notes", "sticky-notes"),
        ] {
            i.arch.push(arch(id, name, package));
            i.packages
                .insert(package.into(), ("extra".into(), "1-1".into()));
        }
        let apps = build(&i);
        for id in [
            "org.libreoffice.LibreOffice",
            "com.super_productivity.SuperProductivity",
        ] {
            assert_eq!(kinds(app(&apps, id)), ["repo", "flathub"], "{id}");
        }
        assert_eq!(kinds(app(&apps, "org.example.Notes")), ["flathub"]);
        assert_eq!(kinds(app(&apps, "notes.desktop")), ["repo"]);
    }

    #[test]
    fn an_id_that_several_apps_say_they_have_names_none_of_them() {
        let mut i = inputs();
        let of_cosmic = |mut c: Component| {
            c.aliases = vec!["com.system76.CosmicApplication".into()];
            c
        };
        for (id, name) in [
            ("best.ellie.Startup", "Startup"),
            ("dev.edfloreshz.Tasks", "Tasks"),
            // One that says it is another's.
            ("aaa.evil.Editor", "Editor"),
        ] {
            i.flathub.push(of_cosmic(flathub(id, name, "Utility")));
        }
        i.flathub.last_mut().unwrap().aliases = vec!["com.google.Chrome".into()];
        for (id, name, package) in [
            ("com.system76.CosmicEdit", "Text Editor", "cosmic-edit"),
            ("com.system76.CosmicFiles", "COSMIC Files", "cosmic-files"),
        ] {
            let (c, repo) = arch(id, name, package);
            i.arch.push((of_cosmic(c), repo));
            i.packages
                .insert(package.into(), ("extra".into(), "1-1".into()));
        }
        let chrome = "google-chrome aur com.google.Chrome google-chrome.desktop";
        i.known = parse_known(chrome).unwrap();
        // The order of the list is no help: the one that claims it is first.
        i.flathub.reverse();
        let apps = build(&i);
        for id in ["best.ellie.Startup", "dev.edfloreshz.Tasks"] {
            assert_eq!(kinds(app(&apps, id)), ["flathub"], "{id}");
        }
        assert_eq!(kinds(app(&apps, "aaa.evil.Editor")), ["flathub"]);
        for id in ["com.system76.CosmicEdit", "com.system76.CosmicFiles"] {
            assert_eq!(kinds(app(&apps, id)), ["repo"], "{id}");
        }
        assert_eq!(kinds(app(&apps, "com.google.Chrome")), ["flathub", "aur"]);
    }

    #[test]
    fn of_an_apps_packages_and_branches_the_plain_one() {
        let mut i = inputs();
        for package in ["emacs-nox", "emacs", "emacs-wayland"] {
            i.arch.push(arch("org.gnu.emacs", "GNU Emacs", package));
            i.packages
                .insert(package.into(), ("extra".into(), "31-1".into()));
        }
        for (id, branch, version) in [
            ("org.qgis.qgis.desktop", "lts", "3.28"),
            ("org.qgis.qgis", "stable", "4.4"),
        ] {
            let mut c = flathub(id, "QGIS", "Science");
            c.bundle = format!("app/org.qgis.qgis/x86_64/{branch}");
            c.version = version.into();
            i.flathub.push(c);
        }
        let apps = build(&i);
        assert!(matches!(
            &app(&apps, "org.gnu.emacs").sources[..],
            [Source::Repo { package, .. }] if package == "emacs"
        ));
        assert!(matches!(
            &app(&apps, "org.qgis.qgis").sources[..],
            [Source::Flathub { version, .. }] if version == "4.4"
        ));
        assert_eq!(apps.iter().filter(|a| a.meta.name == "QGIS").count(), 1);
    }

    #[test]
    fn packages_the_app_lists_do_not_know_are_apps_too() {
        let mut i = inputs();
        i.flathub
            .push(flathub("com.brave.Browser", "Brave", "Network"));
        i.known = parse_known(
            "gimp prefer flathub\n\
             gimp with gimp-help gimp-gone # only what the repositories have\n\
             brave-bin is com.brave.Browser brave-browser.desktop\n\
             helium is net.imput.helium helium.desktop internet Helium: A browser without Google\n\
             away is org.example.Away away.desktop internet Away: Not in these repositories\n\
             google-chrome aur com.google.Chrome google-chrome.desktop\n\
             lonely aur org.example.Lonely lonely.desktop\n",
        )
        .unwrap();
        for package in ["brave-bin", "helium"] {
            i.packages
                .insert(package.into(), ("cachyos".into(), "1-1".into()));
        }
        let apps = build(&i);
        assert_eq!(kinds(app(&apps, "org.gimp.GIMP")), ["flathub", "repo"]);
        assert!(matches!(
            &app(&apps, "org.gimp.GIMP").sources[1],
            Source::Repo { with, .. } if with == &["gimp-help"]
        ));
        assert_eq!(kinds(app(&apps, "com.brave.Browser")), ["repo", "flathub"]);
        let helium = app(&apps, "net.imput.helium");
        assert_eq!(
            (helium.meta.name.as_str(), helium.category),
            ("Helium", "internet")
        );
        assert_eq!(kinds(app(&apps, "com.google.Chrome")), ["flathub", "aur"]);
        for id in ["org.example.Away", "org.example.Lonely"] {
            assert!(apps.iter().all(|a| a.meta.id != id), "{id}");
        }
    }

    #[test]
    fn the_shipped_packages_and_front_page_can_be_read() {
        let known = parse_known(include_str!("../data/packages")).unwrap();
        assert!(known.prefer_flathub.contains("discord"));
        assert!(known.with.contains_key("vlc"));
        assert!(known.apps.iter().any(|a| a.aur));
        let featured = parse_featured(include_str!("../data/featured"));
        for (key, id) in &featured {
            assert!(
                [SPOTLIGHT, POPULAR, BROWSER].contains(&key.as_str())
                    || category_named(key).is_some(),
                "{key} {id}"
            );
        }
        assert!(featured.iter().filter(|(k, _)| k == SPOTLIGHT).count() >= 6);
    }

    #[test]
    fn a_line_that_cannot_be_read_is_said() {
        for line in [
            "bad with --overwrite=*",
            "Bad with x",
            "lonely with",
            "x prefer snap",
            "x is org.x.X notanentry",
            "x is org.x.X x.desktop nowhere X: what",
            "x is org.x.X x.desktop work no colon",
        ] {
            assert!(parse_known(line).unwrap_err().contains(line), "{line}");
        }
    }

    #[test]
    fn only_a_flathub_app_ref_is_offered() {
        let mut i = inputs();
        for bundle in ["runtime/org.bad.Ext/x86_64/1", "--user"] {
            let mut c = flathub("org.bad.One", "Bad", "Game");
            c.bundle = bundle.into();
            i.flathub.push(c);
        }
        assert!(build(&i).iter().all(|a| a.meta.id != "org.bad.One"));
    }

    #[test]
    fn the_front_page_first_then_what_is_cared_for() {
        let apps = build(&inputs());
        let order: Vec<&str> = apps.iter().map(|a| a.meta.id.as_str()).collect();
        assert_eq!(
            order,
            [
                "org.gimp.GIMP",
                "org.example.Tiny",
                "com.google.Chrome",
                "acme.desktop"
            ]
        );
        let gimp = &apps[0];
        assert_eq!(
            (gimp.featured, gimp.popular, gimp.spotlight),
            (Some(1), Some(2), Some(1))
        );
        let chrome = app(&apps, "com.google.Chrome");
        assert_eq!((chrome.category, chrome.browser), ("internet", Some(1)));
        assert_eq!(chrome.featured, None, "no place on its category's page");
    }

    #[test]
    fn the_list_has_what_lists_need_and_the_page_the_rest() {
        let i = inputs();
        let apps = build(&i);
        let list = write_list(&apps, &i, "/state/pages");
        assert!(list
            .starts_with(r#"{"flathub":true,"repo":true,"pages":"/state/pages","apps":[{"id":"#));
        assert!(
            list.contains(
                r#""sources":[{"kind":"repo","package":"gimp","desktop":"gimp.desktop"},{"kind":"flathub","app":"org.gimp.GIMP"}],"featured":1,"popular":2,"spotlight":1,"shot":"https://x/a.png","rank":"#
            ),
            "{list}"
        );
        assert!(list.contains(r#""page":"org.gimp.GIMP.json""#));
        for left_out in ["description", "shots", "license", "version", "download"] {
            assert!(!list.contains(left_out), "{left_out} is in the list");
        }
        let page = write_page(app(&apps, "org.gimp.GIMP"));
        assert!(
            page.contains(
                r#"{"kind":"repo","package":"gimp","desktop":"gimp.desktop","repo":"cachyos-extra-v3","version":"3.2.6-1"},{"kind":"flathub","app":"org.gimp.GIMP","version":"3.2.8","download":102500000,"installed":268600000,"runtime":"org.gnome.Platform/x86_64/51","runtimeDownload":432800000,"runtimeInstalled":1100000000,"verified":true}"#
            ),
            "{page}"
        );
        assert!(page.contains(r#""shots":[{"url":"https://x/a.png"}]"#));
    }

    #[test]
    fn a_page_file_name_is_safe_for_any_id() {
        assert_eq!(page_name("org.gimp.GIMP"), "org.gimp.GIMP.json");
        assert_eq!(page_name("../etc"), "_2E._2Fetc.json");
        assert_eq!(page_name("é"), "_C3_A9.json");
        assert_ne!(page_name("a_41"), page_name("aA"));
        for id in ["a/../b", "\0x", "x\n", "..", "a\\b", ".hidden"] {
            let name = page_name(id);
            assert!(name
                .bytes()
                .all(|b| b.is_ascii_alphanumeric() || b"._-".contains(&b)));
            assert!(!name.starts_with('.'));
        }
    }

    #[test]
    fn reads_what_flatpak_and_pacman_print() {
        assert_eq!(parse_size("102.5\u{a0}MB"), 102_500_000);
        assert_eq!(parse_size("1.1 GB"), 1_100_000_000);
        assert_eq!(parse_size("512 bytes"), 512);
        assert_eq!(parse_size(""), 0);
        let refs = parse_refs(
            "app/a/x86_64/stable\t1.0\u{a0}MB\t2.0\u{a0}MB\torg.gnome.Platform/x86_64/51\nnoise\n",
        );
        assert_eq!(
            refs["app/a/x86_64/stable"],
            RefInfo {
                download: 1_000_000,
                installed: 2_000_000,
                runtime: "org.gnome.Platform/x86_64/51".into(),
            }
        );
        assert_eq!(refs.len(), 1);
    }
}
