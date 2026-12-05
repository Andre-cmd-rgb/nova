//! nova-apps-catalog: the App Center's catalog, made from Flathub's, Arch's
//! and Nova's own, and kept until one of them changes, in the user's state
//! (~/.local/state/nova/apps), which no Flatpak is given as it is given the
//! cache. Its folder is opened through nova_sd's Folder: Nova's folder in
//! the state followed as it is, apps/ below it never through a link, and the
//! catalog, the list and the pages each written whole in it. Arch's icons,
//! which vipsthumbnail makes into apps/icons/, are written by their path.

mod appstream;
mod catalog;
mod json;
mod sources;
mod xml;

use std::process::ExitCode;
use std::time::{SystemTime, UNIX_EPOCH};

use nova_sd::Folder;

const USAGE: &str = "\
Usage: nova-apps-catalog [--force] [--list]

Makes the App Center's catalog, if what it is made from changed since it was
last made (--force: in any case), and prints the file it is in:
$XDG_STATE_HOME/nova/apps/catalog.json (~/.local/state/nova/apps).

--list prints the App Center window's file instead: list.json, each app in
brief with the name of its page in pages/, which has the rest of it.
";

fn main() -> ExitCode {
    let args: Vec<String> = std::env::args().skip(1).collect();
    let (force, list) = match args
        .iter()
        .map(String::as_str)
        .collect::<Vec<_>>()
        .as_slice()
    {
        [] => (false, false),
        ["--force"] => (true, false),
        ["--list"] => (false, true),
        ["--force", "--list"] | ["--list", "--force"] => (true, true),
        ["-h" | "--help"] => {
            print!("{USAGE}");
            return ExitCode::SUCCESS;
        }
        _ => {
            eprint!("{USAGE}");
            return ExitCode::from(2);
        }
    };
    match run(force, list) {
        Ok(path) => {
            println!("{path}");
            ExitCode::SUCCESS
        }
        Err(e) => {
            eprintln!("nova-apps-catalog: {e}");
            ExitCode::FAILURE
        }
    }
}

/// Whether the files in the catalog's folder are the ones for these inputs:
/// the catalog, the list and the folder of pages are all there, and were
/// made from what the stamp says. An older version made the catalog and the
/// stamp only.
fn made(dir: &Folder, stamp: &str) -> bool {
    dir.is_file("catalog.json")
        && dir.is_file("list.json")
        && dir.is_dir("pages")
        && dir
            .read("catalog.stamp", 4096)
            .ok()
            .flatten()
            .is_some_and(|s| s == stamp.as_bytes())
}

fn run(force: bool, list: bool) -> Result<String, String> {
    let (base, below) = sources::catalog_folder();
    let dir = Folder::open(&base, &below).map_err(|e| e.to_string())?;
    let path = dir
        .path()
        .join(if list { "list.json" } else { "catalog.json" });
    let stamp = sources::stamp();
    if !force && made(&dir, &stamp) {
        return Ok(path.display().to_string());
    }
    let inputs = sources::gather(dir.path())?;
    let apps = catalog::build(&inputs);
    let now = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_secs())
        .unwrap_or(0);
    let pages = dir.path().join("pages");
    let files: Vec<(String, String)> = apps
        .iter()
        .map(|a| {
            (
                catalog::page_name(&a.meta.id),
                catalog::write_page(a, &inputs),
            )
        })
        .collect();
    let written = |e: std::io::Error| e.to_string();
    dir.replace_folder("pages", &files).map_err(written)?;
    dir.write(
        "list.json",
        catalog::write_list(&apps, &inputs, now, &pages.display().to_string()).as_bytes(),
    )
    .map_err(written)?;
    dir.write(
        "catalog.json",
        catalog::write(&apps, &inputs, now).as_bytes(),
    )
    .map_err(written)?;
    dir.write("catalog.stamp", stamp.as_bytes())
        .map_err(written)?;
    Ok(path.display().to_string())
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::fs;
    use std::path::{Path, PathBuf};

    fn scratch(name: &str) -> PathBuf {
        let dir = std::env::temp_dir().join(format!("nova-apps-{name}-{}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(&dir).unwrap();
        dir
    }

    #[test]
    fn the_catalog_is_made_when_any_of_its_files_is_missing_or_the_stamp_differs() {
        let dir = scratch("stamp");
        let folder = Folder::open(&dir, Path::new("")).unwrap();
        assert!(!made(&folder, "s"));
        // What an older version left: the catalog and the stamp.
        fs::write(dir.join("catalog.json"), "{}").unwrap();
        fs::write(dir.join("catalog.stamp"), "s").unwrap();
        assert!(!made(&folder, "s"));
        fs::write(dir.join("list.json"), "{}").unwrap();
        assert!(!made(&folder, "s"));
        fs::create_dir(dir.join("pages")).unwrap();
        assert!(made(&folder, "s"));
        assert!(!made(&folder, "t"));
        fs::remove_file(dir.join("list.json")).unwrap();
        assert!(!made(&folder, "s"));
        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn a_stamp_or_a_list_that_is_a_link_is_no_catalog_made() {
        let dir = scratch("stamp-link");
        let folder = Folder::open(&dir, Path::new("")).unwrap();
        fs::write(dir.join("catalog.json"), "{}").unwrap();
        fs::create_dir(dir.join("pages")).unwrap();
        fs::write(dir.join("elsewhere"), "s").unwrap();
        fs::write(dir.join("list.json"), "{}").unwrap();
        std::os::unix::fs::symlink(dir.join("elsewhere"), dir.join("catalog.stamp")).unwrap();
        assert!(!made(&folder, "s"));
        let _ = fs::remove_dir_all(&dir);
    }
}
