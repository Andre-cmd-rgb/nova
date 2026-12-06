//! What is installed, for the App Center: Flathub's apps and runtimes, every
//! package, the ones installed by name, the ones the nova package needs, and
//! how Chrome stands after an install that could not build it.
//!
//! The answers are flatpak's and pacman's, asked as `nova-apps-installed`
//! asked them when it was a script of jq calls, and read as that read them:
//! the JSON it printed is what `--installed` prints, byte for byte
//! (tests/unit/apps/catalog-commands.bats runs both on the same computer). The
//! commands are asked side by side, each on a thread of its own, and only the
//! ones a caller needs: search and the list need neither the runtimes nor
//! what was installed by name. Nothing here reaches the network or changes
//! anything.

use std::path::PathBuf;
use std::process::{Command, Stdio};
use std::thread;

/// What a caller needs to know.
#[derive(Clone, Copy)]
pub struct Want {
    pub runtimes: bool,
    pub explicit: bool,
    pub nova: bool,
    pub browser: bool,
}

impl Want {
    /// All of it: `nova-apps-installed`'s answer.
    pub const ALL: Want = Want {
        runtimes: true,
        explicit: true,
        nova: true,
        browser: true,
    };

    /// The Flathub apps and the packages alone, which every caller needs.
    pub const NONE: Want = Want {
        runtimes: false,
        explicit: false,
        nova: false,
        browser: false,
    };
}

/// A Flathub app installed: its ID, the installation ("user" or "system")
/// and its version.
#[derive(Debug, Default, PartialEq)]
pub struct Flatpak {
    pub app: String,
    pub installation: String,
    pub version: String,
}

#[derive(Debug, Default)]
pub struct Installed {
    pub flatpak: Vec<Flatpak>,
    pub runtimes: Vec<String>,
    /// Each package and its version, in pacman's order.
    pub pacman: Vec<(String, String)>,
    pub explicit: Vec<String>,
    pub nova: Vec<String>,
    pub browser: String,
}

impl Installed {
    pub fn has_package(&self, name: &str) -> bool {
        self.pacman.iter().any(|(p, _)| p == name)
    }

    pub fn has_flatpak(&self, app: &str) -> bool {
        self.flatpak.iter().any(|f| f.app == app)
    }

    /// The answer as one line of JSON, as jq -c wrote it.
    pub fn json(&self) -> String {
        let mut out = String::with_capacity(64 * 1024);
        out.push_str("{\"flatpak\":[");
        for (i, f) in self.flatpak.iter().enumerate() {
            if i > 0 {
                out.push(',');
            }
            out.push_str("{\"app\":");
            jq_string(&mut out, &f.app);
            out.push_str(",\"installation\":");
            jq_string(&mut out, &f.installation);
            out.push_str(",\"version\":");
            jq_string(&mut out, &f.version);
            out.push('}');
        }
        out.push_str("],\"runtimes\":");
        jq_strings(&mut out, &self.runtimes);
        out.push_str(",\"pacman\":{");
        for (i, (name, version)) in self.pacman.iter().enumerate() {
            if i > 0 {
                out.push(',');
            }
            jq_string(&mut out, name);
            out.push(':');
            jq_string(&mut out, version);
        }
        out.push_str("},\"explicit\":");
        jq_strings(&mut out, &self.explicit);
        out.push_str(",\"nova\":");
        jq_strings(&mut out, &self.nova);
        out.push_str(",\"browser\":");
        jq_string(&mut out, &self.browser);
        out.push_str("}\n");
        out
    }
}

/// A string as jq writes it: \b, \f, \n, \r, \t, \" and \\ by name, every
/// other control character and DEL as \u00xx, the rest as it is.
pub fn jq_string(out: &mut String, s: &str) {
    out.push('"');
    for ch in s.chars() {
        match ch {
            '"' => out.push_str("\\\""),
            '\\' => out.push_str("\\\\"),
            '\u{8}' => out.push_str("\\b"),
            '\u{c}' => out.push_str("\\f"),
            '\n' => out.push_str("\\n"),
            '\r' => out.push_str("\\r"),
            '\t' => out.push_str("\\t"),
            c if (c as u32) < 0x20 || c == '\u{7f}' => {
                out.push_str(&format!("\\u{:04x}", c as u32));
            }
            c => out.push(c),
        }
    }
    out.push('"');
}

fn jq_strings(out: &mut String, values: &[String]) {
    out.push('[');
    for (i, v) in values.iter().enumerate() {
        if i > 0 {
            out.push(',');
        }
        jq_string(out, v);
    }
    out.push(']');
}

/// The lines of <text> as jq -R reads them: split at each newline, the last
/// one without its own.
fn lines(text: &str) -> impl Iterator<Item = &str> {
    text.split_terminator('\n')
}

/// `flatpak list --app --columns=application,installation,version`: each
/// line with an ID and an installation.
pub fn parse_flatpaks(text: &str) -> Vec<Flatpak> {
    lines(text)
        .filter_map(|line| {
            let fields: Vec<&str> = line.split('\t').collect();
            (fields.len() >= 2 && !fields[0].is_empty()).then(|| Flatpak {
                app: fields[0].to_string(),
                installation: fields[1].to_string(),
                version: fields.get(2).unwrap_or(&"").to_string(),
            })
        })
        .collect()
}

/// Every line that is not empty.
pub fn parse_names(text: &str) -> Vec<String> {
    lines(text)
        .filter(|l| !l.is_empty())
        .map(str::to_string)
        .collect()
}

/// `pacman -Q`: "<name> <version>" a line. A name twice keeps its first
/// place and its last version, as jq's add of one object a line did.
pub fn parse_packages(text: &str) -> Vec<(String, String)> {
    let mut packages: Vec<(String, String)> = Vec::new();
    let mut at = std::collections::HashMap::new();
    for line in lines(text) {
        let fields: Vec<&str> = line.split(' ').collect();
        if let [name, version] = fields[..] {
            match at.get(name) {
                Some(&i) => {
                    let entry: &mut (String, String) = &mut packages[i];
                    entry.1 = version.to_string();
                }
                None => {
                    at.insert(name.to_string(), packages.len());
                    packages.push((name.to_string(), version.to_string()));
                }
            }
        }
    }
    packages
}

/// `pacman -Qi nova`'s "Depends On", over as many lines as it takes: each
/// package's name, without its version.
pub fn parse_depends(text: &str) -> Vec<String> {
    let mut found = Vec::new();
    let mut on = false;
    for line in lines(text) {
        let part = if line.starts_with("Depends On") {
            on = true;
            line.split_once(':').map_or(line, |(_, rest)| rest)
        } else if on && line.starts_with(' ') {
            line
        } else {
            on = false;
            continue;
        };
        for word in part.split(' ') {
            let name = word.split(['<', '>', '=']).next().unwrap_or("");
            if !name.is_empty() && name != "None" {
                found.push(name.to_string());
            }
        }
    }
    found
}

/// A command's output, or None when it cannot be run or fails.
fn output(program: &str, args: &[&str], c_locale: bool) -> Option<String> {
    let mut command = Command::new(program);
    command
        .args(args)
        .stdin(Stdio::null())
        .stderr(Stdio::null());
    if c_locale {
        command.env("LC_ALL", "C");
    }
    command
        .output()
        .ok()
        .filter(|o| o.status.success())
        .map(|o| String::from_utf8_lossy(&o.stdout).into_owned())
}

fn env_path(name: &str, default: &str) -> PathBuf {
    std::env::var_os(name)
        .filter(|v| !v.is_empty())
        .map_or_else(|| PathBuf::from(default), PathBuf::from)
}

/// The browser service's marks, which only it writes.
pub const BROWSER_PENDING: &str = "/var/lib/nova/browser-pending";
pub const BROWSER_FAILED: &str = "/var/lib/nova/browser-failed";

/// One of NetworkManager's properties, as busctl prints it ("u 70"), or ""
/// when it cannot be had.
fn network(property: &str) -> String {
    output(
        "busctl",
        &[
            "--system",
            "get-property",
            "org.freedesktop.NetworkManager",
            "/org/freedesktop/NetworkManager",
            "org.freedesktop.NetworkManager",
            property,
        ],
        false,
    )
    .map(|s| s.trim_end_matches('\n').to_string())
    .unwrap_or_default()
}

/// How Chrome stands while it is not installed: "offline", "metered" or
/// "later" while the browser service is to install it (NetworkManager's
/// State 70 is online, its Metered 1 or 3 metered, as the service reads
/// them), "failed" once that gave up, "" otherwise.
fn browser(chrome: bool) -> String {
    if chrome {
        return String::new();
    }
    if env_path("NOVA_BROWSER_PENDING", BROWSER_PENDING).exists() {
        let state = network("State");
        if !state.is_empty() && state != "u 70" {
            return "offline".into();
        }
        let metered = network("Metered");
        if metered == "u 1" || metered == "u 3" {
            return "metered".into();
        }
        return "later".into();
    }
    if env_path("NOVA_BROWSER_FAILED", BROWSER_FAILED).exists() {
        return "failed".into();
    }
    String::new()
}

/// What is installed, as far as <want> asks: each command on a thread of its
/// own, all at once.
pub fn read(want: Want) -> Installed {
    let flatpak = |args: &'static [&'static str]| move || output("flatpak", args, false);
    let pacman = |args: &'static [&'static str]| move || output("pacman", args, true);
    let (apps, runtimes, packages, explicit, nova) = thread::scope(|s| {
        let apps = s.spawn(flatpak(&[
            "list",
            "--app",
            "--columns=application,installation,version",
        ]));
        let runtimes = want
            .runtimes
            .then(|| s.spawn(flatpak(&["list", "--runtime", "--columns=ref"])));
        let packages = s.spawn(pacman(&["-Q"]));
        let explicit = want.explicit.then(|| s.spawn(pacman(&["-Qqe"])));
        let nova = want.nova.then(|| s.spawn(pacman(&["-Qi", "nova"])));
        let join = |h: thread::ScopedJoinHandle<'_, Option<String>>| h.join().ok().flatten();
        (
            join(apps),
            runtimes.and_then(join),
            join(packages),
            explicit.and_then(join),
            nova.and_then(join),
        )
    });
    let mut installed = Installed {
        flatpak: apps.as_deref().map(parse_flatpaks).unwrap_or_default(),
        runtimes: runtimes.as_deref().map(parse_names).unwrap_or_default(),
        pacman: packages.as_deref().map(parse_packages).unwrap_or_default(),
        explicit: explicit.as_deref().map(parse_names).unwrap_or_default(),
        nova: nova.as_deref().map(parse_depends).unwrap_or_default(),
        browser: String::new(),
    };
    if want.browser {
        installed.browser = browser(installed.has_package("google-chrome"));
    }
    installed
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn flatpak_lines_with_an_id_and_an_installation() {
        let apps =
            parse_flatpaks("org.gimp.GIMP\tuser\t3.0.4\nonly-one\n\tsystem\t1\ncom.a.B\tsystem\n");
        assert_eq!(
            apps,
            vec![
                Flatpak {
                    app: "org.gimp.GIMP".into(),
                    installation: "user".into(),
                    version: "3.0.4".into()
                },
                Flatpak {
                    app: "com.a.B".into(),
                    installation: "system".into(),
                    version: "".into()
                },
            ]
        );
    }

    #[test]
    fn packages_a_line_each_of_two_words() {
        let p = parse_packages("a 1\nb 2 x\nc\na 3\nd 4");
        assert_eq!(p, vec![("a".into(), "3".into()), ("d".into(), "4".into())]);
    }

    #[test]
    fn what_nova_depends_on_over_several_lines_without_versions() {
        let text = "Name            : nova\nVersion         : 1-1\n\
            Depends On      : bash  hyprland>=0.50  qt6-base=6.9\n                  \
            foot<2  None\nOptional Deps   : x: why\n                  y\nRequired By     : None\n";
        assert_eq!(
            parse_depends(text),
            vec!["bash", "hyprland", "qt6-base", "foot"]
        );
        assert!(parse_depends("Depends On      : None\n").is_empty());
    }

    #[test]
    fn strings_as_jq_writes_them() {
        let mut out = String::new();
        jq_string(&mut out, "a\"\\\u{8}\u{c}\n\r\t\u{1}\u{7f}é");
        assert_eq!(out, r#""a\"\\\b\f\n\r\t\u0001\u007fé""#);
    }

    #[test]
    fn the_whole_answer_in_jq_s_order() {
        let installed = Installed {
            flatpak: parse_flatpaks("org.gimp.GIMP\tuser\t3.0.4\n"),
            runtimes: vec!["runtime/x".into()],
            pacman: vec![("b".into(), "1".into()), ("a".into(), "2".into())],
            explicit: vec!["b".into()],
            nova: vec![],
            browser: "later".into(),
        };
        assert_eq!(
            installed.json(),
            "{\"flatpak\":[{\"app\":\"org.gimp.GIMP\",\"installation\":\"user\",\"version\":\"3.0.4\"}],\
             \"runtimes\":[\"runtime/x\"],\"pacman\":{\"b\":\"1\",\"a\":\"2\"},\"explicit\":[\"b\"],\
             \"nova\":[],\"browser\":\"later\"}\n"
        );
    }
}
