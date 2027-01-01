//! nova-apps-catalog: the App Center's list of apps, made from Flathub's app
//! list and Arch's and kept until one of them changes, in the user's state
//! (~/.local/state/nova/apps) and never in ~/.cache, which Flatpak can give
//! an app whole: what the list says is what Open starts.

mod appstream;
mod catalog;
mod json;
mod sources;
mod xml;

use std::io::Write;
use std::process::ExitCode;

use nova_sd::Folder;

const USAGE: &str = "\
Usage: nova-apps-catalog [--force]

Makes the App Center's list of apps if what it is made from changed since it
was last made (--force: in any case), and prints the file it is in: each app
in brief, with the name of its page in pages/ beside it, which has the rest.
";

fn main() -> ExitCode {
    let args: Vec<String> = std::env::args().skip(1).collect();
    let force = match args.iter().map(String::as_str).collect::<Vec<_>>()[..] {
        [] => false,
        ["--force"] => true,
        ["-h" | "--help"] => {
            print!("{USAGE}");
            return ExitCode::SUCCESS;
        }
        _ => {
            eprint!("{USAGE}");
            return ExitCode::from(2);
        }
    };
    match run(force) {
        Ok(path) => {
            // The shell may be gone, which read this: println! would panic.
            let _ = writeln!(std::io::stdout(), "{path}");
            ExitCode::SUCCESS
        }
        Err(e) => {
            let _ = writeln!(std::io::stderr(), "nova-apps-catalog: {e}");
            ExitCode::FAILURE
        }
    }
}

/// Whether the files in the folder are the ones for these inputs.
fn made(dir: &Folder, stamp: &str) -> bool {
    dir.is_file("list.json")
        && dir.is_dir("pages")
        && dir
            .read("catalog.stamp", 4096)
            .ok()
            .flatten()
            .is_some_and(|s| s == stamp.as_bytes())
}

fn run(force: bool) -> Result<String, String> {
    let (base, below) = sources::catalog_folder();
    let dir = Folder::open(&base, &below).map_err(|e| e.to_string())?;
    let list = dir.path().join("list.json").display().to_string();
    let stamp = sources::stamp();
    if !force && made(&dir, &stamp) {
        return Ok(list);
    }
    let inputs = sources::gather(dir.path())?;
    let apps = catalog::build(&inputs);
    let pages: Vec<(String, String)> = apps
        .iter()
        .map(|a| (catalog::page_name(&a.meta.id), catalog::write_page(a)))
        .collect();
    let folder = dir.path().join("pages").display().to_string();
    dir.replace_folder("pages", &pages)
        .and_then(|()| {
            dir.write(
                "list.json",
                catalog::write_list(&apps, &inputs, &folder).as_bytes(),
            )
        })
        .and_then(|()| dir.write("catalog.stamp", stamp.as_bytes()))
        .map_err(|e| e.to_string())?;
    Ok(list)
}
