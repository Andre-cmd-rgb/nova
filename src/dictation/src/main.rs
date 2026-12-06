// nova-dictationd: Nova's dictation, speech to text on this computer's
// integrated GPU or its CPU, heard while it is said (src/dictation,
// docs/ARCHITECTURE.md).
//
//   nova-dictationd                     serves the shell on
//                                       $XDG_RUNTIME_DIR/nova/dictation.sock,
//                                       the socket systemd hands it
//                                       (nova-dictationd.socket) or its own
//   nova-dictationd --socket <path>     on a socket of its own there
//   nova-dictationd --hear <rec.pcm>    dictates a recording (raw 16 kHz mono
//                                       16-bit) as fast as it can, and prints
//                                       its words
//   nova-dictationd --play <rec.pcm> [<speed>]
//                                       a microphone for tests: plays the
//                                       recording on stdout at its own pace
//                                       (or <speed> times it), then silence,
//                                       until it is stopped
//   nova-dictationd --engine            whether the speech engine is one this
//                                       can use (`nova dictation check`):
//                                       nothing and 0 if it is, why not and 1
//   nova-dictationd --microphones       the microphones, and which one
//                                       dictation records from now (`nova
//                                       dictation microphone`, the shell,
//                                       Settings): a line each, its fields
//                                       tab-separated, "in-use" and
//                                       "automatic" (<node> <name> <the
//                                       headphones it keeps playing>), then
//                                       "microphone" (<node> <name> <"not
//                                       connected" or nothing>); 1 where
//                                       PipeWire did not answer
//   nova-dictationd --paste <words>     pastes the words where the cursor is,
//                                       through the clipboard and Hyprland's
//                                       paste keys (paste.rs), for the
//                                       shell's pill and `nova dictation
//                                       insert`
//
// For tests: NOVA_DICTATION_RECORDER (what records, in pw-record's place),
// NOVA_DICTATION_GRAPH (what says which microphones there are, in pw-dump's
// place; with a recorder of a test's and none, the default input),
// NOVA_DICTATION_LID (closed or open, in logind's place),
// NOVA_DICTATION_LIBRARY (the speech engine), NOVA_DICTATION_IDLE (seconds
// the model stays loaded).

use std::io::Write;
use std::os::fd::FromRawFd;
use std::os::unix::fs::PermissionsExt;
use std::os::unix::net::{UnixListener, UnixStream};
use std::path::{Path, PathBuf};
use std::sync::atomic::AtomicBool;
use std::time::{Duration, Instant};

use nova_dictation::dictation::{Dictation, Next};
use nova_dictation::engine::{self, Ear, Engine, LIBRARY, RATE};
use nova_dictation::mic;
use nova_dictation::paste;
use nova_dictation::server::{Config, Server};
use nova_dictation::system::{self, Pressure, System};
use nova_dictation::tidy;
use nova_dictation::vocab::Vocab;

/// The model `nova dictation setup` downloads, where it puts it.
const MODEL: &str = "nova-dictation/ggml-parakeet-tdt-0.6b-v3-q8_0.bin";
/// How long the model stays loaded after the last dictation: not at all. Its
/// load (0.3 to 0.4 s on a ThinkPad P1 Gen 4i, the model in the page cache)
/// happens while the first words are said, so keeping it buys little, and it
/// is about 0.9 GB of memory (Engine). Measured on the P1 (12-06, the median
/// of five, docs/performance.md): with the model loaded at the start, the
/// words came at most 36 ms later after the let-go than with it kept from
/// the dictation before, for holds of half a second to four, and sooner for
/// some; kept, it held 750 to 850 MB of graphics memory and 60 to 90 MB
/// besides.
const IDLE: Duration = Duration::ZERO;

fn fail(e: impl std::fmt::Display) -> ! {
    eprintln!("nova-dictationd: {e}");
    std::process::exit(1);
}

fn env_dir(name: &str, under_home: &str) -> PathBuf {
    std::env::var_os(name)
        .filter(|v| !v.is_empty())
        .map(PathBuf::from)
        .or_else(|| std::env::var_os("HOME").map(|h| PathBuf::from(h).join(under_home)))
        .unwrap_or_else(|| fail(format!("no ${name} and no $HOME")))
}

/// pw-record, 16 kHz mono 16-bit on stdout. Kept to the microphone it was
/// given: where it goes (a USB microphone unplugged), WirePlumber would
/// move the recording to the default input (node.dont-reconnect), and
/// where it is gone as the recording starts, record from that instead
/// (node.dont-fallback), Bluetooth headphones' playing music among them.
/// It ends instead: the words till then are pasted, and the shell says the
/// microphone stopped.
fn pw_record() -> Vec<String> {
    [
        "pw-record",
        "--raw",
        "--rate",
        "16000",
        "--channels",
        "1",
        "--format",
        "s16",
        "-P",
        "{ application.name = \"Nova Dictation\" node.dont-reconnect = true node.dont-fallback = true }",
        "-",
    ]
    .map(str::to_owned)
    .to_vec()
}

/// Whether the lid is closed, as a test says it (NOVA_DICTATION_LID);
/// none asks logind.
fn lid_said() -> Option<bool> {
    std::env::var("NOVA_DICTATION_LID")
        .ok()
        .map(|lid| lid == "closed")
}

/// What says which microphones there are: pw-dump, unless a test says
/// otherwise (none, with a recorder of its own).
fn graph_command() -> Option<Vec<String>> {
    match std::env::var("NOVA_DICTATION_GRAPH") {
        Ok(command) => Some(command.split_whitespace().map(str::to_owned).collect()),
        Err(_) if std::env::var_os("NOVA_DICTATION_RECORDER").is_some() => None,
        Err(_) => Some(vec!["pw-dump".into(), "--no-colors".into()]),
    }
}

/// The user's microphone for dictation, if one was chosen (mic.rs).
fn microphone_file() -> PathBuf {
    env_dir("XDG_CONFIG_HOME", ".config").join("nova/dictation/microphone")
}

fn read_recording(path: &str) -> Vec<i16> {
    let bytes = std::fs::read(path).unwrap_or_else(|e| fail(format!("{path}: {e}")));
    bytes
        .as_chunks::<2>()
        .0
        .iter()
        .map(|&b| i16::from_le_bytes(b))
        .collect()
}

/// The socket systemd passed (LISTEN_FDS, as fd 3), else one of its own.
fn listener(path: Option<&str>, runtime: &Path) -> UnixListener {
    extern "C" {
        fn fcntl(fd: i32, cmd: i32, ...) -> i32;
    }
    let ours = std::env::var("LISTEN_PID")
        .ok()
        .and_then(|p| p.parse::<u32>().ok())
        == Some(std::process::id());
    let fds = std::env::var("LISTEN_FDS")
        .ok()
        .and_then(|n| n.parse::<u32>().ok())
        .unwrap_or(0);
    std::env::remove_var("LISTEN_PID");
    std::env::remove_var("LISTEN_FDS");
    std::env::remove_var("LISTEN_FDNAMES");
    if path.is_none() && ours && fds >= 1 {
        // SAFETY: fd 3 is the socket systemd passed, ours from now on; it is
        // kept from what this starts (pw-record).
        unsafe {
            fcntl(3, 2 /* F_SETFD */, 1 /* FD_CLOEXEC */);
            return UnixListener::from_raw_fd(3);
        }
    }
    let path = path
        .map(PathBuf::from)
        .unwrap_or_else(|| runtime.join("dictation.sock"));
    if let Some(dir) = path.parent() {
        std::fs::create_dir_all(dir).unwrap_or_else(|e| fail(format!("{}: {e}", dir.display())));
    }
    // One left by a daemon that is gone is taken over; a live one is not.
    if UnixStream::connect(&path).is_ok() {
        fail(format!("{} is in use", path.display()));
    }
    let _ = std::fs::remove_file(&path);
    let listener =
        UnixListener::bind(&path).unwrap_or_else(|e| fail(format!("{}: {e}", path.display())));
    let _ = std::fs::set_permissions(&path, std::fs::Permissions::from_mode(0o600));
    listener
}

fn serve(socket: Option<&str>) {
    let runtime_root = PathBuf::from(
        std::env::var_os("XDG_RUNTIME_DIR").unwrap_or_else(|| fail("no $XDG_RUNTIME_DIR")),
    );
    let runtime = runtime_root.join("nova");
    let listener = listener(socket, &runtime);
    let model = env_dir("XDG_DATA_HOME", ".local/share").join(MODEL);
    let library = std::env::var("NOVA_DICTATION_LIBRARY").unwrap_or_else(|_| LIBRARY.to_owned());
    let recorder: Vec<String> = match std::env::var("NOVA_DICTATION_RECORDER") {
        Ok(command) => command.split_whitespace().map(str::to_owned).collect(),
        Err(_) => pw_record(),
    };
    let idle = std::env::var("NOVA_DICTATION_IDLE")
        .ok()
        .and_then(|s| s.parse::<f64>().ok())
        .map_or(IDLE, Duration::from_secs_f64);
    let cores = system::cores();
    // One of another release than this was written for is none: a start is
    // answered no-engine, and the journal says why.
    let engine = Path::new(&library).exists()
        && engine::check(&library)
            .inspect_err(|e| eprintln!("nova-dictationd: {e}"))
            .is_ok();
    let config = Config {
        engine,
        model: model.clone(),
        recorder,
        graph: graph_command(),
        microphone: microphone_file(),
        runtime: runtime.join("dictation"),
        vocab: env_dir("XDG_CONFIG_HOME", ".config").join("nova/dictation/vocab.toml"),
        idle,
        // While the words go on: half the cores, cooler and quieter, and as
        // fast as speech comes; at a pause and for the end, which someone
        // waits on, all of them.
        look_threads: cores.div_ceil(2).max(1),
        last_threads: cores,
        system: System::connect().ok(),
        lid_closed: lid_said(),
        pressure: Pressure::watch(),
    };
    let load = Box::new(move || -> Result<Box<dyn Ear>, String> {
        let started = Instant::now();
        let engine = Engine::load(&library, &model)?;
        let cpu = Engine::backend().unwrap_or_else(|| "no CPU backend that could be named".into());
        eprintln!(
            "nova-dictationd: the model is loaded, in {} ms, on {}",
            started.elapsed().as_millis(),
            Engine::gpu().map_or(cpu.clone(), |gpu| format!("{gpu}, beside {cpu}"))
        );
        Ok(Box::new(engine))
    });
    let server = Server::new(config, listener, load).unwrap_or_else(|e| fail(e));
    if let Err(e) = server.run() {
        fail(e);
    }
}

/// Dictates <path> as fast as it can: what `nova-dictationd` would paste.
fn hear(path: &str) {
    let model = env_dir("XDG_DATA_HOME", ".local/share").join(MODEL);
    let library = std::env::var("NOVA_DICTATION_LIBRARY").unwrap_or_else(|_| LIBRARY.to_owned());
    let mut engine = Engine::load(&library, &model).unwrap_or_else(|e| fail(e));
    let cores = system::cores();
    let stop = AtomicBool::new(false);
    let mut dictation = Dictation::new();
    for chunk in read_recording(path).chunks(RATE / 50) {
        dictation.push(chunk);
        if let Some(window) = dictation.due() {
            let threads = if window.paused {
                cores
            } else {
                cores.div_ceil(2)
            };
            let tokens = engine
                .hear(&dictation.samples(window), threads, &stop)
                .unwrap_or_else(|e| fail(e));
            dictation.heard(window, &tokens);
        }
    }
    // The end, in parts if it is long, each heard once the one before is.
    let mut next = dictation.finish();
    let words = loop {
        match next {
            Next::Words(words) => break words,
            Next::Hear(window) => {
                let tokens = engine
                    .hear(&dictation.samples(window), cores, &stop)
                    .unwrap_or_else(|e| fail(e));
                next = dictation.heard(window, &tokens);
            }
            Next::Nothing => break String::new(),
        }
    };
    let vocab =
        Vocab::read(&env_dir("XDG_CONFIG_HOME", ".config").join("nova/dictation/vocab.toml"));
    println!("{}", tidy::clean(&words, &vocab).trim_end());
}

/// Whether the speech engine is one this can use; why not, if not.
fn engine_check() {
    let library = std::env::var("NOVA_DICTATION_LIBRARY").unwrap_or_else(|_| LIBRARY.to_owned());
    if let Err(e) = engine::check(&library) {
        eprintln!("{e}");
        std::process::exit(1);
    }
}

/// The microphones, and which one dictation records from now, for `nova
/// dictation microphone`, the shell and Settings: "in-use" (the user's
/// choice applied) and "automatic", "<node>\t<name>\t<the headphones it
/// keeps playing>"; then each "microphone", "<node>\t<name>\t<not connected,
/// or nothing>".
fn microphones() {
    let mut graph = graph_command()
        .ok_or_else(|| "no way to ask PipeWire".to_owned())
        .and_then(|command| mic::read_graph(&command))
        .unwrap_or_else(|e| fail(e));
    graph.lid_closed = lid_said()
        .unwrap_or_else(|| nova_sd::Bus::system().is_ok_and(|bus| system::lid_closed(&bus)));
    let field = |text: &str| text.replace(['\t', '\n'], " ");
    let wanted = mic::wanted(&microphone_file());
    for (kind, choice) in [
        ("in-use", mic::choose(&graph, wanted.as_deref())),
        ("automatic", mic::choose(&graph, None)),
    ] {
        if let Some(c) = choice {
            println!(
                "{kind}\t{}\t{}\t{}",
                field(&c.source.name),
                field(&c.source.description),
                field(c.stands_in_for().unwrap_or_default())
            );
        }
    }
    for s in graph.sources.iter().filter(|s| s.listed) {
        println!(
            "microphone\t{}\t{}\t{}",
            field(&s.name),
            field(&s.description),
            if s.plugged { "" } else { "not connected" }
        );
    }
}

/// Pastes <words> where the cursor is (paste.rs).
fn paste_words(words: &str) {
    let copy = ["wl-copy", "--sensitive", "--type", "text/plain"].map(str::to_owned);
    let socket = paste::hyprland_socket();
    if let Err(e) = paste::paste(words, &copy, socket.as_deref()) {
        fail(format!("the paste: {e}"));
    }
}

/// Plays <path> on stdout at its own pace (<speed> times it), 20 ms at a
/// time, then silence, as pw-record would from a microphone, until it is
/// stopped.
fn play(path: &str, speed: f64) {
    let samples = read_recording(path);
    let frame = RATE / 50;
    let silence = vec![0i16; frame];
    let mut out = std::io::stdout().lock();
    let started = Instant::now();
    for (n, chunk) in samples
        .chunks(frame)
        .chain(std::iter::repeat(silence.as_slice()))
        .enumerate()
    {
        let due = started + Duration::from_secs_f64(0.02 * n as f64 / speed);
        if let Some(wait) = due.checked_duration_since(Instant::now()) {
            std::thread::sleep(wait);
        }
        let bytes: Vec<u8> = chunk.iter().flat_map(|s| s.to_le_bytes()).collect();
        if out.write_all(&bytes).and_then(|()| out.flush()).is_err() {
            return;
        }
    }
}

fn main() {
    let args: Vec<String> = std::env::args().skip(1).collect();
    match args
        .iter()
        .map(String::as_str)
        .collect::<Vec<_>>()
        .as_slice()
    {
        [] => serve(None),
        ["--socket", path] => serve(Some(path)),
        ["--hear", path] => hear(path),
        ["--engine"] => engine_check(),
        ["--microphones"] => microphones(),
        ["--paste", words] => paste_words(words),
        ["--play", path] => play(path, 1.0),
        ["--play", path, speed] => match speed.parse::<f64>() {
            Ok(speed) if speed > 0.0 => play(path, speed),
            _ => fail(format!("{speed}: not a speed")),
        },
        _ => {
            eprintln!("Usage: nova-dictationd [--socket <path> | --hear <recording.pcm> | --play <recording.pcm> [<speed>] | --engine | --microphones | --paste <words>]");
            std::process::exit(2);
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    // A microphone that goes (unplugged, its headphones off), or is gone as
    // it starts, ends the recording: WirePlumber would otherwise move it to
    // the default input.
    #[test]
    fn pw_record_keeps_to_its_microphone() {
        let command = pw_record();
        let props = command.iter().skip_while(|a| *a != "-P").nth(1).unwrap();
        assert!(props.contains("node.dont-reconnect = true"), "{props}");
        assert!(props.contains("node.dont-fallback = true"), "{props}");
        assert!(
            props.contains("application.name = \"Nova Dictation\""),
            "{props}"
        );
        assert_eq!(command.last().map(String::as_str), Some("-"));
    }
}
