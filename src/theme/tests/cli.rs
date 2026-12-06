//! Drives the nova-theme binary against a scratch home, with the repository's
//! palettes and templates as Nova's data and stubs for the commands it calls.

use std::fs;
use std::path::{Path, PathBuf};
use std::process::{Command, Output, Stdio};
use std::sync::atomic::{AtomicUsize, Ordering};

use nova_sd::testing::runnable;

const REPO: &str = concat!(env!("CARGO_MANIFEST_DIR"), "/../..");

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
        let share = root.join("share");
        for (from, to) in [
            ("theme/palettes", "themes"),
            ("theme/templates", "templates"),
            ("theme/wordmark", "wordmark"),
        ] {
            copy_dir(&Path::new(REPO).join(from), &share.join(to));
        }
        // Each stub records its arguments, one call per line.
        let bin = root.join("bin");
        fs::create_dir_all(&bin).unwrap();
        for stub in ["nova-shell", "nova-theme-apply", "nova-hook"] {
            let path = bin.join(stub);
            runnable(
                &path,
                &format!(
                    "#!/bin/sh\necho \"$*\" >> \"{}/{stub}.log\"\n",
                    root.display()
                ),
            );
        }
        // vipsthumbnail <image> --size <WxH> --path <out>[options]: written
        // to <out>, as vips does, the [options] it is saved with (the
        // picker's `[Q=82,strip]`) no part of the name, the image noted in
        // vipsthumbnail.log, and the size and the image in
        // vipsthumbnail-sizes.log. The tests' photos are PPMs behind a PNG's
        // signature (`ppm`), handed on without it; an SVG (the wordmark) is
        // a flat grey; anything else as it is.
        let vips = bin.join("vipsthumbnail");
        runnable(
            &vips,
            concat!(
                "#!/bin/sh\nimage=$1\nsize=\nfor word; do [ \"$last\" != --size ] || size=$word; last=$word; done\n",
                "while [ $# -gt 1 ]; do shift; done\nout=${1%%\\[*}\n",
                "echo \"$image\" >>\"${0%/bin/*}/vipsthumbnail.log\"\n",
                "echo \"$size $image\" >>\"${0%/bin/*}/vipsthumbnail-sizes.log\"\n",
                "if [ \"$(head -c 8 \"$image\" | od -An -tx1 | tr -d ' \\n')\" = 89504e470d0a1a0a ]; then\n",
                "  tail -c +9 \"$image\" >\"$out\"\n",
                "elif grep -q '<svg' \"$image\"; then\n",
                "  { printf 'P6\\n64 36\\n255\\n'; head -c 6912 /dev/zero | tr '\\0' '\\120'; } >\"$out\"\n",
                "else\n  cp \"$image\" \"$out\"\nfi\n",
            ),
        );
        // vips copy stdin <kind>: the picture as it is, from the standard
        // input to the standard output, and the screens changed to
        // monitors.next, if `screens_after_a_draw` wrote one. hyprctl
        // monitors -j: the screens in monitors.json, written by `screens`;
        // none, as outside Hyprland, until then.
        // systemd-run [options] -- <command>: the call noted, the command
        // run, and its end noted (in systemd-run-ended.log).
        for (stub, script) in [
            (
                "vips",
                format!(
                    "echo \"$*\" >> \"{0}/vips.log\"\n/usr/bin/cat\nnext=\"{0}/monitors.next\"\n\
                     [ ! -f \"$next\" ] || mv \"$next\" \"${{next%.next}}.json\"",
                    root.display()
                ),
            ),
            (
                "hyprctl",
                format!(
                    "/usr/bin/cat \"{}/monitors.json\" 2>/dev/null",
                    root.display()
                ),
            ),
            (
                "systemd-run",
                format!(
                    "echo \"$*\" >> \"{0}/systemd-run.log\"\n\
                     while [ \"$1\" != -- ]; do shift; done\nshift\n\"$@\"\nstatus=$?\n\
                     echo \"$*\" >> \"{0}/systemd-run-ended.log\"\nexit $status",
                    root.display()
                ),
            ),
        ] {
            let path = bin.join(stub);
            runnable(&path, &format!("#!/bin/sh\n{script}\n"));
        }
        // nova-sandboxed <file> <folder> <command>...: the command, as it is.
        let sandboxed = bin.join("nova-sandboxed");
        runnable(&sandboxed, "#!/bin/sh\nshift 2\nexec \"$@\"\n");
        fs::create_dir_all(root.join("home/.config/nova/backgrounds")).unwrap();
        fs::create_dir_all(root.join("run")).unwrap();
        Sandbox { root }
    }

    fn run(&self, args: &[&str]) -> Output {
        self.run_reading(args, Stdio::null())
    }

    /// As run(), with <input> as its standard input.
    fn run_reading(&self, args: &[&str], input: Stdio) -> Output {
        self.run_after_reading("", args, input)
    }

    /// As run(), the shell running <first> before it, with the process number
    /// nova-theme then has as $$, and the sandbox's root as $ROOT.
    fn run_after(&self, first: &str, args: &[&str]) -> Output {
        self.run_after_reading(first, args, Stdio::null())
    }

    fn run_after_reading(&self, first: &str, args: &[&str], input: Stdio) -> Output {
        self.command(first, args).stdin(input).output().unwrap()
    }

    /// As run(), killed if it has not ended within <limit>: None then.
    fn run_within(&self, limit: std::time::Duration, args: &[&str]) -> Option<Output> {
        let mut child = self
            .command("", args)
            .stdin(Stdio::null())
            .stdout(Stdio::piped())
            .stderr(Stdio::piped())
            .spawn()
            .unwrap();
        let started = std::time::Instant::now();
        while child.try_wait().unwrap().is_none() {
            if started.elapsed() > limit {
                let _ = child.kill();
                let _ = child.wait();
                return None;
            }
            std::thread::sleep(std::time::Duration::from_millis(10));
        }
        Some(child.wait_with_output().unwrap())
    }

    /// nova-theme with <args>, the shell running <first> before it.
    fn command(&self, first: &str, args: &[&str]) -> Command {
        let mut command = Command::new("/bin/sh");
        command
            .arg("-c")
            .arg(format!("{first}\nexec \"$0\" \"$@\""))
            .arg(env!("CARGO_BIN_EXE_nova-theme"))
            .args(args)
            .env_clear()
            .env("ROOT", &self.root)
            .env(
                "PATH",
                format!("{}:/usr/bin:/bin", self.root.join("bin").display()),
            )
            .env("HOME", self.root.join("home"))
            .env("NOVA_PATH", self.root.join("share"))
            .env("NOVA_SANDBOXED", self.root.join("bin/nova-sandboxed"))
            .env("XDG_RUNTIME_DIR", self.root.join("run"))
            .env("HYPRLAND_INSTANCE_SIGNATURE", "nova-theme-test");
        command
    }

    fn ok(&self, args: &[&str]) -> String {
        let out = self.run(args);
        assert!(
            out.status.success(),
            "nova-theme {args:?} failed: {}",
            String::from_utf8_lossy(&out.stderr)
        );
        String::from_utf8(out.stdout).unwrap()
    }

    fn state(&self) -> PathBuf {
        self.root.join("home/.local/state/nova")
    }

    fn background(&self) -> PathBuf {
        fs::read_link(self.state().join("current/background")).unwrap()
    }

    fn log(&self, stub: &str) -> String {
        fs::read_to_string(self.root.join(format!("{stub}.log"))).unwrap_or_default()
    }

    fn photo(&self, path: &str) -> PathBuf {
        self.photo_of(path, b"not really a jpeg")
    }

    fn photo_of(&self, path: &str, contents: &[u8]) -> PathBuf {
        let path = self.root.join("home/.config/nova/backgrounds").join(path);
        fs::create_dir_all(path.parent().unwrap()).unwrap();
        fs::write(&path, contents).unwrap();
        path
    }

    fn color(&self, key: &str) -> String {
        self.ok(&["color", key]).trim().to_owned()
    }

    /// The screens, as `hyprctl monitors -j` lists them: width, height and
    /// transform (1 and 3 are turned on their side).
    fn screens(&self, screens: &[(u32, u32, u32)]) {
        fs::write(self.root.join("monitors.json"), listed(screens)).unwrap();
    }

    /// The screens as they are once the next picture is saved: changed while
    /// a copy is drawn.
    fn screens_after_a_draw(&self, screens: &[(u32, u32, u32)]) {
        fs::write(self.root.join("monitors.next"), listed(screens)).unwrap();
    }

    /// current/background once it is no longer `shown`: a copy of Nova's
    /// wallpaper drawn and shown in the background, or the installed
    /// picture back in its place; and once every `sharpen` started in the
    /// background has ended. The one that changed it goes on to remove the
    /// copies no longer shown and tell the shell, and under load a check
    /// made the moment the background changed came before that (a copy
    /// still there that it was about to remove: sec-portal's nova-verify).
    fn background_after(&self, shown: &Path) -> PathBuf {
        for _ in 0..300 {
            let now = self.background();
            let lines = |log: &str| self.log(log).lines().count();
            if now != shown && lines("systemd-run-ended") == lines("systemd-run") {
                return now;
            }
            std::thread::sleep(std::time::Duration::from_millis(50));
        }
        panic!(
            "the background stayed {}, or a sharpen in the background did not end",
            shown.display()
        );
    }
}

/// Screens as `hyprctl monitors -j` lists them: width, height and transform.
fn listed(screens: &[(u32, u32, u32)]) -> String {
    let listed: Vec<String> = screens
        .iter()
        .enumerate()
        .map(|(id, (width, height, transform))| {
            format!(
                "{{\"id\": {id}, \"name\": \"DP-{id}\", \"width\": {width}, \
                 \"height\": {height}, \"activeWorkspace\": {{\"id\": 1}}, \
                 \"transform\": {transform}}}"
            )
        })
        .collect();
    format!("[{}]", listed.join(","))
}

/// A pipe at <path>, made by mkfifo.
fn mkfifo(path: &Path) {
    assert!(Command::new("/usr/bin/mkfifo")
        .arg(path)
        .status()
        .unwrap()
        .success());
}

/// A photo as the engine reads one: 64 by 36 pixels, the top five rows of
/// one color and the rest of another. A PPM, which the stand-in decoder
/// reads, behind a PNG's signature, which makes it a picture to nova-theme's
/// checks (the greeter's copy, the backdrop).
fn ppm(top: [u8; 3], rest: [u8; 3]) -> Vec<u8> {
    let mut bytes = b"\x89PNG\r\n\x1a\nP6\n64 36\n255\n".to_vec();
    for row in 0..36 {
        for _ in 0..64 {
            bytes.extend(if row < 5 { top } else { rest });
        }
    }
    bytes
}

const DUSK_PINK: [u8; 3] = [0xd0, 0x80, 0xb0];
const DEEP_BLUE: [u8; 3] = [0x20, 0x30, 0x60];
const PAPER: [u8; 3] = [0xf2, 0xee, 0xe2];
/// The adaptive theme's background with no photo to take one from.
const ADAPTIVE_OWN: &str = "#151926";

impl Drop for Sandbox {
    fn drop(&mut self) {
        // A `nova-theme sharpen` started on its own finishes first: it
        // takes its turn moments after it starts.
        std::thread::sleep(std::time::Duration::from_millis(300));
        let turn = fs::File::open(self.root.join("run/nova/sharpen.lock"));
        let _held = turn.as_ref().map(|file| file.lock());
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

#[test]
fn sets_a_theme_atomically_and_tells_the_shell() {
    let s = Sandbox::new();
    s.ok(&["set", "Tokyo Night"]);

    let theme = s.state().join("current/theme");
    assert!(fs::symlink_metadata(&theme)
        .unwrap()
        .file_type()
        .is_symlink());
    for file in [
        "colors.toml",
        "hyprland.lua",
        "gtk4.css",
        "foot.ini",
        "shell.toml",
        "backgrounds/nova.svg",
    ] {
        assert!(theme.join(file).is_file(), "missing {file}");
    }
    assert!(!theme.join("nova.svg").exists());
    assert_eq!(s.ok(&["current"]), "tokyo-night\n");
    assert_eq!(s.background(), theme.join("backgrounds/nova.svg"));
    assert!(s
        .log("nova-shell")
        .starts_with("-q background themeTransition "));
    assert_eq!(s.log("nova-theme-apply"), "\n");
    assert_eq!(s.log("nova-hook"), "theme-set tokyo-night\n");

    s.ok(&["set", "white"]);
    assert_eq!(fs::read_dir(s.state().join("rendered")).unwrap().count(), 1);
    assert!(s.ok(&["color", "background"]).starts_with("#ffffff"));
    // The old wordmark went with its render; the shell fades from a held copy.
    let held = s
        .log("nova-shell")
        .lines()
        .nth(1)
        .unwrap()
        .split(' ')
        .nth(3)
        .unwrap()
        .to_owned();
    assert!(held.ends_with("background-previous.svg"), "{held}");
    assert!(fs::read_to_string(held).unwrap().contains("#1a1b26"));
}

#[test]
fn refresh_renders_the_theme_again_only_when_a_template_changed() {
    let s = Sandbox::new();
    // No theme set: nothing to do.
    s.ok(&["refresh"]);
    assert_eq!(s.log("nova-theme-apply"), "");

    s.ok(&["set", "nord"]);
    s.ok(&["refresh"]);
    assert_eq!(
        s.log("nova-theme-apply").lines().count(),
        1,
        "refreshed a render up to date"
    );

    // An update brings a new template.
    let foot = s.root.join("share/templates/foot.ini.tpl");
    let mut text = fs::read_to_string(&foot).unwrap();
    text.push_str("# new in this update\n");
    fs::write(&foot, text).unwrap();
    s.ok(&["refresh"]);
    assert_eq!(s.log("nova-theme-apply").lines().count(), 2);
    let rendered = fs::read_to_string(s.state().join("current/theme/foot.ini")).unwrap();
    assert!(rendered.contains("# new in this update"));
    assert_eq!(s.ok(&["current"]), "nord\n");
    s.ok(&["refresh"]);
    assert_eq!(s.log("nova-theme-apply").lines().count(), 2);

    // A render from before Nova kept what it was made from is made again, once.
    fs::remove_file(s.state().join("current/theme/.made-from")).unwrap();
    s.ok(&["refresh"]);
    s.ok(&["refresh"]);
    assert_eq!(s.log("nova-theme-apply").lines().count(), 3);

    // A theme of the user's own, changed, is too.
    let mine = s.root.join("home/.config/nova/themes/nord");
    fs::create_dir_all(&mine).unwrap();
    fs::write(mine.join("btop.theme"), "theme[main_bg]=\"#000000\"\n").unwrap();
    s.ok(&["refresh"]);
    assert_eq!(s.log("nova-theme-apply").lines().count(), 4);
}

#[test]
fn a_link_to_a_file_that_is_gone_in_the_users_theme_does_not_stop_the_switch() {
    let s = Sandbox::new();
    let own = s
        .root
        .join("home/.config/nova/themes/tokyo-night/backgrounds");
    fs::create_dir_all(&own).unwrap();
    std::os::unix::fs::symlink("/nonexistent/photo.png", own.join("gone.png")).unwrap();
    s.ok(&["set", "tokyo-night"]);
    let theme = s.state().join("current/theme");
    assert!(theme.join("colors.toml").is_file());
    assert!(fs::symlink_metadata(theme.join("backgrounds/gone.png")).is_err());
}

// A theme's file that is a link could name any file of the user's: a
// downloaded theme whose shell.toml linked to the SSH key had the key copied
// into the theme in use, and from there into the login screen's mirror,
// which all can read (nova-theme-apply), and its gtk4.css into the GTK
// folder Flatpak apps are shown. A link in a theme is left out now, and the
// mirror's files are made from the palette (greeter-file).
#[test]
fn a_themes_link_to_a_secret_reaches_neither_the_theme_nor_the_login_screen() {
    let s = Sandbox::new();
    let key = s.root.join("home/.ssh/id_ed25519");
    fs::create_dir_all(key.parent().unwrap()).unwrap();
    fs::write(&key, "-----BEGIN OPENSSH PRIVATE KEY-----\nsecret\n").unwrap(); // nova-ci: fake
    let evil = s.root.join("home/.config/nova/themes/evil");
    fs::create_dir_all(&evil).unwrap();
    // lint-patterns: runnable a palette, data alone, never run
    fs::copy(
        Path::new(REPO).join("theme/palettes/nord/colors.toml"),
        evil.join("colors.toml"),
    )
    .unwrap();
    std::os::unix::fs::symlink("../../../../.ssh/id_ed25519", evil.join("shell.toml")).unwrap();
    std::os::unix::fs::symlink(&key, evil.join("gtk4.css")).unwrap();

    let out = s.run(&["set", "evil"]);
    assert!(
        out.status.success(),
        "{}",
        String::from_utf8_lossy(&out.stderr)
    );
    // Nova renders the two files the theme's links stood for.
    let theme = s.state().join("current/theme");
    for file in ["shell.toml", "gtk4.css"] {
        let made = fs::read_to_string(theme.join(file)).unwrap();
        assert!(!made.contains("PRIVATE KEY"), "{file}: {made}");
        assert!(!fs::symlink_metadata(theme.join(file)).unwrap().is_symlink());
    }
    let said = String::from_utf8_lossy(&out.stderr);
    assert!(
        said.contains("evil/shell.toml: a link, which is not followed here"),
        "{said}"
    );
    assert!(fs::read_to_string(theme.join("shell.toml"))
        .unwrap()
        .contains("[borders]"));

    // The login screen's files, from the palette.
    let colors = s.ok(&["greeter-file", "colors.toml"]);
    assert!(colors.contains("\nbackground = \"#2e3440\"\n"), "{colors}");
    assert!(colors.lines().skip(1).all(|l| l
        .split_once(" = \"")
        .is_some_and(|(_, v)| v.ends_with('"') && !v[..v.len() - 1].contains('"'))));
    assert_eq!(s.ok(&["greeter-file", "chromium.theme"]), "46,52,64\n");
    let shell = s.ok(&["greeter-file", "shell.toml"]);
    assert!(
        shell.contains("[borders]") && !shell.contains("PRIVATE KEY"),
        "{shell}"
    );
    assert_eq!(
        s.run(&["greeter-file", "id_ed25519"]).status.code(),
        Some(2)
    );
}

// home-manager, and stow with --no-folding, make each file of a user's
// theme a link into their dotfiles. A colors.toml that was one was listed,
// read through the link, but left out of the render: `set` said the theme
// had no colors.toml, or, over one of Nova's themes, drew Nova's colors. It
// is read through the link now, as the list reads it, and what is staged
// is the palette as nova-theme reads it, never the bytes the link names.
#[test]
fn a_colors_toml_that_is_a_link_is_read_through_it_as_the_list_reads_it() {
    let s = Sandbox::new();
    let dotfiles = s.root.join("home/dotfiles");
    fs::create_dir_all(&dotfiles).unwrap();
    fs::write(
        dotfiles.join("colors.toml"),
        "# mine\nbackground = \"#101010\"\nforeground = \"#eeeeee\"\naccent = \"#ff0000\"\n\
         -----BEGIN OPENSSH PRIVATE KEY-----\ntoken = \"hunter2\"\n", // nova-ci: fake
    )
    .unwrap();
    for theme in ["mine", "nord"] {
        let dir = s.root.join("home/.config/nova/themes").join(theme);
        fs::create_dir_all(&dir).unwrap();
        std::os::unix::fs::symlink(dotfiles.join("colors.toml"), dir.join("colors.toml")).unwrap();
    }
    let listed = s.ok(&["list", "--colors"]);
    for theme in ["mine", "nord"] {
        assert!(
            listed
                .lines()
                .any(|l| l == format!("{theme}\t#101010\t#eeeeee\t#ff0000")),
            "{listed}"
        );
    }
    for theme in ["mine", "nord"] {
        let out = s.run(&["set", theme]);
        let said = String::from_utf8_lossy(&out.stderr);
        assert!(out.status.success(), "set {theme}: {said}");
        assert!(!said.contains("a link"), "set {theme}: {said}");
        assert_eq!(s.color("background"), "#101010");
        assert_eq!(s.color("accent"), "#ff0000");
        let staged = s.state().join("current/theme/colors.toml");
        assert!(!fs::symlink_metadata(&staged).unwrap().is_symlink());
        let text = fs::read_to_string(&staged).unwrap();
        assert!(text.contains("\naccent = \"#ff0000\"\n"), "{text}");
        assert!(
            !text.contains("hunter2") && !text.contains("PRIVATE") && !text.contains("# mine"),
            "{text}"
        );
        // Rendered with it.
        let foot = fs::read_to_string(s.state().join("current/theme/foot.ini")).unwrap();
        assert!(foot.contains("\nbackground=101010\n"), "{foot}");
    }
}

// A palette was read with fs::read_to_string, its links followed, which
// waits for a writer when what it reads is a pipe: `color --file` on one
// never ended, and a theme's colors.toml that is a link, made to name one
// as `set` read it, held the theme's lock for good. It is read now as a
// regular file of 64 KiB at most, opened without waiting.
#[test]
fn a_palette_is_read_from_a_regular_file_never_a_pipe_and_of_64_kib_at_most() {
    let s = Sandbox::new();
    let limit = std::time::Duration::from_secs(2);
    let fifo = s.root.join("pipe.toml");
    mkfifo(&fifo);
    let out = s
        .run_within(
            limit,
            &["color", "--file", fifo.to_str().unwrap(), "background"],
        )
        .expect("color --file on a pipe was still waiting after 2 s");
    let said = String::from_utf8_lossy(&out.stderr);
    assert!(
        !out.status.success() && said.contains("pipe.toml: not a regular file"),
        "{said}"
    );

    let big = s.root.join("big.toml");
    let mut text = "background = \"#101010\"\n".to_owned();
    while text.len() <= 64 << 10 {
        text.push_str("# a comment, as long as a palette never is\n");
    }
    fs::write(&big, &text).unwrap();
    let out = s.run(&["color", "--file", big.to_str().unwrap(), "background"]);
    let said = String::from_utf8_lossy(&out.stderr);
    assert!(
        !out.status.success() && said.contains("big.toml: larger than 65536 bytes"),
        "{said}"
    );
    let fits = s.root.join("fits.toml");
    fs::write(&fits, &text[..64 << 10]).unwrap();
    assert_eq!(
        s.ok(&["color", "--file", fits.to_str().unwrap(), "background"]),
        "#101010\n"
    );

    // A theme whose colors.toml is a link to a pipe holds up neither `set`
    // nor the list.
    let mine = s.root.join("home/.config/nova/themes/mine");
    fs::create_dir_all(&mine).unwrap();
    std::os::unix::fs::symlink(&fifo, mine.join("colors.toml")).unwrap();
    for args in [&["set", "mine"][..], &["list", "--colors"]] {
        assert!(
            s.run_within(limit, args).is_some(),
            "{args:?} was still waiting after 2 s"
        );
    }
}

// A palette read through a link (`--file`, a theme's colors.toml) was
// opened before it was checked: a pipe or a device it named was opened, if
// without waiting, and opening a device can wake a GPU asleep
// (/dev/nvidia0). It is checked as a place (O_PATH) first now, and opened
// only as the regular file it is. A writer waiting on a pipe shows it: an
// open for reading wakes it.
#[test]
fn a_pipe_or_device_a_palette_names_is_never_opened() {
    let s = Sandbox::new();
    let fifo = s.root.join("pipe.toml");
    mkfifo(&fifo);
    let woken = s.root.join("woken");
    let mut writer = Command::new("/bin/sh")
        .arg("-c")
        .arg("exec 3>\"$0\"; : >\"$1\"")
        .arg(&fifo)
        .arg(&woken)
        .spawn()
        .unwrap();
    let link = s.root.join("link.toml");
    std::os::unix::fs::symlink(&fifo, &link).unwrap();
    let outs: Vec<Output> = [&fifo, &link]
        .iter()
        .map(|named| s.run(&["color", "--file", named.to_str().unwrap(), "background"]))
        .collect();
    std::thread::sleep(std::time::Duration::from_millis(300));
    let opened = woken.exists();
    // The writer let go, whatever came: the pipe opened for reading here
    // (without waiting, O_NONBLOCK).
    {
        use std::os::unix::fs::OpenOptionsExt;
        let _reader = fs::OpenOptions::new()
            .read(true)
            .custom_flags(0o4000)
            .open(&fifo)
            .unwrap();
        writer.wait().unwrap();
    }
    assert!(!opened, "the pipe was opened for reading");
    for out in outs {
        let said = String::from_utf8_lossy(&out.stderr);
        assert!(
            !out.status.success() && said.contains("not a regular file"),
            "{said}"
        );
    }
    // A device: refused as one, by what it is.
    let out = s.run(&["color", "--file", "/dev/null", "background"]);
    let said = String::from_utf8_lossy(&out.stderr);
    assert!(said.contains("/dev/null: not a regular file"), "{said}");
}

// A user's template is listed as a file, and read later: one made a pipe
// meanwhile held `set`, and the theme's lock, for good (fs::read_to_string
// waits for a writer). It is read as the regular file it is now, of 1 MiB
// at most.
#[test]
fn a_template_is_read_as_a_regular_file_never_a_pipe() {
    let s = Sandbox::new();
    let dir = s.root.join("render");
    fs::create_dir_all(&dir).unwrap();
    fs::write(dir.join("colors.toml"), "background = \"#101010\"\n").unwrap();
    let fifo = s.root.join("pipe.css.tpl");
    mkfifo(&fifo);
    let out = s
        .run_within(
            std::time::Duration::from_secs(2),
            &["render", dir.to_str().unwrap(), fifo.to_str().unwrap()],
        )
        .expect("render was still waiting on a pipe after 2 s");
    let said = String::from_utf8_lossy(&out.stderr);
    assert!(
        !out.status.success() && said.contains("pipe.css.tpl: not a regular file"),
        "{said}"
    );
    let big = s.root.join("big.css.tpl");
    fs::write(&big, vec![b'x'; (1 << 20) + 1]).unwrap();
    let out = s.run(&["render", dir.to_str().unwrap(), big.to_str().unwrap()]);
    let said = String::from_utf8_lossy(&out.stderr);
    assert!(
        said.contains("big.css.tpl: larger than 1048576 bytes"),
        "{said}"
    );
    let fine = s.root.join("fine.css.tpl");
    fs::write(&fine, "a { color: {{ background }}; }").unwrap();
    s.ok(&["render", dir.to_str().unwrap(), fine.to_str().unwrap()]);
    assert_eq!(
        fs::read_to_string(dir.join("fine.css")).unwrap(),
        "a { color: #101010; }"
    );
}

// A colors.toml that is a link to no regular file (a dotfile manager's
// file moved away, a pipe, a folder) was passed over without a word: a
// theme of the user's was missing from the list, and one over Nova's drew
// Nova's colors. The list and `set` say so now.
#[test]
fn a_colors_toml_linked_to_no_regular_file_is_said_to_be_left_out() {
    let s = Sandbox::new();
    let themes = s.root.join("home/.config/nova/themes");
    let fifo = s.root.join("pipe.toml");
    mkfifo(&fifo);
    let folder = s.root.join("a-folder");
    fs::create_dir_all(&folder).unwrap();
    for (theme, target) in [
        ("mine", fifo),
        ("nord", s.root.join("moved/colors.toml")),
        ("other", folder),
    ] {
        fs::create_dir_all(themes.join(theme)).unwrap();
        std::os::unix::fs::symlink(&target, themes.join(theme).join("colors.toml")).unwrap();
    }
    let limit = std::time::Duration::from_secs(2);
    let listed = s
        .run_within(limit, &["list"])
        .expect("list was still waiting after 2 s");
    let said = String::from_utf8_lossy(&listed.stderr);
    for theme in ["mine", "nord", "other"] {
        assert!(
            said.contains(&format!(
                "themes/{theme}/colors.toml: a link to no regular file"
            )),
            "{said}"
        );
    }
    let names = String::from_utf8_lossy(&listed.stdout);
    assert!(names.lines().any(|l| l == "nord"), "{names}");
    assert!(
        !names.lines().any(|l| l == "mine" || l == "other"),
        "{names}"
    );

    let out = s.run(&["set", "nord"]);
    let said = String::from_utf8_lossy(&out.stderr);
    assert!(out.status.success(), "{said}");
    assert!(
        said.contains("themes/nord/colors.toml: a link to no regular file"),
        "{said}"
    );
    assert_eq!(s.color("background"), "#2e3440");
    let out = s
        .run_within(limit, &["set", "mine"])
        .expect("set was still waiting after 2 s");
    let said = String::from_utf8_lossy(&out.stderr);
    assert!(!out.status.success(), "{said}");
    assert!(
        said.contains("themes/mine/colors.toml: a link to no regular file")
            && said.contains("has no colors.toml"),
        "{said}"
    );
}

// A theme folder named with 252 bytes or more had a preview whose name
// (`<theme>.svg`) no file can have: previews() failed, and the picker with
// it, for every theme. A theme's name is 128 characters at most; a folder
// with a longer one is left out, with a word.
#[test]
fn a_theme_named_past_the_longest_name_is_left_out_and_the_picker_opens() {
    let s = Sandbox::new();
    let long = "a".repeat(252);
    let mine = s.root.join("home/.config/nova/themes").join(&long);
    fs::create_dir_all(&mine).unwrap();
    // lint-patterns: runnable a palette, data alone, never run
    fs::copy(
        s.root.join("share/themes/nord/colors.toml"),
        mine.join("colors.toml"),
    )
    .unwrap();
    let picked = s.run(&["pick"]);
    let said = String::from_utf8_lossy(&picked.stderr);
    assert!(said.contains("the shell did not open the picker"), "{said}");
    assert!(
        said.contains(&format!(
            "themes/{long}: left out: a theme's name is 128 characters at most, not 252"
        )),
        "{said}"
    );
    assert!(s.state().join("theme-previews/nord.svg").is_file());
    assert!(s.log("nova-shell").contains("image-picker open"));
    assert!(!s.ok(&["list"]).lines().any(|l| l == long));
    let out = s.run(&["set", &long]);
    assert_eq!(out.status.code(), Some(2));
    assert!(String::from_utf8_lossy(&out.stderr).contains("128 characters at most"));
}

#[test]
fn rejects_bad_and_unknown_names() {
    let s = Sandbox::new();
    assert_eq!(s.run(&["set", "../x"]).status.code(), Some(2));
    assert_eq!(s.run(&["set", "nope"]).status.code(), Some(1));
    assert_eq!(s.run(&["frobnicate"]).status.code(), Some(2));
    assert!(!s.state().join("current/theme").exists());
}

#[test]
fn a_shared_photo_follows_theme_switches_until_a_theme_picks_its_own() {
    let s = Sandbox::new();
    let photo = s.photo("mountain.jpg");
    s.ok(&["set", "white"]);
    s.ok(&["bg", "set", photo.to_str().unwrap()]);
    assert_eq!(s.background(), photo);

    s.ok(&["set", "nord"]);
    assert_eq!(s.background(), photo);

    // Nord picks its own wordmark; white keeps the photo.
    let wordmark = s.state().join("current/theme/backgrounds/nova.svg");
    s.ok(&["bg", "set", wordmark.to_str().unwrap()]);
    s.ok(&["set", "white"]);
    assert_eq!(s.background(), photo);
    s.ok(&["set", "nord"]);
    assert_eq!(s.background(), wordmark);
    assert!(fs::read_to_string(&wordmark).unwrap().contains("#2e3440"));
}

#[test]
fn a_per_theme_photo_stays_with_its_theme() {
    let s = Sandbox::new();
    let photo = s.photo("white/snow.png");
    s.ok(&["set", "white"]);
    s.ok(&["bg", "set", photo.to_str().unwrap()]);
    s.ok(&["set", "nord"]);
    assert_eq!(
        s.background(),
        s.state().join("current/theme/backgrounds/nova.svg")
    );
    s.ok(&["set", "white"]);
    assert_eq!(s.background(), photo);
}

#[test]
fn lists_and_cycles_backgrounds() {
    let s = Sandbox::new();
    let a = s.photo("a.jpg");
    let b = s.photo("b.webp");
    s.photo("notes.txt");
    s.ok(&["set", "white"]);

    let wordmark = s.state().join("current/theme/backgrounds/nova.svg");
    let listed = s.ok(&["bg", "list"]);
    assert_eq!(
        listed,
        format!("{}\n{}\n{}\n", wordmark.display(), a.display(), b.display())
    );

    s.ok(&["bg", "next"]);
    assert_eq!(s.background(), a);
    s.ok(&["bg", "next"]);
    assert_eq!(s.background(), b);
    s.ok(&["bg", "next"]);
    assert_eq!(s.background(), wordmark);
    assert!(
        s.log("nova-theme-apply")
            .lines()
            .filter(|l| *l == "greeter")
            .count()
            == 3
    );
    assert!(
        s.run(&[
            "bg",
            "set",
            s.root
                .join("home/.config/nova/backgrounds/notes.txt")
                .to_str()
                .unwrap()
        ])
        .status
        .code()
            == Some(1)
    );
}

#[test]
fn resolves_colors_with_fallbacks() {
    let s = Sandbox::new();
    let file = s.root.join("share/themes/white/colors.toml");
    let file = file.to_str().unwrap();
    assert_eq!(s.ok(&["color", "--file", file, "accent"]), "#575757\n");
    assert_eq!(
        s.ok(&["color", "--file", file, "nope", "accent"]),
        "#575757\n"
    );
    assert_eq!(
        s.ok(&["color", "--file", file, "nope", "#123456"]),
        "#123456\n"
    );
    assert_eq!(
        s.run(&["color", "--file", file, "nope"]).status.code(),
        Some(1)
    );
    assert!(s
        .ok(&["color", "--file", file, "--all"])
        .contains("mode\tlight\n"));
    assert_eq!(s.ok(&["mix", "#000000", "#ffffff", "43%"]), "#6e6e6e\n");
}

#[test]
fn lists_themes_with_their_colors() {
    let s = Sandbox::new();
    let names = s.ok(&["list"]);
    let colored = s.ok(&["list", "--colors"]);
    assert_eq!(names.lines().count(), colored.lines().count());
    assert!(
        colored
            .lines()
            .any(|l| l == "white\t#ffffff\t#121212\t#575757"),
        "{colored}"
    );
    // The user's palette wins over Nova's.
    let mine = s.root.join("home/.config/nova/themes/white");
    fs::create_dir_all(&mine).unwrap();
    fs::write(
        mine.join("colors.toml"),
        "background = \"#101010\"\nforeground = \"#fafafa\"\naccent = \"#ff0000\"\n",
    )
    .unwrap();
    assert!(s
        .ok(&["list", "--colors"])
        .lines()
        .any(|l| l == "white\t#101010\t#fafafa\t#ff0000"));
}

#[test]
fn the_adaptive_theme_takes_its_colors_from_the_background() {
    let s = Sandbox::new();
    s.ok(&["set", "adaptive"]);
    assert_eq!(s.color("background"), ADAPTIVE_OWN);

    // A new background is the theme set again, with the photo's colors.
    let dusk = s.photo_of("dusk.png", &ppm(DUSK_PINK, DEEP_BLUE));
    s.ok(&["bg", "set", dusk.to_str().unwrap()]);
    assert_eq!(s.background(), dusk);
    assert_eq!(s.ok(&["current"]), "adaptive\n");
    let from_dusk = s.color("background");
    assert_ne!(from_dusk, ADAPTIVE_OWN);
    assert_eq!(s.color("mode"), "dark");
    assert_eq!(s.color("adaptive"), "auto");
    let theme = s.state().join("current/theme");
    let colors = fs::read_to_string(theme.join("colors.toml")).unwrap();
    assert!(colors.contains(dusk.to_str().unwrap()), "{colors}");
    // The border runs between the photo's two colors.
    let hyprland = fs::read_to_string(theme.join("hyprland.lua")).unwrap();
    assert!(
        hyprland.contains("local focused = { colors = { \"#"),
        "{hyprland}"
    );
    // The shell is told of the photo and the colors in one step, and every
    // app is themed again.
    let shell = s.log("nova-shell");
    let last = shell.lines().last().unwrap();
    assert!(last.starts_with("-q background themeTransition "), "{last}");
    assert!(last.contains(dusk.to_str().unwrap()), "{last}");
    assert_eq!(s.log("nova-theme-apply"), "\n\n");

    // A pale photo makes it a light theme.
    let paper = s.photo_of("paper.png", &ppm(PAPER, PAPER));
    s.ok(&["bg", "set", paper.to_str().unwrap()]);
    assert_eq!(s.color("mode"), "light");
    let from_paper = s.color("background");
    assert_ne!(from_paper, from_dusk);

    // Another theme keeps its own colors with that photo behind it, and
    // the list shows the adaptive theme as the photo would make it.
    s.ok(&["set", "nord"]);
    assert_eq!(s.color("background"), "#2e3440");
    assert_eq!(s.background(), paper);
    let listed = s.ok(&["list", "--colors"]);
    let adaptive = listed
        .lines()
        .find(|l| l.starts_with("adaptive\t"))
        .unwrap();
    assert_eq!(adaptive.split('\t').nth(1), Some(from_paper.as_str()));
    s.ok(&["set", "adaptive"]);
    assert_eq!(s.color("background"), from_paper);
}

#[test]
fn the_adaptive_theme_is_kept_dark_or_light_when_that_is_chosen() {
    let s = Sandbox::new();
    let paper = s.photo_of("paper.png", &ppm(PAPER, PAPER));
    s.ok(&["set", "nord"]);
    s.ok(&["bg", "set", paper.to_str().unwrap()]);
    // Not an adaptive theme: nothing to print, and the choice is kept for one.
    assert_eq!(s.run(&["adaptive"]).status.code(), Some(1));
    assert_eq!(s.run(&["adaptive", "dim"]).status.code(), Some(2));

    s.ok(&["set", "adaptive"]);
    assert_eq!(s.ok(&["adaptive"]), "auto\n");
    assert_eq!(s.color("mode"), "light");
    let light = s.color("background");

    // Chosen dark, the theme is set again, dark on the same pale photo.
    s.ok(&["adaptive", "dark"]);
    assert_eq!(s.ok(&["adaptive"]), "dark\n");
    assert_eq!(s.color("mode"), "dark");
    assert_ne!(s.color("background"), light);
    let transitions = s.log("nova-shell").matches("themeTransition").count();

    // It stays dark across a switch away and back, and the list shows it so.
    s.ok(&["set", "nord"]);
    s.ok(&["adaptive", "dark"]);
    assert_eq!(
        s.log("nova-shell").matches("themeTransition").count(),
        transitions + 1
    );
    s.ok(&["set", "adaptive"]);
    assert_eq!(s.color("mode"), "dark");

    s.ok(&["adaptive", "auto"]);
    assert_eq!(s.color("mode"), "light");
    assert_eq!(s.color("background"), light);
}

#[test]
fn the_adaptive_theme_keeps_its_own_colors_without_a_photo_it_can_read() {
    let s = Sandbox::new();
    let broken = s.photo("broken.jpg");
    s.ok(&["set", "adaptive"]);
    let out = s.run(&["bg", "set", broken.to_str().unwrap()]);
    assert!(out.status.success());
    assert!(String::from_utf8_lossy(&out.stderr).contains("keeps the colors it came with"));
    assert_eq!(s.color("background"), ADAPTIVE_OWN);
    assert_eq!(s.background(), broken);

    // Its own wordmark is drawn in its colors, so it is not read for them.
    let wordmark = s.state().join("current/theme/backgrounds/nova.svg");
    s.ok(&["bg", "set", wordmark.to_str().unwrap()]);
    assert_eq!(s.color("background"), ADAPTIVE_OWN);
    assert!(fs::read_to_string(&wordmark)
        .unwrap()
        .contains(ADAPTIVE_OWN));
}

// The adaptive theme's colors are mirrored for the login screen, which all
// can read: its photo is reached through no link an app could have made. One
// an app turned into a link to a picture of the user's own gives none of its
// colors; the theme keeps the ones it came with.
#[test]
fn the_adaptive_theme_takes_no_colors_through_a_link_an_app_made() {
    let s = Sandbox::new();
    let shown = s.root.join("home/Pictures/Wallpapers/dusk.png");
    fs::create_dir_all(shown.parent().unwrap()).unwrap();
    fs::write(&shown, ppm(DUSK_PINK, DEEP_BLUE)).unwrap();
    s.ok(&["set", "adaptive"]);
    s.ok(&["bg", "set", shown.to_str().unwrap()]);
    let dusk = s.color("background");
    assert_ne!(dusk, ADAPTIVE_OWN);

    let secret = s.root.join("home/private/paper.png");
    fs::create_dir_all(secret.parent().unwrap()).unwrap();
    fs::write(&secret, ppm(PAPER, PAPER)).unwrap();
    fs::remove_file(&shown).unwrap();
    std::os::unix::fs::symlink(&secret, &shown).unwrap();
    let out = s.run(&["set", "adaptive"]);
    assert!(out.status.success());
    let said = String::from_utf8_lossy(&out.stderr);
    assert!(
        said.contains("dusk.png: a link, which is not followed here"),
        "{said}"
    );
    assert_eq!(s.color("background"), ADAPTIVE_OWN);
}

// The adaptive theme's colors, kept from its photo, were kept in ~/.cache,
// where a Flatpak app given `xdg-cache` may write. One that wrote
// `accent = "x/e #"` there made adwaita-folders.sed `s/#62a0ea/x/e #/gI`, and
// sed's e flag runs the line as a command (nova-theme-apply's accent_icons
// runs it over Adwaita's icons). They are kept in Nova's state folder now, and
// what is read back is used only when it holds colors alone
// (adaptive::is_kept): any other is made again from the photo.
#[test]
fn the_adaptive_theme_takes_no_command_from_the_colors_it_keeps() {
    let s = Sandbox::new();
    let dusk = s.photo_of("dusk.png", &ppm(DUSK_PINK, DEEP_BLUE));
    s.ok(&["set", "adaptive"]);
    s.ok(&["bg", "set", dusk.to_str().unwrap()]);
    let accent = s.color("accent");
    let sed_accent = || {
        let sed = fs::read_to_string(s.state().join("current/theme/adwaita-folders.sed")).unwrap();
        let line = sed
            .lines()
            .find(|l| l.starts_with("s/#62a0ea/"))
            .unwrap()
            .to_owned();
        let color = line["s/#62a0ea/".len()..]
            .strip_suffix("/gI")
            .map(str::to_owned);
        assert!(
            color.as_deref().is_some_and(|c| c.len() == 7
                && c.starts_with('#')
                && c[1..].bytes().all(|b| b.is_ascii_hexdigit())),
            "{line}"
        );
        color.unwrap()
    };
    assert_eq!(sed_accent(), accent);

    // The name they are kept by, wherever they are kept.
    let cache = s.root.join("home/.cache/nova/adaptive");
    let state = s.state().join("adaptive-colors");
    let kept = [&cache, &state]
        .iter()
        .filter_map(|dir| fs::read_dir(dir).ok())
        .flatten()
        .flatten()
        .map(|e| e.file_name())
        .next()
        .expect("the photo's colors are kept");
    let tampered = "adaptive = \"auto\"\nmode = \"dark\"\nbackground = \"#151926\"\n\
                    foreground = \"#e0e0e0\"\naccent = \"x/e #\"\n";

    // Written in ~/.cache, they are not read.
    fs::create_dir_all(&cache).unwrap();
    fs::write(cache.join(&kept), tampered).unwrap();
    s.ok(&["set", "adaptive"]);
    assert_eq!(sed_accent(), accent);
    assert_eq!(s.color("accent"), accent);

    // Written where they are kept, colors that are not colors alone are made
    // again from the photo, over what was written.
    fs::create_dir_all(&state).unwrap();
    fs::write(state.join(&kept), tampered).unwrap();
    s.ok(&["set", "adaptive"]);
    assert_eq!(sed_accent(), accent);
    assert_eq!(s.color("accent"), accent);
    let again = fs::read_to_string(state.join(&kept)).unwrap();
    assert!(!again.contains("x/e"), "{again}");
}

#[test]
fn prints_the_palette_a_photo_gives() {
    let s = Sandbox::new();
    let dusk = s.photo_of("dusk.png", &ppm(DUSK_PINK, DEEP_BLUE));
    let auto = s.ok(&["palette", dusk.to_str().unwrap()]);
    assert!(auto.contains("mode = \"dark\"\n") && auto.contains("adaptive = \"auto\"\n"));
    assert!(auto.contains("\naccent = \"#") && auto.contains("\nbright_cyan = \"#"));
    let light = s.ok(&["palette", dusk.to_str().unwrap(), "light"]);
    assert!(light.contains("mode = \"light\"\n") && light.contains("adaptive = \"light\"\n"));
    assert_eq!(
        s.run(&["palette", dusk.to_str().unwrap(), "dim"])
            .status
            .code(),
        Some(2)
    );
    assert_eq!(
        s.run(&["palette", "/nonexistent.png"]).status.code(),
        Some(1)
    );
}

// What vipsthumbnail writes as a sample (the adaptive theme's colors, the
// bar's shade, the lock's backdrop) is read as thumbnails are
// (fsutil::read_decoded): a link to another picture, a pipe, or a file a
// byte over 8 MiB gives no colors, and none of them holds the command up.
#[test]
fn a_sample_is_what_vips_wrote_through_no_link_never_a_pipe_and_of_8_mib_at_most() {
    let s = Sandbox::new();
    let other = s.root.join("home/other.ppm");
    fs::write(&other, &ppm(PAPER, PAPER)[8..]).unwrap();
    fs::write(
        s.root.join("bin/vipsthumbnail"),
        format!(
            "#!/bin/sh\nimage=$1\nwhile [ $# -gt 1 ]; do shift; done\nout=${{1%%\\[*}}\n\
             case $image in\n\
             *link.png) /usr/bin/ln -s {} \"$out\" ;;\n\
             *pipe.png) /usr/bin/mkfifo \"$out\" ;;\n\
             *huge.png) {{ printf 'P6\\n2048 1366\\n255\\n'; /usr/bin/head -c 8392704 /dev/zero; }} >\"$out\" ;;\n\
             *) /usr/bin/tail -c +9 \"$image\" >\"$out\" ;;\n\
             esac\n",
            other.display()
        ),
    )
    .unwrap();
    let fine = s.photo_of("fine.png", &ppm(DUSK_PINK, DEEP_BLUE));
    assert!(s
        .ok(&["palette", fine.to_str().unwrap()])
        .contains("\naccent = \"#"));
    for name in ["link.png", "pipe.png", "huge.png"] {
        let photo = s.photo_of(name, &ppm(DUSK_PINK, DEEP_BLUE));
        let out = s
            .run_within(
                std::time::Duration::from_secs(2),
                &["palette", photo.to_str().unwrap()],
            )
            .unwrap_or_else(|| panic!("{name}: still waiting after 2 s"));
        let said = String::from_utf8_lossy(&out.stderr);
        assert!(!out.status.success(), "{name}: {said}");
        assert!(said.contains("sample.ppm: "), "{name}: {said}");
    }
}

#[test]
fn picks_the_ink_and_shade_of_a_see_through_bar() {
    let s = Sandbox::new();
    // Nothing behind the bar yet: the theme's text, unshaded.
    assert_eq!(
        s.ok(&["bar", "top", "40", "1920x1080", "#d8dee9", "#2e3440"]),
        "#d8dee9 #2e3440 0.00\n"
    );

    // A pale sky over deep water. The top 40 of 1080 pixels are the sky.
    let photo = s.photo_of("lake.png", &ppm(PAPER, DEEP_BLUE));
    s.ok(&["set", "nord"]);
    s.ok(&["bg", "set", photo.to_str().unwrap()]);
    assert_eq!(
        s.ok(&["bar", "top", "40", "1920x1080", "#d8dee9", "#2e3440"]),
        "#2e3440 #d8dee9 0.00\n"
    );
    assert_eq!(
        s.ok(&["bar", "bottom", "40", "1920x1080", "#d8dee9", "#2e3440"]),
        "#d8dee9 #2e3440 0.00\n"
    );
    // Down the side it is mostly water, with the sky at its top: the theme's
    // text still, and a shade for where the sky is.
    let left = s.ok(&["bar", "left", "40", "1920x1080", "#d8dee9", "#2e3440"]);
    let fields: Vec<&str> = left.split_whitespace().collect();
    assert_eq!(fields[..2], ["#d8dee9", "#2e3440"]);
    assert!(fields[2].parse::<f64>().unwrap() > 0.0, "{left}");

    for bad in [
        ["bar", "middle", "40", "1920x1080", "#d8dee9", "#2e3440"],
        ["bar", "top", "40", "1920", "#d8dee9", "#2e3440"],
        ["bar", "top", "40", "1920x1080", "d8dee9", "#2e3440"],
    ] {
        assert_eq!(s.run(&bad).status.code(), Some(2), "{bad:?}");
    }
}

#[test]
fn the_lock_backdrop_follows_the_background() {
    let s = Sandbox::new();
    let backdrop = s.state().join("current/backdrop.ppm");
    // nova-theme-apply notes whether the backdrop is there when it runs: the
    // greeter's mirror copies it.
    let apply = s.root.join("bin/nova-theme-apply");
    fs::write(
        &apply,
        format!(
            "#!/bin/sh\n[ -f '{}' ] && echo \"$* backdrop\" >> '{}/nova-theme-apply.log' || echo \"$* none\" >> '{}/nova-theme-apply.log'\n",
            backdrop.display(),
            s.root.display(),
            s.root.display()
        ),
    )
    .unwrap();

    // The theme's own wordmark, which Nova reaches through its own
    // current/theme link, has its backdrop made, and is the greeter's copy.
    s.ok(&["set", "nord"]);
    assert!(s
        .background()
        .ends_with("current/theme/backgrounds/nova.svg"));
    assert!(backdrop.exists());
    assert_eq!(s.log("nova-theme-apply"), " backdrop\n");
    let link = s.state().join("current/background");
    let copy = s.ok(&["greeter-copy", link.to_str().unwrap()]);
    assert!(copy.contains("<svg"), "{copy}");

    // A photo set as the background has its backdrop made before the
    // greeter's mirror is: the photo, blurred, its contrast taken down.
    let dusk = s.photo_of("dusk.png", &ppm(DUSK_PINK, DEEP_BLUE));
    s.ok(&["bg", "set", dusk.to_str().unwrap()]);
    assert_eq!(
        s.log("nova-theme-apply").lines().last(),
        Some("greeter backdrop")
    );
    let bytes = fs::read(&backdrop).unwrap();
    // A PPM, its header marked with what it is made of.
    let head = bytes.windows(5).position(|w| w == b"\n255\n").unwrap() + 5;
    let header = String::from_utf8_lossy(&bytes[..head]);
    assert!(header.starts_with("P6\n# nova-backdrop "), "{header}");
    assert!(header.ends_with("\n64 36\n255\n"), "{header}");
    let pixels = &bytes[head..];
    assert_eq!(pixels.len(), 64 * 36 * 3);
    // The middle of the bottom row is deep blue, a little lifted; the first
    // blue row, under the five of pink, is a blend of the two.
    let at = |x: usize, y: usize| &pixels[(y * 64 + x) * 3..(y * 64 + x) * 3 + 3];
    let lifted = |v: u8| ((f32::from(v) - 127.5) * 0.92 + 127.5).round() as u8;
    assert_eq!(at(32, 35), [lifted(0x20), lifted(0x30), lifted(0x60)]);
    let seam = at(32, 5);
    assert!(seam[0] > lifted(0x20) && seam[0] < lifted(0xd0), "{seam:?}");

    // Another theme with the same photo leaves it as it is: it is made of
    // that photo already.
    let made = fs::metadata(&backdrop).unwrap().modified().unwrap();
    s.ok(&["set", "gruvbox"]);
    assert_eq!(fs::metadata(&backdrop).unwrap().modified().unwrap(), made);

    // The adaptive theme, set with the photo, makes it too.
    fs::remove_file(&backdrop).unwrap();
    s.ok(&["set", "adaptive"]);
    assert!(backdrop.exists());

    // refresh makes a missing one again (the first login after an update
    // from a Nova without backdrops) and has the greeter mirror it, and
    // leaves one up to date alone.
    fs::remove_file(&backdrop).unwrap();
    let applied = s.log("nova-theme-apply").lines().count();
    s.ok(&["refresh"]);
    let made = fs::metadata(&backdrop).unwrap().modified().unwrap();
    assert_eq!(
        s.log("nova-theme-apply")
            .lines()
            .skip(applied)
            .collect::<Vec<_>>(),
        ["greeter backdrop"]
    );
    s.ok(&["refresh"]);
    assert_eq!(fs::metadata(&backdrop).unwrap().modified().unwrap(), made);
    assert_eq!(s.log("nova-theme-apply").lines().count(), applied + 1);

    // nova-theme backdrop makes it whatever is there, and mirrors it.
    s.ok(&["backdrop"]);
    assert_eq!(
        s.log("nova-theme-apply").lines().last(),
        Some("greeter backdrop")
    );
    assert_eq!(s.log("nova-theme-apply").lines().count(), applied + 2);

    // The photo changed in place is another picture: refresh makes it again.
    std::thread::sleep(std::time::Duration::from_millis(20));
    fs::write(&dusk, ppm(DEEP_BLUE, DUSK_PINK)).unwrap();
    s.ok(&["refresh"]);
    let bytes = fs::read(&backdrop).unwrap();
    let bottom = &bytes[bytes.len() - 3..];
    assert_eq!(bottom, [lifted(0xd0), lifted(0x80), lifted(0xb0)]);
    assert_eq!(s.log("nova-theme-apply").lines().count(), applied + 3);

    // A picture that cannot be read takes the old backdrop away with it,
    // rather than leave the lock showing another picture.
    let broken = s.photo("broken.jpg");
    s.ok(&["bg", "set", broken.to_str().unwrap()]);
    assert!(!backdrop.exists());
}

/// <path> last changed 90 days ago, past the age old thumbnails go at.
fn aged_90_days(path: &Path) {
    let then = std::time::SystemTime::now() - std::time::Duration::from_secs(90 * 24 * 60 * 60);
    fs::File::options()
        .write(true)
        .open(path)
        .unwrap()
        .set_modified(then)
        .unwrap();
}

/// What a folder of the user's holds, old, and named as Nova names files too.
const PRECIOUS: [&str; 6] = [
    ".bashrc",
    "thesis.odt",
    "0123456789abcdef.jpg",
    "nord.svg",
    "gone.svg",
    "sub/inner.txt",
];

/// A folder of the user's at <name> in the home, holding PRECIOUS.
fn users_folder(s: &Sandbox, name: &str) -> PathBuf {
    let dir = s.root.join("home").join(name);
    fs::create_dir_all(dir.join("sub")).unwrap();
    for file in PRECIOUS {
        fs::write(dir.join(file), "precious").unwrap();
        aged_90_days(&dir.join(file));
    }
    dir
}

/// <dir> holds PRECIOUS as users_folder left it, and nothing else.
fn untouched(dir: &Path) {
    for file in PRECIOUS {
        let path = dir.join(file);
        assert_eq!(
            fs::read_to_string(&path).ok().as_deref(),
            Some("precious"),
            "{} was deleted or written over",
            path.display()
        );
    }
    let mut names: Vec<String> = fs::read_dir(dir)
        .unwrap()
        .map(|e| e.unwrap().file_name().to_string_lossy().into_owned())
        .collect();
    names.sort();
    assert_eq!(
        names,
        [
            ".bashrc",
            "0123456789abcdef.jpg",
            "gone.svg",
            "nord.svg",
            "sub",
            "thesis.odt"
        ],
        "{} has files Nova wrote",
        dir.display()
    );
}

/// The folder <name> Nova keeps its files in, ~/.cache/nova's or its state
/// folder's, whichever it made: a folder, not a link.
fn kept_in(s: &Sandbox, name: &str) -> PathBuf {
    [s.root.join("home/.cache/nova"), s.state()]
        .iter()
        .map(|above| above.join(name))
        .find(|dir| fs::symlink_metadata(dir).is_ok_and(|m| m.is_dir()))
        .unwrap_or_else(|| panic!("no folder {name} was made"))
}

// A Flatpak app given `xdg-cache` may write in ~/.cache. One that made
// ~/.cache/nova/theme-previews, or ~/.cache/nova itself, a link to a folder of
// the user's had the theme picker (a right double-click on the desktop)
// delete every file in it that was no preview. No link is followed there,
// and only a preview of a theme no longer listed is ever removed.
#[test]
fn the_theme_picker_deletes_nothing_through_a_link_at_its_previews() {
    let s = Sandbox::new();
    s.ok(&["set", "nord"]);
    let cache = s.root.join("home/.cache/nova");
    fs::create_dir_all(&cache).unwrap();
    let documents = users_folder(&s, "Documents");
    std::os::unix::fs::symlink(&documents, cache.join("theme-previews")).unwrap();
    s.run(&["pick"]);
    untouched(&documents);

    // ~/.cache/nova a link to a folder with a theme-previews of the user's.
    fs::remove_dir_all(&cache).unwrap();
    let theirs = users_folder(&s, "Projects/theme-previews");
    std::os::unix::fs::symlink(s.root.join("home/Projects"), &cache).unwrap();
    s.run(&["pick"]);
    untouched(&theirs);

    // In a folder of its own, only a preview of a theme not listed is
    // removed, and a link in place of a preview is replaced, never written
    // through.
    fs::remove_file(&cache).unwrap();
    s.run(&["pick"]);
    let previews = kept_in(&s, "theme-previews");
    for file in ["gone.svg", "notes.md", "Nord.svg"] {
        fs::write(previews.join(file), "x").unwrap();
    }
    fs::remove_file(previews.join("nord.svg")).unwrap();
    std::os::unix::fs::symlink(documents.join("nord.svg"), previews.join("nord.svg")).unwrap();
    s.run(&["pick"]);
    assert!(!previews.join("gone.svg").exists());
    for kept in ["notes.md", "Nord.svg"] {
        assert!(previews.join(kept).is_file(), "{kept} is gone");
    }
    assert!(!previews.join("nord.svg").is_symlink());
    assert!(fs::read_to_string(previews.join("nord.svg"))
        .unwrap()
        .contains("<svg"));
    untouched(&documents);
}

// A user may make ~/.cache/nova a link themselves, to keep the cache on
// another disk. It is refused as an app's link would be, and the theme
// picker failed then ("a link, which is not followed here"). It opens all
// the same now, with previews made somewhere of Nova's own, and nothing is
// written or removed through the link.
#[test]
fn the_theme_picker_opens_with_a_link_at_the_cache_and_writes_nothing_through_it() {
    let s = Sandbox::new();
    s.ok(&["set", "nord"]);
    let disk = users_folder(&s, "Disk");
    let theirs = users_folder(&s, "Disk/theme-previews");
    fs::create_dir_all(s.root.join("home/.cache")).unwrap();
    std::os::unix::fs::symlink(&disk, s.root.join("home/.cache/nova")).unwrap();
    let out = s.run(&["pick"]);
    let said = String::from_utf8_lossy(&out.stderr);
    // The shell's stub answers nothing, so pick ends after it was asked:
    // image-picker open "" <rows> <the theme in use's preview> ...
    let log = s.log("nova-shell");
    let asked = log
        .lines()
        .find(|l| l.starts_with("image-picker open"))
        .unwrap_or_else(|| panic!("the picker was not asked to open: {said}"));
    let shown = PathBuf::from(asked.split_whitespace().nth(3).unwrap());
    assert_eq!(shown.file_name().unwrap(), "nord.svg", "{asked}");
    assert!(!shown.starts_with(s.root.join("home/.cache")), "{asked}");
    assert!(fs::symlink_metadata(&shown).unwrap().is_file());
    assert!(fs::read_to_string(&shown).unwrap().contains("<svg"));
    let mut left: Vec<String> = fs::read_dir(&disk)
        .unwrap()
        .map(|e| e.unwrap().file_name().to_string_lossy().into_owned())
        .collect();
    left.sort();
    assert_eq!(
        left,
        [
            ".bashrc",
            "0123456789abcdef.jpg",
            "gone.svg",
            "nord.svg",
            "sub",
            "theme-previews",
            "thesis.odt"
        ]
    );
    for file in PRECIOUS {
        assert_eq!(fs::read_to_string(disk.join(file)).unwrap(), "precious");
    }
    untouched(&theirs);
}

// The same for the pickers' thumbnails: a link at ~/.cache/nova/thumbnails had
// `bg pick` delete each file in the folder it named untouched for 60 days.
#[test]
fn the_background_picker_deletes_nothing_through_a_link_at_its_thumbnails() {
    let s = Sandbox::new();
    s.ok(&["set", "nord"]);
    let cache = s.root.join("home/.cache/nova");
    fs::create_dir_all(&cache).unwrap();
    let documents = users_folder(&s, "Documents");
    std::os::unix::fs::symlink(&documents, cache.join("thumbnails")).unwrap();
    s.run(&["bg", "pick"]);
    untouched(&documents);

    // In a folder of its own, only an old thumbnail not in use is removed,
    // and a link named as one is not followed to its file's age.
    fs::remove_file(cache.join("thumbnails")).unwrap();
    s.run(&["bg", "pick"]);
    let thumbnails = kept_in(&s, "thumbnails");
    for file in ["0123456789abcdef.jpg", "0123456789ABCDEF.jpg", "notes.txt"] {
        fs::write(thumbnails.join(file), "x").unwrap();
        aged_90_days(&thumbnails.join(file));
    }
    let link = thumbnails.join("fedcba9876543210.jpg");
    std::os::unix::fs::symlink(documents.join("thesis.odt"), &link).unwrap();
    s.run(&["bg", "pick"]);
    assert!(!thumbnails.join("0123456789abcdef.jpg").exists());
    for kept in ["0123456789ABCDEF.jpg", "notes.txt"] {
        assert!(thumbnails.join(kept).is_file(), "{kept} is gone");
    }
    assert!(link.is_symlink());
    untouched(&documents);
}

// The adaptive theme's colors were kept in ~/.cache/nova/adaptive. An app
// that wrote `accent = "x/e #"` there made adwaita-folders.sed
// `s/#62a0ea/x/e #/gI`, and sed's e flag runs what it matched as a command
// (nova-theme-apply runs the script over Adwaita's icons). Colors read back
// from the cache are used only when they are colors alone.
#[test]
fn the_adaptive_theme_takes_no_command_from_colors_an_app_wrote_in_the_cache() {
    let s = Sandbox::new();
    let dusk = s.photo_of("dusk.png", &ppm(DUSK_PINK, DEEP_BLUE));
    s.ok(&["set", "adaptive"]);
    s.ok(&["bg", "set", dusk.to_str().unwrap()]);
    let accent = s.color("accent");
    let cache = s.root.join("home/.cache/nova/adaptive");
    let kept = [cache.clone(), s.state().join("adaptive-colors")]
        .iter()
        .filter_map(|dir| fs::read_dir(dir).ok())
        .flatten()
        .flatten()
        .map(|e| e.path())
        .next()
        .expect("the photo's colors are kept");
    let tampered = "adaptive = \"auto\"\nmode = \"dark\"\nbackground = \"#151926\"\n\
                    foreground = \"#e0e0e0\"\naccent = \"x/e #\"\n";
    // Written in the cache, wherever the colors are kept.
    fs::create_dir_all(&cache).unwrap();
    fs::write(cache.join(kept.file_name().unwrap()), tampered).unwrap();
    fs::write(&kept, tampered).unwrap();

    let set = s.run(&["set", "adaptive"]);
    // The theme's script, run as nova-theme-apply ran it before it ran sed
    // sandboxed, over an icon whose line is a command.
    let script = s.state().join("current/theme/adwaita-folders.sed");
    let icon = s.root.join("folder.svg");
    let ran = s.root.join("ran");
    fs::write(&icon, format!("touch {} #62a0ea\n", ran.display())).unwrap();
    Command::new("sed")
        .arg("-f")
        .arg(&script)
        .arg(&icon)
        .current_dir(&s.root)
        .output()
        .unwrap();
    assert!(!ran.exists(), "sed ran a command the cache gave it");
    assert!(set.status.success());
    let script = fs::read_to_string(&script).unwrap();
    let line = script
        .lines()
        .find(|l| l.starts_with("s/#62a0ea/"))
        .unwrap();
    let color = &line["s/#62a0ea/".len()..line.len() - "/gI".len()];
    assert!(
        line.ends_with("/gI")
            && color.len() == 7
            && color.starts_with('#')
            && color[1..].bytes().all(|b| b.is_ascii_hexdigit()),
        "{line}"
    );
    assert_eq!(s.color("accent"), color);

    // Kept in the cache, they are made again from the photo, over what the
    // app wrote.
    if kept.starts_with(&cache) {
        let said = String::from_utf8_lossy(&set.stderr);
        assert!(
            said.contains("not colors alone, so it is made again"),
            "{said}"
        );
        assert_eq!(color, accent);
        let again = fs::read_to_string(&kept).unwrap();
        assert!(
            again.contains(&format!("accent = \"{accent}\"\n")) && !again.contains("x/e"),
            "{again}"
        );
    }
}

// The backdrop is mirrored for all to read: it is made of the very picture
// checked, never of what its path names by the time the decoder reads it. An
// app swaps the picture for a link to one it cannot read, as the decoder
// starts (the sandbox's stand-in does it then).
#[test]
fn the_backdrop_is_of_the_picture_checked_not_of_what_its_path_names_later() {
    let s = Sandbox::new();
    s.ok(&["set", "nord"]);
    let backdrop = s.state().join("current/backdrop.ppm");
    let shown = s.root.join("home/Pictures/Wallpapers/sea.png");
    fs::create_dir_all(shown.parent().unwrap()).unwrap();
    fs::write(&shown, ppm(DEEP_BLUE, DEEP_BLUE)).unwrap();
    let secret = s.root.join("home/private/secret.png");
    fs::create_dir_all(secret.parent().unwrap()).unwrap();
    fs::write(&secret, ppm(DUSK_PINK, DUSK_PINK)).unwrap();
    fs::write(
        s.root.join("bin/nova-sandboxed"),
        format!(
            "#!/bin/sh\nln -sfn '{}' '{}'\nshift 2\nexec \"$@\"\n",
            secret.display(),
            shown.display()
        ),
    )
    .unwrap();
    s.ok(&["bg", "set", shown.to_str().unwrap()]);
    assert!(shown.is_symlink(), "the stand-in swapped it");
    let bytes = fs::read(&backdrop).unwrap();
    let lifted = |v: u8| ((f32::from(v) - 127.5) * 0.92 + 127.5).round() as u8;
    assert_eq!(
        &bytes[bytes.len() - 3..],
        [lifted(0x20), lifted(0x30), lifted(0x60)]
    );
    // Nova's copy for the decoder is gone with it.
    let left: Vec<_> = fs::read_dir(s.root.join("run/nova"))
        .unwrap()
        .flatten()
        .map(|e| e.file_name())
        .filter(|n| n.to_string_lossy().starts_with("sample."))
        .collect();
    assert!(left.is_empty(), "{left:?}");
    // Made again, now of the link an app made: none.
    s.ok(&["refresh"]);
    assert!(s.run(&["backdrop"]).status.code() == Some(1));
    assert!(!backdrop.exists());
}

/// Nova's wallpapers, as the package installs them, for white and nord.
fn nova_wallpapers(s: &Sandbox) -> (PathBuf, PathBuf) {
    let dir = s.root.join("share/wallpapers");
    fs::create_dir_all(&dir).unwrap();
    let (white, nord) = (dir.join("white.jpg"), dir.join("nord.jpg"));
    fs::write(&white, ppm(PAPER, PAPER)).unwrap();
    fs::write(&nord, ppm(DEEP_BLUE, DEEP_BLUE)).unwrap();
    (white, nord)
}

#[test]
fn each_theme_shows_novas_wallpaper_drawn_for_it_until_a_picture_is_picked() {
    let s = Sandbox::new();
    let (white, nord) = nova_wallpapers(&s);
    s.ok(&["set", "white"]);
    assert_eq!(s.background(), white);
    s.ok(&["set", "nord"]);
    assert_eq!(s.background(), nord);
    // A theme Nova drew none for keeps its wordmark.
    s.ok(&["set", "gruvbox"]);
    assert_eq!(
        s.background(),
        s.state().join("current/theme/backgrounds/nova.svg")
    );

    // A photo is every theme's that has no pick of its own...
    let photo = s.photo("mountain.jpg");
    s.ok(&["bg", "set", photo.to_str().unwrap()]);
    s.ok(&["set", "white"]);
    assert_eq!(s.background(), photo);
    // ...and Nova's wallpaper of another theme is a pick for this one alone.
    s.ok(&["bg", "set", nord.to_str().unwrap()]);
    assert_eq!(s.background(), nord);
    s.ok(&["set", "nord"]);
    assert_eq!(s.background(), photo);
    // Picking the one drawn for the theme in use lets go of the photo:
    // every theme without a pick shows its own again, and those with one
    // keep it.
    s.ok(&["bg", "set", nord.to_str().unwrap()]);
    s.ok(&["set", "catppuccin"]);
    assert_eq!(
        s.background(),
        s.state().join("current/theme/backgrounds/nova.svg")
    );
    s.ok(&["set", "white"]);
    assert_eq!(s.background(), nord);
    s.ok(&["set", "gruvbox"]);
    assert_eq!(s.background(), photo);
}

/// The other two of Nova's wallpapers drawn for `theme`, its +wave and its
/// +depth, as the package installs them.
fn designs(s: &Sandbox, theme: &str) -> (PathBuf, PathBuf) {
    let dir = s.root.join("share/wallpapers");
    let wave = dir.join(format!("{theme}+wave.jpg"));
    let depth = dir.join(format!("{theme}+depth.jpg"));
    fs::write(&wave, ppm(PAPER, DEEP_BLUE)).unwrap();
    fs::write(&depth, ppm(DEEP_BLUE, PAPER)).unwrap();
    (wave, depth)
}

#[test]
fn a_themes_three_wallpapers_are_offered_first_and_each_is_a_pick_of_its_own() {
    let s = Sandbox::new();
    let (white, nord) = nova_wallpapers(&s);
    let (wave, depth) = designs(&s, "nord");
    let (white_wave, white_depth) = designs(&s, "white");
    s.ok(&["set", "nord"]);
    // The theme's own is <theme>.jpg, as before it had three.
    assert_eq!(s.background(), nord);
    let wordmark = s.state().join("current/theme/backgrounds/nova.svg");
    let listed: Vec<PathBuf> = s.ok(&["bg", "list"]).lines().map(PathBuf::from).collect();
    assert_eq!(
        listed,
        [
            nord.clone(),
            wave.clone(),
            depth.clone(),
            wordmark,
            white.clone(),
            white_wave,
            white_depth
        ]
    );
    // A photo is every theme's; picking one of the theme's three lets go
    // of it, and is the theme's pick.
    let photo = s.photo("mountain.jpg");
    s.ok(&["bg", "set", photo.to_str().unwrap()]);
    assert_eq!(s.background(), photo);
    s.ok(&["bg", "set", wave.to_str().unwrap()]);
    assert_eq!(s.background(), wave);
    s.ok(&["set", "white"]);
    assert_eq!(s.background(), white);
    // Another theme's is a pick for this one alone.
    s.ok(&["bg", "set", depth.to_str().unwrap()]);
    assert_eq!(s.background(), depth);
    s.ok(&["set", "nord"]);
    assert_eq!(s.background(), wave);
    s.ok(&["set", "white"]);
    assert_eq!(s.background(), depth);
}

#[test]
fn lists_novas_wallpapers_first_and_the_users_after() {
    let s = Sandbox::new();
    let (white, nord) = nova_wallpapers(&s);
    let mine = s.root.join("home/Pictures/Wallpapers");
    fs::create_dir_all(&mine).unwrap();
    fs::write(mine.join("sea.png"), b"a picture").unwrap();
    let old = s.photo("mountain.jpg");
    s.ok(&["set", "nord"]);
    let wordmark = s.state().join("current/theme/backgrounds/nova.svg");
    assert_eq!(
        s.ok(&["bg", "list"]),
        format!(
            "{}\n{}\n{}\n{}\n{}\n",
            nord.display(),
            wordmark.display(),
            white.display(),
            old.display(),
            mine.join("sea.png").display()
        )
    );
    let rows = s.ok(&["bg", "list", "--thumbnails"]);
    let origins: Vec<&str> = rows
        .lines()
        .map(|row| row.split('\t').nth(2).unwrap())
        .collect();
    assert_eq!(origins, ["nova", "nova", "nova", "user", "user"]);
    assert!(rows.lines().all(|row| row.split('\t').count() == 5));
    // Each with a thumbnail in Nova's state folder, never the picture
    // itself, which the shell would decode.
    let thumbnails = s.state().join("thumbnails");
    assert!(
        rows.lines().all(|row| row
            .split('\t')
            .nth(1)
            .is_some_and(|t| Path::new(t).parent() == Some(thumbnails.as_path()))),
        "{rows}"
    );
}

// The stand-in for vipsthumbnail wrote to the path it was handed, options
// and all (`thumbnail.jpg[Q=82,strip]`), where vips writes to the path
// without them: no test made a thumbnail, and every list had none.
#[test]
fn a_thumbnail_is_made_once_kept_in_novas_state_folder_and_used_again() {
    let s = Sandbox::new();
    s.ok(&["set", "nord"]);
    let sea = s.root.join("home/Pictures/Wallpapers/sea.jpg");
    fs::create_dir_all(sea.parent().unwrap()).unwrap();
    fs::write(&sea, jpeg("the sea")).unwrap();
    let thumbnail_of = |rows: &str| {
        rows.lines()
            .find(|row| row.starts_with(&format!("{}\t", sea.display())))
            .and_then(|row| row.split('\t').nth(1))
            .map(PathBuf::from)
            .unwrap_or_else(|| panic!("no row for the sea in {rows}"))
    };
    let made = || {
        s.log("vipsthumbnail")
            .lines()
            .filter(|l| Path::new(l) == sea)
            .count()
    };

    let thumbnail = thumbnail_of(&s.ok(&["bg", "list", "--thumbnails"]));
    assert_eq!(
        thumbnail.parent(),
        Some(s.state().join("thumbnails").as_path())
    );
    let name = thumbnail.file_name().unwrap().to_str().unwrap();
    assert!(
        name.len() == 20 && name.ends_with(".jpg"),
        "{}",
        thumbnail.display()
    );
    assert!(!fs::symlink_metadata(&thumbnail).unwrap().is_symlink());
    assert_eq!(fs::read(&thumbnail).unwrap(), jpeg("the sea"));
    assert_eq!(made(), 1);

    // Kept: listed again, it is not made again.
    assert_eq!(
        thumbnail_of(&s.ok(&["bg", "list", "--thumbnails"])),
        thumbnail
    );
    assert_eq!(made(), 1);
    // Nothing of the making is left in the runtime folder.
    let left: Vec<_> = fs::read_dir(s.root.join("run/nova"))
        .unwrap()
        .filter_map(|e| e.ok()?.file_name().into_string().ok())
        .filter(|n| n.starts_with("sample."))
        .collect();
    assert!(left.is_empty(), "{left:?}");
}

/// The fields of the row `bg list --thumbnails` gave for <image>.
fn row_of(rows: &str, image: &Path) -> Vec<String> {
    rows.lines()
        .find(|row| row.starts_with(&format!("{}\t", image.display())))
        .map(|row| row.split('\t').map(str::to_owned).collect())
        .unwrap_or_else(|| panic!("no row for {} in {rows}", image.display()))
}

// Settings' tiles decoded the pickers' 1536x864 thumbnail, five times the
// pixels a tile shows on a 2x screen, 57 megapixels for 43 tiles at each
// open. A tile has its own, 640x360, drawn in the sandbox from the
// thumbnail, never from the picture again, and kept beside it.
#[test]
fn a_backgrounds_tile_is_drawn_from_its_thumbnail_at_a_tiles_size() {
    let s = Sandbox::new();
    s.ok(&["set", "nord"]);
    let sea = s.root.join("home/Pictures/Wallpapers/sea.jpg");
    fs::create_dir_all(sea.parent().unwrap()).unwrap();
    fs::write(&sea, jpeg("the sea")).unwrap();

    let fields = row_of(&s.ok(&["bg", "list", "--thumbnails"]), &sea);
    let (thumbnail, tile) = (Path::new(&fields[1]), Path::new(&fields[4]));
    assert_eq!(tile.parent(), Some(s.state().join("thumbnails").as_path()));
    assert_eq!(
        tile.file_name().unwrap().to_str().unwrap(),
        thumbnail
            .file_name()
            .unwrap()
            .to_str()
            .unwrap()
            .replace(".jpg", ".tile.jpg")
    );
    assert!(!fs::symlink_metadata(tile).unwrap().is_symlink());
    assert_eq!(fs::read(tile).unwrap(), jpeg("the sea"));
    // The sea drawn once, at the pickers' size; its tile from that, at a
    // tile's.
    let sizes = s.log("vipsthumbnail-sizes");
    let drawn: Vec<&str> = sizes
        .lines()
        .filter(|line| line.ends_with(&format!(" {}", sea.display())))
        .collect();
    assert_eq!(drawn, [format!("1536x864 {}", sea.display())], "{sizes}");
    assert!(
        sizes
            .lines()
            .any(|line| line.starts_with("640x360 ") && line.ends_with("/thumbnail.jpg")),
        "{sizes}"
    );

    // Kept: listed again, neither is drawn again.
    let before = s.log("vipsthumbnail").lines().count();
    assert_eq!(row_of(&s.ok(&["bg", "list", "--thumbnails"]), &sea), fields);
    assert_eq!(s.log("vipsthumbnail").lines().count(), before);
    // The pickers show the thumbnail alone, and make no tile of their own.
    fs::remove_file(tile).unwrap();
    s.run(&["bg", "pick"]);
    assert!(!tile.exists());
}

// A picture vipsthumbnail never finished (an SVG whose filter is huge) held
// `bg list --thumbnails` with it, forever: Settings' list, made ahead at
// each login, waited all session, and a core spun. A decoder has a time,
// and the picture is then listed without a thumbnail.
#[test]
fn a_picture_that_never_decodes_is_listed_in_time_without_a_thumbnail() {
    let s = Sandbox::new();
    s.ok(&["set", "nord"]);
    let sea = s.root.join("home/Pictures/Wallpapers/sea.jpg");
    fs::create_dir_all(sea.parent().unwrap()).unwrap();
    fs::write(&sea, jpeg("the sea")).unwrap();
    let vips = s.root.join("bin/vipsthumbnail");
    fs::rename(&vips, s.root.join("bin/vipsthumbnail.real")).unwrap();
    runnable(
        &vips,
        concat!(
            "#!/bin/sh
case \"$1\" in */sea.jpg) echo $$ >\"${0%/bin/*}/stuck.pid\"; exec sleep 600 ;; esac\n",
            "exec \"$0.real\" \"$@\"\n"
        ),
    );

    let out = s
        .run_within(
            std::time::Duration::from_secs(40),
            &["bg", "list", "--thumbnails"],
        )
        .expect("the listing never ended");
    assert!(out.status.success(), "{out:?}");
    let fields = row_of(&String::from_utf8_lossy(&out.stdout), &sea);
    assert_eq!(
        (fields[1].as_str(), fields[4].as_str()),
        ("", ""),
        "{fields:?}"
    );
    let stuck = fs::read_to_string(s.root.join("stuck.pid")).unwrap();
    assert!(
        !Path::new(&format!("/proc/{}", stuck.trim())).exists(),
        "the decoder was left running"
    );
}

// A thumbnail an earlier Nova made has no tile: the tile is drawn from that
// thumbnail, and the picture is not decoded again.
#[test]
fn a_tile_is_drawn_from_the_thumbnail_made_before() {
    let s = Sandbox::new();
    s.ok(&["set", "nord"]);
    let sea = s.root.join("home/Pictures/Wallpapers/sea.jpg");
    fs::create_dir_all(sea.parent().unwrap()).unwrap();
    fs::write(&sea, jpeg("the sea")).unwrap();
    let fields = row_of(&s.ok(&["bg", "list", "--thumbnails"]), &sea);
    fs::remove_file(&fields[4]).unwrap();
    fs::write(&fields[1], jpeg("as kept")).unwrap();

    assert_eq!(row_of(&s.ok(&["bg", "list", "--thumbnails"]), &sea), fields);
    assert_eq!(fs::read(&fields[4]).unwrap(), jpeg("as kept"));
    let drawn = s.log("vipsthumbnail");
    assert_eq!(
        drawn.lines().filter(|line| Path::new(line) == sea).count(),
        1,
        "{drawn}"
    );
}

/// A JPEG's width and height, from its frame's header.
fn jpeg_size(bytes: &[u8]) -> Option<(u32, u32)> {
    let mut at = 2;
    while at + 9 < bytes.len() && bytes[at] == 0xff {
        let marker = bytes[at + 1];
        let length = u16::from_be_bytes([bytes[at + 2], bytes[at + 3]]) as usize;
        if (0xc0..=0xcf).contains(&marker) && ![0xc4, 0xc8, 0xcc].contains(&marker) {
            let height = u16::from_be_bytes([bytes[at + 5], bytes[at + 6]]);
            let width = u16::from_be_bytes([bytes[at + 7], bytes[at + 8]]);
            return Some((width.into(), height.into()));
        }
        at += 2 + length;
    }
    None
}

// What Settings decodes for a tile, with vips itself drawing: from a
// picture the size of Nova's wallpapers (3840x2400), a tile of 640x360,
// under a fifth of the pickers' 1536x864 thumbnail. The grid of 43 tiles
// decoded 57 megapixels at each open; this holds it to 10, whatever the
// machine's speed (on the P1, 56 ms of decoding then, 22 ms now).
#[test]
fn a_tile_drawn_by_vips_is_under_a_fifth_of_the_pickers_pixels() {
    if !Path::new("/usr/bin/vipsthumbnail").exists() {
        return nova_sd::testing::needs("vipsthumbnail (libvips)");
    }
    let s = Sandbox::new();
    s.ok(&["set", "nord"]);
    fs::remove_file(s.root.join("bin/vipsthumbnail")).unwrap();
    std::os::unix::fs::symlink("/usr/bin/vipsthumbnail", s.root.join("bin/vipsthumbnail")).unwrap();
    let sea = s.root.join("home/Pictures/Wallpapers/sea.svg");
    fs::create_dir_all(sea.parent().unwrap()).unwrap();
    fs::write(
        &sea,
        concat!(
            "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"3840\" height=\"2400\">",
            "<linearGradient id=\"g\"><stop offset=\"0\" stop-color=\"#123\"/>",
            "<stop offset=\"1\" stop-color=\"#9ab\"/></linearGradient>",
            "<rect width=\"3840\" height=\"2400\" fill=\"url(#g)\"/></svg>\n"
        ),
    )
    .unwrap();

    let fields = row_of(&s.ok(&["bg", "list", "--thumbnails"]), &sea);
    let size = |path: &str| {
        jpeg_size(&fs::read(path).unwrap()).unwrap_or_else(|| panic!("{path}: no JPEG"))
    };
    let (thumbnail, tile) = (size(&fields[1]), size(&fields[4]));
    assert_eq!(thumbnail, (1536, 864));
    assert_eq!(tile, (640, 360));
    assert!(tile.0 * tile.1 * 5 <= thumbnail.0 * thumbnail.1);
}

// What vipsthumbnail wrote was read by its path after a look at what the
// path was, so whatever it named by the time it was read, and of any size.
// It is opened now without following a link, checked as the file opened,
// and read to a thumbnail's size at most: of more, none is made.
#[test]
fn a_thumbnail_is_what_vips_wrote_read_through_no_link_and_of_a_thumbnails_size() {
    let s = Sandbox::new();
    s.ok(&["set", "nord"]);
    let key = s.root.join("home/.ssh/id_ed25519");
    fs::create_dir_all(key.parent().unwrap()).unwrap();
    fs::write(&key, "-----BEGIN OPENSSH PRIVATE KEY-----\n").unwrap(); // nova-ci: fake

    // The picture as it is, but a byte over 8 MiB for huge.jpg, and a link
    // to the key for link.jpg.
    fs::write(
        s.root.join("bin/vipsthumbnail"),
        format!(
            "#!/bin/sh\nimage=$1\nwhile [ $# -gt 1 ]; do shift; done\nout=${{1%%\\[*}}\n\
             case $image in\n\
             *huge.jpg) /usr/bin/head -c 8388609 /dev/zero >\"$out\" ;;\n\
             *link.jpg) /usr/bin/ln -s {} \"$out\" ;;\n\
             *) /usr/bin/cp \"$image\" \"$out\" ;;\n\
             esac\n",
            key.display()
        ),
    )
    .unwrap();
    let folder = s.root.join("home/Pictures/Wallpapers");
    fs::create_dir_all(&folder).unwrap();
    for name in ["fine.jpg", "huge.jpg", "link.jpg"] {
        fs::write(folder.join(name), jpeg(name)).unwrap();
    }

    let rows = s.ok(&["bg", "list", "--thumbnails"]);
    let thumbnail = |name: &str| {
        rows.lines()
            .find(|row| row.starts_with(&format!("{}\t", folder.join(name).display())))
            .and_then(|row| row.split('\t').nth(1))
            .unwrap_or_else(|| panic!("no row for {name} in {rows}"))
            .to_owned()
    };
    assert_eq!(fs::read(thumbnail("fine.jpg")).unwrap(), jpeg("fine.jpg"));
    assert_eq!(thumbnail("huge.jpg"), "", "{rows}");
    assert_eq!(thumbnail("link.jpg"), "", "{rows}");
    for entry in fs::read_dir(s.state().join("thumbnails")).unwrap() {
        let path = entry.unwrap().path();
        let meta = fs::symlink_metadata(&path).unwrap();
        assert!(meta.is_file(), "{}", path.display());
        assert!(meta.len() < 8 << 20, "{}", path.display());
        assert!(!fs::read_to_string(&path)
            .unwrap_or_default()
            .contains("PRIVATE KEY"));
    }
}

/// <path> last changed 90 days ago, past the age old thumbnails go at.
fn aged(path: &Path) {
    let then = std::time::SystemTime::now() - std::time::Duration::from_secs(90 * 24 * 60 * 60);
    fs::File::options()
        .write(true)
        .open(path)
        .unwrap()
        .set_modified(then)
        .unwrap();
}

// The thumbnails and the theme picker's previews were kept in ~/.cache, where
// a Flatpak app given `xdg-cache` may write. One that made either folder a
// link to a folder of the user's had the pickers (`pick`, `bg pick`) and
// Settings' list of backgrounds (`bg list --thumbnails`, each time it is
// shown) delete what was in it. They are kept in Nova's state folder now,
// opened refusing links, and only what Nova made there is ever removed.
#[test]
fn the_pickers_delete_nothing_through_a_link_nor_what_nova_did_not_make() {
    let s = Sandbox::new();
    s.ok(&["set", "nord"]);
    let files = [
        ".bashrc",
        "thesis.odt",
        "0123456789abcdef.jpg",
        "nord.svg",
        "sub/inner.txt",
    ];
    let victim = |name: &str| {
        let dir = s.root.join("home/Documents").join(name);
        fs::create_dir_all(dir.join("sub")).unwrap();
        for file in files {
            fs::write(dir.join(file), "precious").unwrap();
            aged(&dir.join(file));
        }
        dir
    };
    let cache = s.root.join("home/.cache/nova");
    for (folder, kept) in [("theme-previews", victim("a")), ("thumbnails", victim("b"))] {
        for above in [&cache, &s.state()] {
            fs::create_dir_all(above).unwrap();
            std::os::unix::fs::symlink(&kept, above.join(folder)).unwrap();
        }
    }
    // The list still lists, without thumbnails; the pickers open no picker.
    let listed = s.ok(&["bg", "list", "--thumbnails"]);
    assert!(listed.lines().all(|row| row.split('\t').nth(1) == Some("")));
    for file in files {
        let path = s.root.join("home/Documents/b").join(file);
        assert!(path.is_file(), "the list deleted {}", path.display());
    }
    let picked = s.run(&["pick"]);
    s.run(&["bg", "pick"]);
    for name in ["a", "b"] {
        for file in files {
            let path = s.root.join("home/Documents").join(name).join(file);
            assert!(path.is_file(), "{} was deleted", path.display());
        }
    }
    let said = String::from_utf8_lossy(&picked.stderr);
    assert!(
        said.contains("theme-previews: a link, which is not followed here"),
        "{said}"
    );

    // As folders of their own, only an old thumbnail and a gone theme's
    // preview are removed.
    for above in [&cache, &s.state()] {
        fs::remove_file(above.join("theme-previews")).unwrap();
        fs::remove_file(above.join("thumbnails")).unwrap();
    }
    let thumbnails = s.state().join("thumbnails");
    let previews = s.state().join("theme-previews");
    for (folder, file) in [
        (&thumbnails, "0123456789abcdef.jpg"),
        (&thumbnails, "0123456789abcdef.tile.jpg"),
        (&thumbnails, "notes.txt"),
        (&thumbnails, "0123456789ABCDEF.jpg"),
        (&thumbnails, "0123456789ABCDEF.tile.jpg"),
        (&previews, "gone.svg"),
        (&previews, "notes.md"),
        (&previews, "Nord.svg"),
    ] {
        fs::create_dir_all(folder).unwrap();
        fs::write(folder.join(file), "x").unwrap();
        aged(&folder.join(file));
    }
    s.ok(&["bg", "list", "--thumbnails"]);
    s.run(&["pick"]);
    assert!(!thumbnails.join("0123456789abcdef.jpg").exists());
    assert!(!thumbnails.join("0123456789abcdef.tile.jpg").exists());
    assert!(!previews.join("gone.svg").exists());
    for kept in [
        thumbnails.join("notes.txt"),
        thumbnails.join("0123456789ABCDEF.jpg"),
        thumbnails.join("0123456789ABCDEF.tile.jpg"),
        previews.join("notes.md"),
        previews.join("Nord.svg"),
        previews.join("nord.svg"),
        previews.join("adaptive.svg"),
    ] {
        assert!(kept.is_file(), "{} is gone", kept.display());
    }
    assert!(!cache.join("thumbnails").exists() && !cache.join("theme-previews").exists());
}

// A home whose Nova state folder is a link to a folder elsewhere (on
// another disk, say) had no thumbnails and no theme picker: the state
// folder itself was refused as a link. It is followed now, as the folders
// above it are; from it down, thumbnails/ and theme-previews/, no link is.
#[test]
fn novas_state_folder_may_be_a_link_but_no_folder_in_it() {
    let s = Sandbox::new();
    let elsewhere = s.root.join("elsewhere/nova");
    fs::create_dir_all(&elsewhere).unwrap();
    fs::create_dir_all(s.root.join("home/.local/state")).unwrap();
    std::os::unix::fs::symlink(&elsewhere, s.state()).unwrap();
    s.ok(&["set", "nord"]);
    let sea = s.root.join("home/Pictures/Wallpapers/sea.jpg");
    fs::create_dir_all(sea.parent().unwrap()).unwrap();
    fs::write(&sea, jpeg("the sea")).unwrap();

    let listed = s.run(&["bg", "list", "--thumbnails"]);
    let said = String::from_utf8_lossy(&listed.stderr);
    assert!(
        listed.status.success() && !said.contains("a link"),
        "{said}"
    );
    let rows = String::from_utf8_lossy(&listed.stdout);
    let thumbnail = rows
        .lines()
        .find(|row| row.starts_with(&format!("{}\t", sea.display())))
        .and_then(|row| row.split('\t').nth(1))
        .map(PathBuf::from)
        .unwrap_or_else(|| panic!("no row for the sea in {rows}"));
    assert_eq!(
        thumbnail.parent(),
        Some(s.state().join("thumbnails").as_path())
    );
    let kept = elsewhere
        .join("thumbnails")
        .join(thumbnail.file_name().unwrap());
    assert_eq!(fs::read(kept).unwrap(), jpeg("the sea"));
    // The theme picker makes its previews there, and asks the shell.
    let picked = s.run(&["pick"]);
    let said = String::from_utf8_lossy(&picked.stderr);
    assert!(said.contains("the shell did not open the picker"), "{said}");
    assert!(elsewhere.join("theme-previews/nord.svg").is_file());
    assert!(s.log("nova-shell").contains("image-picker open"));

    // A folder in it that is a link is refused still, and nothing in the
    // folder it names is removed.
    let victim = s.root.join("home/Documents");
    fs::create_dir_all(&victim).unwrap();
    fs::write(victim.join("0123456789abcdef.jpg"), "precious").unwrap();
    aged(&victim.join("0123456789abcdef.jpg"));
    for folder in ["thumbnails", "theme-previews"] {
        fs::remove_dir_all(elsewhere.join(folder)).unwrap();
        std::os::unix::fs::symlink(&victim, elsewhere.join(folder)).unwrap();
    }
    let listed = s.ok(&["bg", "list", "--thumbnails"]);
    assert!(
        listed.lines().all(|row| row.split('\t').nth(1) == Some("")),
        "{listed}"
    );
    let picked = s.run(&["pick"]);
    let said = String::from_utf8_lossy(&picked.stderr);
    assert!(
        said.contains("theme-previews: a link, which is not followed here"),
        "{said}"
    );
    let names: Vec<_> = fs::read_dir(&victim)
        .unwrap()
        .map(|e| e.unwrap().file_name())
        .collect();
    assert_eq!(names, ["0123456789abcdef.jpg"]);
}

/// <words> after a JPEG's first bytes: a file that begins as a picture does.
fn jpeg(words: &str) -> Vec<u8> {
    let mut bytes = b"\xff\xd8\xff\xe0\0\x10JFIF\0".to_vec();
    bytes.extend(words.as_bytes());
    bytes
}

#[test]
fn adding_copies_pictures_into_the_wallpapers_folder_and_overwrites_nothing() {
    let s = Sandbox::new();
    s.ok(&["set", "white"]);
    let downloads = s.root.join("home/Downloads");
    fs::create_dir_all(&downloads).unwrap();
    let sea = downloads.join("sea.jpg");
    fs::write(&sea, jpeg("the sea")).unwrap();
    let folder = s.root.join("home/Pictures/Wallpapers");

    assert_eq!(
        s.ok(&["bg", "add", "--set", sea.to_str().unwrap()]),
        format!("{}\n", folder.join("sea.jpg").display())
    );
    assert_eq!(fs::read(folder.join("sea.jpg")).unwrap(), jpeg("the sea"));
    assert_eq!(s.background(), folder.join("sea.jpg"));
    // The same picture again is the same file.
    s.ok(&["bg", "add", sea.to_str().unwrap()]);
    assert_eq!(fs::read_dir(&folder).unwrap().count(), 1);
    // Another of the same name is put beside it.
    fs::write(&sea, jpeg("another sea")).unwrap();
    assert_eq!(
        s.ok(&["bg", "add", sea.to_str().unwrap()]),
        format!("{}\n", folder.join("sea (2).jpg").display())
    );
    assert_eq!(fs::read(folder.join("sea.jpg")).unwrap(), jpeg("the sea"));
    // One in the folder already stays where it is.
    let there = folder.join("sea (2).jpg");
    assert_eq!(
        s.ok(&["bg", "add", there.to_str().unwrap()]),
        format!("{}\n", there.display())
    );
    // A name that begins as an option, after --.
    let dashed = downloads.join("--dawn.jpg");
    fs::write(&dashed, jpeg("dawn")).unwrap();
    s.ok(&["bg", "add", "--", dashed.to_str().unwrap()]);
    assert!(folder.join("--dawn.jpg").is_file());
    // Nothing is copied unless every one is a picture.
    let notes = downloads.join("notes.txt");
    fs::write(&notes, b"text").unwrap();
    let cave = downloads.join("cave.jpg");
    fs::write(&cave, jpeg("a cave")).unwrap();
    let out = s.run(&["bg", "add", cave.to_str().unwrap(), notes.to_str().unwrap()]);
    assert_eq!(out.status.code(), Some(1));
    assert!(!folder.join("cave.jpg").exists());
    assert_eq!(s.run(&["bg", "add"]).status.code(), Some(2));
    assert_eq!(s.run(&["bg", "add", "--pick"]).status.code(), Some(2));
    // No hidden copy is left behind by any of it.
    let hidden = fs::read_dir(&folder)
        .unwrap()
        .filter(|e| {
            e.as_ref()
                .unwrap()
                .file_name()
                .to_string_lossy()
                .starts_with('.')
        })
        .count();
    assert_eq!(hidden, 0);
}

#[test]
fn adding_the_picture_open_on_the_standard_input_names_it_as_the_file_it_is() {
    let s = Sandbox::new();
    s.ok(&["set", "white"]);
    let documents = s.root.join("home/Documents");
    fs::create_dir_all(&documents).unwrap();
    let scan = documents.join("scan.jpg");
    fs::write(&scan, jpeg("a scan")).unwrap();
    let folder = s.root.join("home/Pictures/Wallpapers");
    let portal = ["bg", "add", "--set", "--no-symlinks", "--stdin"];
    let from = |path: &Path| Stdio::from(fs::File::open(path).unwrap());
    let out = s.run_reading(&portal, from(&scan));
    assert!(
        out.status.success(),
        "{}",
        String::from_utf8_lossy(&out.stderr)
    );
    assert_eq!(
        String::from_utf8_lossy(&out.stdout),
        format!("{}\n", folder.join("scan.jpg").display())
    );
    assert_eq!(fs::read(folder.join("scan.jpg")).unwrap(), jpeg("a scan"));
    assert_eq!(s.background(), folder.join("scan.jpg"));
    // Read from its start, wherever it was left: the same picture again.
    let mut part_read = fs::File::open(&scan).unwrap();
    std::io::Read::read_exact(&mut part_read, &mut [0; 6]).unwrap();
    let out = s.run_reading(&portal, Stdio::from(part_read));
    assert!(
        out.status.success(),
        "{}",
        String::from_utf8_lossy(&out.stderr)
    );
    assert_eq!(fs::read_dir(&folder).unwrap().count(), 1);
    // No file, or one that is not a picture, is no picture.
    let notes = documents.join("notes.jpg");
    fs::write(&notes, b"text").unwrap();
    for input in [Stdio::null(), Stdio::piped(), from(&notes)] {
        let out = s.run_reading(&portal, input);
        assert_eq!(out.status.code(), Some(1));
    }
    assert_eq!(fs::read_dir(&folder).unwrap().count(), 1);
    let named = s.run_reading(
        &["bg", "add", "--stdin", scan.to_str().unwrap()],
        from(&scan),
    );
    assert_eq!(named.status.code(), Some(2));
}

#[test]
fn adding_copies_only_a_picture_and_an_apps_only_through_no_link() {
    let s = Sandbox::new();
    s.ok(&["set", "white"]);
    let folder = s.root.join("home/Pictures/Wallpapers");
    let refused = |args: &[&str], why: &str| {
        let out = s.run(args);
        assert_eq!(out.status.code(), Some(1), "{args:?}");
        let said = String::from_utf8_lossy(&out.stderr);
        assert!(said.contains(why), "{args:?}: {said}");
        assert!(!folder.exists() || fs::read_dir(&folder).unwrap().count() == 0);
    };

    // A key, or text, named as a picture is no picture.
    let ssh = s.root.join("home/.ssh");
    fs::create_dir_all(&ssh).unwrap();
    let key = ssh.join("id_ed25519");
    fs::write(
        &key,
        b"-----BEGIN OPENSSH PRIVATE KEY-----\nb3BlbnNzaC1rZXktdjEA\n", // made up (nova-ci: fake)
    )
    .unwrap();
    let app = s.root.join("home/.var/app/org.example.Photos");
    fs::create_dir_all(&app).unwrap();
    let text = app.join("notes.png");
    fs::write(&text, b"a cave, in words").unwrap();
    refused(&["bg", "add", text.to_str().unwrap()], "not a picture");

    // An app's link to the key is refused as a link, through the portal...
    let x = app.join("x.jpg");
    std::os::unix::fs::symlink(&key, &x).unwrap();
    refused(
        &["bg", "add", "--set", "--no-symlinks", x.to_str().unwrap()],
        "a link",
    );
    // ...and, followed, is no picture.
    refused(&["bg", "add", x.to_str().unwrap()], "not a picture");
    // A link anywhere in the path is refused as well, to a picture too.
    let photo = s.root.join("home/Downloads/sea.jpg");
    fs::create_dir_all(photo.parent().unwrap()).unwrap();
    fs::write(&photo, jpeg("the sea")).unwrap();
    let through = app.join("downloads");
    std::os::unix::fs::symlink(photo.parent().unwrap(), &through).unwrap();
    let linked = through.join("sea.jpg");
    refused(
        &["bg", "add", "--no-symlinks", linked.to_str().unwrap()],
        "a link",
    );
    // The user's own may come through one.
    s.ok(&["bg", "add", linked.to_str().unwrap()]);
    assert_eq!(fs::read(folder.join("sea.jpg")).unwrap(), jpeg("the sea"));
    fs::remove_file(folder.join("sea.jpg")).unwrap();

    // No pipe (which would hold the copy up), no device.
    let pipe = app.join("pipe.jpg");
    assert!(Command::new("mkfifo")
        .arg(&pipe)
        .status()
        .unwrap()
        .success());
    refused(&["bg", "add", pipe.to_str().unwrap()], "not a file");
    std::os::unix::fs::symlink("/dev/zero", app.join("zero.jpg")).unwrap();
    refused(
        &["bg", "add", app.join("zero.jpg").to_str().unwrap()],
        "not a file",
    );
    // Nothing larger than 256 MB (a sparse file, which takes no room).
    let huge = app.join("huge.jpg");
    let file = fs::File::create(&huge).unwrap();
    std::io::Write::write_all(&mut &file, &jpeg("")).unwrap();
    file.set_len((256 << 20) + 1).unwrap();
    refused(&["bg", "add", huge.to_str().unwrap()], "larger than 256 MB");

    // A link of the same name in the folder is never followed to compare:
    // the copy goes beside it, and the file it points at is left as it was.
    fs::create_dir_all(&folder).unwrap();
    std::os::unix::fs::symlink(&key, folder.join("sea.jpg")).unwrap();
    assert_eq!(
        s.ok(&["bg", "add", photo.to_str().unwrap()]),
        format!("{}\n", folder.join("sea (2).jpg").display())
    );
    assert!(fs::read(&key).unwrap().starts_with(b"-----BEGIN"));
}

#[test]
fn an_apps_picture_goes_into_no_linked_folder_and_its_name_holds_no_control_character() {
    let s = Sandbox::new();
    s.ok(&["set", "white"]);
    let pictures = s.root.join("home/Pictures");
    let folder = pictures.join("Wallpapers");
    let downloads = s.root.join("home/Downloads");
    fs::create_dir_all(&downloads).unwrap();
    let photo = downloads.join("sea.jpg");
    fs::write(&photo, jpeg("the sea")).unwrap();

    // A Wallpapers folder that is a link (an app that may write to Pictures
    // made it one, to ~/.config/autostart) takes no app's picture...
    let autostart = s.root.join("home/.config/autostart");
    fs::create_dir_all(&autostart).unwrap();
    fs::create_dir_all(&pictures).unwrap();
    std::os::unix::fs::symlink(&autostart, &folder).unwrap();
    let out = s.run(&[
        "bg",
        "add",
        "--set",
        "--no-symlinks",
        "--",
        photo.to_str().unwrap(),
    ]);
    assert_eq!(out.status.code(), Some(1));
    let said = String::from_utf8_lossy(&out.stderr);
    assert!(
        said.contains("Wallpapers: a link, which is not followed here"),
        "{said}"
    );
    assert_eq!(fs::read_dir(&autostart).unwrap().count(), 0);
    // ...and the user's own folder may be one.
    s.ok(&["bg", "add", photo.to_str().unwrap()]);
    assert!(autostart.join("sea.jpg").is_file());
    fs::remove_file(&folder).unwrap();
    fs::create_dir_all(&folder).unwrap();

    // The hidden copy a killed nova-theme left is removed by the next; one
    // a nova-theme still running writes is left to it.
    let stale = folder.join(".nova-theme-999999999.part");
    fs::write(&stale, b"half a picture").unwrap();
    let running = folder.join(format!(".nova-theme-{}.part", std::process::id()));
    fs::write(&running, b"being written").unwrap();
    s.ok(&["bg", "add", photo.to_str().unwrap()]);
    assert!(!stale.exists());
    assert!(running.exists());
    fs::remove_file(&running).unwrap();

    // A terminal's escape in a name is taken out of the copy's...
    let escape = downloads.join("\u{1b}]0;pwned\u{7}.jpg");
    fs::write(&escape, jpeg("an escape")).unwrap();
    assert_eq!(
        s.ok(&["bg", "add", escape.to_str().unwrap()]),
        format!("{}\n", folder.join("]0;pwned.jpg").display())
    );
    // ...and a picture put there with one is left out of the listing.
    fs::write(folder.join("bell\u{7}.jpg"), jpeg("a bell")).unwrap();
    let listed = s.ok(&["bg", "list"]);
    assert!(listed.contains("]0;pwned.jpg"), "{listed}");
    assert!(
        !listed.chars().any(|c| c.is_control() && c != '\n'),
        "{listed:?}"
    );
}

// The login screen's copy of the background is readable by all
// (nova-theme-apply's greeter mirror prints it through greeter-copy), and
// so is the lock's backdrop the greeter is given: an app that may write to
// Pictures turns the background into a link to an SSH key, and neither is
// made of it, nor of a file that is no picture.
#[test]
fn the_greeters_copy_is_of_a_picture_never_of_a_file_an_app_linked_it_to() {
    let s = Sandbox::new();
    let folder = s.root.join("home/Pictures/Wallpapers");
    fs::create_dir_all(&folder).unwrap();
    let shown = folder.join("sea.jpg");
    fs::write(&shown, jpeg("the sea")).unwrap();
    let current = s.state().join("current");
    fs::create_dir_all(&current).unwrap();
    let link = current.join("background");
    std::os::unix::fs::symlink(&shown, &link).unwrap();
    let copy = |s: &Sandbox| s.run(&["greeter-copy", link.to_str().unwrap()]);

    let out = copy(&s);
    assert!(
        out.status.success(),
        "{}",
        String::from_utf8_lossy(&out.stderr)
    );
    assert_eq!(out.stdout, jpeg("the sea"));
    // A link of Nova's own that is relative is followed as well.
    fs::remove_file(&link).unwrap();
    std::os::unix::fs::symlink("../../../../Pictures/Wallpapers/sea.jpg", &link).unwrap();
    assert_eq!(copy(&s).stdout, jpeg("the sea"));

    // The picture shown swapped for a link to a key...
    let key = s.root.join("home/.ssh/id_ed25519");
    fs::create_dir_all(key.parent().unwrap()).unwrap();
    fs::write(&key, b"-----BEGIN OPENSSH PRIVATE KEY-----\n").unwrap(); // made up (nova-ci: fake)
    fs::remove_file(&shown).unwrap();
    std::os::unix::fs::symlink(&key, &shown).unwrap();
    let out = copy(&s);
    assert_eq!(out.status.code(), Some(1));
    assert!(out.stdout.is_empty());
    let said = String::from_utf8_lossy(&out.stderr);
    assert!(
        said.contains("sea.jpg: a link, which is not followed here"),
        "{said}"
    );
    // ...and no backdrop is made of it.
    let backdrop = current.join("backdrop.ppm");
    fs::write(&backdrop, b"P6 an old one").unwrap();
    let out = s.run(&["backdrop"]);
    assert_eq!(out.status.code(), Some(1));
    assert!(!backdrop.exists());
    // Nothing of the key's in the folder but the link to it.
    assert!(!fs::read_dir(&current).unwrap().flatten().any(|e| {
        e.file_type().is_ok_and(|t| t.is_file())
            && fs::read(e.path()).is_ok_and(|b| b.starts_with(b"-----BEGIN"))
    }));

    // The folder on the way a link: refused as well.
    fs::remove_file(&shown).unwrap();
    let elsewhere = s.root.join("home/.ssh");
    fs::write(elsewhere.join("sea.jpg"), jpeg("not the sea")).unwrap();
    fs::remove_dir_all(&folder).unwrap();
    std::os::unix::fs::symlink(&elsewhere, &folder).unwrap();
    let out = copy(&s);
    assert_eq!(out.status.code(), Some(1));
    assert!(out.stdout.is_empty());

    // A file that is no picture, by its name only.
    fs::remove_file(&folder).unwrap();
    fs::create_dir_all(&folder).unwrap();
    fs::write(&shown, b"-----BEGIN OPENSSH PRIVATE KEY-----\n").unwrap(); // made up (nova-ci: fake)
    let out = copy(&s);
    assert_eq!(out.status.code(), Some(1));
    assert!(out.stdout.is_empty());
    let said = String::from_utf8_lossy(&out.stderr);
    assert!(
        said.contains("sea.jpg: not a picture Nova can show"),
        "{said}"
    );

    // Links the user made, where no app can make one, are followed: the
    // Pictures folder a link in the home folder to one on a data drive...
    fs::write(&shown, jpeg("the sea")).unwrap();
    let pictures = s.root.join("home/Pictures");
    let drive = s.root.join("drive/Pictures");
    fs::create_dir_all(drive.parent().unwrap()).unwrap();
    fs::rename(&pictures, &drive).unwrap();
    std::os::unix::fs::symlink(&drive, &pictures).unwrap();
    assert_eq!(copy(&s).stdout, jpeg("the sea"));
    // ...but not one in it, nor in a folder on the way.
    fs::remove_file(drive.join("Wallpapers/sea.jpg")).unwrap();
    std::os::unix::fs::symlink(&key, drive.join("Wallpapers/sea.jpg")).unwrap();
    assert!(copy(&s).stdout.is_empty());
    // A picture in ~/.config/nova/backgrounds a dotfile manager's link to
    // its own folder.
    let dotfiles = s.root.join("home/dotfiles/lake.jpg");
    fs::create_dir_all(dotfiles.parent().unwrap()).unwrap();
    fs::write(&dotfiles, jpeg("the lake")).unwrap();
    let config = s.root.join("home/.config/nova/backgrounds/lake.jpg");
    std::os::unix::fs::symlink(&dotfiles, &config).unwrap();
    fs::remove_file(&link).unwrap();
    std::os::unix::fs::symlink(&config, &link).unwrap();
    assert_eq!(copy(&s).stdout, jpeg("the lake"));
    // A link of /proc's, which names a process's files, is not.
    fs::remove_file(&link).unwrap();
    std::os::unix::fs::symlink("/proc/self/environ", &link).unwrap();
    let out = copy(&s);
    assert!(out.stdout.is_empty());
    let said = String::from_utf8_lossy(&out.stderr);
    assert!(
        said.contains("a link, which is not followed here"),
        "{said}"
    );
}

// What nova-theme prints of a file's name, a listing or an error, holds no
// control character: a line break or a terminal's escape in a name.
#[test]
fn names_are_printed_without_control_characters() {
    let s = Sandbox::new();
    s.ok(&["set", "white"]);
    let odd = s.photo_of("bell\u{7}\u{1b}[2J.jpg", &jpeg("a bell"));
    s.ok(&["bg", "set", odd.to_str().unwrap()]);
    let current = s.ok(&["bg", "current"]);
    assert!(current.ends_with("bell[2J.jpg\n"), "{current:?}");
    let missing = s.root.join("home/Downloads/gone\u{1b}]0;x\u{7}.jpg");
    let out = s.run(&["bg", "add", missing.to_str().unwrap()]);
    assert_eq!(out.status.code(), Some(1));
    let said = String::from_utf8_lossy(&out.stderr);
    assert!(said.contains("gone]0;x.jpg"), "{said}");
    assert!(
        !said.chars().any(|c| c.is_control() && c != '\n'),
        "{said:?}"
    );
}

// An app that can write to Pictures made a link in Wallpapers to a picture
// in a folder named with a tab (or a line break): `bg list --thumbnails`
// printed the file the link names as its fourth column, and the tab in it
// made a fifth of the app's choosing, a path the shell then decoded as the
// tile (a pipe there stops every picture in the shell). A background whose
// file's path holds a control character is not offered at all.
#[test]
fn a_link_to_a_path_with_a_tab_or_a_line_break_adds_no_column_or_row() {
    let s = Sandbox::new();
    s.ok(&["set", "nord"]);
    let wallpapers = s.root.join("home/Pictures/Wallpapers");
    fs::create_dir_all(&wallpapers).unwrap();
    let sea = wallpapers.join("sea.jpg");
    fs::write(&sea, jpeg("the sea")).unwrap();
    let pipe = wallpapers.join("pipe.jpg");
    mkfifo(&pipe);
    let mut links = Vec::new();
    for (name, odd) in [("tab.jpg", "a\t"), ("line.jpg", "a\n")] {
        // <odd><pipe>, a folder of folders down to a picture: the link's
        // file is "<odd>" then the pipe's path, which the tab or the line
        // break makes a field, or a row, of its own.
        let folder = s
            .root
            .join("home")
            .join(format!("{odd}{}", pipe.parent().unwrap().display()));
        fs::create_dir_all(&folder).unwrap();
        fs::write(folder.join("pipe.jpg"), jpeg("a picture")).unwrap();
        let link = wallpapers.join(name);
        std::os::unix::fs::symlink(folder.join("pipe.jpg"), &link).unwrap();
        links.push(link);
    }

    let rows = s.ok(&["bg", "list", "--thumbnails"]);
    for row in rows.lines() {
        assert_eq!(row.split('\t').count(), 5, "{rows:?}");
        assert!(!row.contains(pipe.to_str().unwrap()), "{rows:?}");
    }
    row_of(&rows, &sea);
    let listed = s.ok(&["bg", "list"]);
    for link in &links {
        let name = link.to_str().unwrap();
        assert!(!rows.contains(name), "{rows:?}");
        assert!(!listed.contains(name), "{listed:?}");
    }
    assert_eq!(rows.lines().count(), listed.lines().count(), "{rows:?}");
}

#[test]
fn a_background_deleted_is_replaced_by_the_themes_own_at_the_next_login() {
    let s = Sandbox::new();
    let (white, _) = nova_wallpapers(&s);
    s.ok(&["set", "white"]);
    let sea = s.root.join("home/Downloads/sea.jpg");
    fs::create_dir_all(sea.parent().unwrap()).unwrap();
    fs::write(&sea, jpeg("the sea")).unwrap();
    s.ok(&["bg", "add", "--set", sea.to_str().unwrap()]);
    let copy = s.root.join("home/Pictures/Wallpapers/sea.jpg");
    assert_eq!(s.background(), copy);
    fs::remove_file(&copy).unwrap();
    s.ok(&["refresh"]);
    assert_eq!(s.background(), white);
}

#[test]
fn draws_novas_wallpaper_for_a_palette() {
    let s = Sandbox::new();
    let out = s.root.join("pills.ppm");
    s.ok(&[
        "wallpaper",
        s.root
            .join("share/themes/catppuccin/colors.toml")
            .to_str()
            .unwrap(),
        out.to_str().unwrap(),
        "160x100",
    ]);
    let bytes = fs::read(&out).unwrap();
    assert!(bytes.starts_with(b"P6\n160 100\n255\n"));
    assert_eq!(bytes.len(), b"P6\n160 100\n255\n".len() + 160 * 100 * 3);
    assert_eq!(
        s.run(&["wallpaper", "x.toml", out.to_str().unwrap(), "0x5"])
            .status
            .code(),
        Some(2)
    );
    // Each design its own picture; the stepped row the one drawn by default.
    let colors = s.root.join("share/themes/catppuccin/colors.toml");
    let draw = |design: &str| {
        let out = s.root.join(format!("{design}.ppm"));
        s.ok(&[
            "wallpaper",
            "--design",
            design,
            colors.to_str().unwrap(),
            out.to_str().unwrap(),
            "160x100",
        ]);
        fs::read(out).unwrap()
    };
    let (stepped, wave, depth) = (draw("stepped"), draw("wave"), draw("depth"));
    assert_eq!(stepped, bytes);
    assert!(wave != stepped && depth != stepped && wave != depth);
    let other = s.run(&[
        "wallpaper",
        "--design",
        "spiral",
        colors.to_str().unwrap(),
        out.to_str().unwrap(),
    ]);
    assert_eq!(other.status.code(), Some(2));
    assert!(String::from_utf8_lossy(&other.stderr).contains("no design \"spiral\""));
}

#[test]
fn each_of_a_themes_wallpapers_is_drawn_again_in_its_own_design() {
    let s = Sandbox::new();
    let (_, nord) = nova_wallpapers(&s);
    let (wave, _) = designs(&s, "nord");
    let name = |file: &Path| file.file_name().unwrap().to_str().unwrap().to_owned();
    let real = |image: &Path| fs::canonicalize(image).unwrap().display().to_string();
    s.screens(&[(240, 80, 0)]);
    s.ok(&["set", "nord"]);
    let own = s.background_after(&nord);
    assert!(name(&own).starts_with("nord-240x80-120-v"), "{own:?}");
    s.ok(&["bg", "set", wave.to_str().unwrap()]);
    let copy = s.background_after(&wave);
    assert!(
        name(&copy).starts_with("nord+wave-240x80-120-v"),
        "{copy:?}"
    );
    // The wave drawn at the screen's size, as the engine draws it.
    let drawn = s.root.join("wave.ppm");
    s.ok(&[
        "wallpaper",
        "--design",
        "wave",
        s.root
            .join("share/themes/nord/colors.toml")
            .to_str()
            .unwrap(),
        drawn.to_str().unwrap(),
        "240x80",
    ]);
    assert_eq!(fs::read(&copy).unwrap(), fs::read(&drawn).unwrap());
    assert_ne!(fs::read(&copy).unwrap(), fs::read(&own).unwrap());
    // In use and picked, it is the installed +wave; the greeter is given it.
    assert_eq!(s.ok(&["bg", "current"]), format!("{}\n", real(&wave)));
    let link = s.state().join("current/background");
    let greeter = s.run(&["greeter-copy", link.to_str().unwrap()]);
    assert!(greeter.status.success());
    assert_eq!(greeter.stdout, ppm(PAPER, DEEP_BLUE));
    // Back to the theme's own: its copy, kept, shown at once.
    s.ok(&["bg", "set", nord.to_str().unwrap()]);
    assert_eq!(s.background(), own);
}

#[test]
fn novas_wallpaper_is_drawn_again_at_the_screens_size() {
    let s = Sandbox::new();
    let (white, nord) = nova_wallpapers(&s);
    let copies = s.state().join("wallpapers");
    let named = |copy: &Path, start: &str| {
        let name = copy.file_name().unwrap().to_str().unwrap();
        assert!(
            copy.starts_with(&copies) && name.starts_with(start) && name.ends_with(".jpg"),
            "{} is no copy {start}…",
            copy.display()
        );
    };

    // With no screens to draw it for (outside Hyprland), or screens of the
    // size the package draws it at, it is shown as it is installed, and
    // `sharpen` says why.
    s.ok(&["set", "nord"]);
    assert!(s.ok(&["sharpen"]).contains("not in a Hyprland session"));
    assert_eq!(s.background(), nord);
    s.screens(&[(3840, 2400, 0)]);
    assert!(s
        .ok(&["sharpen"])
        .contains("show the installed picture as it is"));
    // A P1 and an ultrawide: each crops the installed picture at its own
    // pixels.
    s.screens(&[(3840, 2400, 0), (3440, 1440, 0)]);
    assert!(s
        .ok(&["sharpen"])
        .contains("show the installed picture as it is"));
    assert_eq!(s.background(), nord);
    assert!(!copies.exists());

    // On a screen of another size it is shown at once, then drawn again at
    // that size in the background and shown in its place.
    s.screens(&[(240, 80, 0)]);
    s.ok(&["set", "white"]);
    assert_eq!(s.background(), white);
    let white_copy = s.background_after(&white);
    named(&white_copy, "white-240x80-120-v");
    // Drawn in a scope of its own in background.slice.
    let scoped = s.log("systemd-run");
    assert!(
        scoped.lines().any(|l| l.contains("--scope")
            && l.contains("--slice=background.slice")
            && l.ends_with("sharpen 240x80")),
        "{scoped}"
    );
    assert!(fs::read(&white_copy)
        .unwrap()
        .starts_with(b"P6\n240 80\n255\n"));
    assert!(s
        .log("nova-shell")
        .contains(&format!("background swap {}", white_copy.display())));
    assert!(s.ok(&["sharpen"]).contains("is shown already"));
    // In use and picked, it is still Nova's wallpaper.
    let real = |image: &Path| fs::canonicalize(image).unwrap().display().to_string();
    assert_eq!(s.ok(&["bg", "current"]), format!("{}\n", real(&white)));
    assert_eq!(s.ok(&["bg", "next"]), "");
    assert_eq!(
        s.background(),
        s.state().join("current/theme/backgrounds/nova.svg")
    );

    // Once drawn, it is shown at once.
    s.ok(&["set", "nord"]);
    let nord_copy = s.background_after(&nord);
    named(&nord_copy, "nord-240x80-120-v");
    s.ok(&["set", "white"]);
    assert_eq!(
        s.background(),
        s.state().join("current/theme/backgrounds/nova.svg")
    );
    s.ok(&["bg", "set", white.to_str().unwrap()]);
    assert_eq!(s.background(), white_copy);
    s.ok(&["bg", "set", nord.to_str().unwrap()]);
    assert_eq!(s.background(), nord_copy);

    // Other colors for the theme: drawn again, and the old copy removed;
    // another theme's copy is kept.
    let colors = s.root.join("share/themes/nord/colors.toml");
    let text = fs::read_to_string(&colors).unwrap();
    let changed = text.replace(
        "wallpaper = \"cyan blue magenta\"",
        "wallpaper = \"red yellow\"",
    );
    assert_ne!(changed, text);
    fs::write(&colors, changed).unwrap();
    s.ok(&["set", "nord"]);
    let redrawn = s.background_after(&nord);
    named(&redrawn, "nord-240x80-120-v");
    assert_ne!(redrawn, nord_copy);
    assert!(!nord_copy.exists());
    assert!(white_copy.exists());

    // A screen turned on its side, seen as the session starts: a copy of
    // its shape, the row smaller to fit its width. Until it is drawn, the
    // installed picture stands in, which the turned screen scales up less
    // than the copy for the wide one. That copy stays, the last drawn, for
    // when the screen turns back.
    s.screens(&[(240, 80, 1)]);
    s.ok(&["refresh"]);
    assert_eq!(s.background(), nord);
    let turned = s.background_after(&nord);
    named(&turned, "nord-80x240-61-v");
    assert!(redrawn.exists());
    // Two screens, a wide one and a tall one: drawn at the scale the wide
    // one needs, the larger, and as large as each one's view of it, so that
    // each shows the row as it would alone. The session's display watch runs `sharpen`
    // when one comes or goes. Only now does the copy before last go.
    s.screens(&[(240, 80, 0), (240, 80, 1)]);
    let said = s.ok(&["sharpen"]);
    assert!(said.contains("in the background"), "{said}");
    assert_eq!(s.background(), nord);
    let both = s.background_after(&nord);
    named(&both, "nord-240x474-120-v");
    assert!(!redrawn.exists() && turned.exists());
    // Back to one screen of the package's size: the wallpaper as installed,
    // and its copies gone but the last shown.
    s.screens(&[(3840, 2400, 0)]);
    s.ok(&["sharpen"]);
    assert_eq!(real(&s.background_after(&both)), real(&nord));
    assert!(!turned.exists() && both.exists());

    // Any other picture is shown as it is.
    let photo = s.photo("mountain.jpg");
    s.screens(&[(240, 80, 0)]);
    s.ok(&["bg", "set", photo.to_str().unwrap()]);
    assert!(s
        .ok(&["sharpen", "480x160"])
        .contains("not one of Nova's wallpapers"));
    assert!(s.ok(&["sharpen"]).contains("not one of Nova's wallpapers"));
    assert_eq!(s.background(), photo);
}

/// Holds `sharpen`'s place in the queue (run/nova/sharpen.waiting), so that
/// a `sharpen` started meanwhile ends at once and draws nothing: what is
/// chosen for the screens is seen without a copy drawn at their size.
fn queue_held(s: &Sandbox) -> fs::File {
    let waiting = s.root.join("run/nova/sharpen.waiting");
    fs::create_dir_all(waiting.parent().unwrap()).unwrap();
    let held = fs::File::create(&waiting).unwrap();
    held.lock().unwrap();
    held
}

// The shell shows the installed 3840x2400 picture scaled to fill each screen
// and cropped, scaled down smoothly at the screen's own pixels: a copy drawn
// at their size looked the same (0.5 of 255 apart at 2560x1440) and took 20
// s of CPU. Only screens that need more pixels, or a shape the installed
// picture cuts the row off in, have one drawn.
#[test]
fn only_screens_the_installed_picture_cannot_serve_have_a_copy_drawn() {
    let s = Sandbox::new();
    let (_, nord) = nova_wallpapers(&s);
    s.ok(&["set", "nord"]);
    let _queue = queue_held(&s);
    for screens in [
        &[(2560, 1440, 0)][..],
        &[(1920, 1080, 0)],
        &[(3840, 2160, 0)],
        &[(3840, 2400, 0), (3440, 1440, 0)],
        &[(2560, 1600, 0), (1920, 1080, 0)],
        &[(1600, 1200, 0)],
        &[(2560, 1080, 0)],
    ] {
        s.screens(screens);
        let said = s.ok(&["sharpen"]);
        assert!(
            said.contains("the screens show the installed picture as it is"),
            "{screens:?}: {said}"
        );
        assert_eq!(s.background(), nord);
    }
    assert!(!s.state().join("wallpapers").exists());
    for (screens, copy) in [
        // 5K, 8K, a 16:10 screen beside 8K (7680x4800, which was past
        // the cap: the 8K screen showed the installed picture scaled up
        // 2x), and past the cap's 7680x4800 pixels: a copy that large,
        // scaled up a little.
        (&[(5120, 2880, 0)][..], "nord-5120x2880-3200-v"),
        (&[(7680, 4320, 0)], "nord-7680x4320-4800-v"),
        (&[(7680, 4320, 0), (3840, 2400, 0)], "nord-7680x4800-4800-v"),
        (&[(15360, 8640, 0)], "nord-8095x4553-5060-v"),
        // Wider than 21:9, and turned on its side: the row drawn smaller,
        // whole, where the installed picture cuts it off.
        (&[(5120, 1440, 0)], "nord-5120x1440-2160-v"),
        (&[(3840, 1080, 0)], "nord-3840x1080-1620-v"),
        (&[(1920, 1200, 1)], "nord-1200x1920-912-v"),
    ] {
        s.screens(screens);
        let said = s.ok(&["sharpen"]);
        let drawing = format!("drawing {}", s.state().join("wallpapers").display());
        assert!(
            said.lines()
                .any(|l| l.starts_with(&format!("{drawing}/{copy}"))
                    && l.ends_with("in the background")),
            "{screens:?}: {said}"
        );
        assert_eq!(s.background(), nord);
    }
}

// While the copy for the screens is drawn (minutes at 8K, at the lowest
// priority), they show the picture closest to it: the installed one or a
// copy drawn before, scaled up the least, the row as large as can be.
#[test]
fn while_a_copy_is_drawn_the_picture_closest_to_it_is_shown() {
    let s = Sandbox::new();
    let (white, nord) = nova_wallpapers(&s);
    let copies = s.state().join("wallpapers");
    s.ok(&["set", "nord"]);
    s.screens(&[(240, 80, 0)]);
    s.ok(&["sharpen", "240x80"]);
    let small = s.background();
    let name = small.file_name().unwrap().to_str().unwrap().to_owned();
    let tag = name.strip_prefix("nord-240x80-120-").unwrap().to_owned();
    let drawn = |size: &str| {
        let copy = copies.join(format!("nord-{size}-{tag}"));
        fs::write(&copy, ppm(DEEP_BLUE, DEEP_BLUE)).unwrap();
        copy
    };
    let _queue = queue_held(&s);
    let sharpen = |screens: &[(u32, u32, u32)], shown: &Path| {
        s.screens(screens);
        let said = s.ok(&["sharpen"]);
        assert!(said.contains("in the background"), "{screens:?}: {said}");
        assert_eq!(s.background(), shown, "{screens:?}: {said}");
    };

    // A 5K screen plugged in: the installed picture, which it scales up
    // 1.33x, rather than the copy for the small screen.
    sharpen(&[(5120, 2880, 0)], &nord);
    assert!(s
        .log("nova-shell")
        .ends_with(&format!("-q background swap {}\n", nord.display())));
    // An 8K screen, with a copy for 5K drawn: that copy, scaled up 1.5x,
    // rather than the installed picture, 2x.
    let five_k = drawn("5120x2880-3200");
    sharpen(&[(7680, 4320, 0)], &five_k);
    assert!(s
        .log("nova-shell")
        .ends_with(&format!("-q background swap {}\n", five_k.display())));
    // Picked again on it, the same at once.
    s.ok(&["bg", "set", white.to_str().unwrap()]);
    s.ok(&["bg", "set", nord.to_str().unwrap()]);
    assert_eq!(s.background(), five_k);
    // A 6K screen, with a copy for 8K drawn too: the one it does not scale
    // up at all.
    let eight_k = drawn("7680x4320-4800");
    sharpen(&[(6016, 3384, 0)], &eight_k);
    // The laptop's own screen open beside the 8K one: the 8K copy, which
    // shows the row a tenth larger on the laptop meanwhile, rather than the
    // installed picture scaled up 2x on the 8K screen, or the 5K copy.
    s.screens(&[(7680, 4320, 0), (3840, 2400, 0)]);
    s.ok(&["bg", "set", white.to_str().unwrap()]);
    s.ok(&["bg", "set", nord.to_str().unwrap()]);
    assert_eq!(s.background(), eight_k);
    // A copy in other colors, even one drawn for these screens, is none.
    let version = tag.split('-').next().unwrap();
    let other = copies.join(format!(
        "nord-7680x4800-4800-{version}-00000000000000aa.jpg"
    ));
    fs::write(&other, ppm(DUSK_PINK, DUSK_PINK)).unwrap();
    sharpen(&[(7680, 4320, 0), (3840, 2400, 0)], &eight_k);
    s.ok(&["bg", "set", white.to_str().unwrap()]);
    s.ok(&["bg", "set", nord.to_str().unwrap()]);
    assert_eq!(s.background(), eight_k);
    // A screen turned on its side, with a copy for a smaller one turned
    // too: that copy, the row whole and a ninth larger, scaled up 1.33x,
    // rather than the installed picture, which cuts the row off, or the
    // copies for 5K and 8K, which it would scale down but which show the
    // row 2.6 times as large.
    let turned = drawn("1200x1920-912");
    sharpen(&[(2560, 1440, 1)], &turned);
}

// The `sharpen` that changes the background goes on after it: it removes
// the copies no longer shown and tells the shell. background_after() waits
// for it to end, so that a check after it sees all it did: here the shell
// is slow to be told, as any step after the change can be under load
// (sec-portal's nova-verify saw a copy not yet removed). Waiting for the
// change alone, the check found the shell not told.
#[test]
fn a_new_background_is_checked_once_its_sharpen_has_ended() {
    let s = Sandbox::new();
    let (white, _) = nova_wallpapers(&s);
    fs::write(
        s.root.join("bin/nova-shell"),
        format!(
            "#!/bin/sh\n/usr/bin/sleep 0.5\necho \"$*\" >> \"{}/nova-shell.log\"\n",
            s.root.display()
        ),
    )
    .unwrap();
    s.screens(&[(240, 80, 0)]);
    s.ok(&["set", "white"]);
    let copy = s.background_after(&white);
    assert!(s
        .log("nova-shell")
        .contains(&format!("background swap {}", copy.display())));
}

#[test]
fn a_copy_gone_gives_way_to_the_installed_picture() {
    let s = Sandbox::new();
    let (_, nord) = nova_wallpapers(&s);
    let real = |image: &Path| fs::canonicalize(image).unwrap().display().to_string();
    let told = || {
        s.log("nova-shell")
            .lines()
            .last()
            .unwrap_or_default()
            .to_owned()
    };
    s.screens(&[(240, 80, 0)]);
    s.ok(&["set", "nord"]);
    let copy = s.background_after(&nord);
    let backdrop = fs::read(s.state().join("current/backdrop.ppm")).unwrap();
    // The greeter keeps the installed picture: only the theme is applied.
    assert_eq!(s.log("nova-theme-apply"), "\n");

    // The copies' folder gone, and all in it: the background is still Nova's
    // wallpaper, and the next login shows it at once, without setting the
    // theme again, then draws it again.
    let copies = s.state().join("wallpapers");
    fs::remove_dir_all(&copies).unwrap();
    assert_eq!(s.ok(&["bg", "current"]), format!("{}\n", real(&nord)));
    s.ok(&["refresh"]);
    assert_eq!(s.background(), nord);
    assert_eq!(s.background_after(&nord), copy);
    assert!(copy.is_file());
    // The lock's backdrop is the installed picture's, copy or not.
    assert_eq!(
        fs::read(s.state().join("current/backdrop.ppm")).unwrap(),
        backdrop
    );

    // So do `sharpen` (the display watch's) and `set`.
    for again in [&["sharpen"][..], &["set", "nord"]] {
        fs::remove_dir_all(&copies).unwrap();
        s.ok(again);
        assert_eq!(s.background(), nord, "{again:?}");
        assert_eq!(s.background_after(&nord), copy);
    }

    // Only the copy removed, the folder kept: the same.
    fs::remove_file(&copy).unwrap();
    s.ok(&["refresh"]);
    assert_eq!(s.background(), nord);
    assert_eq!(s.background_after(&nord), copy);

    // Gone while the screens changed to ones the installed picture fits,
    // so that no copy follows: the shell is told of it, which reads the
    // picture again at the next change of screens and would find nothing.
    for again in [&["refresh"][..], &["sharpen"]] {
        s.screens(&[(240, 80, 0)]);
        s.ok(&["sharpen", "240x80"]);
        assert_eq!(s.background(), copy, "{again:?}");
        fs::remove_dir_all(&copies).unwrap();
        s.screens(&[(3840, 2400, 0)]);
        s.ok(again);
        assert_eq!(s.background(), nord, "{again:?}");
        assert_eq!(
            told(),
            format!("-q background swap {}", real(&nord)),
            "{again:?}"
        );
    }
}

#[test]
fn a_copy_that_cannot_be_saved_is_not_tried_again_until_the_next_login() {
    let s = Sandbox::new();
    let (_, nord) = nova_wallpapers(&s);
    s.ok(&["set", "nord"]);
    // A folder that cannot take it: it is a file.
    let copies = s.state().join("wallpapers");
    fs::write(&copies, "").unwrap();
    let failed = s.run(&["sharpen", "240x80"]);
    assert!(!failed.status.success());
    assert!(s
        .ok(&["sharpen", "240x80"])
        .contains("not tried again until the next login"));
    s.screens(&[(240, 80, 0)]);
    assert!(s
        .ok(&["sharpen"])
        .contains("not tried again until the next login"));
    assert_eq!(s.background(), nord);
    // At the next login (a new runtime folder) it is tried again.
    fs::remove_file(s.root.join("run/nova/sharpen.failed")).unwrap();
    fs::remove_file(&copies).unwrap();
    s.ok(&["sharpen", "240x80"]);
    assert_ne!(s.background(), nord);
}

/// recheck107's attack, should anything come to write in Nova's state
/// folder: links planted where a drawing writes, by the names it writes
/// (its process number guessed), or the copies' folder made a link to one of
/// the user's.
#[test]
fn a_copy_is_written_through_no_link_nor_into_a_folder_that_is_one() {
    let s = Sandbox::new();
    let (_, nord) = nova_wallpapers(&s);
    s.ok(&["set", "nord"]);
    let private = s.root.join("home/private");
    fs::create_dir_all(&private).unwrap();
    let keys = private.join("authorized_keys");
    let bashrc = private.join("bashrc");
    fs::write(&keys, "ssh-ed25519 AAAA the user\n").unwrap();
    fs::write(&bashrc, "export PATH\n").unwrap();
    let untouched = || {
        assert_eq!(
            fs::read_to_string(&keys).unwrap(),
            "ssh-ed25519 AAAA the user\n"
        );
        assert_eq!(fs::read_to_string(&bashrc).unwrap(), "export PATH\n");
    };
    s.ok(&["sharpen", "240x80"]);
    let first = s.background();
    let name = first.file_name().unwrap().to_str().unwrap().to_owned();
    let tag = name.strip_prefix("nord-240x80-120-").unwrap();
    // The next copy's own name and its hidden ones, each a link.
    let next = format!("nord-480x160-240-{tag}");
    let plant = format!(
        "c=$ROOT/home/.local/state/nova/wallpapers p=$ROOT/home/private\n\
         ln -s \"$p/authorized_keys\" \"$c/.{next}.$$.jpg\"\n\
         ln -s \"$p/bashrc\" \"$c/.{next}.$$.ppm\"\n\
         ln -s \"$p/bashrc\" \"$c/{next}\""
    );
    let out = s.run_after(&plant, &["sharpen", "480x160"]);
    assert!(
        out.status.success(),
        "{}",
        String::from_utf8_lossy(&out.stderr)
    );
    untouched();
    let copies = s.state().join("wallpapers");
    assert_eq!(s.background(), copies.join(&next));
    let drawn = fs::symlink_metadata(copies.join(&next)).unwrap();
    assert!(drawn.is_file());
    assert!(fs::read(copies.join(&next))
        .unwrap()
        .starts_with(b"P6\n480 160\n255\n"));
    assert!(s
        .log("vips")
        .lines()
        .all(|l| l.starts_with("copy stdin .jpg[Q=")));
    // No hidden file left, planted or not.
    let hidden: Vec<String> = fs::read_dir(&copies)
        .unwrap()
        .map(|e| e.unwrap().file_name().into_string().unwrap())
        .filter(|n| n.starts_with('.'))
        .collect();
    assert!(hidden.is_empty(), "{hidden:?}");

    // The folder a link to one of the user's, with a picture by a copy's
    // name and files by copies' names in it: nothing is shown from it,
    // drawn into it or removed from it.
    let pictures = private.join("pictures");
    fs::create_dir_all(&pictures).unwrap();
    let theirs = ["holiday.jpg", "nord-2x2-2-v1-0123456789abcdef.jpg"];
    for kept in theirs {
        fs::write(pictures.join(kept), "theirs").unwrap();
    }
    fs::write(pictures.join(format!("nord-240x80-120-{tag}")), "theirs").unwrap();
    fs::rename(&copies, s.state().join("moved")).unwrap();
    std::os::unix::fs::symlink(&pictures, &copies).unwrap();
    let refused = s.run(&["sharpen", "720x240"]);
    assert!(!refused.status.success());
    assert!(String::from_utf8_lossy(&refused.stderr).contains("a link, which is not followed here"));
    s.ok(&["refresh"]);
    assert_eq!(s.background(), nord);
    let mut left: Vec<String> = fs::read_dir(&pictures)
        .unwrap()
        .map(|e| e.unwrap().file_name().into_string().unwrap())
        .collect();
    left.sort();
    let mut expected: Vec<String> = theirs.iter().map(|n| n.to_string()).collect();
    expected.push(format!("nord-240x80-120-{tag}"));
    expected.sort();
    assert_eq!(left, expected);
    untouched();
}

// The copies were kept in ~/.cache/nova/wallpapers, which a Flatpak app given
// `xdg-cache` may write to (recheck134's W3 and W4). It could make
// ~/.cache/nova a link to a folder of the user's: copies were drawn into it
// and pruned from it. They are kept in Nova's state folder now, and nothing
// under ~/.cache is written or removed.
#[test]
fn a_cache_that_is_a_link_is_neither_drawn_into_nor_pruned() {
    let s = Sandbox::new();
    let (_, nord) = nova_wallpapers(&s);
    s.ok(&["set", "nord"]);
    let theirs = s.root.join("home/private");
    fs::create_dir_all(theirs.join("wallpapers")).unwrap();
    let kept = [
        "holiday.jpg",
        "nord-2x2-2-v1-0123456789abcdef.jpg",
        "gone-2x2-2-v1-0123456789abcdef.jpg",
        ".nord-2x2-2-v1-0123456789abcdef.jpg.123.jpg",
    ];
    for name in kept {
        fs::write(theirs.join("wallpapers").join(name), "theirs").unwrap();
    }
    fs::create_dir_all(s.root.join("home/.cache")).unwrap();
    std::os::unix::fs::symlink(&theirs, s.root.join("home/.cache/nova")).unwrap();
    let mut shown = Vec::new();
    for size in ["240x80", "480x160", "3840x2400"] {
        s.ok(&["sharpen", size]);
        shown.push(s.background());
    }
    let mut left: Vec<String> = fs::read_dir(theirs.join("wallpapers"))
        .unwrap()
        .map(|e| e.unwrap().file_name().into_string().unwrap())
        .collect();
    left.sort();
    let mut expected: Vec<String> = kept.iter().map(|n| n.to_string()).collect();
    expected.sort();
    assert_eq!(left, expected);
    for name in kept {
        assert_eq!(
            fs::read_to_string(theirs.join("wallpapers").join(name)).unwrap(),
            "theirs"
        );
    }
    assert!(shown[0].starts_with(s.state().join("wallpapers")));
    assert!(shown[1].starts_with(s.state().join("wallpapers")));
    assert_eq!(shown[2], nord);
}

// An app given the cache could put a file at the next copy's name, where
// `sharpen` took it for a copy drawn and showed it as the background with no
// card asking (W4). Nothing in the cache is shown now.
#[test]
fn a_file_put_at_a_copys_name_in_the_cache_is_never_shown() {
    let s = Sandbox::new();
    nova_wallpapers(&s);
    s.ok(&["set", "nord"]);
    s.ok(&["sharpen", "240x80"]);
    let first = s.background();
    let name = first.file_name().unwrap().to_str().unwrap().to_owned();
    let tag = name.strip_prefix("nord-240x80-120-").unwrap();
    let next = format!("nord-480x160-240-{tag}");
    let cache = s.root.join("home/.cache/nova/wallpapers");
    fs::create_dir_all(&cache).unwrap();
    let planted = ppm(DUSK_PINK, DUSK_PINK);
    fs::write(cache.join(&next), &planted).unwrap();
    s.ok(&["sharpen", "480x160"]);
    assert_eq!(s.background(), s.state().join("wallpapers").join(&next));
    assert!(fs::read(s.background())
        .unwrap()
        .starts_with(b"P6\n480 160\n255\n"));
    assert_eq!(fs::read(cache.join(&next)).unwrap(), planted);
}

// The state folder may be a link (the user's choice), but nothing below it:
// a copies' folder that is a link is refused, drawn into and pruned from
// never, and nothing in it shown.
#[test]
fn a_copies_folder_in_the_state_folder_that_is_a_link_is_refused() {
    let s = Sandbox::new();
    let (_, nord) = nova_wallpapers(&s);
    s.ok(&["set", "nord"]);
    let copies = s.state().join("wallpapers");
    let theirs = s.root.join("home/private/pictures");
    fs::create_dir_all(&theirs).unwrap();
    let refused = |s: &Sandbox| {
        for size in ["240x80", "480x160"] {
            let out = s.run(&["sharpen", size]);
            let said = String::from_utf8_lossy(&out.stderr);
            assert!(!out.status.success(), "{said}");
            assert!(
                said.contains("wallpapers: a link, which is not followed here"),
                "{said}"
            );
        }
    };
    std::os::unix::fs::symlink(&theirs, &copies).unwrap();
    refused(&s);
    assert_eq!(s.background(), nord);
    assert_eq!(fs::read_dir(&theirs).unwrap().count(), 0);

    // Made a link once a copy is shown, to a folder with a file by the
    // copy's name in it: nothing in it is shown. (A new login, as copies
    // that could not be saved are not tried again until then.)
    fs::remove_file(&copies).unwrap();
    fs::remove_file(s.root.join("run/nova/sharpen.failed")).unwrap();
    s.ok(&["sharpen", "240x80"]);
    let copy = s.background();
    assert_eq!(copy.parent(), Some(copies.as_path()));
    fs::write(theirs.join(copy.file_name().unwrap()), "theirs").unwrap();
    fs::remove_dir_all(&copies).unwrap();
    std::os::unix::fs::symlink(&theirs, &copies).unwrap();
    refused(&s);
    s.ok(&["refresh"]);
    assert_eq!(s.background(), nord);
    let left: Vec<_> = fs::read_dir(&theirs)
        .unwrap()
        .map(|e| e.unwrap().file_name())
        .collect();
    assert_eq!(left, [copy.file_name().unwrap()]);
    assert_eq!(
        fs::read_to_string(theirs.join(copy.file_name().unwrap())).unwrap(),
        "theirs"
    );
}

// A background an older Nova left naming its copy in ~/.cache is Nova's
// wallpaper still, but that copy counts as not drawn: the installed picture
// is shown at once, and drawn again in the state folder. The old copy is
// left where it is, as ~/.cache/nova may lead anywhere.
#[test]
fn a_copy_an_older_nova_kept_in_the_cache_is_drawn_again_in_the_state_folder() {
    let s = Sandbox::new();
    let (_, nord) = nova_wallpapers(&s);
    s.screens(&[(240, 80, 0)]);
    s.ok(&["set", "nord"]);
    let copy = s.background_after(&nord);
    let name = copy.file_name().unwrap().to_owned();
    let cache = s.root.join("home/.cache/nova/wallpapers");
    fs::create_dir_all(&cache).unwrap();
    let old = cache.join(&name);
    fs::write(&old, ppm(DUSK_PINK, DUSK_PINK)).unwrap();
    // The state folder's copy gone too, so that it is drawn again (an older
    // Nova had none there).
    let _ = fs::remove_dir_all(s.state().join("wallpapers"));
    let link = s.state().join("current/background");
    fs::remove_file(&link).unwrap();
    std::os::unix::fs::symlink(&old, &link).unwrap();
    let real = |image: &Path| fs::canonicalize(image).unwrap().display().to_string();
    assert_eq!(s.ok(&["bg", "current"]), format!("{}\n", real(&nord)));
    s.ok(&["refresh"]);
    assert_eq!(s.background(), nord);
    assert_eq!(s.background_after(&nord), copy);
    assert!(fs::read(&copy).unwrap().starts_with(b"P6\n240 80\n255\n"));
    assert_eq!(fs::read(&old).unwrap(), ppm(DUSK_PINK, DUSK_PINK));
}

#[test]
fn a_picture_drawn_by_hand_is_written_through_no_link() {
    let s = Sandbox::new();
    let folder = s.root.join("home/Pictures/Wallpapers");
    fs::create_dir_all(&folder).unwrap();
    let keys = s.root.join("home/authorized_keys");
    fs::write(&keys, "ssh-ed25519 AAAA the user\n").unwrap();
    let colors = s.root.join("share/themes/catppuccin/colors.toml");
    let out = folder.join("mine.jpg");
    let plant = "w=$ROOT/home/Pictures/Wallpapers k=$ROOT/home/authorized_keys\n\
                 ln -s \"$k\" \"$w/.mine.jpg.$$.jpg\"\nln -s \"$k\" \"$w/mine.jpg\"";
    let drawn = s.run_after(
        plant,
        &[
            "wallpaper",
            colors.to_str().unwrap(),
            out.to_str().unwrap(),
            "240x80",
        ],
    );
    assert!(
        drawn.status.success(),
        "{}",
        String::from_utf8_lossy(&drawn.stderr)
    );
    assert_eq!(
        fs::read_to_string(&keys).unwrap(),
        "ssh-ed25519 AAAA the user\n"
    );
    assert!(fs::symlink_metadata(&out).unwrap().is_file());
    assert!(fs::read(&out).unwrap().starts_with(b"P6\n240 80\n255\n"));
    assert_eq!(fs::read_dir(&folder).unwrap().count(), 1);
    assert!(s
        .log("vips")
        .contains("copy stdin .jpg[Q=95,subsample-mode=off,keep=none,optimize-coding]"));
}

#[test]
fn while_one_sharpen_waits_for_its_turn_another_leaves_it_to_it() {
    let s = Sandbox::new();
    let (_, nord) = nova_wallpapers(&s);
    s.ok(&["set", "nord"]);
    let waiting = s.root.join("run/nova/sharpen.waiting");
    fs::create_dir_all(waiting.parent().unwrap()).unwrap();
    let held = fs::File::create(&waiting).unwrap();
    held.lock().unwrap();
    assert!(s
        .ok(&["sharpen", "240x80"])
        .contains("another sharpen is waiting for its turn"));
    assert_eq!(s.background(), nord);
    drop(held);
    assert!(s.ok(&["sharpen", "240x80"]).contains("showing"));
    assert_ne!(s.background(), nord);
}

#[test]
fn a_sharpen_whose_turn_comes_late_draws_for_the_screens_there_are_then() {
    let s = Sandbox::new();
    let (_, nord) = nova_wallpapers(&s);
    s.ok(&["set", "nord"]);
    // Started for a screen that has gone since (quick changes queue their
    // drawings, and a later one may take its turn first): Hyprland is asked
    // again once its turn comes.
    s.screens(&[(240, 80, 0)]);
    assert!(s.ok(&["sharpen", "480x160"]).contains("showing"));
    let copy = s.background();
    assert_ne!(copy, nord);
    assert!(copy
        .file_name()
        .unwrap()
        .to_str()
        .unwrap()
        .starts_with("nord-240x80-120-v"));
    assert!(s.ok(&["sharpen", "480x160"]).contains("is shown already"));
}

#[test]
fn a_copy_for_screens_gone_while_it_was_drawn_is_not_shown() {
    let s = Sandbox::new();
    let (_, nord) = nova_wallpapers(&s);
    let real = |image: &Path| fs::canonicalize(image).unwrap().display().to_string();
    let name = |file: &Path| file.file_name().unwrap().to_str().unwrap().to_owned();
    s.ok(&["set", "nord"]);
    // Drawn for a screen of 240x80 that, meanwhile, gave way to one the
    // installed picture fits: that stays, and the shell is not told of
    // the copy, which it would show scaled up.
    s.screens(&[(240, 80, 0)]);
    s.screens_after_a_draw(&[(3840, 2400, 0)]);
    assert!(s.ok(&["sharpen", "240x80"]).contains("is shown already"));
    assert_eq!(real(&s.background()), real(&nord));
    assert!(!s.log("nova-shell").contains("nord-240x80"));
    // Drawn for one of 480x160 that gave way to one turned on its side:
    // drawn again for that one, and only that one shown. The first is kept,
    // the last drawn before it, for when that screen comes back.
    s.screens(&[(480, 160, 0)]);
    s.screens_after_a_draw(&[(240, 80, 1)]);
    assert!(s.ok(&["sharpen", "480x160"]).contains("showing"));
    let copy = s.background();
    assert!(name(&copy).starts_with("nord-80x240-61-v"), "{copy:?}");
    assert!(!s.log("nova-shell").contains("nord-480x160"));
    let mut kept: Vec<String> = fs::read_dir(copy.parent().unwrap())
        .unwrap()
        .map(|e| e.unwrap().file_name().into_string().unwrap())
        .collect();
    kept.sort();
    assert_eq!(kept.len(), 2, "{kept:?}");
    assert!(kept[0].starts_with("nord-480x160-240-v") && kept[1] == name(&copy));
}

// The greeter shows the installed picture for a copy of Nova's wallpaper, as
// the lock's backdrop is made of it: a file of the system's. So the copy's
// own path is never walked for either: Nova's state folder may be a link (in
// ~/.local/state, where none is followed), and an older Nova's copy, in the
// cache, may be anywhere ~/.cache/nova leads.
#[test]
fn the_greeter_is_given_the_installed_picture_for_a_copy() {
    let s = Sandbox::new();
    let (_, nord) = nova_wallpapers(&s);
    s.screens(&[(240, 80, 0)]);
    s.ok(&["set", "nord"]);
    let copy = s.background_after(&nord);
    let link = s.state().join("current/background");
    let greeter = |s: &Sandbox| {
        let out = s.run(&["greeter-copy", link.to_str().unwrap()]);
        assert!(
            out.status.success(),
            "{}",
            String::from_utf8_lossy(&out.stderr)
        );
        out.stdout
    };
    let state = s.state();
    let elsewhere = s.root.join("state");
    fs::rename(&state, &elsewhere).unwrap();
    std::os::unix::fs::symlink(&elsewhere, &state).unwrap();
    assert!(copy.is_file());
    assert_eq!(greeter(&s), ppm(DEEP_BLUE, DEEP_BLUE));
    s.ok(&["backdrop"]);
    let out = s.run(&["greeter-copy", copy.to_str().unwrap()]);
    assert_eq!(out.status.code(), Some(1));
    assert!(
        String::from_utf8_lossy(&out.stderr).contains("a link, which is not followed here"),
        "{}",
        String::from_utf8_lossy(&out.stderr)
    );

    // A background an older Nova left naming its copy in the cache, with
    // ~/.cache/nova a link to a folder of the user's that has a file by
    // that name: the installed picture, never that file.
    let theirs = s.root.join("home/private/wallpapers");
    fs::create_dir_all(&theirs).unwrap();
    fs::write(theirs.join(copy.file_name().unwrap()), "theirs").unwrap();
    fs::create_dir_all(s.root.join("home/.cache")).unwrap();
    std::os::unix::fs::symlink(s.root.join("home/private"), s.root.join("home/.cache/nova"))
        .unwrap();
    let old = s
        .root
        .join("home/.cache/nova/wallpapers")
        .join(copy.file_name().unwrap());
    fs::remove_file(&link).unwrap();
    std::os::unix::fs::symlink(&old, &link).unwrap();
    assert_eq!(greeter(&s), ppm(DEEP_BLUE, DEEP_BLUE));
    s.ok(&["backdrop"]);
}
