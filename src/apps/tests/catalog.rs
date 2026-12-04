//! nova-apps-catalog on a computer of the test's own: a Flathub catalog in a
//! flatpak installation in a scratch folder, Arch's catalogs (one of them
//! gzipped) and an icon of theirs in a swcatalog folder, and flatpak, pacman
//! and vipsthumbnail stand-ins that say what the real ones would. Everything
//! it reads and writes is under the scratch folder: the environment is
//! cleared, and HOME and the cache are the test's.

use std::fs;
use std::path::{Path, PathBuf};
use std::process::Command;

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
printf 'app/org.gimp.GIMP/x86_64/stable\t102.5 MB\t268.6 MB\torg.gnome.Platform/x86_64/51\n'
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

/// nova-apps-catalog --force, run on the computer.
fn run(dir: &Path) -> std::process::Output {
    computer_run(dir, "NOVA_APPS_CACHE", &dir.join("cache"))
}

/// nova-apps-catalog --force, run on the computer with <variable> (where the
/// catalog is kept) set to <value>.
fn computer_run(dir: &Path, variable: &str, value: &Path) -> std::process::Output {
    Command::new(BIN)
        .arg("--force")
        .env_clear()
        .env(
            "PATH",
            format!("{}:/usr/bin:/bin", dir.join("bin").display()),
        )
        .env("HOME", dir.join("home"))
        .env("NOVA_PATH", dir.join("share"))
        .env(variable, value)
        .env("FLATPAK_USER_DIR", dir.join("flatpak"))
        .env("FLATPAK_SYSTEM_DIR", dir.join("no-system-flatpak"))
        .env("NOVA_APPS_SWCATALOG", dir.join("swcatalog"))
        .env("NOVA_APPS_SYNC", dir.join("sync"))
        .output()
        .unwrap()
}

/// The computer, and the catalog made on it.
fn made(dir: &Path) -> String {
    computer(dir, FLATHUB, EXTRA);
    let output = run(dir);
    assert!(
        output.status.success(),
        "{}",
        String::from_utf8_lossy(&output.stderr)
    );
    let path = String::from_utf8(output.stdout).unwrap();
    assert_eq!(
        path.trim(),
        dir.join("cache/catalog.json").display().to_string()
    );
    fs::read_to_string(path.trim()).unwrap()
}

#[test]
fn the_catalog_has_what_each_source_says() {
    let dir = scratch("sources");
    let catalog = made(&dir);
    // Flathub's GIMP and Arch's, as one app: the sizes flatpak gave its ref,
    // the version and repository pacman gave its package.
    assert!(catalog.contains(r#""sources":[{"kind":"arch","package":"gimp","repo":"extra","version":"3.2.6-1","desktop":"gimp.desktop"},{"kind":"flathub","app":"org.gimp.GIMP","ref":"app/org.gimp.GIMP/x86_64/stable","version":"3.2.8","download":102500000,"installed":268600000,"runtime":"org.gnome.Platform/x86_64/51""#), "{catalog}");
    assert!(catalog.contains(r#""runtimes":{"org.gnome.Platform/x86_64/51":{"download":432800000,"installed":1100000000}}"#), "{catalog}");
    // Flathub's app with no ref flatpak knows, and the gzipped catalog's.
    assert!(catalog.contains(r#""id":"org.example.Tiny""#), "{catalog}");
    assert!(
        catalog.contains(r#""kind":"arch","package":"htop","repo":"core","version":"3.4.1-1""#),
        "{catalog}"
    );
    // Arch's icon, made a PNG in the cache.
    let icon = dir.join("cache/icons/extra/plan9port_acme.png");
    assert!(icon.is_file());
    assert!(
        catalog.contains(&format!(r#""icon":"{}""#, icon.display())),
        "{catalog}"
    );
    // A package the repositories do not have is no app.
    assert!(!catalog.contains(r#""id":"gone""#), "{catalog}");
    let _ = fs::remove_dir_all(&dir);
}

#[test]
fn an_icon_two_apps_share_is_made_once_for_both() {
    let dir = scratch("shared-icon");
    let catalog = made(&dir);
    // Made twice, by two vipsthumbnail at once, the PNG could be cut short.
    let made = fs::read_to_string(dir.join("made.log")).unwrap();
    assert_eq!(made, "plan9port_acme.jxl\n");
    let icon = dir.join("cache/icons/extra/plan9port_acme.png");
    assert_eq!(
        catalog
            .matches(&format!(r#""icon":"{}""#, icon.display()))
            .count(),
        2,
        "{catalog}"
    );
    let _ = fs::remove_dir_all(&dir);
}

/// What nova-apps-catalog says when a catalog cannot be read: it fails, and
/// makes no catalog.
fn refused(name: &str, flathub: &str, extra: &str, core_gz: Option<&str>) -> String {
    let dir = scratch(name);
    computer(&dir, flathub, extra);
    if let Some(text) = core_gz {
        write(&dir.join("swcatalog/xml/core.xml.gz"), text);
    }
    let output = run(&dir);
    assert!(!output.status.success());
    assert!(!dir.join("cache/catalog.json").exists());
    let _ = fs::remove_dir_all(&dir);
    String::from_utf8(output.stderr).unwrap()
}

// The catalogs are read side by side, each in a thread of its own; one that
// cannot be read fails the whole, with the error it gave, Flathub's first,
// as when they were read one after another.
#[test]
fn a_catalog_that_cannot_be_read_fails_the_whole_flathubs_first() {
    let broken = "<components><component><id>cut short";
    let flathub = refused("broken-flathub", broken, EXTRA, None);
    assert!(
        flathub.starts_with("nova-apps-catalog: Flathub's catalog: "),
        "{flathub}"
    );
    let arch = refused("broken-arch", FLATHUB, broken, None);
    assert!(
        arch.starts_with("nova-apps-catalog: Arch's extra catalog: "),
        "{arch}"
    );
    assert_eq!(refused("broken-both", broken, broken, None), flathub);
    let gzip = refused("broken-gzip", FLATHUB, EXTRA, Some("not gzip"));
    assert!(
        gzip.starts_with("nova-apps-catalog: ")
            && gzip.ends_with("core.xml.gz: gzip could not read it\n"),
        "{gzip}"
    );
}

/// The names in <dir>, sorted.
fn listed(dir: &Path) -> Vec<String> {
    let mut names: Vec<String> = fs::read_dir(dir)
        .unwrap()
        .flatten()
        .map(|e| e.file_name().into_string().unwrap())
        .collect();
    names.sort();
    names
}

#[test]
fn a_link_put_in_the_catalogs_folder_is_never_written_through() {
    let dir = scratch("links");
    computer(&dir, FLATHUB, EXTRA);
    let cache = dir.join("xdg-cache");
    // The user's files, which an app that can write to the cache (a
    // Flatpak given xdg-cache) would have the catalog written over.
    let home = dir.join("victim");
    write(&home.join(".bashrc"), "mine");
    write(&home.join(".ssh/authorized_keys"), "ssh-ed25519 mine");
    // A link in place of a folder on the way: no catalog, and nothing there.
    fs::create_dir_all(&cache).unwrap();
    std::os::unix::fs::symlink(&home, cache.join("nova")).unwrap();
    let output = computer_run(&dir, "XDG_CACHE_HOME", &cache);
    assert!(!output.status.success());
    assert!(
        String::from_utf8_lossy(&output.stderr).contains("a link, which is not followed here"),
        "{}",
        String::from_utf8_lossy(&output.stderr)
    );
    assert_eq!(listed(&home), [".bashrc", ".ssh"]);
    // Links in place of its files and its folder of pages: replaced.
    fs::remove_file(cache.join("nova")).unwrap();
    fs::create_dir_all(cache.join("nova/apps")).unwrap();
    std::os::unix::fs::symlink(home.join(".bashrc"), cache.join("nova/apps/list.json")).unwrap();
    std::os::unix::fs::symlink(
        home.join(".ssh/authorized_keys"),
        cache.join("nova/apps/catalog.json"),
    )
    .unwrap();
    std::os::unix::fs::symlink(home.join(".ssh"), cache.join("nova/apps/pages")).unwrap();
    let output = computer_run(&dir, "XDG_CACHE_HOME", &cache);
    assert!(
        output.status.success(),
        "{}",
        String::from_utf8_lossy(&output.stderr)
    );
    assert_eq!(fs::read_to_string(home.join(".bashrc")).unwrap(), "mine");
    assert_eq!(listed(&home.join(".ssh")), ["authorized_keys"]);
    assert_eq!(
        fs::read_to_string(home.join(".ssh/authorized_keys")).unwrap(),
        "ssh-ed25519 mine"
    );
    let apps = cache.join("nova/apps");
    assert!(fs::symlink_metadata(apps.join("list.json"))
        .unwrap()
        .is_file());
    assert!(fs::symlink_metadata(apps.join("pages")).unwrap().is_dir());
    let _ = fs::remove_dir_all(&dir);
}
