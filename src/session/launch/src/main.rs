//! nova-launch: starts an app the way Nova wants every app started, as a
//! systemd scope of its own in app-graphical.slice.
//!
//!     nova-launch [--] <command> [arguments]
//!     nova-launch [--] <id>.desktop[:action] [files or addresses]
//!     nova-launch --words <id>.desktop[:action]
//!
//! --words prints the entry's own command given no file, each word ended by
//! a NUL, and starts nothing: for a caller that adds arguments of its own
//! (nova-launch-browser, a private window's flag) and then launches the
//! words. It reads the entry as a launch does, so that no script of Nova's
//! reads an Exec line another way than GLib and Flatpak write it; what Nova
//! puts before an entry's command (nova-power prefer, xdg-terminal-exec) and
//! its Path are not in it.
//!
//! A scope per app is what lets systemd-oomd end the one app that ran
//! memory short, and `systemctl --user status` say what runs and where it
//! came from. systemd-run --scope does this by making the unit with its own
//! process in it and then running the app in place; so does this, directly
//! over the session bus and without a daemon in between, so that a launch is
//! one small process that becomes the app.
//!
//! If systemd cannot be reached the app starts anyway, outside a scope, and
//! the reason goes to stderr: a launch is never lost for want of a scope.
//! What a person can get wrong (no such entry, no such command) is said on
//! stderr and, when that is not a terminal, in a notification.
//!
//! An entry that asks for the GPU that does not draw the desktop
//! (PrefersNonDefaultGPU) starts through `nova-power prefer`, which puts it on
//! the discrete GPU while that is on the bus.
//!
//! The app gets the account's locale.conf as it is now (locale.rs): a
//! language chosen in Settings counts from the next app opened.

mod desktop;
mod locale;
mod unit;

use std::env;
use std::ffi::OsString;
use std::io::IsTerminal;
use std::os::unix::ffi::OsStrExt;
use std::os::unix::process::CommandExt;
use std::path::{Path, PathBuf};
use std::process::{self, Command};

use desktop::Entry;

const USAGE: &str = "Usage: nova-launch [--] <command> [arguments...]
       nova-launch [--] <id>.desktop[:action] [files or addresses...]
       nova-launch --words <id>.desktop[:action]

Starts the command, or the desktop entry with that id, in a systemd scope of
its own in app-graphical.slice. --words prints the entry's own command given
no file (its Exec, without its Path or what Nova puts before it), a NUL after
each word, and starts nothing.";

extern "C" {
    fn fork() -> i32;
    fn waitpid(pid: i32, status: *mut i32, options: i32) -> i32;
    fn _exit(code: i32) -> !;
}

/// Says what went wrong, and ends: on stderr, and in a notification when
/// stderr is not a terminal (a launch from a key or the menu has none).
fn fail(message: &str) -> ! {
    report(message);
    process::exit(1);
}

/// As `fail`, for a process that goes on or ends in its own way.
fn report(message: &str) {
    eprintln!("nova-launch: {message}");
    if !std::io::stderr().is_terminal() {
        let _ = Command::new("notify-send")
            .args([
                "-u",
                "critical",
                "-i",
                "error",
                "-a",
                "nova-launch",
                "App failure",
            ])
            .arg(message)
            .status();
    }
}

/// What starts an app on the discrete GPU when it can be.
const PREFER: [&str; 2] = ["nova-power", "prefer"];

/// What to start: each command (more than one when an entry takes a single
/// file and several came), what the scope is called and says, and where to run.
struct Plan {
    commands: Vec<Vec<OsString>>,
    app: String,
    description: String,
    source_path: Option<String>,
    workdir: Option<PathBuf>,
}

/// <word> is meant as a desktop entry: an id, with an action maybe.
fn entry_word(word: &str) -> Option<(&str, Option<&str>)> {
    if let Some(id) = word.strip_suffix(".desktop") {
        return (!id.is_empty()).then_some((word, None));
    }
    let (id, action) = word.split_once(".desktop:")?;
    let end = id.len() + ".desktop".len();
    Some((&word[..end], Some(action).filter(|a| !a.is_empty())))
}

/// An entry is opened by its id alone, never by a path: a word with a "/"
/// is no id. The words after -- are what the menu, the App Center and the
/// crash notice were given, and an entry file anywhere else runs what it
/// says, as the account.
fn id_is_valid(id: &str) -> bool {
    id.chars()
        .all(|c| c.is_ascii_alphanumeric() || "_.+-".contains(c))
}

/// The entry named by <word> as its Exec says, with <files> for its codes,
/// and what it asks of Nova besides.
fn own_plan(word: &str, files: &[OsString]) -> Result<(Plan, Asks), String> {
    let (id, action) = entry_word(word).expect("an entry word");
    if let Some(action) = action {
        if !action
            .chars()
            .all(|c| c.is_ascii_alphanumeric() || c == '-')
        {
            return Err(format!("{action} is not the name of a desktop action"));
        }
    }
    if !id_is_valid(id) {
        return Err(format!("{id} is not a desktop entry id"));
    }
    let path = desktop::find(&desktop::application_dirs(), id)
        .ok_or_else(|| format!("There is no desktop entry {id}"))?;
    let entry = Entry::read(&path)?;
    // Where the app runs: its Path, and what is relative in the entry is
    // relative to that.
    let workdir = entry.working_directory();
    if let Some(dir) = &workdir {
        if !dir.is_dir() {
            return Err(format!(
                "The desktop entry {id} wants to run in {}, which is not a folder",
                dir.display()
            ));
        }
    }
    entry.check_runnable(workdir.as_deref())?;
    let exec = entry.exec(action)?;
    if desktop::which_in(&exec[0], workdir.as_deref()).is_none() {
        return Err(format!(
            "The desktop entry {id} starts {}, which is not installed",
            exec[0]
        ));
    }
    let absolute = env::current_dir().map_or(path.clone(), |d| d.join(&path));
    let source = absolute.to_string_lossy().into_owned();
    let name = entry.name();
    let icon = entry.icon(action);
    let fields = desktop::Fields {
        name: &name,
        path: &source,
        icon: icon.as_deref(),
    };
    let commands = desktop::commands(&exec, files, &fields).map_err(|e| format!("{e}: {id}"))?;
    let asks = Asks {
        discrete_gpu: entry.prefers_discrete_gpu(),
        terminal: entry.terminal(),
    };
    let plan = Plan {
        commands,
        app: id.strip_suffix(".desktop").unwrap_or(id).to_owned(),
        description: entry.description(),
        source_path: Some(source),
        workdir,
    };
    Ok((plan, asks))
}

/// What an entry asks of Nova besides its own command, which Nova puts before
/// it.
struct Asks {
    discrete_gpu: bool,
    terminal: bool,
}

/// The plan for the entry named by <word>, with <files> for its codes: its
/// own commands, with what it asks of Nova before them.
fn entry_plan(word: &str, files: &[OsString]) -> Result<Plan, String> {
    let (mut plan, asks) = own_plan(word, files)?;
    // One that asks for the discrete GPU starts through nova power prefer: on
    // the card while it is on the bus (plugged in, on a laptop that takes it
    // off), else as it is. Wherever it is started from: the menu, the App
    // Center, a key.
    if asks.discrete_gpu && desktop::which_in(PREFER[0], None).is_some() {
        for command in &mut plan.commands {
            command.splice(0..0, PREFER.iter().map(OsString::from));
        }
    }
    if asks.terminal {
        for command in &mut plan.commands {
            command.insert(0, "xdg-terminal-exec".into());
        }
    }
    Ok(plan)
}

/// The plan for a command as it is.
fn command_plan(command: Vec<OsString>) -> Plan {
    let name = Path::new(&command[0])
        .file_name()
        .map_or_else(|| command[0].clone(), OsString::from)
        .to_string_lossy()
        .into_owned();
    Plan {
        commands: vec![command],
        app: name.clone(),
        description: name,
        source_path: None,
        workdir: None,
    }
}

/// Puts this process in a scope for the app, then becomes the app. Only
/// returns an error, for the app that could not be started.
fn run(plan: &Plan, command: &[OsString]) -> std::io::Error {
    let scope = unit::Scope {
        name: unit::scope_name(
            &env::var("XDG_CURRENT_DESKTOP").unwrap_or_default(),
            &plan.app,
            &unit::random_hex(),
        ),
        description: plan.description.clone(),
        source_path: plan.source_path.clone(),
    };
    if let Err(why) = unit::enter(&scope) {
        eprintln!(
            "nova-launch: {why}; starting {} without a scope of its own",
            plan.app
        );
    }
    let mut start = Command::new(&command[0]);
    start.args(&command[1..]);
    app_environment(&mut start);
    if let Some(dir) = &plan.workdir {
        start.current_dir(dir);
    }
    start.exec()
}

/// What an app gets that the session as a whole must not have.
///
/// GTK_USE_PORTAL=1: a GTK 3 app that asks for its system's file picker
/// (GtkFileChooserNative) gets Nova's, through the desktop portal, as GTK 4,
/// Chrome, Electron and Firefox apps do already. It is set for apps alone:
/// with it, GTK 3 asks the portal for its settings as it starts and waits for
/// the answer with no time limit, and in the session's environment it reached
/// the shell (Qt's GTK theme starts GTK 3), which has to lock the screen at
/// login whatever the portal does: it waited there on a portal that waited on
/// the lock (nova-session-guard.service has the order now). Apps started
/// another way (by D-Bus, by an autostart entry, by the shell's own opens)
/// keep GTK's own picker. A value someone set themselves is kept.
///
/// The account's locale.conf (locale.rs): the language and formats chosen
/// in Settings, from the first app opened after the change, not only after
/// the next login.
fn app_environment(start: &mut Command) {
    if env::var_os("GTK_USE_PORTAL").is_none() {
        start.env("GTK_USE_PORTAL", "1");
    }
    locale::give(start);
}

/// Starts one of several instances on its own: in a process that is not this
/// one's child once it is running, so that nobody has to wait for it.
fn detached(plan: &Plan, command: &[OsString]) {
    // SAFETY: this process has one thread and no locks held; both children
    // only run this program's own code and end with exec or _exit.
    unsafe {
        let child = fork();
        if child < 0 {
            fail("could not start another instance: fork failed");
        }
        if child == 0 {
            if fork() == 0 {
                let error = run(plan, command);
                report(&format!("could not start {}: {error}", plan.app));
            }
            _exit(0);
        }
        let mut status = 0;
        waitpid(child, &mut status, 0);
    }
}

/// --words <id>.desktop[:action]: the entry's own command given no file, a
/// NUL after each word, on stdout: its Exec alone, without what Nova puts
/// before it for PrefersNonDefaultGPU (nova-power prefer) and Terminal
/// (xdg-terminal-exec), so that its first word is the app's program, which
/// the caller tells the app by (nova-launch-browser: its handoff, its
/// window). Its Path is not given: the caller's folder stands for it, and
/// an entry whose program is a path relative to its Path (./run) is
/// refused, as one that would not run from there. What is wrong is said on
/// stderr alone: the caller says it its own way.
fn words(args: &[OsString]) {
    let [word] = args else {
        eprintln!("{USAGE}");
        process::exit(2);
    };
    let Some(word) = word.to_str().filter(|w| entry_word(w).is_some()) else {
        eprintln!(
            "nova-launch: {} is not a desktop entry",
            word.to_string_lossy()
        );
        process::exit(2);
    };
    let (plan, _) = own_plan(word, &[]).unwrap_or_else(|why| {
        eprintln!("nova-launch: {why}");
        process::exit(1);
    });
    let program = Path::new(&plan.commands[0][0]);
    if plan.workdir.is_some() && program.is_relative() && program.components().count() > 1 {
        eprintln!(
            "nova-launch: {word} starts {} from its Path, which --words does not give",
            program.display()
        );
        process::exit(1);
    }
    let mut out = Vec::new();
    for word in &plan.commands[0] {
        out.extend_from_slice(word.as_bytes());
        out.push(0);
    }
    if std::io::Write::write_all(&mut std::io::stdout(), &out).is_err() {
        process::exit(1);
    }
}

fn main() {
    let mut args: Vec<OsString> = env::args_os().skip(1).collect();
    if matches!(args.first().and_then(|a| a.to_str()), Some("-h" | "--help")) {
        println!("{USAGE}");
        return;
    }
    if args.first().is_some_and(|a| a == "--words") {
        words(&args[1..]);
        return;
    }
    // After -- the first word is the program, whatever it starts with.
    let explicit = args.first().is_some_and(|a| a == "--");
    if explicit {
        args.remove(0);
    }
    let Some(first) = args.first() else {
        eprintln!("{USAGE}");
        process::exit(2);
    };
    if !explicit && first.as_bytes().first() == Some(&b'-') {
        eprintln!(
            "nova-launch: {} is not a command; put -- before it\n{USAGE}",
            first.to_string_lossy()
        );
        process::exit(2);
    }

    let plan = match first.to_str().filter(|w| entry_word(w).is_some()) {
        Some(word) => entry_plan(word, &args[1..]).unwrap_or_else(|why| fail(&why)),
        None => {
            if desktop::which(&first.to_string_lossy()).is_none() {
                fail(&format!("Command not found: {}", first.to_string_lossy()));
            }
            command_plan(args)
        }
    };
    for command in &plan.commands {
        if desktop::which_in(&command[0].to_string_lossy(), plan.workdir.as_deref()).is_none() {
            fail(&format!(
                "Command not found: {}",
                command[0].to_string_lossy()
            ));
        }
    }

    // All but the last start on their own; this process becomes the last.
    let (last, others) = plan.commands.split_last().expect("a command");
    for command in others {
        detached(&plan, command);
    }
    let error = run(&plan, last);
    fail(&format!("could not start {}: {error}", plan.app));
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_word_is_an_entry_by_its_ending() {
        assert_eq!(entry_word("a.b.desktop"), Some(("a.b.desktop", None)));
        assert_eq!(
            entry_word("a.desktop:new"),
            Some(("a.desktop", Some("new")))
        );
        assert_eq!(entry_word("a.desktop:"), Some(("a.desktop", None)));
        assert_eq!(
            entry_word("/x/y.desktop:new"),
            Some(("/x/y.desktop", Some("new")))
        );
        assert_eq!(entry_word("firefox"), None);
        assert_eq!(entry_word(".desktop"), None);
    }
}
