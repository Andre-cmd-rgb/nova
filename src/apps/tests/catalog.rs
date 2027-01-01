//! nova-apps-catalog on a computer of the test's own, all under a scratch
//! folder: Flathub's app list in a flatpak installation, Arch's (one of them
//! gzipped) with an icon, and stand-ins for flatpak, pacman and
//! vipsthumbnail.

use std::fs;
use std::os::unix::fs::symlink;
use std::path::{Path, PathBuf};
use std::process::{Command, Output};

use nova_sd::testing::runnable;

const BIN: &str = env!("CARGO_BIN_EXE_nova-apps-catalog");

fn scratch(name: &str) -> PathBuf {
    let dir = std::env::temp_dir().join(format!("nova-apps-catalog-{name}-{}", std::process::id()));
    let _ = fs::remove_dir_all(&dir);
    fs::create_dir_all(&dir).unwrap();
    dir
}

fn write(path: &Path, text: &str) {
    fs::create_dir_all(path.parent().unwrap()).unwrap();
    fs::write(path, text).unwrap();
}

fn script(dir: &Path, name: &str, body: &str) {
    let path = dir.join("bin").join(name);
    fs::create_dir_all(path.parent().unwrap()).unwrap();
    runnable(&path, &format!("#!/bin/sh\n{body}\n"));
}

const FLATHUB: &str = r#"<?xml version="1.0" encoding="UTF-8"?>
<components version="0.8" origin="flathub">
  <component type="desktop-application">
    <id>org.gimp.GIMP</id>
    <name>GNU Image Manipulation Program</name>
    <summary>High-end image creation and manipulation</summary>
    <categories><category>Graphics</category></categories>
    <releases><release version="3.2.8"/></releases>
    <bundle type="flatpak" runtime="org.gnome.Platform/x86_64/51">app/org.gimp.GIMP/x86_64/stable</bundle>
  </component>
  <component type="desktop-application">
    <id>org.example.Tiny</id>
    <name>Tiny</name>
    <summary>A small game</summary>
    <categories><category>Game</category></categories>
    <bundle type="flatpak">app/org.example.Tiny/x86_64/stable</bundle>
  </component>
</components>"#;

const EXTRA: &str = r#"<?xml version="1.0" encoding="UTF-8"?>
<components version="0.16" origin="archlinux-arch-extra">
  <component type="desktop-application">
    <id>gimp</id>
    <name>GIMP</name>
    <summary>Image editor</summary>
    <pkgname>gimp</pkgname>
    <launchable type="desktop-id">gimp.desktop</launchable>
    <provides><id>org.gimp.GIMP</id></provides>
  </component>
  <component type="desktop-application">
    <id>acme</id>
    <name>Acme</name>
    <summary>A text editor</summary>
    <categories><category>Development</category></categories>
    <pkgname>plan9port</pkgname>
    <icon type="cached" width="128" height="128">plan9port_acme.jxl</icon>
  </component>
  <component type="desktop-application">
    <id>sam</id>
    <name>Sam</name>
    <summary>Another text editor of the same package, with its icon</summary>
    <categories><category>Development</category></categories>
    <pkgname>plan9port</pkgname>
    <icon type="cached" width="128" height="128">plan9port_acme.jxl</icon>
  </component>
  <component type="desktop-application">
    <id>gone</id>
    <name>Gone</name>
    <summary>A package the repositories no longer have</summary>
    <pkgname>gone</pkgname>
  </component>
</components>"#;

const CORE: &str = r#"<?xml version="1.0" encoding="UTF-8"?>
<components version="0.16" origin="archlinux-arch-core">
  <component type="desktop-application">
    <id>htop</id>
    <name>Htop</name>
    <summary>Interactive process viewer</summary>
    <categories><category>System</category></categories>
    <pkgname>htop</pkgname>
  </component>
</components>"#;

/// The computer: Flathub's catalog and Arch's extra as given, Arch's core
/// gzipped, an icon, and the stand-ins.
fn computer(dir: &Path, flathub: &str, extra: &str) {
    let active = dir.join("flatpak/appstream/flathub/x86_64/active");
    write(&active.join("appstream.xml"), flathub);
    let xml = dir.join("swcatalog/xml");
    write(&xml.join("extra.xml"), extra);
    write(&xml.join("core.xml"), CORE);
    let gzip = Command::new("gzip")
        .arg(xml.join("core.xml"))
        .status()
        .unwrap();
    assert!(gzip.success());
    write(
        &dir.join("swcatalog/icons/archlinux-arch-extra/128x128/plan9port_acme.jxl"),
        "a JPEG XL",
    );
    write(&dir.join("sync/extra.db"), "");
    script(
        dir,
        "flatpak",
        r#"[ "$1" = remote-ls ] || exit 1
point=,; [ "$LC_ALL" != C.UTF-8 ] || point=.
printf "app/org.gimp.GIMP/x86_64/stable\t102${point}5 MB\t268${point}6 MB\torg.gnome.Platform/x86_64/51\n"
printf 'runtime/org.gnome.Platform/x86_64/51\t432.8 MB\t1.1 GB\t\n'"#,
    );
    script(
        dir,
        "pacman",
        r#"[ "$1" = -Sl ] || exit 1
printf 'core htop 3.4.1-1\nextra gimp 3.2.6-1\nextra plan9port 1-1 [installed]\n'"#,
    );
    // -s 128 -o <folder>/%s.png <file>...: a PNG named after each file,
    // and each file noted in made.log.
    script(
        dir,
        "vipsthumbnail",
        &format!(
            r#"out=$4; shift 4
for f in "$@"; do n=${{f##*/}}; echo "$n" >>"{}"; echo png >"${{out%/*}}/${{n%.*}}.png"; done"#,
            dir.join("made.log").display()
        ),
    );
}

/// nova-apps-catalog --force, run on the computer with the list in catalog/.
fn run(dir: &Path) -> Output {
    run_with(dir, ("NOVA_APPS_DIR", &dir.join("catalog")))
}

/// The same with one variable that says where the list is kept.
fn run_with(dir: &Path, (name, value): (&str, &Path)) -> Output {
    let path = format!("{}:/usr/bin:/bin", dir.join("bin").display());
    Command::new(BIN)
        .arg("--force")
        .env_clear()
        .env("PATH", path)
        .env("HOME", dir.join("home"))
        .env("NOVA_PATH", dir.join("share"))
        .env("FLATPAK_USER_DIR", dir.join("flatpak"))
        .env("FLATPAK_SYSTEM_DIR", dir.join("no-system-flatpak"))
        .env("NOVA_APPS_SWCATALOG", dir.join("swcatalog"))
        .env("NOVA_APPS_SYNC", dir.join("sync"))
        .env(name, value)
        .output()
        .unwrap()
}

fn said(output: &Output) -> String {
    String::from_utf8_lossy(&output.stderr).into_owned()
}

#[test]
fn the_list_and_the_pages_have_what_each_source_says() {
    let dir = scratch("sources");
    computer(&dir, FLATHUB, EXTRA);
    let output = run(&dir);
    assert!(output.status.success(), "{}", said(&output));
    let list = dir.join("catalog/list.json");
    assert_eq!(
        String::from_utf8_lossy(&output.stdout).trim(),
        list.display().to_string()
    );
    let list = fs::read_to_string(list).unwrap();
    let page = |id: &str| {
        fs::read_to_string(dir.join(format!("catalog/pages/{id}.json"))).unwrap_or_default()
    };
    // Flathub's GIMP and Arch's, as one app.
    let gimp = page("org.gimp.GIMP");
    assert!(
        gimp.contains(r#""kind":"repo","package":"gimp","desktop":"gimp.desktop","repo":"extra""#),
        "{gimp}"
    );
    assert!(
        gimp.contains(r#""download":102500000,"installed":268600000"#),
        "{gimp}"
    );
    assert!(gimp.contains(r#""runtimeDownload":432800000"#), "{gimp}");
    // Flathub's app with no size flatpak knows, and the gzipped list's.
    assert!(list.contains(r#""id":"org.example.Tiny""#), "{list}");
    assert!(
        page("htop").contains(r#""repo":"core","version":"3.4.1-1""#),
        "{list}"
    );
    // A package the repositories do not have is no app.
    assert!(!list.contains(r#""id":"gone""#), "{list}");
    // The icon two apps share, made a PNG once: two vipsthumbnail writing it
    // at once could leave it cut short.
    let icon = dir.join("catalog/icons/extra/plan9port_acme.png");
    assert!(icon.is_file());
    assert_eq!(list.matches(&icon.display().to_string()).count(), 2);
    let made = fs::read_to_string(dir.join("made.log")).unwrap();
    assert_eq!(made, "plan9port_acme.jxl\n");
    let _ = fs::remove_dir_all(&dir);
}

#[test]
fn a_list_that_cannot_be_read_fails_the_whole() {
    let broken = "<components><component><id>cut short";
    for (name, flathub, extra, error) in [
        ("broken-flathub", broken, EXTRA, "Flathub's app list: "),
        ("broken-arch", FLATHUB, broken, "Arch's extra app list: "),
    ] {
        let dir = scratch(name);
        computer(&dir, flathub, extra);
        let output = run(&dir);
        assert!(!output.status.success());
        assert!(said(&output).contains(error), "{}", said(&output));
        assert!(!dir.join("catalog/list.json").exists());
        let _ = fs::remove_dir_all(&dir);
    }
}

#[test]
fn a_link_put_in_its_folder_is_never_written_through() {
    let dir = scratch("links");
    computer(&dir, FLATHUB, EXTRA);
    let state = dir.join("state");
    let run = || run_with(&dir, ("XDG_STATE_HOME", &state));
    let mine = dir.join("mine");
    write(&mine.join("file"), "mine");
    // ~/.local/state/nova may be a link: the user keeps it elsewhere.
    fs::create_dir_all(dir.join("elsewhere")).unwrap();
    fs::create_dir_all(&state).unwrap();
    symlink(dir.join("elsewhere"), state.join("nova")).unwrap();
    // A link in place of the folder itself: no list, and nothing there.
    let apps = dir.join("elsewhere/apps");
    symlink(&mine, &apps).unwrap();
    let output = run();
    assert!(!output.status.success());
    assert!(said(&output).contains("a link"), "{}", said(&output));
    assert_eq!(fs::read_dir(&mine).unwrap().count(), 1);
    // Links in place of its files: replaced.
    fs::remove_file(&apps).unwrap();
    fs::create_dir_all(&apps).unwrap();
    symlink(mine.join("file"), apps.join("list.json")).unwrap();
    symlink(&mine, apps.join("pages")).unwrap();
    let output = run();
    assert!(output.status.success(), "{}", said(&output));
    assert_eq!(fs::read_to_string(mine.join("file")).unwrap(), "mine");
    assert_eq!(fs::read_dir(&mine).unwrap().count(), 1);
    assert!(fs::symlink_metadata(apps.join("list.json"))
        .unwrap()
        .is_file());
    let _ = fs::remove_dir_all(&dir);
}
