//! One dictation, for the shell, which runs this as Super+D goes down and
//! shows the pill by what it says, a line each:
//!
//!   waiting <name>     a headset, whose microphone hears nothing until its
//!                      call is up
//!   listening          the microphone hears
//!   level <0..100>     how loud the voice is, while it listens
//!   working            it no longer listens: the rest is being heard
//!   done | nothing     the words are pasted | there were none
//!   elsewhere          the words are only on the clipboard, as another window
//!                      came up before they were heard
//!   error <what>       "no-model", "no-microphone", "muted <name>",
//!                      "stopped" (the microphone went; the words until then
//!                      are pasted) or "failed"
//!
//! The shell writes "finish" at the let-go, and "keep" to have the words kept
//! for `nova dictation last` but not pasted. Killed, or with the shell gone,
//! it forgets what was said. The recording is never written anywhere.

use std::fs;
use std::io::{BufRead, Read, Write};
use std::os::unix::fs::{DirBuilderExt, OpenOptionsExt};
use std::path::{Path, PathBuf};
use std::process::{Child, Command, Stdio};
use std::sync::mpsc::{channel, Receiver, Sender};
use std::sync::Arc;
use std::thread;
use std::time::Duration;

use crate::engine::{Ear, Token, RATE};
use crate::hearing::{Hearing, Next, Window, MAX_SECONDS};
use crate::tidy;
use crate::vocab::Vocab;

/// What is read from the microphone at a time: 20 ms.
const CHUNK: usize = RATE / 50;
/// How often the voice's level is said, in samples: every 40 ms.
const LEVEL_EVERY: usize = RATE / 25;
/// A let-go in mid-word still records this much, in seconds.
const TAIL: f64 = 0.15;
/// A microphone that gives nothing for this long after the let-go is gone.
const STALLED: Duration = Duration::from_millis(500);

pub type Load = Box<dyn FnOnce() -> Result<Box<dyn Ear>, String> + Send>;
pub type Paste = Box<dyn FnOnce(&str, Option<&str>) -> Result<bool, String>>;

pub struct Session {
    /// Writes the microphone's sound, 16 kHz mono 16-bit, until it is killed.
    pub recorder: Command,
    /// The headset that is to wake first, if it is one.
    pub wakes: Option<String>,
    /// Loads the engine, on a thread of its own, while it listens.
    pub load: Load,
    pub vocab: PathBuf,
    /// Where the words are kept until the session ends.
    pub last: PathBuf,
    /// The window the words are for, asked as the recording ends.
    pub window: Box<dyn Fn() -> Option<String>>,
    /// Pastes them there; false where that is no longer where they would go.
    pub paste: Paste,
}

enum Event {
    Sound(Vec<i16>),
    MicrophoneGone,
    /// Let go; whether the words are only to be kept.
    Finish {
        keep: bool,
    },
    ShellGone,
    /// The engine is there, with the way to stop a hearing of it.
    Ready(Arc<dyn Fn() + Send + Sync>),
    Heard(Window, Result<Vec<Token>, String>),
    Broken(String),
}

/// How loud a peak is, 0 to 100: speech fills it, a room hardly moves it.
fn level(peak: u16) -> f64 {
    let db = 20.0 * (f64::from(peak.max(1)) / 32768.0).log10();
    ((db + 50.0) / 42.0 * 100.0).clamp(0.0, 100.0)
}

fn listen(mut sound: impl Read, events: &Sender<Event>) {
    let mut bytes = [0; CHUNK * 2];
    while sound.read_exact(&mut bytes).is_ok() {
        let samples = bytes.as_chunks::<2>().0.iter();
        let samples = samples.map(|&b| i16::from_le_bytes(b)).collect();
        if events.send(Event::Sound(samples)).is_err() {
            return;
        }
    }
    let _ = events.send(Event::MicrophoneGone);
}

fn obey(commands: impl BufRead, events: &Sender<Event>) {
    for line in commands.lines().map_while(Result::ok) {
        let event = match line.as_str() {
            "finish" => Event::Finish { keep: false },
            "keep" => Event::Finish { keep: true },
            _ => continue,
        };
        let _ = events.send(event);
    }
    let _ = events.send(Event::ShellGone);
}

fn hear(load: Load, windows: Receiver<(Window, Vec<f32>)>, events: &Sender<Event>) {
    let mut ear = match load() {
        Ok(ear) => ear,
        Err(e) => {
            let _ = events.send(Event::Broken(e));
            return;
        }
    };
    let _ = events.send(Event::Ready(ear.stopper()));
    while let Ok(mut asked) = windows.recv() {
        // A newer one, asked while the engine loaded, is instead of it.
        while let Ok(newer) = windows.try_recv() {
            asked = newer;
        }
        let (window, samples) = asked;
        let heard = ear.hear(&samples);
        let _ = events.send(Event::Heard(window, heard));
    }
}

/// pw-record, or a test's; gone with the dictation, however that ends.
struct Recorder(Child);

impl Drop for Recorder {
    fn drop(&mut self) {
        let _ = self.0.kill();
        let _ = self.0.wait();
    }
}

impl Session {
    /// Dictates, and says how it goes on <shell>.
    pub fn run(
        self,
        commands: impl BufRead + Send + 'static,
        mut shell: impl Write,
    ) -> Result<(), String> {
        let Session {
            mut recorder,
            wakes,
            load,
            vocab,
            last,
            window,
            paste,
        } = self;
        let (events, happens) = channel();
        let (ask, windows) = channel();
        let recorder = recorder.stdin(Stdio::null()).stdout(Stdio::piped());
        let mut recorder = Recorder(recorder.spawn().map_err(|e| format!("pw-record: {e}"))?);
        let sound = recorder.0.stdout.take().ok_or("pw-record: no pipe")?;
        let mut recorder = Some(recorder);
        let (to_listen, to_obey) = (events.clone(), events.clone());
        thread::spawn(move || listen(sound, &to_listen));
        thread::spawn(move || obey(commands, &to_obey));
        thread::spawn(move || hear(load, windows, &events));

        let mut say = |line: &str| {
            let _ = writeln!(shell, "{line}").and_then(|()| shell.flush());
        };
        let mut hearing = Hearing::default();
        let mut stop: Option<Arc<dyn Fn() + Send + Sync>> = None;
        let (mut asleep, mut keep, mut gone) = (wakes.is_some(), false, false);
        // The second of the recording it ends at, once let go.
        let mut ends: Option<f64> = None;
        let mut meant_for = None;
        let (mut peak, mut since) = (0, 0);
        match &wakes {
            Some(headset) => say(&format!("waiting {headset}")),
            None => say("listening"),
        }
        let words = loop {
            let mut next = Next::Nothing;
            let event = if recorder.is_some() && ends.is_some() {
                happens
                    .recv_timeout(STALLED)
                    .unwrap_or(Event::MicrophoneGone)
            } else {
                happens.recv().map_err(|e| e.to_string())?
            };
            match event {
                // What was still in the pipe as the recording ended.
                Event::Sound(_) | Event::MicrophoneGone if recorder.is_none() => {}
                Event::Sound(samples) => {
                    hearing.push(&samples);
                    let loudest = samples.iter().map(|s| s.unsigned_abs()).max();
                    peak = peak.max(loudest.unwrap_or(0));
                    since += samples.len();
                    if asleep && peak > 0 {
                        asleep = false;
                        say("listening");
                    }
                    if !asleep && ends.is_none() && since >= LEVEL_EVERY {
                        say(&format!("level {:.0}", level(peak)));
                        (peak, since) = (0, 0);
                    }
                    if hearing.seconds() >= MAX_SECONDS {
                        ends = Some(0.0);
                    }
                }
                Event::MicrophoneGone => {
                    gone = true;
                    ends = Some(0.0);
                }
                Event::Finish { keep: only } => {
                    keep |= only;
                    let tail = if hearing.sound_within(0.2) { TAIL } else { 0.0 };
                    ends.get_or_insert(hearing.seconds() + tail);
                }
                Event::ShellGone if recorder.is_some() => return Ok(()),
                Event::ShellGone => keep = true,
                Event::Ready(stopper) => stop = Some(stopper),
                Event::Heard(window, Ok(tokens)) => next = hearing.heard(window, &tokens),
                Event::Heard(window, Err(why)) => {
                    next = hearing.dropped(window);
                    // The end itself: there is nothing more to try.
                    if window.last {
                        return Err(why);
                    }
                }
                Event::Broken(why) => return Err(why),
            }
            if recorder.is_some() && ends.is_some_and(|at| hearing.seconds() >= at) {
                recorder = None;
                meant_for = window();
                say("working");
                next = hearing.finish();
            }
            match next {
                Next::Words(words) => break words,
                Next::Hear(window) => {
                    if let Some(stop) = &stop {
                        stop();
                    }
                    let _ = ask.send((window, hearing.samples(window)));
                }
                Next::Nothing => {
                    if let Some(window) = hearing.due() {
                        let _ = ask.send((window, hearing.samples(window)));
                    }
                }
            }
        };
        let words = tidy::clean(&words, &Vocab::read(&vocab));
        let mut pasted = true;
        if !words.is_empty() {
            if let Err(e) = write_last(&last, &words) {
                eprintln!("nova-dictate: {}: {e}", last.display());
            }
            if !keep {
                pasted = paste(&words, meant_for.as_deref())?;
            }
        }
        say(match (pasted, gone, words.is_empty()) {
            (false, ..) => "elsewhere",
            (_, true, _) => "error stopped",
            (_, _, true) => "nothing",
            _ => "done",
        });
        Ok(())
    }
}

/// The words, for `nova dictation last`, for this user's eyes alone.
fn write_last(last: &Path, words: &str) -> std::io::Result<()> {
    if let Some(folder) = last.parent() {
        let mut builder = fs::DirBuilder::new();
        builder.recursive(true).mode(0o700).create(folder)?;
    }
    let mut options = fs::OpenOptions::new();
    options.write(true).create(true).truncate(true).mode(0o600);
    options.open(last)?.write_all(words.as_bytes())
}
