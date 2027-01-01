//! nova-open-download: what an app from a website opens with in Nova
//! (data/mime/nova-mimeapps.list).
//!
//!   nova-open-download <file>
//!
//! An AppImage is asked about once, on the shell's card. What is remembered
//! is that the file may run, as Files and the menu go by that too. Kept, it
//! moves to ~/Applications, and is in the menu with the name and the icon it
//! has in it; else it runs from where it is, and is nowhere but there.
//!
//! An app for another system does not open: the card says whose it is, and
//! offers to look for the same app in the App Center.

use std::ffi::c_int;
use std::fs::{self, File, OpenOptions, Permissions};
use std::io::{self, ErrorKind};
use std::os::unix::fs::{FileExt, MetadataExt, OpenOptionsExt, PermissionsExt};
use std::path::{Component, Path, PathBuf};
use std::thread;
use std::time::{Duration, Instant};

use nova_sd::keyfile::KeyFile;

use crate::common::{retry_busy, write_atomically, Context};
use crate::hypr::{split, Events};
use crate::prompt::{Ask, Dialog, Glyph, Toggle};
use crate::wallpaper::{shown, WAIT};
use crate::{file_name, kind};

/// An app that ends with an error within this did not start, unless it has
/// shown a window: somebody closed it.
const START: Duration = Duration::from_secs(5);

/// How long an AppImage may take to hand out a file it has in it.
const PATIENCE: Duration = Duration::from_secs(20);

/// The folders the menu lists AppImages from (app-library/src/apps.rs).
const LISTED: [&str; 3] = ["Applications", "AppImages", ".local/bin"];

const O_NONBLOCK: c_int = 0o4000;

pub fn main() -> i32 {
    let mut args = std::env::args_os().skip(1);
    let (Some(file), None) = (args.next(), args.next()) else {
        eprintln!("Usage: nova-open-download <file>");
        return 2;
    };
    let home = PathBuf::from(std::env::var_os("HOME").unwrap_or_default());
    let opened = Context::from_env().and_then(|ctx| {
        let data = crate::apps::data_dirs().swap_remove(0);
        Place { ctx, home, data }.open(Path::new(&file))
    });
    match opened {
        Ok(()) => 0,
        Err(e) => {
            eprintln!("nova-open-download: {e}");
            1
        }
    }
}

/// The session, the home folder, and the user's own data folder in it.
struct Place {
    ctx: Context,
    home: PathBuf,
    data: PathBuf,
}

impl Place {
    fn open(&self, path: &Path) -> Result<(), String> {
        let real = fs::canonicalize(path).map_err(|e| e.to_string())?;
        let name = real
            .file_name()
            .unwrap_or_default()
            .to_string_lossy()
            .into_owned();
        self.take(&real, &name).or_else(|e| {
            let mut ask = Ask::new(Glyph::App, &format!("“{}” did not open", fit(&name)));
            ask.text = format!("It could not be read, or moved: {e}.");
            self.offer(ask, "")
        })
    }

    fn take(&self, real: &Path, name: &str) -> Result<(), String> {
        let why = |e: io::Error| e.to_string();
        let file = OpenOptions::new()
            .read(true)
            .custom_flags(O_NONBLOCK)
            .open(real)
            .map_err(why)?;
        let mut head = [0; 20];
        let got = file.read_at(&mut head, 0).map_err(why)?;
        let head = &head[..got];
        let stem = name.rsplit_once('.').map_or(name, |(stem, _)| stem);
        if let Some(system) = made_for(name, head) {
            let mut ask = Ask::new(Glyph::App, &format!("“{}” is for {system}", fit(name)));
            ask.text = "It does not open here.".into();
            return self.offer(ask, &wanted(stem));
        }
        if !head.starts_with(b"\x7fELF") && !head.starts_with(b"#!") {
            let mut ask = Ask::new(Glyph::App, &format!("“{}” is not whole", fit(name)));
            ask.text =
                "The download stopped early, or the site sent something else. Download it again."
                    .into();
            return self.offer(ask, &wanted(stem));
        }

        let app = file_name::app(stem);
        let mut image = real.to_owned();
        if file.metadata().map_err(why)?.mode() & 0o111 == 0 {
            let listed = LISTED.iter().any(|folder| {
                fs::canonicalize(self.home.join(folder))
                    .is_ok_and(|folder| real.parent() == Some(folder.as_path()))
            });
            let Some(keep) = self.allowed(&app, name, listed)? else {
                return Ok(());
            };
            image = self.settle(&file, real, name, keep).map_err(why)?;
            // Of these alone it is known that they start nothing when asked
            // what is in them.
            if (keep || listed) && head.get(8..11) == Some(&b"AI\x02"[..]) {
                self.describe(&image);
            }
        }
        if self.start(&image).map_err(why)? {
            return Ok(());
        }
        let mut ask = Ask::new(Glyph::App, &format!("“{}” did not start", fit(&app)));
        ask.text = "It stopped at once with an error. It may need something that this computer does not have.".into();
        self.offer(ask, &wanted(stem))
    }

    /// Whether <app>, of the file <name>, may run, and whether it is to be
    /// kept; none for no. One question at a time: a file is soon opened twice
    /// by mistake.
    fn allowed(&self, app: &str, name: &str, listed: bool) -> Result<Option<bool>, String> {
        let why = |e: io::Error| e.to_string();
        let runtime = self.ctx.runtime_dir().map_err(why)?;
        let asking = File::create(runtime.join("open-download.lock")).map_err(why)?;
        if asking.try_lock().is_err() {
            return Ok(None);
        }
        let mut dialog = Dialog::open(&self.ctx, &question(app, name, listed)).map_err(why)?;
        let Some(answer) = dialog.answer_within(WAIT) else {
            return Ok(None);
        };
        dialog.done();
        Ok(Some(answer.get("keep").is_some_and(|keep| keep == "true")))
    }

    /// Lets <file>, which is at <from>, run, and gives back where it does: in
    /// ~/Applications when it is <kept>, or when its own drive does not know
    /// of files that may run.
    fn settle(&self, file: &File, from: &Path, name: &str, kept: bool) -> io::Result<PathBuf> {
        let may = allow(file);
        if may && !kept {
            return at(from, file);
        }
        let folder = self.home.join("Applications");
        fs::create_dir_all(&folder)?;
        let mut to = folder.join(name);
        if !name.to_lowercase().ends_with(".appimage") {
            to.as_mut_os_string().push(".AppImage");
        }
        // An older download of the same name.
        if to.symlink_metadata().is_ok() {
            self.ctx.run(&["gio", "trash", "--", &to.to_string_lossy()]);
            if to.symlink_metadata().is_ok() {
                return Err(io::Error::other(
                    "Applications has one of that name already",
                ));
            }
        }
        if may && fs::rename(from, &to).is_ok() {
            return at(&to, file);
        }
        // On another drive, where it stays.
        let part = folder.join(format!(".{}.part", std::process::id()));
        let copied = OpenOptions::new()
            .write(true)
            .create_new(true)
            .mode(0o755)
            .open(&part)
            .and_then(|mut copy| io::copy(&mut &*file, &mut copy))
            .and_then(|_| fs::rename(&part, &to));
        if copied.is_err() {
            let _ = fs::remove_file(&part);
        }
        copied.map(|()| to)
    }

    /// Puts <image> into the menu as it says itself: an entry of the user's,
    /// with its name and icon. Without one it is there by its file's name.
    fn describe(&self, image: &Path) -> Option<()> {
        let folder = self
            .ctx
            .runtime
            .join(format!("open-{}", std::process::id()));
        fs::create_dir_all(&folder).ok()?;
        let inside = Inside {
            ctx: &self.ctx,
            image,
            folder,
        };
        let (class, entry) = inside.entry()?;
        let id = id(image);
        let icon = inside
            .icon(entry.string("Desktop Entry", "Icon"))
            .and_then(|(file, ending)| {
                let icons = self.data.join("icons");
                fs::create_dir_all(&icons).ok()?;
                let icon = icons.join(format!("{id}.{ending}"));
                fs::copy(file, &icon).ok().map(|_| icon)
            });
        let text = entry_for(&entry, &class, image, icon.as_deref())?;
        let entries = self.data.join("applications");
        fs::create_dir_all(&entries).ok()?;
        write_atomically(&entries.join(format!("{id}.desktop")), &text).ok()
    }

    /// Starts <image>, by its entry where it has one; whether it runs, ended
    /// well, or has shown a window.
    fn start(&self, image: &Path) -> io::Result<bool> {
        let entry = format!("{}.desktop", id(image));
        let mut command = self.ctx.command("nova-launch");
        command.arg("--");
        match KeyFile::read(&self.data.join("applications").join(&entry)) {
            Some(known) if known.string("Desktop Entry", IMAGE).as_deref() == image.to_str() => {
                command.arg(entry)
            }
            _ => command.arg(image),
        };
        let hypr = self.ctx.hypr.as_deref();
        let mut events = hypr.and_then(|hypr| Events::connect(hypr).ok());
        let mut app = retry_busy(|| command.spawn())?;
        let end = Instant::now() + START;
        while Instant::now() < end {
            if let Some(status) = app.try_wait()? {
                let lines = events.as_mut().and_then(|events| events.lines().ok()?);
                let window = lines.is_some_and(|lines| {
                    let opened = |line: &String| split(line).0 == "openwindow";
                    lines.iter().any(opened)
                });
                return Ok(status.success() || window);
            }
            thread::sleep(Duration::from_millis(50));
        }
        Ok(true)
    }

    /// Says <ask>, and with a yes looks for <app> in the App Center.
    fn offer(&self, mut ask: Ask, app: &str) -> Result<(), String> {
        ask.text.push_str(&match app {
            "" => " The App Center has apps for this computer, and keeps them up to date.".into(),
            app => format!(
                " The App Center may have “{}” for this computer, and keeps it up to date.",
                fit(app)
            ),
        });
        ask.accept = "Look in the App Center".into();
        ask.cancel = "Close".into();
        let mut dialog = Dialog::open(&self.ctx, &ask).map_err(|e| e.to_string())?;
        if dialog.answer_within(WAIT).is_some() {
            dialog.done();
            match app {
                "" => self.ctx.run(&["nova-apps-store"]),
                app => self.ctx.run(&["nova-apps-store", "--search", app]),
            };
        }
        Ok(())
    }
}

/// A file's or an app's name, cut to fit the card's title.
fn fit(name: &str) -> String {
    shown(name, 30, 12)
}

/// The card that asks whether <app>, in the file <name>, may run; <listed>
/// where the menu has it anyway, for where it is.
fn question(app: &str, name: &str, listed: bool) -> Ask {
    let mut ask = Ask::new(Glyph::App, &format!("Open “{}”?", fit(app)));
    ask.text = format!(
        "“{}” comes from the web and runs with all your rights: it can read and change all your files. Open it only if you trust the site it is from.",
        shown(name, 40, 15)
    );
    ask.accept = "Open".into();
    ask.grants = true;
    if !listed {
        ask.toggles = vec![Toggle {
            id: "keep".into(),
            label: "Move it to Applications and into the menu".into(),
            value: true,
        }];
    }
    ask
}

/// Whom an app is made for that does not run here, by its file's ending, or
/// by its first bytes, <head>.
fn made_for(name: &str, head: &[u8]) -> Option<&'static str> {
    let ending = name
        .rsplit_once('.')
        .map(|(_, ending)| ending.to_lowercase());
    Some(match ending.as_deref() {
        Some("deb" | "udeb") => "Debian and Ubuntu",
        Some("rpm") => "Fedora and openSUSE",
        Some("exe" | "msi") => "Windows",
        Some("dmg") => "the Mac",
        Some("apk") => "Android",
        _ if head.starts_with(b"MZ") => "Windows",
        // An ELF file's e_machine: 32-bit ARM and 64-bit.
        _ if head.starts_with(b"\x7fELF") && matches!(head.get(18), Some(40 | 183)) => {
            "computers with an ARM processor"
        }
        _ => return None,
    })
}

/// What to look for in the App Center: "google-chrome-stable_current_amd64"
/// is "google chrome", "SpotifySetup" "Spotify", and "Setup" nothing.
fn wanted(stem: &str) -> String {
    const SAYS_NOTHING: [&str; 9] = [
        "setup",
        "installer",
        "install",
        "windows",
        "win32",
        "win64",
        "desktop",
        "portable",
        "app",
    ];
    let words = stem
        .split(|c: char| c.is_whitespace() || "-_.()".contains(c))
        .filter(|word| !word.is_empty())
        .enumerate()
        .take_while(|(at, word)| *at == 0 || !file_name::extra(word));
    let mut found = Vec::new();
    for (_, word) in words {
        let low = word.to_lowercase();
        if SAYS_NOTHING.contains(&low.as_str()) {
            continue;
        }
        let short = ["setup", "installer"]
            .iter()
            .find_map(|end| low.strip_suffix(end))
            .filter(|rest| rest.len() > 2)
            .and_then(|rest| word.get(..rest.len()));
        found.push(short.unwrap_or(word));
    }
    found.join(" ")
}

/// Lets <file> run; false where its drive does not know of that.
fn allow(file: &File) -> bool {
    let may = |f: &File| f.metadata().map(|meta| meta.mode());
    may(file).is_ok_and(|mode| {
        let set = file.set_permissions(Permissions::from_mode(mode | 0o100));
        set.is_ok() && may(file).is_ok_and(|mode| mode & 0o100 != 0)
    })
}

/// <path>, if what is there is still <file>, which was asked about.
fn at(path: &Path, file: &File) -> io::Result<PathBuf> {
    let (there, asked) = (fs::metadata(path)?, file.metadata()?);
    if (there.dev(), there.ino()) != (asked.dev(), asked.ino()) {
        return Err(ErrorKind::NotFound.into());
    }
    Ok(path.to_owned())
}

/// The ID of <image>'s entry in the menu, in the letters nova-launch takes.
fn id(image: &Path) -> String {
    let stem = image.file_stem().unwrap_or_default().to_string_lossy();
    let plain = |c: char| c.is_ascii_alphanumeric() || "_.+-".contains(c);
    let stem: String = stem
        .chars()
        .map(|c| if plain(c) { c } else { '-' })
        .collect();
    format!("appimage-{stem}")
}

/// The entry's key that says which file it is for: removed from the menu, the
/// file goes too (nova-remove-launcher-entry).
const IMAGE: &str = "X-Nova-AppImage";

/// The user's entry for <image>, out of <theirs>, the one it has in it, whose
/// file has the name <class>; none for one without a name.
fn entry_for(theirs: &KeyFile, class: &str, image: &Path, icon: Option<&Path>) -> Option<String> {
    let image = image.to_str()?;
    let get = |key: &str| {
        let value = theirs.string("Desktop Entry", key)?;
        (!value.is_empty()).then_some(value)
    };
    let mut lines = vec!["[Desktop Entry]".to_owned(), "Type=Application".to_owned()];
    let mut line = |key: &str, value: &str| lines.push(format!("{key}={}", escaped(value)));
    line("Name", &get("Name")?);
    for key in [
        "GenericName",
        "Comment",
        "Keywords",
        "Categories",
        "MimeType",
        "Terminal",
    ] {
        if let Some(value) = get(key) {
            line(key, &value);
        }
    }
    line(
        "StartupWMClass",
        &get("StartupWMClass").unwrap_or(class.into()),
    );
    // What starts the app in there is no command here, its options are.
    let exec = get("Exec").unwrap_or_default();
    let options = exec
        .split_whitespace()
        .skip(1)
        .filter(|word| word.starts_with(['-', '%']))
        .map(|word| format!(" {word}"));
    let mut quoted = String::new();
    for c in image.chars() {
        match c {
            '"' | '`' | '$' | '\\' => quoted.extend(['\\', c]),
            '%' => quoted.push_str("%%"),
            c => quoted.push(c),
        }
    }
    line(
        "Exec",
        &format!("\"{quoted}\"{}", options.collect::<String>()),
    );
    line("TryExec", image);
    line(IMAGE, image);
    if let Some(icon) = icon.and_then(Path::to_str) {
        line("Icon", icon);
    }
    Some(lines.join("\n") + "\n")
}

/// A value as a key file has it.
fn escaped(value: &str) -> String {
    value
        .replace('\\', "\\\\")
        .replace('\n', "\\n")
        .replace('\t', "\\t")
        .replace('\r', "\\r")
}

/// What an AppImage has in it, a file at a time, which it hands out itself
/// into squashfs-root in <folder>.
struct Inside<'a> {
    ctx: &'a Context,
    image: &'a Path,
    folder: PathBuf,
}

impl Inside<'_> {
    fn hand_out(&self, what: &str) {
        let (folder, image) = (self.folder.to_string_lossy(), self.image.to_string_lossy());
        let script = r#"cd "$1" && exec "$2" --appimage-extract "$3" 2>/dev/null"#;
        let argv: [&str; 7] = ["/bin/sh", "-c", script, "sh", &folder, &image, what];
        self.ctx.run_for(&argv, None, PATIENCE);
    }

    /// The file <what>. Many are links to another one in there.
    fn file(&self, what: &str) -> Option<PathBuf> {
        let root = self.folder.join("squashfs-root");
        let mut what = PathBuf::from(what);
        for _ in 0..5 {
            self.hand_out(what.to_str()?);
            let there = root.join(&what);
            let Ok(link) = fs::read_link(&there) else {
                return there.is_file().then_some(there);
            };
            let mut next = PathBuf::new();
            for step in what.parent()?.join(link).components() {
                match step {
                    Component::Normal(name) => next.push(name),
                    Component::ParentDir if next.pop() => {}
                    Component::CurDir => {}
                    _ => return None,
                }
            }
            what = next;
        }
        None
    }

    /// Its desktop entry, and the name of that file.
    fn entry(&self) -> Option<(String, KeyFile)> {
        self.hand_out("*.desktop");
        let name = fs::read_dir(self.folder.join("squashfs-root"))
            .ok()?
            .flatten()
            .filter_map(|entry| entry.file_name().into_string().ok())
            .find(|name| name.ends_with(".desktop"))?;
        let entry = KeyFile::read(&self.file(&name)?)?;
        Some((name.trim_end_matches(".desktop").to_owned(), entry))
    }

    /// Its icon, of the <name> its entry gives, and the ending for it.
    fn icon(&self, name: Option<String>) -> Option<(PathBuf, &'static str)> {
        let mut names = vec![".DirIcon".to_owned()];
        if let Some(name) = name.filter(|name| !name.is_empty() && !name.contains('/')) {
            let name = name.trim_end_matches(".svg").trim_end_matches(".png");
            names.splice(0..0, [format!("{name}.svg"), format!("{name}.png")]);
        }
        names.iter().find_map(|name| {
            let file = self.file(name)?;
            let mut head = [0; kind::HEAD];
            let got = File::open(&file).ok()?.read_at(&mut head, 0).ok()?;
            let ending = kind::kind(&head[..got])?;
            Some((file, ending))
        })
    }
}

impl Drop for Inside<'_> {
    fn drop(&mut self) {
        let _ = fs::remove_dir_all(&self.folder);
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::prompt::fake::Card;
    use crate::testing::{calls, context, stub};
    use nova_sd::testing::{runnable, scratch, Scratch};
    use std::io::Write;
    use std::os::unix::fs::symlink;
    use std::os::unix::net::UnixListener;

    /// A home with Downloads in it, and stand-ins for what is started.
    struct Desk {
        place: Place,
        dir: Scratch,
    }

    impl Desk {
        fn new() -> Desk {
            let dir = scratch("download");
            let ctx = context(&dir);
            stub(&dir, "nova-launch", "");
            stub(&dir, "nova-apps-store", "");
            stub(&dir, "gio", r#"rm "$3""#);
            let home = dir.join("home");
            fs::create_dir_all(home.join("Downloads")).unwrap();
            let data = home.join(".local/share");
            let place = Place { ctx, home, data };
            Desk { place, dir }
        }

        fn file(&self, name: &str, bytes: &[u8]) -> PathBuf {
            let path = self.place.home.join(name);
            fs::create_dir_all(path.parent().unwrap()).unwrap();
            fs::write(&path, bytes).unwrap();
            path
        }

        fn card(&self, answers: &[Option<&str>]) -> Card {
            Card::listen(&self.place.ctx.runtime, answers)
        }

        fn ran(&self) -> Vec<String> {
            calls(&self.dir)
        }
    }

    fn runs(path: &Path) -> bool {
        fs::metadata(path).unwrap().mode() & 0o111 != 0
    }

    const KEEP: Option<&str> = Some(r#"{"keep":"true"}"#);
    const ONCE: Option<&str> = Some(r#"{"keep":"false"}"#);

    #[test]
    fn an_app_image_runs_after_a_yes_and_is_asked_about_once() {
        let desk = Desk::new();
        let image = desk.file("Downloads/sketch-book-2.1-x86_64.AppImage", b"#!/bin/sh\n");
        let card = desk.card(&[Some("cancel"), ONCE]);
        desk.place.open(&image).unwrap();
        assert!(!runs(&image) && desk.ran().is_empty());
        desk.place.open(&image).unwrap();
        desk.place.open(&image).unwrap();
        let started = format!("nova-launch -- {}", image.display());
        assert!(runs(&image));
        assert_eq!(desk.ran(), [started.clone(), started]);
        let asked = card.lines_when_done().into_iter();
        let asked: Vec<String> = asked.map(|(_, line)| line).collect();
        assert_eq!(asked.len(), 3, "{asked:?}"); // two questions, one done
        for said in [
            "Open “Sketch book”?",
            "“sketch-book-2.1-x86_64.AppImage” comes from the web and runs with all your rights",
            r#""grants":true"#,
            r#""toggles":[{"id":"keep""#,
        ] {
            assert!(asked[0].contains(said), "{said}: {}", asked[0]);
        }
    }

    #[test]
    fn one_that_is_kept_moves_to_applications() {
        let desk = Desk::new();
        let image = desk.file("Downloads/Sketchbook.AppImage", b"#!/bin/sh\n# new");
        let there = desk.file("Applications/Sketchbook.AppImage", b"#!/bin/sh\n# old");
        let card = desk.card(&[KEEP, ONCE]);
        desk.place.open(&image).unwrap();
        assert!(!image.exists() && runs(&there));
        assert!(fs::read(&there).unwrap().ends_with(b"new"));
        let path = there.to_str().unwrap();
        assert_eq!(
            desk.ran(),
            [
                format!("gio trash -- {path}"),
                format!("nova-launch -- {path}")
            ]
        );
        // One that is there already has nowhere to move to.
        let other = desk.file("AppImages/Other.AppImage", b"#!/bin/sh\n");
        desk.place.open(&other).unwrap();
        assert!(runs(&other));
        let (_, line) = &card.lines()[2];
        assert!(line.contains(r#""toggles":[]"#), "{line}");
    }

    /// What is in an AppImage, as most have it: links to where it is.
    #[test]
    fn a_kept_one_is_in_the_menu_with_its_own_name_and_icon() {
        let desk = Desk::new();
        let parts = "home/parts/usr/share";
        let theirs = "[Desktop Entry]\nType=Application\nName=Sketch Book\nName[de]=Skizzen\n\
            Exec=env A=b AppRun --no-sandbox %U\nIcon=sketch\nCategories=Graphics;\n\
            X-AppImage-Version=2\nActions=new;\n\n[Desktop Action new]\nName=New\nExec=AppRun --new\n";
        for (name, bytes) in [
            ("applications/org.example.Sketch.desktop", theirs.as_bytes()),
            ("icons/hicolor/scalable/apps/sketch.svg", b"<svg/>"),
        ] {
            let path = desk.dir.join(parts).join(name);
            fs::create_dir_all(path.parent().unwrap()).unwrap();
            fs::write(path, bytes).unwrap();
        }
        let top = desk.dir.join("home/parts");
        symlink(
            "usr/share/applications/org.example.Sketch.desktop",
            top.join("org.example.Sketch.desktop"),
        )
        .unwrap();
        symlink(
            "usr/share/icons/hicolor/scalable/apps/sketch.svg",
            top.join("sketch.svg"),
        )
        .unwrap();
        // It hands out the one file it is asked for, a link as a link.
        let hands_out = format!(
            "#!/bin/bash\n[[ $1 == --appimage-extract ]] || exit 1\nfrom={}\nmkdir -p squashfs-root\n\
            cd \"$from\" && cp -P --parents -- $2 \"$OLDPWD/squashfs-root/\"\n",
            top.display()
        );
        let image = desk.file("Applications/Sketch & Book 2.AppImage", b"");
        runnable(&image, &hands_out);
        desk.place.describe(&image).expect("it says what it is");

        let data = &desk.place.data;
        let entry = data.join("applications/appimage-Sketch---Book-2.desktop");
        let icon = data.join("icons/appimage-Sketch---Book-2.svg");
        let path = image.display();
        assert_eq!(
            fs::read_to_string(&entry).unwrap(),
            format!(
                "[Desktop Entry]\nType=Application\nName=Sketch Book\nCategories=Graphics;\n\
                StartupWMClass=org.example.Sketch\nExec=\"{path}\" --no-sandbox %U\nTryExec={path}\n\
                X-Nova-AppImage={path}\nIcon={}\n",
                icon.display()
            )
        );
        assert_eq!(fs::read(&icon).unwrap(), b"<svg/>");
        let left = fs::read_dir(&desk.place.ctx.runtime).unwrap().count();
        assert_eq!(left, 0);
        // From then on it opens as the menu opens it.
        desk.place.open(&image).unwrap();
        assert_eq!(
            desk.ran(),
            ["nova-launch -- appimage-Sketch---Book-2.desktop"]
        );
    }

    #[test]
    fn a_path_is_quoted_as_an_exec_line_wants_it() {
        let theirs = KeyFile::parse(b"[Desktop Entry]\nName=A\nExec=a").unwrap();
        let entry = entry_for(&theirs, "a", Path::new("/a \"$b\\ 5%/c"), None).unwrap();
        assert!(
            entry.contains("\nExec=\"/a \\\\\"\\\\$b\\\\\\\\ 5%%/c\"\n"),
            "{entry}"
        );
        assert!(entry.contains("\nTryExec=/a \"$b\\\\ 5%/c\n"), "{entry}");
        let nameless = KeyFile::parse(b"[Desktop Entry]\nExec=a").unwrap();
        assert_eq!(entry_for(&nameless, "a", Path::new("/a"), None), None);
    }

    #[test]
    fn an_app_for_another_system_is_looked_for_in_the_app_center() {
        let desk = Desk::new();
        let arm = [
            &b"\x7fELF\x02\x01\x01\0AI\x02"[..],
            &[0; 5],
            &[2, 0, 183, 0],
        ]
        .concat();
        let arms = "computers with an ARM processor";
        let files: [(&str, &[u8], &str, &str); 6] = [
            ("painter_2.1_amd64.deb", b"", "Debian and Ubuntu", "painter"),
            ("Painter.rpm", b"", "Fedora and openSUSE", "Painter"),
            ("PainterSetup.exe", b"MZ", "Windows", "Painter"),
            ("painter", b"MZ", "Windows", "painter"),
            ("Painter.dmg", b"", "the Mac", "Painter"),
            ("Painter-arm64.AppImage", &arm, arms, "Painter"),
        ];
        for (name, bytes, system, app) in files {
            let desk = Desk::new();
            let file = desk.file(&format!("Downloads/{name}"), bytes);
            let card = desk.card(&[Some("{}")]);
            desk.place.open(&file).unwrap();
            assert_eq!(desk.ran(), [format!("nova-apps-store --search {app}")]);
            assert!(!runs(&file));
            let (_, line) = &card.lines()[0];
            assert!(
                line.contains(&format!("“{name}” is for {system}")),
                "{line}"
            );
            assert!(line.contains(&format!("may have “{app}”")), "{line}");
        }
        // One whose name says nothing, and a no.
        let setup = desk.file("Downloads/Setup.exe", b"MZ");
        desk.card(&[Some("{}"), Some("cancel")]);
        desk.place.open(&setup).unwrap();
        desk.place.open(&setup).unwrap();
        assert_eq!(desk.ran(), ["nova-apps-store"]);
    }

    #[test]
    fn what_does_not_run_says_so() {
        let desk = Desk::new();
        let card = desk.card(&[Some("cancel"), ONCE, Some("{}"), Some("cancel")]);
        let page = desk.file("Downloads/Sketchbook.AppImage", b"<!doctype html>");
        desk.place.open(&page).unwrap();
        stub(&desk.dir, "nova-launch", "exit 127");
        let broken = desk.file("Downloads/Broken.AppImage", b"#!/bin/sh\n");
        desk.place.open(&broken).unwrap();
        desk.place.open(&desk.place.home.join("gone")).unwrap_err();
        let titles: Vec<String> = card.lines().into_iter().map(|(_, line)| line).collect();
        for title in [
            "“Sketchbook.AppImage” is not whole",
            "“Broken” did not start",
        ] {
            assert!(titles.iter().any(|line| line.contains(title)), "{titles:?}");
        }
        assert_eq!(
            desk.ran()[1..],
            ["nova-apps-store --search Broken".to_owned()]
        );
    }

    #[test]
    fn one_that_showed_a_window_did_start() {
        let mut desk = Desk::new();
        let (hypr, told) = (desk.dir.join("hypr"), desk.dir.join("told"));
        fs::create_dir_all(&hypr).unwrap();
        let listener = UnixListener::bind(hypr.join(".socket2.sock")).unwrap();
        desk.place.ctx.hypr = Some(hypr);
        // Closed at once, it ends with an error.
        let closed = format!(
            "until [[ -e '{}' ]]; do sleep 0.01; done; exit 1",
            told.display()
        );
        stub(&desk.dir, "nova-launch", &closed);
        let hyprland = thread::spawn(move || {
            let (mut events, _) = listener.accept().unwrap();
            events.write_all(b"openwindow>>abc,1,foot,\n").unwrap();
            File::create(told).unwrap();
            events
        });
        let card = desk.card(&[Some("cancel")]);
        let image = desk.file("Downloads/Sketchbook.AppImage", b"");
        runnable(&image, "#!/bin/sh\n");
        desk.place.open(&image).unwrap();
        hyprland.join().unwrap();
        assert!(card.lines().is_empty(), "{:?}", card.lines());
    }

    #[test]
    fn a_files_name_says_what_to_look_for() {
        for (stem, app) in [
            ("google-chrome-stable_current_amd64", "google chrome"),
            ("sketchbook_2.1_amd64", "sketchbook"),
            ("SpotifySetup", "Spotify"),
            ("Firefox Setup 128.0", "Firefox"),
            ("npp.8.6.Installer.x64", "npp"),
            ("OBS-Studio-30.1-Windows-Installer", "OBS Studio"),
            ("slack-desktop-4.36.140-amd64", "slack"),
            ("4kvideodownloader_4.21", "4kvideodownloader"),
            ("Setup", ""),
            ("installer (1)", ""),
        ] {
            assert_eq!(wanted(stem), app, "{stem}");
        }
    }
}
