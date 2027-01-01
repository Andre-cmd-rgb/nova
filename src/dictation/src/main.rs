//! nova-dictate: one dictation, run by the shell as Super+D goes down
//! (session.rs says how they talk), and gone once its words are pasted.

use std::io::{self, BufReader, Write};
use std::os::unix::process::CommandExt;
use std::path::{Path, PathBuf};
use std::process::{Command, ExitCode};

use nova_dictation::engine::{Ear, Engine};
use nova_dictation::mic::{self, Microphone};
use nova_dictation::paste;
use nova_dictation::session::Session;

extern "C" {
    fn prctl(option: i32, ...) -> i32;
}

/// A folder of the user's: <variable>, or <under> the home.
fn folder(variable: &str, under: &str) -> PathBuf {
    let set = std::env::var_os(variable).filter(|v| !v.is_empty());
    let home = std::env::var_os("HOME").unwrap_or_default();
    set.map_or_else(|| Path::new(&home).join(under), PathBuf::from)
}

/// Records <microphone> alone: where it goes, or is gone, WirePlumber would
/// turn to another, maybe headphones playing music.
fn record(microphone: &Microphone) -> Command {
    let mut command = Command::new("pw-record");
    command
        .args(["--raw", "--rate", "16000", "--channels", "1"])
        .args(["--format", "s16", "--latency", "20ms"])
        .args(["--target", &microphone.node, "-P"])
        .arg("{ application.name = \"Dictation\" node.dont-reconnect = true node.dont-fallback = true }")
        .arg("-");
    // SAFETY: PR_SET_PDEATHSIG, a system call alone: however this ends, the
    // microphone does not stay open.
    unsafe {
        command.pre_exec(|| {
            prctl(1, 15usize);
            Ok(())
        });
    }
    command
}

/// To the shell, which may be gone: println! would panic.
fn say(words: &str) {
    let _ = writeln!(io::stdout(), "{words}");
}

/// What the shell is to say, or why there is nothing it could.
fn dictate() -> Result<(), String> {
    let settings = folder("XDG_CONFIG_HOME", ".config").join("nova/dictation");
    let model = folder("XDG_STATE_HOME", ".local/state").join("nova/dictation/model");
    let runtime = std::env::var_os("XDG_RUNTIME_DIR").ok_or("no $XDG_RUNTIME_DIR")?;
    if !model.is_dir() {
        say("error no-model");
        return Ok(());
    }
    let dump = Command::new("timeout")
        .args(["2", "pw-dump", "--no-colors"])
        .output()
        .map_err(|e| format!("pw-dump: {e}"))?;
    let chosen = std::fs::read_to_string(settings.join("microphone")).unwrap_or_default();
    let microphone = mic::choose(
        &String::from_utf8_lossy(&dump.stdout),
        chosen.lines().next(),
        mic::lid_closed(),
    );
    let Some(microphone) = microphone else {
        say("error no-microphone");
        return Ok(());
    };
    if let Some(name) = microphone.muted {
        say(&format!("error muted {name}"));
        return Ok(());
    }
    // The first to go where memory runs out, as the largest by far.
    let _ = std::fs::write("/proc/self/oom_score_adj", "500");
    // What is said is in memory alone: a crash does not have it written to
    // the disk (systemd-coredump). Last, as /proc/self is root's from here on.
    // SAFETY: PR_SET_DUMPABLE, a system call alone.
    unsafe { prctl(4, 0usize) };
    let session = Session {
        recorder: record(&microphone),
        wakes: microphone.wakes.then_some(microphone.label),
        load: Box::new(move || Ok(Box::new(Engine::load(&model)?) as Box<dyn Ear>)),
        vocab: settings.join("vocab.toml"),
        last: Path::new(&runtime).join("nova/dictation/last"),
        window: Box::new(|| paste::window(&paste::hyprland()?)),
        paste: Box::new(|words, window| {
            let socket = paste::hyprland().ok_or("this is not a Hyprland session")?;
            paste::paste(words, window, paste::clipboard(), &socket)
        }),
    };
    session.run(BufReader::new(io::stdin()), io::stdout())
}

fn main() -> ExitCode {
    let Err(why) = dictate() else {
        return ExitCode::SUCCESS;
    };
    let _ = writeln!(io::stderr(), "nova-dictate: {why}");
    say("error failed");
    ExitCode::FAILURE
}
