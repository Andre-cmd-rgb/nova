//! Drives the nova-theme binary against a scratch home, with the repository's
//! palettes and templates as Nova's data and stubs for the commands it calls.

use std::fs;
use std::os::unix::ffi::OsStrExt;
use std::os::unix::fs::symlink;
use std::path::{Path, PathBuf};
use std::process::{Command, Output, Stdio};
use std::sync::atomic::{AtomicUsize, Ordering};
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};

use nova_sd::testing::runnable;

const REPO: &str = concat!(env!("CARGO_MANIFEST_DIR"), "/../..");

/// What stands in for each command nova-theme calls. Each notes its words in
/// $ROOT/<name>.log first.
const STUBS: [(&str, &str); 8] = [
    ("nova-theme-apply", ""),
    ("nova-hook", ""),
    ("systemd-run", ""),
    ("vips", "exec /usr/bin/vips \"$@\""),
    ("nova-nightlight-place", "cat \"$ROOT/place\""),
    ("nova-sandboxed", "shift 2; exec \"$@\""),
    // The image picker picks what $ROOT/pick says, nothing without one.
    (
        "nova-shell",
        "[ \"$1\" = image-picker ] || exit 0\ncp \"$3\" \"$ROOT/rows\"\necho ok\n\
         { cat \"$ROOT/pick\" >\"$5\"; : >\"$6\"; } >/dev/null 2>&1 &",
    ),
    // Writes to the --path it is given, without the options in brackets. The
    // tests' photos are PPMs behind a PNG's signature (`ppm`), handed on
    // without it; an SVG is a flat grey; a JPEG of theirs holds no picture;
    // anything else goes as it is.
    (
        "vipsthumbnail",
        "image=$1\nwhile [ $# -gt 1 ]; do shift; done\nout=${1%%\\[*}\n\
         case $(head -c 8 \"$image\" | od -An -tx1 | tr -d ' \\n') in\n\
         89504e470d0a1a0a) tail -c +9 \"$image\" >\"$out\" ;;\n\
         ffd8ff*) exit 1 ;;\n\
         *) if grep -q '<svg' \"$image\"; then\n\
         { printf 'P6\\n64 36\\n255\\n'; head -c 6912 /dev/zero | tr '\\0' '\\120'; } >\"$out\"\n\
         else cp \"$image\" \"$out\"; fi ;;\nesac",
    ),
];

struct Sandbox {
    root: PathBuf,
}

impl Sandbox {
    fn new() -> Sandbox {
        static COUNTER: AtomicUsize = AtomicUsize::new(0);
        let root = std::env::temp_dir().join(format!(
            "nova-theme-test.{}.{}",
            std::process::id(),
            COUNTER.fetch_add(1, Ordering::Relaxed)
        ));
        let _ = fs::remove_dir_all(&root);
        for (from, to) in [
            ("theme/palettes", "themes"),
            ("theme/templates", "templates"),
            ("theme/wordmark", "wordmark"),
        ] {
            copy_dir(&Path::new(REPO).join(from), &root.join("share").join(to));
        }
        for folder in ["bin", "run", "home/Pictures/Wallpapers", "share/wallpapers"] {
            fs::create_dir_all(root.join(folder)).unwrap();
        }
        let s = Sandbox { root };
        for (name, body) in STUBS {
            s.stub(name, body);
        }
        s
    }

    fn stub(&self, name: &str, body: &str) {
        let script = format!("#!/bin/sh\necho \"$*\" >>\"$ROOT/{name}.log\"\n{body}\n");
        runnable(&self.root.join("bin").join(name), &script);
    }

    fn command(&self, args: &[&str]) -> Command {
        let mut command = Command::new(env!("CARGO_BIN_EXE_nova-theme"));
        let bin = self.root.join("bin");
        command
            .args(args)
            .env_clear()
            .env("ROOT", &self.root)
            .env("PATH", format!("{}:/usr/bin:/bin", bin.display()))
            .env("HOME", self.root.join("home"))
            .env("NOVA_PATH", self.root.join("share"))
            .env("NOVA_SANDBOXED", bin.join("nova-sandboxed"))
            .env("XDG_RUNTIME_DIR", self.root.join("run"))
            .stdin(Stdio::null());
        command
    }

    fn run(&self, args: &[&str]) -> Output {
        self.command(args).output().unwrap()
    }

    fn ok(&self, args: &[&str]) -> String {
        let out = self.run(args);
        assert!(out.status.success(), "nova-theme {args:?}: {}", said(&out));
        String::from_utf8(out.stdout).unwrap()
    }

    /// That nova-theme <args> ends with <code>, having said <why>.
    fn refuses(&self, args: &[&str], code: i32, why: &str) {
        let out = self.run(args);
        let said = said(&out);
        assert_eq!(out.status.code(), Some(code), "{args:?}: {said}");
        assert!(said.contains(why), "{args:?}: {said}");
    }

    fn state(&self) -> PathBuf {
        self.root.join("home/.local/state/nova")
    }

    /// A file of the applied theme, as every app reaches it.
    fn theme(&self, file: &str) -> PathBuf {
        self.state().join("current/theme").join(file)
    }

    fn background(&self) -> PathBuf {
        fs::read_link(self.state().join("current/background")).unwrap()
    }

    fn set_background(&self, image: &Path) {
        self.ok(&["bg", "set", text(image)]);
        assert_eq!(self.background(), image);
    }

    /// Every file holds a picture from now on, whatever is in it.
    fn all_pictures(&self) {
        self.stub(
            "vipsthumbnail",
            "while [ $# -gt 1 ]; do shift; done\nprintf 'P6\\n1 1\\n255\\nabc' >\"${1%%\\[*}\"",
        );
    }

    fn log(&self, stub: &str) -> String {
        fs::read_to_string(self.root.join(format!("{stub}.log"))).unwrap_or_default()
    }

    /// How often the shell was told of a theme.
    fn switches(&self) -> usize {
        self.log("nova-shell").matches("themeTransition").count()
    }

    /// <path> in the sandbox with <contents>, its folders made.
    fn file(&self, path: &str, contents: impl AsRef<[u8]>) -> PathBuf {
        let path = self.root.join(path);
        fs::create_dir_all(path.parent().unwrap()).unwrap();
        fs::write(&path, contents).unwrap();
        path
    }

    /// A picture in the user's Wallpapers folder.
    fn photo(&self, name: &str, contents: impl AsRef<[u8]>) -> PathBuf {
        self.file(&format!("home/Pictures/Wallpapers/{name}"), contents)
    }

    /// One of Nova's wallpapers.
    fn nova_wallpaper(&self, name: &str) -> PathBuf {
        let contents = ppm(DEEP_BLUE, DEEP_BLUE);
        self.file(&format!("share/wallpapers/{name}.jpg"), contents)
    }

    fn color(&self, key: &str) -> String {
        self.ok(&["color", key]).trim().to_owned()
    }

    /// The fields of `bg list --thumbnails`' row for <image>.
    fn row_of(&self, image: &Path) -> Vec<String> {
        let rows = self.ok(&["bg", "list", "--thumbnails"]);
        rows.lines()
            .map(|row| row.split('\t').map(str::to_owned).collect::<Vec<_>>())
            .find(|row| Path::new(&row[0]) == image)
            .unwrap_or_else(|| panic!("no row for {} in {rows}", image.display()))
    }
}

impl Drop for Sandbox {
    fn drop(&mut self) {
        let _ = fs::remove_dir_all(&self.root);
    }
}

fn copy_dir(from: &Path, to: &Path) {
    fs::create_dir_all(to).unwrap();
    for entry in fs::read_dir(from).unwrap() {
        let path = entry.unwrap().path();
        let target = to.join(path.file_name().unwrap());
        if path.is_dir() {
            copy_dir(&path, &target)
        } else {
            // lint-patterns: runnable palettes, templates and a wordmark, none of them run
            fs::copy(&path, &target).map(drop).unwrap()
        }
    }
}

fn text(path: &Path) -> &str {
    path.to_str().unwrap()
}

fn said(out: &Output) -> String {
    String::from_utf8_lossy(&out.stderr).into_owned()
}

/// A photo of 64 by 36 pixels, the top five rows of one color and the rest of
/// another.
fn ppm(top: [u8; 3], rest: [u8; 3]) -> Vec<u8> {
    let mut bytes = b"\x89PNG\r\n\x1a\nP6\n64 36\n255\n".to_vec();
    for row in 0..36 {
        for _ in 0..64 {
            bytes.extend(if row < 5 { top } else { rest });
        }
    }
    bytes
}

/// A file that begins as a JPEG does, and holds no picture.
fn jpeg(words: &str) -> Vec<u8> {
    [b"\xff\xd8\xff\xe0\0\x10JFIF\0", words.as_bytes()].concat()
}

const DUSK_PINK: [u8; 3] = [0xd0, 0x80, 0xb0];
const DEEP_BLUE: [u8; 3] = [0x20, 0x30, 0x60];
const PAPER: [u8; 3] = [0xf2, 0xee, 0xe2];
/// The adaptive theme's background with no photo to take one from.
const ADAPTIVE_OWN: &str = "#151926";

// ---- switching ----------------------------------------------------------------

#[test]
fn a_theme_comes_in_whole_and_the_shell_and_the_apps_are_told() {
    let s = Sandbox::new();
    s.ok(&["set", "Tokyo Night"]);
    assert_eq!(s.ok(&["current"]), "tokyo-night\n");
    for file in [
        "colors.toml",
        "hyprland.lua",
        "gtk4.css",
        "foot.ini",
        "shell.toml",
        "backgrounds/nova.svg",
    ] {
        assert!(s.theme(file).is_file(), "missing {file}");
    }
    assert!(s.state().join("current/theme").is_symlink());
    assert_eq!(s.background(), s.theme("backgrounds/nova.svg"));
    assert!(s
        .log("nova-shell")
        .starts_with("-q background themeTransition "));
    // The apps are told once, however much is switched.
    let told = s.log("nova-theme-apply");
    assert_eq!(told.lines().filter(|l| l.is_empty()).count(), 1, "{told}");
    assert_eq!(s.log("nova-hook"), "theme-set tokyo-night\n");

    s.ok(&["set", "white"]);
    assert_eq!(s.color("background"), "#ffffff");
    // The shell fades from the background it showed, which is still there,
    // in the colors of the theme before.
    let log = s.log("nova-shell");
    let told: Vec<&str> = log.lines().last().unwrap().split(' ').collect();
    let (from, to) = (told[3], told[4]);
    assert!(fs::read_to_string(from).unwrap().contains("#1a1b26"));
    assert!(fs::read_to_string(to).unwrap().contains("#ffffff"));
    // Of more themes before, nothing is kept.
    s.ok(&["set", "nord"]);
    assert_eq!(fs::read_dir(s.state().join("rendered")).unwrap().count(), 2);
}

// The menu as much as a panel, a notification or a question.
#[test]
fn all_that_floats_has_the_frame_of_the_focused_window() {
    let s = Sandbox::new();
    s.ok(&["set", "nord"]);
    let shell = fs::read_to_string(s.theme("shell.toml")).unwrap();
    for section in ["popups", "menu", "tooltip", "notifications", "polkit"] {
        let frame = format!("[{section}]\nborder = \"borders.focused\"\n");
        assert!(shell.contains(&frame), "{section} has its own");
    }
}

// With a photo, whose pixels were read as it was first shown, in any theme.
#[test]
fn a_switch_is_done_before_it_can_be_seen_to_take_time() {
    let s = Sandbox::new();
    s.ok(&["set", "nord"]);
    s.set_background(&s.photo("dusk.png", ppm(DUSK_PINK, DEEP_BLUE)));
    let took = ["white", "adaptive", "gruvbox", "adaptive", "nord"].map(|theme| {
        let started = Instant::now();
        s.ok(&["set", theme]);
        started.elapsed()
    });
    assert!(took.iter().min() < Some(&Duration::from_millis(300)));
}

#[test]
fn a_theme_that_cannot_be_set_leaves_the_one_in_use() {
    let s = Sandbox::new();
    s.ok(&["set", "nord"]);
    s.refuses(&["set", "../x"], 2, "invalid theme name");
    s.refuses(&["set", "nope"], 1, "nova theme list");
    s.refuses(&["frobnicate"], 2, "Usage: ");
    s.file("home/.config/nova/themes/half/colors.toml", b"\xff\xfe");
    s.refuses(&["set", "half"], 1, "half/colors.toml");
    assert_eq!(s.ok(&["current"]), "nord\n");
    assert_eq!(s.switches(), 1);
    assert_eq!(fs::read_dir(s.state().join("rendered")).unwrap().count(), 1);
}

#[test]
fn a_login_sets_the_first_theme_then_only_what_has_changed() {
    let s = Sandbox::new();
    s.ok(&["refresh"]);
    assert_eq!(s.ok(&["current"]), "catppuccin\n");
    assert_eq!(s.switches(), 1);

    // Nothing new: the theme stays as it is.
    s.ok(&["refresh"]);
    assert_eq!(s.switches(), 1);

    // An update brings a new template, the user a theme file of their own.
    let foot = s.root.join("share/templates/foot.ini.tpl");
    let new = fs::read_to_string(&foot).unwrap() + "# new in this update\n";
    fs::write(&foot, new).unwrap();
    s.ok(&["refresh"]);
    assert_eq!(s.switches(), 2);
    let rendered = fs::read_to_string(s.theme("foot.ini")).unwrap();
    assert!(rendered.contains("# new in this update"));
    // The apps were told of the two, and not at the login between, whose bar
    // their scripts would slow: data/hypr/autostart.lua tells them later.
    let told = s.log("nova-theme-apply");
    assert_eq!(told.lines().filter(|l| l.is_empty()).count(), 2, "{told}");
    s.file("home/.config/nova/themes/catppuccin/btop.theme", "mine\n");
    s.ok(&["refresh"]);
    assert_eq!(s.switches(), 3);
    assert_eq!(fs::read_to_string(s.theme("btop.theme")).unwrap(), "mine\n");
    s.ok(&["refresh"]);
    assert_eq!(s.switches(), 3);

    // A theme of the user's taken away stays as it was last drawn.
    let mine = s.file(
        "home/.config/nova/themes/mine/colors.toml",
        "background = \"#101010\"\n",
    );
    s.ok(&["set", "mine"]);
    fs::remove_dir_all(mine.parent().unwrap()).unwrap();
    s.ok(&["refresh"]);
    assert_eq!(s.color("background"), "#101010");
}

/// What nova-session-start has made while the login screen still shows, and
/// what is left to the session.
#[test]
fn a_login_makes_the_themes_files_before_there_is_a_desktop_to_tell() {
    let s = Sandbox::new();
    let wallpaper = s.nova_wallpaper("catppuccin");
    s.ok(&["refresh", "--files"]);
    assert_eq!(s.color("background"), "#1e1e2e");
    assert_eq!(s.background(), wallpaper);
    assert_eq!(s.switches(), 0);
    assert_eq!(s.log("nova-theme-apply") + &s.log("nova-hook"), "");
    // The session has nothing to make, and a hook hears of it once.
    s.ok(&["refresh"]);
    s.ok(&["refresh"]);
    assert_eq!(s.switches(), 0);
    assert_eq!(s.log("nova-hook"), "theme-set catppuccin\n");

    // An update, and nothing new at the login after it; old renders go.
    for update in 0..3 {
        s.file(
            "share/templates/new.tpl",
            format!("{update} {{{{ accent }}}}\n"),
        );
        s.ok(&["refresh", "--files"]);
        s.ok(&["refresh", "--files"]);
        let made = fs::read_to_string(s.theme("new")).unwrap();
        assert!(made.starts_with(&format!("{update} #")), "{made}");
        let renders = fs::read_dir(s.state().join("rendered")).unwrap();
        assert_eq!(renders.count(), 2);
    }
    assert_eq!(s.switches(), 0);
}

#[test]
fn a_power_cut_just_after_a_switch_does_not_lose_the_theme() {
    let s = Sandbox::new();
    s.ok(&["set", "nord"]);
    // The files were never written out: their names are there, empty.
    for entry in fs::read_dir(s.state().join("current/theme")).unwrap() {
        let path = entry.unwrap().path();
        if path.is_file() {
            fs::write(path, "").unwrap();
        }
    }
    s.ok(&["refresh"]);
    assert_eq!(s.ok(&["current"]), "nord\n");
    assert_eq!(s.color("background"), "#2e3440");
}

#[test]
fn a_switch_cut_short_before_its_background_is_finished_at_the_next_login() {
    let s = Sandbox::new();
    let (white, nord) = (s.nova_wallpaper("white"), s.nova_wallpaper("nord"));
    s.ok(&["set", "white"]);
    let link = s.state().join("current/background");
    fs::remove_file(&link).unwrap();
    symlink(&nord, &link).unwrap();
    s.ok(&["refresh"]);
    assert_eq!(s.background(), white);
}

#[test]
fn a_background_that_cannot_be_put_in_place_leaves_the_theme_too() {
    let s = Sandbox::new();
    s.ok(&["set", "nord"]);
    // In the way of the new link, as a full disk is.
    let way = s.file("home/.local/state/nova/current/background.new/x", "");
    s.refuses(&["set", "white"], 1, "background.new");
    assert_eq!(s.ok(&["current"]), "nord\n");
    assert_eq!(s.switches(), 1);
    fs::remove_dir_all(way.parent().unwrap()).unwrap();
    s.ok(&["set", "white"]);
    assert_eq!(s.ok(&["current"]), "white\n");
}

#[test]
fn a_change_goes_by_what_the_one_before_it_left() {
    let s = Sandbox::new();
    let photo = s.photo("photo.png", ppm(PAPER, DEEP_BLUE));
    s.ok(&["set", "white"]);
    s.ok(&["set", "nord"]);
    let current = s.state().join("current");
    let renders = fs::read_dir(s.state().join("rendered")).unwrap();
    let white = renders
        .map(|e| e.unwrap().path())
        .find(|render| text(render).contains("/white."))
        .unwrap();
    // nova-theme <args> while another change sets white.
    let behind = |args: &[&str]| {
        let one = fs::File::create(s.root.join("run/nova/theme.lock")).unwrap();
        one.lock().unwrap();
        let mut waiting = s.command(args).spawn().unwrap();
        std::thread::sleep(Duration::from_millis(300));
        fs::remove_file(current.join("theme")).unwrap();
        symlink(&white, current.join("theme")).unwrap();
        drop(one);
        assert!(waiting.wait().unwrap().success(), "{args:?}");
    };

    // The pick is white's, not nord's.
    behind(&["bg", "set", text(&photo)]);
    let picks = s.state().join("backgrounds/by-theme");
    assert_eq!(fs::read_link(picks.join("white")).unwrap(), photo);
    assert!(!picks.join("nord").is_symlink());
    // A sunset's or a login's look at the theme does not bring nord back.
    s.ok(&["set", "nord"]);
    s.file("share/templates/new.tpl", "{{ accent }}\n");
    behind(&["refresh"]);
    assert_eq!(s.ok(&["current"]), "white\n");
}

#[test]
fn the_users_theme_files_win_over_novas_and_may_be_links() {
    let s = Sandbox::new();
    // As a dotfile manager has them: links into a folder of its own.
    let colors = s.file(
        "home/dotfiles/colors.toml",
        "background = \"#101010\"\nforeground = \"#fafafa\"\naccent = \"#ff8080\"\n",
    );
    let sunset = s.file("home/dotfiles/sunset.png", ppm(DUSK_PINK, DEEP_BLUE));
    let mine = s.root.join("home/.config/nova/themes/white");
    fs::create_dir_all(mine.join("backgrounds")).unwrap();
    symlink(&colors, mine.join("colors.toml")).unwrap();
    symlink(&sunset, mine.join("backgrounds/sunset.png")).unwrap();
    symlink("/nonexistent/photo.png", mine.join("backgrounds/gone.png")).unwrap();
    // And its history, which is no part of the theme.
    s.file("home/.config/nova/themes/white/.git/HEAD", "main\n");
    s.file("home/.config/nova/templates/foot.ini.tpl", "{{ accent }}\n");

    s.ok(&["set", "white"]);
    assert_eq!(s.color("background"), "#101010");
    assert_eq!(
        fs::read_to_string(s.theme("foot.ini")).unwrap(),
        "#ff8080\n"
    );
    assert!(!s.theme(".git").exists());
    let listed = s.ok(&["bg", "list"]);
    assert!(listed.contains("/current/theme/backgrounds/sunset.png\n"));
    assert!(!listed.contains("gone.png"));
    // The login screen takes the colors, and nothing else the theme brings.
    s.file("home/.config/nova/themes/white/shell.toml", "[bar]\n");
    s.ok(&["refresh"]);
    assert_eq!(
        fs::read_to_string(s.theme("shell.toml")).unwrap(),
        "[bar]\n"
    );
    let shell = s.ok(&["greeter-file", "shell.toml"]);
    assert!(!shell.contains("[bar]") && shell.contains("[lock]"));
    let colors = s.ok(&["greeter-file", "colors.toml"]);
    assert!(colors.contains("accent = \"#ff8080\"\n"), "{colors}");
    let themes = s.ok(&["list", "--colors"]);
    assert!(
        themes.contains("white\t#101010\t#fafafa\t#ff8080\n"),
        "{themes}"
    );
    assert_eq!(themes.lines().count(), s.ok(&["list"]).lines().count());
}

#[test]
fn colors_are_looked_up_with_a_fallback_and_mixed() {
    let s = Sandbox::new();
    let file = s.root.join("share/themes/white/colors.toml");
    let color = |words: &[&str]| s.ok(&[&["color", "--file", text(&file)][..], words].concat());
    assert_eq!(color(&["accent"]), "#575757\n");
    assert_eq!(color(&["nope", "accent"]), "#575757\n");
    assert_eq!(color(&["nope", "#123456"]), "#123456\n");
    assert!(color(&["--all"]).contains("mode\tlight\n"));
    s.refuses(&["color", "--file", text(&file), "nope"], 1, "'nope'");
    assert_eq!(s.ok(&["mix", "#000000", "#ffffff", "43%"]), "#6e6e6e\n");
}

// ---- backgrounds ----------------------------------------------------------------

#[test]
fn a_photo_follows_theme_switches_until_a_theme_picks_its_own() {
    let s = Sandbox::new();
    let photo = s.photo("mountain.png", ppm(PAPER, DEEP_BLUE));
    s.ok(&["set", "white"]);
    s.set_background(&photo);
    s.ok(&["set", "nord"]);
    assert_eq!(s.background(), photo);

    // Nord picks its own wordmark; white keeps the photo.
    let wordmark = s.theme("backgrounds/nova.svg");
    s.set_background(&wordmark);
    s.ok(&["set", "white"]);
    assert_eq!(s.background(), photo);
    s.ok(&["set", "nord"]);
    assert_eq!(s.background(), wordmark);
    assert!(fs::read_to_string(&wordmark).unwrap().contains("#2e3440"));
}

#[test]
fn each_theme_shows_novas_wallpaper_for_it_until_a_picture_is_picked() {
    let s = Sandbox::new();
    let (white, nord) = (s.nova_wallpaper("white"), s.nova_wallpaper("nord"));
    let reeds = s.nova_wallpaper("nord+reeds");
    s.ok(&["set", "white"]);
    assert_eq!(s.background(), white);
    s.ok(&["set", "nord"]);
    assert_eq!(s.background(), nord);
    // A theme with none shows its wordmark.
    s.ok(&["set", "gruvbox"]);
    assert_eq!(s.background(), s.theme("backgrounds/nova.svg"));

    // A photo is for every theme without a pick of its own; a wallpaper drawn
    // for another theme is a pick for this one alone.
    let photo = s.photo("mountain.png", ppm(PAPER, DEEP_BLUE));
    s.set_background(&photo);
    s.ok(&["set", "white"]);
    s.set_background(&nord);
    s.ok(&["set", "nord"]);
    assert_eq!(s.background(), photo);
    // One of this theme's lets go of the photo: each theme shows its own.
    s.set_background(&reeds);
    s.ok(&["set", "catppuccin"]);
    assert_eq!(s.background(), s.theme("backgrounds/nova.svg"));
    for (theme, picked) in [("white", &nord), ("gruvbox", &photo), ("nord", &reeds)] {
        s.ok(&["set", theme]);
        assert_eq!(s.background(), *picked, "{theme}");
    }
}

#[test]
fn the_themes_own_backgrounds_are_offered_first_and_the_users_last() {
    let s = Sandbox::new();
    let [folds, reeds, nord, other] =
        ["nord+folds", "nord+reeds", "nord", "white"].map(|name| s.nova_wallpaper(name));
    let a = s.photo("a.jpg", ppm(PAPER, DEEP_BLUE));
    // One that cannot be read is offered, as its name, and never shown.
    let broken = s.photo("aa.jpg", jpeg("no picture"));
    let b = s.photo("b.png", ppm(DUSK_PINK, DEEP_BLUE));
    s.photo("notes.txt", "no picture");
    // A file whose path would break the lines of the list.
    let odd = s.file("home/odd\tfolder/c.jpg", jpeg("c"));
    symlink(&odd, a.with_file_name("c.jpg")).unwrap();
    // One picture under two names is offered once.
    symlink(&a, a.with_file_name("z.jpg")).unwrap();
    s.ok(&["set", "nord"]);
    let wordmark = s.theme("backgrounds/nova.svg");
    let all = [&nord, &folds, &reeds, &wordmark, &other, &a, &broken, &b];
    let listed = s.ok(&["bg", "list"]);
    assert_eq!(listed, all.map(|p| format!("{}\n", p.display())).concat());

    let rows = s.ok(&["bg", "list", "--thumbnails"]);
    let whose: Vec<&str> = rows
        .lines()
        .map(|r| r.split('\t').nth(2).unwrap())
        .collect();
    assert_eq!(
        whose,
        ["nova", "nova", "nova", "nova", "nova", "user", "user", "user"]
    );

    for next in [&folds, &reeds, &wordmark, &other, &a, &b, &nord] {
        s.ok(&["bg", "next"]);
        assert_eq!(s.background(), *next);
    }
    let last = s.log("nova-shell");
    let last = last.lines().last().unwrap();
    assert_eq!(last, format!("-q background set {}", nord.display()));
    assert_eq!(s.ok(&["bg", "current"]), format!("{}\n", nord.display()));
    let notes = a.with_file_name("notes.txt");
    s.refuses(
        &["bg", "set", text(&notes)],
        1,
        "not a picture Nova can show",
    );
    // Every login would come up with no picture.
    s.refuses(&["bg", "set", text(&broken)], 1, "cannot be read");
    assert_eq!(s.background(), nord);
}

#[test]
fn a_picture_that_cannot_be_read_is_refused_and_passed_over() {
    let s = Sandbox::new();
    let nord = s.nova_wallpaper("nord");
    let broken = s.photo("broken.jpg", jpeg("no picture"));
    let sea = s.photo("sea.png", ppm(PAPER, DEEP_BLUE));
    s.ok(&["set", "nord"]);
    s.refuses(&["bg", "set", text(&broken)], 1, "cannot be read");
    assert_eq!(s.background(), nord);
    for next in [&s.theme("backgrounds/nova.svg"), &sea] {
        s.ok(&["bg", "next"]);
        assert_eq!(s.background(), *next);
    }
    // One that breaks once it is picked gives way to the theme's own.
    fs::write(&sea, jpeg("cut short")).unwrap();
    s.ok(&["refresh"]);
    assert_eq!(s.background(), nord);

    // A picture that has its reader leave a pipe keeps nobody waiting at it.
    s.stub(
        "vipsthumbnail",
        "while [ $# -gt 1 ]; do shift; done; mkfifo \"${1%%\\[*}\"",
    );
    let crafted = s.photo("crafted.png", ppm(DUSK_PINK, DEEP_BLUE));
    s.refuses(&["bg", "set", text(&crafted)], 1, "cannot be read");
    assert_eq!(s.background(), nord);
}

#[test]
fn a_background_deleted_is_replaced_by_the_themes_own_at_the_next_login() {
    let s = Sandbox::new();
    let white = s.nova_wallpaper("white");
    s.ok(&["set", "white"]);
    let sea = s.photo("sea.png", ppm(PAPER, DEEP_BLUE));
    s.set_background(&sea);
    fs::remove_file(&sea).unwrap();
    s.ok(&["refresh"]);
    assert_eq!(s.background(), white);
}

// ---- thumbnails ------------------------------------------------------------------

#[test]
fn thumbnails_are_made_once_and_old_ones_go() {
    let s = Sandbox::new();
    s.ok(&["set", "nord"]);
    let sea = s.photo("sea.png", ppm(PAPER, DEEP_BLUE));
    let row = s.row_of(&sea);
    assert_eq!(row.len(), 5);
    let (thumbnail, tile) = (Path::new(&row[1]), Path::new(&row[4]));
    assert_eq!(
        thumbnail.parent(),
        Some(s.state().join("thumbnails").as_path())
    );
    for made in [thumbnail, tile] {
        assert_eq!(fs::read(made).unwrap(), ppm(PAPER, DEEP_BLUE)[8..]);
    }

    // Listed again, and picked from, nothing is made again. What nothing used
    // for months goes, what is still shown stays.
    let months = SystemTime::now() - Duration::from_secs(90 * 24 * 60 * 60);
    let gone = s.file(
        "home/.local/state/nova/thumbnails/0123456789abcdef.jpg",
        "x",
    );
    for old in [&gone, thumbnail] {
        let file = fs::File::options().write(true).open(old).unwrap();
        file.set_modified(months).unwrap();
    }
    let made = s.log("vipsthumbnail");
    assert_eq!(s.row_of(&sea), row);
    s.set_background(&sea);
    assert_eq!(s.log("vipsthumbnail"), made);
    assert!(thumbnail.exists() && !gone.exists());

    // Those that a power cut left empty are made again.
    for emptied in [thumbnail, tile] {
        fs::write(emptied, "").unwrap();
    }
    assert_eq!(s.row_of(&sea), row);
    for made in [thumbnail, tile] {
        assert_eq!(fs::read(made).unwrap(), ppm(PAPER, DEEP_BLUE)[8..]);
    }

    // Another picture under the same name is another thumbnail.
    fs::write(&sea, ppm(DUSK_PINK, DEEP_BLUE)).unwrap();
    let again = s.row_of(&sea);
    assert_ne!(again[1], row[1]);
    assert_eq!(fs::read(&again[1]).unwrap(), ppm(DUSK_PINK, DEEP_BLUE)[8..]);
}

// Nova's wallpapers, the same on every computer, bring theirs with them: every
// account made them all, a full processor for seconds after its first login.
#[test]
fn what_came_with_novas_wallpapers_is_not_made_again() {
    let s = Sandbox::new();
    s.ok(&["set", "nord"]);
    let brought = s.nova_wallpaper("nord+folds");
    let small = ["jpg", "tile.jpg"]
        .map(|end| s.file(&format!("share/wallpapers/small/nord+folds.{end}"), "small"));
    let bare = s.nova_wallpaper("nord+reeds");
    let row = s.row_of(&brought);
    assert_eq!([&row[1], &row[4]], [text(&small[0]), text(&small[1])]);
    let drawn = s.log("vipsthumbnail");
    assert!(!drawn.contains("nord+folds"), "{drawn}");
    // One that came without is made, as with wallpapers older than Nova.
    assert!(drawn.contains(text(&bare)), "{drawn}");
    // Picked, its colors are read from it all the same.
    s.set_background(&brought);
    assert!(s.log("vipsthumbnail").contains("nord+folds"));
}

// Some pictures (an SVG whose filter is huge) never finish.
#[test]
fn a_picture_that_never_decodes_is_listed_in_time_without_a_thumbnail() {
    let s = Sandbox::new();
    s.ok(&["set", "nord"]);
    let stuck = s.photo("stuck.jpg", jpeg("never"));
    s.stub("vipsthumbnail", "echo $$ >\"$ROOT/pid\"; exec sleep 600");
    let started = Instant::now();
    let row = s.row_of(&stuck);
    assert!(started.elapsed() < Duration::from_secs(60));
    assert_eq!((row[1].as_str(), row[4].as_str()), ("", ""));
    // Nor does it take that long again, or become the background.
    let started = Instant::now();
    assert_eq!(s.row_of(&stuck), row);
    s.refuses(&["bg", "set", text(&stuck)], 1, "cannot be read");
    assert!(started.elapsed() < Duration::from_secs(5));
    let pid = fs::read_to_string(s.root.join("pid")).unwrap();
    assert!(
        !Path::new("/proc").join(pid.trim()).exists(),
        "left running"
    );
}

// A thousand photos of 20 MB would take minutes.
#[test]
fn a_folder_of_photos_is_listed_in_seconds_with_the_thumbnails_made_by_then() {
    let s = Sandbox::new();
    s.ok(&["set", "nord"]);
    for n in 0..1000 {
        s.photo(&format!("{n}.png"), ppm(PAPER, DEEP_BLUE));
    }
    s.stub(
        "vipsthumbnail",
        "image=$1\nwhile [ $# -gt 1 ]; do shift; done\nsleep 1\ncp \"$image\" \"${1%%\\[*}\"",
    );
    let started = Instant::now();
    let rows = s.ok(&["bg", "list", "--thumbnails"]);
    assert!(started.elapsed() < Duration::from_secs(20));
    assert_eq!(rows.matches("\tuser\t").count(), 1000);
    assert!(rows.contains(".tile.jpg\n"), "{rows}");
}

/// A JPEG's width and height, from its frame's header.
fn jpeg_size(file: &Path) -> (u32, u32) {
    let bytes = fs::read(file).unwrap();
    let word = |at: usize| u32::from(u16::from_be_bytes([bytes[at], bytes[at + 1]]));
    let mut at = 2;
    while !matches!(bytes[at + 1], 0xc0..=0xc3) {
        at += 2 + word(at + 2) as usize;
    }
    (word(at + 7), word(at + 5))
}

#[test]
fn vips_itself_draws_the_thumbnails_the_colors_and_a_wallpaper() {
    if !Path::new("/usr/bin/vipsthumbnail").exists() {
        return nova_sd::testing::needs("vipsthumbnail (libvips)");
    }
    let s = Sandbox::new();
    s.stub("vipsthumbnail", "exec /usr/bin/vipsthumbnail \"$@\"");
    s.ok(&["set", "nord"]);
    let sea = s.photo(
        "sea.svg",
        "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"3840\" height=\"2400\">\
         <rect width=\"3840\" height=\"2400\" fill=\"#e8f0f6\"/>\
         <rect width=\"3840\" height=\"700\" y=\"1700\" fill=\"#2f7fb0\"/></svg>\n",
    );
    let row = s.row_of(&sea);
    assert_eq!(jpeg_size(Path::new(&row[1])), (1536, 864));
    assert_eq!(jpeg_size(Path::new(&row[4])), (640, 360));
    let colors = s.ok(&["palette", text(&sea)]);
    assert!(colors.contains("mode = \"light\"\n"), "{colors}");

    let nord = s.root.join("share/themes/nord/colors.toml");
    let drawn = s.root.join("nord.jpg");
    s.ok(&["wallpaper", text(&nord), text(&drawn), "320x200"]);
    assert_eq!(jpeg_size(&drawn), (320, 200));
}

// ---- the pickers -----------------------------------------------------------------

#[test]
fn the_pickers_apply_what_is_picked_and_nothing_when_dismissed() {
    let s = Sandbox::new();
    s.ok(&["set", "nord"]);
    let sea = s.photo("sea.png", ppm(PAPER, DEEP_BLUE));

    s.ok(&["pick"]);
    s.ok(&["bg", "pick"]);
    assert_eq!(s.ok(&["current"]), "nord\n");
    assert_eq!(s.background(), s.theme("backgrounds/nova.svg"));

    s.file("pick", format!("{}\n", sea.display()));
    s.ok(&["bg", "pick"]);
    assert_eq!(s.background(), sea);
    let white = s.state().join("theme-previews/white.svg");
    s.file("pick", format!("{}\n", white.display()));
    s.ok(&["pick"]);
    assert_eq!(s.ok(&["current"]), "white\n");

    // Thousands of pictures are more than a command line takes, and making
    // their thumbnails would take minutes: the picker shows those it has.
    for n in 0..2000 {
        s.photo(&format!("{n} {}.png", "shore".repeat(20)), jpeg("one"));
    }
    fs::remove_file(s.root.join("pick")).unwrap();
    let made = s.log("vipsthumbnail");
    s.ok(&["bg", "pick"]);
    assert_eq!(s.log("vipsthumbnail"), made);
    let rows = fs::read_to_string(s.root.join("rows")).unwrap();
    assert_eq!(rows.matches("shore.png\n").count(), 2000);

    let left: Vec<String> = fs::read_dir(s.root.join("run/nova"))
        .unwrap()
        .map(|e| e.unwrap().file_name().into_string().unwrap())
        .filter(|name| name.starts_with("picker."))
        .collect();
    assert!(left.is_empty(), "{left:?}");
    s.stub("nova-shell", "exit 1");
    s.refuses(&["pick"], 1, "the shell did not open the picker");
}

#[test]
fn the_picker_shows_a_theme_as_the_desktop_it_makes() {
    let s = Sandbox::new();
    s.ok(&["set", "nord"]);
    s.nova_wallpaper("white");
    s.ok(&["pick"]);
    let shown = |theme: &str| {
        let file = s.state().join(format!("theme-previews/{theme}.svg"));
        fs::read_to_string(file).unwrap()
    };
    let white = shown("white");
    let picture = white.find("href=\"data:image/jpeg;base64,").unwrap();
    let window = white.find("fill=\"#ffffff\" stroke").unwrap();
    let wordmark = white.find("<path").unwrap();
    assert!(picture < window && window < wordmark, "{white}");
    // With no wallpaper the wordmark is the desktop's background.
    assert!(!shown("nord").contains("<image"));
}

// ---- the accent --------------------------------------------------------------------

#[test]
fn an_accent_picked_is_in_all_that_has_the_themes_own() {
    let s = Sandbox::new();
    // An accent like no other color of the theme, and a border of two.
    s.file(
        "home/.config/nova/themes/mine/colors.toml",
        "background = \"#101418\"\nforeground = \"#e0e4e8\"\naccent = \"#7fd1b9\"\n\
         hyprland_active_border = \"accent #7fd1ba 45deg\"\n",
    );
    s.ok(&["set", "mine"]);
    let files_with = |digits: &str| {
        let mut files: Vec<String> = fs::read_dir(s.state().join("current/theme"))
            .unwrap()
            .map(|e| e.unwrap().path())
            .filter(|p| p.is_file() && fs::read_to_string(p).unwrap().contains(digits))
            .map(|p| p.file_name().unwrap().to_str().unwrap().to_owned())
            .filter(|name| !name.starts_with('.'))
            .collect();
        files.sort();
        files
    };
    let own = files_with("7fd1b9");
    for file in [
        "colors.toml",
        "shell.toml",
        "hyprland.lua",
        "gtk3.css",
        "gtk4.css",
        "gtk-editor.xml",
        "icons.sed",
        "kdeglobals",
        "kde-editor.theme",
        "foot.ini",
        "firefox-chrome.css",
        "vscode-theme.json",
        "zed.json",
    ] {
        assert!(own.iter().any(|f| f == file), "{file} is not in {own:?}");
    }

    s.ok(&["accent", "#FF6020"]);
    assert_eq!(s.ok(&["accent"]), "#ff6020\n");
    assert_eq!(files_with("ff6020"), own);
    assert_eq!(files_with("7fd1b"), [""; 0]);
    let wordmark = fs::read_to_string(s.theme("backgrounds/nova.svg")).unwrap();
    assert!(wordmark.contains("#ff6020"));
    // The login screen has it too, and the apps and the shell were told once.
    for file in ["colors.toml", "shell.toml"] {
        assert!(s.ok(&["greeter-file", file]).contains("#ff6020"), "{file}");
    }
    assert_eq!(s.switches(), 2);
    let told = s.log("nova-theme-apply");
    assert_eq!(told.lines().filter(|l| l.is_empty()).count(), 2, "{told}");
    // The list shows each theme as it is without.
    let themes = s.ok(&["list", "--colors"]);
    assert!(
        themes.contains("mine\t#101418\t#e0e4e8\t#7fd1b9\n"),
        "{themes}"
    );

    s.ok(&["accent", "theme"]);
    assert_eq!(s.ok(&["accent"]), "theme\n");
    assert_eq!(files_with("7fd1b9"), own);
    assert!(!s.state().join("accent").is_symlink());
}

#[test]
fn an_accent_picked_stays_across_themes_and_logins() {
    let s = Sandbox::new();
    assert_eq!(s.ok(&["accent"]), "theme\n");
    for bad in ["red", "#12345", "#1234567", ""] {
        s.refuses(&["accent", bad], 2, "#rrggbb");
    }
    // Before any theme, and without the # that begins a comment in a shell.
    s.ok(&["accent", "3584e4"]);
    assert_eq!(s.ok(&["accent"]), "#3584e4\n");
    s.ok(&["refresh"]);
    assert_eq!(s.ok(&["current"]), "catppuccin\n");
    let on_dark = s.color("accent");
    s.ok(&["set", "white"]);
    let on_white = s.color("accent");
    // Moved to where it reads: lighter on the dark theme, darker on white.
    assert!(on_dark.as_str() > "#3584e4", "{on_dark}");
    assert!(on_white.as_str() < "#3584e4", "{on_white}");

    // An adaptive theme has it with a picture's colors, as the picker shows
    // before it is chosen, and goes on taking those.
    let dusk = s.photo("dusk.png", ppm(DUSK_PINK, DEEP_BLUE));
    let paper = s.photo("paper.png", ppm(PAPER, PAPER));
    s.ok(&["accent", "#c88800"]);
    s.ok(&["set", "adaptive"]);
    for picture in [&dusk, &paper] {
        let shown = s.ok(&["palette", text(picture)]);
        s.set_background(picture);
        let accent = s.color("accent");
        assert!(shown.contains(&format!("\naccent = \"{accent}\"\n")));
        assert!(!shown.contains("border"), "{shown}");
    }
    assert_eq!(s.color("mode"), "light");
    assert_eq!(s.ok(&["adaptive"]), "auto\n");

    // A login has nothing to do, unless the switch to it was cut short.
    let switches = s.switches();
    s.ok(&["refresh"]);
    assert_eq!(s.switches(), switches);
    let picked = s.state().join("accent");
    fs::remove_file(&picked).unwrap();
    symlink("#9141ac", &picked).unwrap();
    s.ok(&["refresh"]);
    assert_eq!(s.color("accent"), "#9141ac");
    assert_eq!(s.switches(), switches + 1);
}

// ---- the adaptive theme ------------------------------------------------------------

#[test]
fn the_adaptive_theme_takes_its_colors_from_the_background() {
    let s = Sandbox::new();
    s.ok(&["set", "adaptive"]);
    assert_eq!(s.color("background"), ADAPTIVE_OWN);

    // A new background is the theme set again in one step, with its colors.
    let dusk = s.photo("dusk.png", ppm(DUSK_PINK, DEEP_BLUE));
    s.set_background(&dusk);
    assert_eq!(s.ok(&["current"]), "adaptive\n");
    let from_dusk = s.color("background");
    assert_ne!(from_dusk, ADAPTIVE_OWN);
    assert_eq!(s.color("mode"), "dark");
    let shell = s.log("nova-shell");
    let last = shell.lines().last().unwrap();
    assert!(last.contains("themeTransition") && last.contains(text(&dusk)));

    // A pale photo makes it a light theme.
    let paper = s.photo("paper.png", ppm(PAPER, PAPER));
    s.set_background(&paper);
    assert_eq!(s.color("mode"), "light");
    let from_paper = s.color("background");

    // Another theme keeps its own colors before that photo, and the list shows
    // the adaptive theme as the photo makes it.
    s.ok(&["set", "nord"]);
    assert_eq!(s.color("background"), "#2e3440");
    assert_eq!(s.background(), paper);
    let listed = s.ok(&["list", "--colors"]);
    assert!(listed.contains(&format!("adaptive\t{from_paper}\t")));
}

#[test]
fn an_adaptive_theme_takes_its_colors_from_a_background_it_brings() {
    let s = Sandbox::new();
    let own = fs::read(s.root.join("share/themes/adaptive/colors.toml")).unwrap();
    s.file("home/.config/nova/themes/mine/colors.toml", own);
    let dusk = ppm(DUSK_PINK, DEEP_BLUE);
    s.file("home/.config/nova/themes/mine/backgrounds/dusk.png", dusk);
    s.ok(&["set", "mine"]);
    assert_eq!(s.color("background"), ADAPTIVE_OWN);
    s.set_background(&s.theme("backgrounds/dusk.png"));
    let from_dusk = s.color("background");
    assert_ne!(from_dusk, ADAPTIVE_OWN);
    // And again when it comes back after another theme.
    s.ok(&["set", "nord"]);
    s.ok(&["set", "mine"]);
    assert_eq!(s.color("background"), from_dusk);
    assert_eq!(s.background(), s.theme("backgrounds/dusk.png"));
}

#[test]
fn the_adaptive_theme_stays_dark_or_light_when_told_to() {
    let s = Sandbox::new();
    let paper = s.photo("paper.png", ppm(PAPER, PAPER));
    s.ok(&["set", "nord"]);
    s.set_background(&paper);
    s.refuses(&["adaptive"], 1, "not adaptive");
    s.refuses(&["adaptive", "dim"], 2, "daylight");

    s.ok(&["set", "adaptive"]);
    assert_eq!(s.ok(&["adaptive"]), "auto\n");
    let light = s.color("background");
    s.ok(&["adaptive", "dark"]);
    assert_eq!(s.ok(&["adaptive"]), "dark\n");
    assert_eq!(s.color("mode"), "dark");
    // It holds across a switch away and back.
    s.ok(&["set", "nord"]);
    s.ok(&["set", "adaptive"]);
    assert_eq!(s.color("mode"), "dark");
    s.ok(&["adaptive", "auto"]);
    assert_eq!(s.color("background"), light);
    assert_eq!(s.log("systemd-run"), "");
}

#[test]
fn by_daylight_the_adaptive_theme_is_light_by_day_and_dark_by_night() {
    let s = Sandbox::new();
    let now = SystemTime::now().duration_since(UNIX_EPOCH).unwrap();
    // On the equator, where it is noon and where it is midnight now.
    let noon = 180.0 - (now.as_secs() % 86400) as f64 / 240.0;
    let midnight = if noon > 0.0 {
        noon - 180.0
    } else {
        noon + 180.0
    };
    let place = |longitude: f64| {
        let json = format!("{{\"latitude\":0.1,\"longitude\":{longitude:.2},\"name\":\"\"}}\n");
        s.file("place", json);
    };
    place(noon);
    s.photo("dusk.png", ppm(DUSK_PINK, DEEP_BLUE));
    s.ok(&["set", "adaptive"]);
    s.ok(&["bg", "next"]);
    assert_eq!(s.color("mode"), "dark");
    s.ok(&["adaptive", "daylight"]);
    assert_eq!(s.ok(&["adaptive"]), "daylight\n");
    assert_eq!(s.color("mode"), "light");

    // It is looked at again at sunset, some six hours from now, for as long
    // as the session lasts.
    let asked = s.log("systemd-run");
    assert!(asked.trim_end().ends_with(" nova-theme refresh"), "{asked}");
    assert!(asked.contains("PartOf=nova-session.target"), "{asked}");
    // In another time zone it is looked at again at once.
    let zone = asked.lines().last().unwrap();
    assert!(zone.contains(" --on-timezone-change "), "{asked}");
    // What the apps leave running in the background is not killed.
    assert!(asked
        .lines()
        .all(|unit| unit.contains(" --property=KillMode=process ")));
    let at = asked.split("--on-calendar=@").nth(1).unwrap();
    let at: u64 = at.split(' ').next().unwrap().parse().unwrap();
    let hours = (at - now.as_secs()) as f64 / 3600.0;
    assert!((5.0..7.0).contains(&hours), "{hours} h");

    let switches = s.switches();
    s.ok(&["refresh"]);
    assert_eq!(s.switches(), switches);
    place(midnight);
    s.ok(&["refresh"]);
    assert_eq!(s.color("mode"), "dark");
    assert_eq!(s.switches(), switches + 1);

    // With no place known, it is day when the clock says so.
    fs::remove_file(s.root.join("place")).unwrap();
    for (sun, mode) in [(noon, "light"), (midnight, "dark")] {
        let minutes = (sun * 4.0) as i32;
        let sign = if minutes < 0 { '-' } else { '+' };
        let (hours, rest) = (minutes.abs() / 60, minutes.abs() % 60);
        s.stub("date", &format!("echo {sign}{hours:02}{rest:02}"));
        s.ok(&["refresh"]);
        assert_eq!(s.color("mode"), mode);
    }
}

#[test]
fn the_adaptive_theme_keeps_its_own_colors_without_a_photo_it_can_read() {
    let s = Sandbox::new();
    let photo = s.photo("photo.png", ppm(DUSK_PINK, DEEP_BLUE));
    s.ok(&["set", "adaptive"]);
    s.stub("nova-sandboxed", "exit 1");
    let out = s.run(&["bg", "set", text(&photo)]);
    assert!(out.status.success());
    assert!(said(&out).contains("keeps the colors it came with"));
    assert_eq!(s.color("background"), ADAPTIVE_OWN);
    assert_eq!(s.background(), photo);

    // Its wordmark is drawn in its colors, so it is not read for them.
    let wordmark = s.theme("backgrounds/nova.svg");
    s.set_background(&wordmark);
    assert_eq!(s.color("background"), ADAPTIVE_OWN);
}

#[test]
fn prints_the_palette_a_photo_gives() {
    let s = Sandbox::new();
    let dusk = s.photo("dusk.png", ppm(DUSK_PINK, DEEP_BLUE));
    let auto = s.ok(&["palette", text(&dusk)]);
    assert!(auto.contains("mode = \"dark\"\n") && auto.contains("\naccent = \"#"));
    let light = s.ok(&["palette", text(&dusk), "light"]);
    assert!(light.contains("mode = \"light\"\n"));
    s.refuses(&["palette", text(&dusk), "dim"], 2, "dark or light");
    s.refuses(&["palette", "/nonexistent.png"], 1, "/nonexistent.png");
}

// ---- what is read on or made of the background ---------------------------------------

#[test]
fn picks_the_ink_and_shade_of_a_see_through_bar() {
    let s = Sandbox::new();
    let bar = ["bar", "top", "40", "#d8dee9", "#2e3440", "1920x1080"];
    // Nothing behind the bar yet: the theme's text, unshaded.
    assert_eq!(s.ok(&bar), "#d8dee9 #2e3440 0.00\n");
    // A pale sky over deep water; the bar is on the sky.
    let lake = s.photo("lake.png", ppm(PAPER, DEEP_BLUE));
    s.ok(&["set", "nord"]);
    s.set_background(&lake);
    assert_eq!(s.ok(&bar), "#2e3440 #d8dee9 0.00\n");
    // A screen with a background of its own has that one behind its bar.
    let night = s.photo("night.png", ppm(DEEP_BLUE, PAPER));
    let own = format!("1920x1080={}", text(&night));
    let bar = |screens: &[&str]| s.ok(&[&bar[..5], screens].concat());
    assert_eq!(bar(&[&own]), "#d8dee9 #2e3440 0.00\n");
    assert_ne!(bar(&["1920x1080", &own]), bar(&["1920x1080"]));
    for bad in [
        ["bar", "middle", "40", "#d8dee9", "#2e3440", "1920x1080"],
        ["bar", "top", "40", "#d8dee9", "#2e3440", "1920"],
        ["bar", "top", "40", "d8dee9", "#2e3440", "1920x1080"],
    ] {
        s.refuses(&bad, 2, "Usage: ");
    }
}

#[test]
fn the_lock_backdrop_follows_the_background_and_the_login_screen_takes_it() {
    let s = Sandbox::new();
    let backdrop = s.state().join("current/backdrop.ppm");
    s.ok(&["set", "nord"]);
    assert!(backdrop.exists(), "the wordmark's");

    // A photo's is the photo blurred, its contrast taken down a little.
    let dusk = s.photo("dusk.png", ppm(DUSK_PINK, DEEP_BLUE));
    s.set_background(&dusk);
    let greeter = || s.log("nova-theme-apply").matches("greeter\n").count();
    assert_eq!(greeter(), 2);
    let bytes = fs::read(&backdrop).unwrap();
    let (header, pixels) = bytes.split_at(bytes.len() - 64 * 36 * 3);
    assert!(header.starts_with(b"P6\n# ") && header.ends_with(b"\n64 36\n255\n"));
    // Its mean is in its head.
    let sum = |c: usize| -> usize { pixels[c..].iter().step_by(3).map(|v| *v as usize).sum() };
    let [r, g, b] = [0, 1, 2].map(|c| sum(c) / (64 * 36));
    let ground = format!("\n# ground #{r:02x}{g:02x}{b:02x}\n64 36\n");
    assert!(
        String::from_utf8_lossy(header).contains(&ground),
        "{ground}"
    );
    let at = |x: usize, y: usize| &pixels[(y * 64 + x) * 3..][..3];
    let lifted = |v: u8| ((f32::from(v) - 127.5) * 0.92 + 127.5).round() as u8;
    assert_eq!(at(32, 35), DEEP_BLUE.map(lifted));
    let seam = at(32, 5);
    assert!(seam[0] > lifted(0x20) && seam[0] < lifted(0xd0), "{seam:?}");

    // Another theme with the same photo leaves it as it is; a login makes one
    // that is missing, without its mean, or of a photo changed in place.
    s.ok(&["set", "gruvbox"]);
    s.ok(&["refresh"]);
    assert_eq!(greeter(), 2);
    fs::remove_file(&backdrop).unwrap();
    s.ok(&["refresh"]);
    assert_eq!(fs::read(&backdrop).unwrap(), bytes);
    let head = String::from_utf8_lossy(header).replace("# ground", "# other");
    fs::write(&backdrop, [head.as_bytes(), pixels].concat()).unwrap();
    s.ok(&["refresh"]);
    assert_eq!(fs::read(&backdrop).unwrap(), bytes);
    fs::write(&dusk, ppm(DEEP_BLUE, DUSK_PINK)).unwrap();
    s.ok(&["refresh"]);
    let now = fs::read(&backdrop).unwrap();
    assert_eq!(now[now.len() - 3..], DUSK_PINK.map(lifted));
    assert_eq!(greeter(), 5);

    // A picture that cannot be read takes the old one away with it, rather
    // than leave the lock showing another picture.
    s.stub("nova-sandboxed", "exit 1");
    s.set_background(&s.photo("sea.png", ppm(PAPER, DEEP_BLUE)));
    assert!(!backdrop.exists());
    assert_eq!(greeter(), 6);
}

// ---- pictures added --------------------------------------------------------------------

#[test]
fn adding_copies_pictures_into_the_wallpapers_folder_and_overwrites_nothing() {
    let s = Sandbox::new();
    s.all_pictures();
    s.ok(&["set", "white"]);
    let folder = s.root.join("home/Pictures/Wallpapers");
    let sea = s.file("home/Downloads/sea.jpg", ppm(PAPER, DEEP_BLUE));
    let add = |args: &[&str]| PathBuf::from(s.ok(&[&["bg", "add"][..], args].concat()).trim_end());

    let first = folder.join("sea.jpg");
    assert_eq!(add(&["--set", text(&sea)]), first);
    assert_eq!(s.background(), first);
    // The same picture again is the same file; another goes beside it.
    assert_eq!(add(&[text(&sea)]), first);
    fs::write(&sea, jpeg("another sea")).unwrap();
    let second = folder.join("sea (2).jpg");
    assert_eq!(add(&[text(&sea)]), second);
    assert_eq!(fs::read(&first).unwrap(), ppm(PAPER, DEEP_BLUE));
    assert_eq!(fs::read(&second).unwrap(), jpeg("another sea"));
    // One in the folder already stays where it is.
    assert_eq!(add(&[text(&second)]), second);
    // A name that begins as an option, and one with a terminal's escape.
    let dashed = s.file("home/Downloads/--dawn.jpg", jpeg("dawn"));
    assert_eq!(add(&["--", text(&dashed)]), folder.join("--dawn.jpg"));
    let escape = s.file("home/Downloads/\u{1b}]0;x\u{7}.jpg", jpeg("an escape"));
    assert_eq!(add(&[text(&escape)]), folder.join("]0;x.jpg"));
    assert_eq!(fs::read_dir(&folder).unwrap().count(), 4);
}

#[test]
fn adding_takes_the_picture_open_on_the_standard_input() {
    let s = Sandbox::new();
    s.all_pictures();
    s.ok(&["set", "white"]);
    let scan = s.file("home/Documents/scan.jpg", ppm(PAPER, PAPER));
    let folder = s.root.join("home/Pictures/Wallpapers");
    let add = |input: Stdio| {
        s.command(&["bg", "add", "--set", "--no-symlinks", "--stdin"])
            .stdin(input)
            .output()
            .unwrap()
    };
    // Read from its start, wherever it was left.
    let mut file = fs::File::open(&scan).unwrap();
    std::io::Read::read_exact(&mut file, &mut [0; 6]).unwrap();
    let out = add(file.into());
    assert!(out.status.success(), "{}", said(&out));
    let copy = folder.join("scan.jpg");
    assert_eq!(out.stdout, format!("{}\n", copy.display()).as_bytes());
    assert_eq!(fs::read(&copy).unwrap(), ppm(PAPER, PAPER));
    assert_eq!(s.background(), copy);
    for input in [Stdio::null(), Stdio::piped()] {
        assert_eq!(add(input).status.code(), Some(1));
    }
}

#[test]
fn adding_takes_nothing_unless_all_are_pictures() {
    let s = Sandbox::new();
    let cave = s.file("home/Downloads/cave.jpg", jpeg("a cave"));
    let notes = s.file("home/Downloads/notes.png", "a cave, in words");
    let pipe = s.root.join("home/Downloads/pipe.jpg");
    let made = Command::new("mkfifo").arg(&pipe).status().unwrap();
    assert!(made.success());
    let huge = s.file("home/Downloads/huge.jpg", jpeg(""));
    let file = fs::File::options().write(true).open(&huge).unwrap();
    file.set_len((256 << 20) + 1).unwrap();

    for (picture, why) in [
        (&notes, "not a picture"),
        (&pipe, "not a picture"),
        (&huge, "larger than 256 MB"),
    ] {
        s.refuses(&["bg", "add", text(&cave), text(picture)], 1, why);
    }
    // A name from an old stick or archive, not in UTF-8.
    let old = std::ffi::OsStr::from_bytes(b"/media/caf\xe9.jpg");
    let out = s.command(&["bg", "add"]).arg(old).output().unwrap();
    assert_eq!(out.status.code(), Some(1));
    assert!(said(&out).contains("rename the file"), "{}", said(&out));
    s.refuses(&["bg", "add"], 2, "takes pictures");
    s.refuses(&["bg", "add", "--pick"], 2, "--pick");
    let folder = s.root.join("home/Pictures/Wallpapers");
    assert_eq!(fs::read_dir(folder).unwrap().count(), 0);
}

// ---- Nova's wallpapers --------------------------------------------------------------------

#[test]
fn draws_novas_wallpaper_for_a_palette() {
    let s = Sandbox::new();
    let colors = s.root.join("share/themes/catppuccin/colors.toml");
    let out = s.root.join("row.ppm");
    let (colors, out) = (text(&colors), text(&out));
    s.ok(&["wallpaper", colors, out, "160x100"]);
    let plain = fs::read(out).unwrap();
    let header = b"P6\n160 100\n255\n";
    assert!(plain.starts_with(header));
    assert_eq!(plain.len(), header.len() + 160 * 100 * 3);
    s.refuses(&["wallpaper", colors, out, "0x5"], 2, "size");
}

#[test]
fn draws_the_first_themes_backdrop_for_a_login_screen_nobody_has_used() {
    let s = Sandbox::new();
    let colors = s.root.join("share/themes/catppuccin/colors.toml");
    let out = s.root.join("backdrop.ppm");
    s.ok(&["backdrop", text(&colors), text(&out)]);
    let bytes = fs::read(&out).unwrap();
    let (header, pixels) = bytes.split_at(bytes.len() - 384 * 240 * 3);
    assert!(header.starts_with(b"P6\n# ground #") && header.ends_with(b"\n384 240\n255\n"));
    // Blurred: nowhere a step from one pixel to the next.
    let (rows, _) = pixels.as_chunks::<{ 384 * 3 }>();
    let steps = rows.iter().flat_map(|row| {
        let after = row[3..].iter();
        row.iter().zip(after).map(|(a, b)| a.abs_diff(*b))
    });
    assert!(steps.max().unwrap() < 12);
    assert!(pixels.iter().max() > pixels.iter().min());
}
