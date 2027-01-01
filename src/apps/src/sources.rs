//! Where the app lists are on this computer, and what pacman and flatpak say
//! of the packages and refs in them. Nothing here reaches the network.
//!
//! Flathub's list is the one flatpak keeps for each installation that has
//! Flathub, the newer of the user's and the system's. Arch's is
//! archlinux-appstream-data's, in /usr/share/swcatalog; pacman -Sl says what
//! this computer's repositories have of it, CachyOS's among them.

use std::collections::{HashMap, HashSet};
use std::fs;
use std::io::Read;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::thread;
use std::time::UNIX_EPOCH;

use crate::appstream;
use crate::catalog::{self, Inputs};

fn env_path(name: &str) -> Option<PathBuf> {
    std::env::var_os(name)
        .filter(|v| !v.is_empty())
        .map(PathBuf::from)
}

fn home() -> PathBuf {
    env_path("HOME").unwrap_or_else(|| PathBuf::from("/"))
}

pub fn nova_path() -> PathBuf {
    env_path("NOVA_PATH").unwrap_or_else(|| PathBuf::from("/usr/share/nova"))
}

/// Where the list is kept, as `nova_sd::Folder::open` takes it: Nova's folder
/// in the user's state, followed where it is a link, and apps below it,
/// where none is followed (`NOVA_APPS_DIR`, a test's, as it is).
pub fn catalog_folder() -> (PathBuf, PathBuf) {
    if let Some(dir) = env_path("NOVA_APPS_DIR") {
        return (dir, PathBuf::new());
    }
    let state = env_path("XDG_STATE_HOME")
        .filter(|p| p.is_absolute())
        .unwrap_or_else(|| home().join(".local/state"));
    (state.join("nova"), PathBuf::from("apps"))
}

/// A flatpak installation: "user" or "system", and its folder.
pub struct Installation {
    pub scope: &'static str,
    pub root: PathBuf,
}

impl Installation {
    pub fn appstream(&self) -> PathBuf {
        self.root
            .join("appstream/flathub")
            .join(std::env::consts::ARCH)
            .join("active")
    }

    /// When flatpak last fetched Flathub's catalog for it.
    fn fetched(&self) -> Option<std::time::SystemTime> {
        let stamp = self
            .root
            .join("appstream/flathub")
            .join(std::env::consts::ARCH)
            .join(".timestamp");
        fs::metadata(&stamp).and_then(|m| m.modified()).ok()
    }
}

pub fn installations() -> Vec<Installation> {
    let user = env_path("FLATPAK_USER_DIR").unwrap_or_else(|| {
        env_path("XDG_DATA_HOME")
            .unwrap_or_else(|| home().join(".local/share"))
            .join("flatpak")
    });
    let system =
        env_path("FLATPAK_SYSTEM_DIR").unwrap_or_else(|| PathBuf::from("/var/lib/flatpak"));
    vec![
        Installation {
            scope: "user",
            root: user,
        },
        Installation {
            scope: "system",
            root: system,
        },
    ]
}

/// The installation whose Flathub list was fetched last.
pub fn flathub() -> Option<Installation> {
    installations()
        .into_iter()
        .filter(|i| i.appstream().join("appstream.xml").is_file())
        .max_by_key(|i| (i.fetched(), i.scope == "user"))
}

pub fn swcatalog() -> PathBuf {
    env_path("NOVA_APPS_SWCATALOG").unwrap_or_else(|| PathBuf::from("/usr/share/swcatalog"))
}

/// Arch's app lists: (repository, file).
pub fn arch_catalogs() -> Vec<(String, PathBuf)> {
    let dir = swcatalog().join("xml");
    let mut found = Vec::new();
    for repo in ["core", "extra", "multilib"] {
        for name in [format!("{repo}.xml.gz"), format!("{repo}.xml")] {
            let path = dir.join(&name);
            if path.is_file() {
                found.push((repo.to_string(), path));
                break;
            }
        }
    }
    found
}

fn sync_dir() -> PathBuf {
    env_path("NOVA_APPS_SYNC").unwrap_or_else(|| PathBuf::from("/var/lib/pacman/sync"))
}

fn featured_file() -> PathBuf {
    nova_path().join("apps/featured")
}

fn packages_file() -> PathBuf {
    nova_path().join("apps/packages")
}

/// What the catalog is made from, each with what changes when it does: when
/// this differs from the one kept with the catalog, it is made again.
pub fn stamp() -> String {
    let mut lines = vec!["format 3".to_string()];
    if let Some(i) = flathub() {
        let active = i.appstream();
        // A checkout's files all have the time 0: the commit it is names it.
        let commit = fs::read_link(&active)
            .map(|p| p.display().to_string())
            .unwrap_or_default();
        lines.push(format!("flathub {} {commit}", active.display()));
    }
    let mut file = |path: &Path| {
        let (time, size) = fs::metadata(path)
            .map(|m| {
                (
                    m.modified()
                        .ok()
                        .and_then(|t| t.duration_since(UNIX_EPOCH).ok())
                        .map(|d| d.as_nanos())
                        .unwrap_or(0),
                    m.len(),
                )
            })
            .unwrap_or((0, 0));
        lines.push(format!("{} {time} {size}", path.display()));
    };
    for (_, path) in arch_catalogs() {
        file(&path);
    }
    if let Ok(entries) = fs::read_dir(sync_dir()) {
        let mut dbs: Vec<PathBuf> = entries
            .filter_map(|e| e.ok().map(|e| e.path()))
            .filter(|p| p.extension().is_some_and(|x| x == "db"))
            .collect();
        dbs.sort();
        for db in dbs {
            file(&db);
        }
    }
    file(&featured_file());
    file(&packages_file());
    lines.join("\n") + "\n"
}

fn read_text(path: &Path) -> Result<String, String> {
    let gz = path.extension().is_some_and(|x| x == "gz");
    if !gz {
        return fs::read_to_string(path).map_err(|e| format!("{}: {e}", path.display()));
    }
    let mut child = Command::new("gzip")
        .args(["-dc", "--"])
        .arg(path)
        .stdout(Stdio::piped())
        .stderr(Stdio::null())
        .spawn()
        .map_err(|e| format!("gzip: {e}"))?;
    let mut text = String::new();
    child
        .stdout
        .take()
        .expect("piped")
        .read_to_string(&mut text)
        .map_err(|e| format!("{}: {e}", path.display()))?;
    let status = child.wait().map_err(|e| format!("gzip: {e}"))?;
    if !status.success() {
        return Err(format!("{}: gzip could not read it", path.display()));
    }
    Ok(text)
}

/// A command's output, or "" when it cannot be run or fails; in no language,
/// for a size is "102,5 MB" in many.
fn output(program: &str, args: &[&str]) -> String {
    Command::new(program)
        .args(args)
        .env("LC_ALL", "C.UTF-8")
        .stdin(Stdio::null())
        .stderr(Stdio::null())
        .output()
        .ok()
        .filter(|o| o.status.success())
        .map(|o| String::from_utf8_lossy(&o.stdout).into_owned())
        .unwrap_or_default()
}

/// Arch's icons are JPEG XL, which Qt does not draw: each one an app needs
/// is made a PNG once, in the catalog's folder, by vipsthumbnail. Up to eight
/// at a time with one thread each, which an icon of 128 pixels is done with
/// soonest: with a thread for each processor, each takes 143 MB.
const ICON_JOBS: usize = 8;

fn arch_icons(wanted: &[(String, String)], cache: &Path) -> HashMap<(String, String), String> {
    let mut found = HashMap::new();
    // What is to be made, each PNG once, though apps can share an icon: two
    // vipsthumbnail writing the same file could leave it cut short.
    let mut todo: Vec<(PathBuf, PathBuf)> = Vec::new();
    let mut queued: HashSet<PathBuf> = HashSet::new();
    // The icons that wait for one, each with its PNG.
    let mut waiting: Vec<((String, String), PathBuf)> = Vec::new();
    let icons = swcatalog().join("icons");
    for (repo, file) in wanted {
        let key = (repo.clone(), file.clone());
        let dest = cache
            .join("icons")
            .join(repo)
            .join(Path::new(file).with_extension("png"));
        if dest.is_file() {
            found.insert(key, dest.display().to_string());
            continue;
        }
        if queued.contains(&dest) {
            waiting.push((key, dest));
            continue;
        }
        let source = ["128x128", "64x64", "48x48"]
            .iter()
            .map(|s| {
                icons
                    .join(format!("archlinux-arch-{repo}"))
                    .join(s)
                    .join(file)
            })
            .find(|p| p.is_file());
        if let Some(source) = source {
            queued.insert(dest.clone());
            todo.push((source, dest.clone()));
            waiting.push((key, dest));
        }
    }
    if !todo.is_empty() {
        let mut by_dir: HashMap<PathBuf, Vec<PathBuf>> = HashMap::new();
        for (source, dest) in &todo {
            let dir = dest.parent().expect("a file in a folder").to_path_buf();
            let _ = fs::create_dir_all(&dir);
            by_dir.entry(dir).or_default().push(source.clone());
        }
        let mut jobs = Vec::new();
        let processors = thread::available_parallelism().map_or(4, |n| n.get());
        let per_dir = processors.clamp(1, ICON_JOBS);
        for (dir, sources) in by_dir {
            let chunk = sources.len().div_ceil(per_dir).max(1);
            for part in sources.chunks(chunk) {
                // %s is the source's name without its extension.
                let mut cmd = Command::new("vipsthumbnail");
                cmd.env("VIPS_CONCURRENCY", "1")
                    .args(["-s", "128", "-o"])
                    .arg(format!("{}/%s.png", dir.display()))
                    .args(part);
                cmd.stdin(Stdio::null())
                    .stdout(Stdio::null())
                    .stderr(Stdio::null());
                if let Ok(child) = cmd.spawn() {
                    jobs.push(child);
                }
            }
        }
        for mut job in jobs {
            let _ = job.wait();
        }
        for (key, dest) in waiting {
            if dest.is_file() {
                found.insert(key, dest.display().to_string());
            }
        }
    }
    found
}

/// What a thread gave; its panic goes on as the caller's.
fn joined<T>(handle: thread::ScopedJoinHandle<'_, T>) -> T {
    handle
        .join()
        .unwrap_or_else(|panic| std::panic::resume_unwind(panic))
}

/// What the catalog is made from; Arch's icons made PNGs in `dir`, its folder.
pub fn gather(dir: &Path) -> Result<Inputs, String> {
    let installation = flathub();
    let catalogs = arch_catalogs();
    // No part needs another's, so each has a thread of its own: one after
    // another they take two seconds.
    let (flathub_apps, refs, packages, arch) = thread::scope(|s| {
        let refs = installation.as_ref().map(|i| {
            let flag = format!("--{}", i.scope);
            s.spawn(move || {
                catalog::parse_refs(&output(
                    "flatpak",
                    &[
                        "remote-ls",
                        &flag,
                        "--cached",
                        "flathub",
                        "--columns=ref,download-size,installed-size,runtime",
                    ],
                ))
            })
        });
        let packages = s.spawn(|| catalog::parse_packages(&output("pacman", &["-Sl"])));
        let arch = s.spawn(|| {
            let mut arch = Vec::new();
            for (repo, path) in &catalogs {
                let text = read_text(path)?;
                let comps =
                    appstream::parse(&text).map_err(|e| format!("Arch's {repo} app list: {e}"))?;
                arch.extend(comps.into_iter().map(|c| (c, repo.clone())));
            }
            Ok::<_, String>(arch)
        });
        let flathub_apps = installation.as_ref().map(|i| {
            let text = read_text(&i.appstream().join("appstream.xml"))?;
            appstream::parse(&text).map_err(|e| format!("Flathub's app list: {e}"))
        });
        (
            flathub_apps,
            refs.map(joined),
            joined(packages),
            joined(arch),
        )
    });
    let mut inputs = Inputs {
        // A list that cannot be read fails the whole: half of the apps would
        // pass for all of them.
        flathub: flathub_apps.transpose()?.unwrap_or_default(),
        refs: refs.unwrap_or_default(),
        arch: arch?,
        packages,
        featured: catalog::parse_featured(&fs::read_to_string(featured_file()).unwrap_or_default()),
        known: catalog::parse_known(&fs::read_to_string(packages_file()).unwrap_or_default())
            .map_err(|e| format!("{}: {e}", packages_file().display()))?,
        ..Default::default()
    };
    if let Some(i) = &installation {
        inputs.flathub_icons = i.appstream().join("icons").display().to_string();
    }
    // The icons of the Arch apps Flathub has no icon of.
    let on_flathub: HashSet<String> = inputs
        .flathub
        .iter()
        .flat_map(|c| catalog::id_keys(&c.id))
        .collect();
    let wanted: Vec<(String, String)> = inputs
        .arch
        .iter()
        .filter(|(c, _)| !c.icon_file.is_empty() && inputs.packages.contains_key(&c.package))
        .filter(|(c, _)| !catalog::keys(c).iter().any(|k| on_flathub.contains(k)))
        .map(|(c, repo)| (repo.clone(), c.icon_file.clone()))
        .collect();
    inputs.arch_icons = arch_icons(&wanted, dir);
    Ok(inputs)
}
