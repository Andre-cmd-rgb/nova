//! Whole dictations, with a microphone that plays a recording and an engine
//! of the test's own that hears "Hello." wherever there is sound.

use std::fs;
use std::io::{self, BufReader, PipeWriter, Write};
use std::process::Command;
use std::sync::{Arc, Mutex};
use std::thread::{sleep, spawn, JoinHandle};
use std::time::{Duration, Instant};

use nova_dictation::engine::{Ear, Token, RATE};
use nova_dictation::session::Session;
use nova_sd::testing::{scratch, Scratch};

struct Hello;

impl Ear for Hello {
    fn hear(&mut self, samples: &[f32]) -> Result<Vec<Token>, String> {
        let token = |text: &str, start, end| Token {
            text: text.into(),
            start,
            end,
        };
        if samples.iter().all(|s| s.abs() < 0.01) {
            return Ok(Vec::new());
        }
        Ok(vec![token("\u{2581}hello", 10, 90), token(".", 90, 90)])
    }

    fn stopper(&self) -> Arc<dyn Fn() + Send + Sync> {
        Arc::new(|| {})
    }
}

#[derive(Clone, Default)]
struct Said(Arc<Mutex<Vec<u8>>>);

impl Write for Said {
    fn write(&mut self, bytes: &[u8]) -> io::Result<usize> {
        self.0.lock().unwrap().write(bytes)
    }
    fn flush(&mut self) -> io::Result<()> {
        Ok(())
    }
}

struct Dictation {
    dir: Scratch,
    said: Said,
    shell: Option<PipeWriter>,
    pasted: Arc<Mutex<String>>,
    /// The window that is active.
    window: Arc<Mutex<&'static str>>,
    run: JoinHandle<Result<(), String>>,
}

/// <seconds> of a sound this loud.
fn sound(seconds: f64, loud: i16) -> Vec<u8> {
    let n = (seconds * RATE as f64) as usize;
    let wave = |i: usize| if i / 40 % 2 == 0 { loud } else { -loud };
    (0..n).flat_map(|i| wave(i).to_le_bytes()).collect()
}

/// How the engine loads.
#[derive(Clone, Copy, PartialEq)]
enum Engine {
    Loads,
    /// Not before there is a file "go".
    Waits,
    Fails,
}
use Engine::{Fails, Loads, Waits};

/// A dictation of <recording>; the microphone then does <after>, in shell.
fn dictate(recording: &[u8], after: &str, wakes: Option<&str>, engine: Engine) -> Dictation {
    let dir = scratch("dictation");
    fs::write(dir.join("recording"), recording).unwrap();
    let (commands, shell) = io::pipe().unwrap();
    let (said, pasted) = (Said::default(), Arc::new(Mutex::new(String::new())));
    let window = Arc::new(Mutex::new("0x1"));
    let (to, paste, folder) = (said.clone(), pasted.clone(), dir.path().to_owned());
    let (active, now) = (window.clone(), window.clone());
    let (after, wakes) = (format!("cat recording; {after}"), wakes.map(str::to_owned));
    let run = spawn(move || {
        let go = folder.join("go");
        let mut recorder = Command::new("sh");
        recorder.args(["-c", &after]).current_dir(&folder);
        let session = Session {
            recorder,
            wakes,
            load: Box::new(move || {
                while engine == Waits && !go.exists() {
                    sleep(Duration::from_millis(5));
                }
                let hello: Box<dyn Ear> = Box::new(Hello);
                (engine != Fails).then_some(hello).ok_or("no engine".into())
            }),
            vocab: folder.join("vocab.toml"),
            last: folder.join("kept/last"),
            window: Box::new(move || Some(active.lock().unwrap().to_string())),
            paste: Box::new(move |words, window| {
                let here = window == Some(*now.lock().unwrap());
                if here {
                    paste.lock().unwrap().push_str(words);
                }
                Ok(here)
            }),
        };
        session.run(BufReader::new(commands), to)
    });
    Dictation {
        dir,
        said,
        shell: Some(shell),
        pasted,
        window,
        run,
    }
}

impl Dictation {
    /// What it said, without how loud it was.
    fn said(&self) -> Vec<String> {
        let said = String::from_utf8(self.said.0.lock().unwrap().clone()).unwrap();
        let lines = said.lines().filter(|l| !l.starts_with("level "));
        lines.map(str::to_owned).collect()
    }

    /// Waits until <seconds> of the recording were heard.
    fn heard(&self, seconds: f64) {
        let started = Instant::now();
        let levels = || {
            let said = String::from_utf8(self.said.0.lock().unwrap().clone()).unwrap();
            said.lines().filter(|l| l.starts_with("level ")).count()
        };
        while (levels() as f64) < seconds * 25.0 - 1.0 {
            assert!(started.elapsed() < Duration::from_secs(10), "not heard");
            sleep(Duration::from_millis(5));
        }
    }

    fn tell(&mut self, line: &str) {
        writeln!(self.shell.as_mut().unwrap(), "{line}").unwrap();
    }

    /// Its end: what it said, what was pasted and what was kept.
    fn end(self) -> (Vec<String>, String, String) {
        let started = Instant::now();
        while !self.run.is_finished() {
            assert!(started.elapsed() < Duration::from_secs(10), "it goes on");
            sleep(Duration::from_millis(5));
        }
        let said = self.said();
        self.run.join().unwrap().unwrap();
        let kept = fs::read_to_string(self.dir.join("kept/last")).unwrap_or_default();
        let pasted = self.pasted.lock().unwrap().clone();
        (said, pasted, kept)
    }
}

fn speech() -> Vec<u8> {
    [sound(1.0, 6000), sound(0.3, 10)].concat()
}

#[test]
fn the_words_are_pasted_at_the_let_go_and_kept() {
    let mut d = dictate(&speech(), "exec sleep 20", None, Loads);
    d.heard(1.3);
    assert_eq!(d.said(), ["listening"]);
    d.tell("finish");
    let (said, pasted, kept) = d.end();
    assert_eq!(said, ["listening", "working", "done"]);
    assert_eq!((pasted.as_str(), kept.as_str()), ("hello. ", "hello. "));
}

#[test]
fn the_words_are_not_pasted_in_a_window_that_came_up_while_they_were_heard() {
    // The engine is ready once the other window is there.
    let mut d = dictate(&speech(), "exec sleep 20", None, Waits);
    d.heard(1.3);
    d.tell("finish");
    while d.said().last().unwrap() != "working" {
        sleep(Duration::from_millis(5));
    }
    *d.window.lock().unwrap() = "0x2";
    fs::write(d.dir.join("go"), "").unwrap();
    let (said, pasted, kept) = d.end();
    assert_eq!(said, ["listening", "working", "elsewhere"]);
    assert_eq!((pasted.as_str(), kept.as_str()), ("", "hello. "));
}

#[test]
fn the_users_spellings_are_used() {
    let mut d = dictate(&speech(), "exec sleep 20", None, Loads);
    fs::write(d.dir.join("vocab.toml"), "hello = \"Ciao\"\n").unwrap();
    d.heard(1.3);
    d.tell("finish");
    assert_eq!(d.end().1, "Ciao. ");
}

#[test]
fn told_to_keep_the_words_it_does_not_paste_them() {
    let mut d = dictate(&speech(), "exec sleep 20", None, Loads);
    d.heard(1.3);
    d.tell("keep");
    let (_, pasted, kept) = d.end();
    assert_eq!((pasted.as_str(), kept.as_str()), ("", "hello. "));
}

#[test]
fn with_the_shell_gone_what_was_said_is_forgotten_and_the_microphone_let_go() {
    let mut d = dictate(&speech(), "echo $$ >recorder; exec sleep 20", None, Loads);
    d.heard(1.3);
    let recorder = loop {
        match fs::read_to_string(d.dir.join("recorder")) {
            Ok(pid) if pid.ends_with('\n') => break pid,
            _ => sleep(Duration::from_millis(5)),
        }
    };
    d.shell = None;
    assert_eq!(d.end(), (vec!["listening".into()], "".into(), "".into()));
    assert!(!fs::exists(format!("/proc/{}", recorder.trim())).unwrap());
}

#[test]
fn a_headset_is_waited_for_until_its_first_sound() {
    let after = "until [ -e awake ]; do sleep 0.01; done; cat recording; exec sleep 20";
    let mut d = dictate(&sound(0.5, 0), after, Some("HD 450SE"), Loads);
    sleep(Duration::from_millis(200));
    assert_eq!(d.said(), ["waiting HD 450SE"]);
    fs::write(d.dir.join("recording"), speech()).unwrap();
    fs::write(d.dir.join("awake"), "").unwrap();
    d.heard(1.3);
    d.tell("finish");
    let (said, pasted, _) = d.end();
    assert_eq!(said, ["waiting HD 450SE", "listening", "working", "done"]);
    assert_eq!(pasted, "hello. ");
}

#[test]
fn a_microphone_that_goes_has_the_words_until_then_pasted() {
    let d = dictate(&speech(), "exit", None, Loads);
    let (said, pasted, _) = d.end();
    assert_eq!(said, ["listening", "working", "error stopped"]);
    assert_eq!(pasted, "hello. ");
}

#[test]
fn with_nothing_said_nothing_is_pasted_nor_kept() {
    let mut d = dictate(&sound(0.8, 2), "exec sleep 20", None, Loads);
    d.heard(0.8);
    d.tell("finish");
    let (said, pasted, kept) = d.end();
    assert_eq!(said, ["listening", "working", "nothing"]);
    assert_eq!((pasted.as_str(), kept.as_str()), ("", ""));
}

#[test]
fn an_engine_that_does_not_load_ends_it() {
    let d = dictate(&speech(), "exec sleep 20", None, Fails);
    assert_eq!(d.run.join().unwrap(), Err("no engine".into()));
}

#[test]
fn a_microphone_that_falls_silent_at_the_let_go_is_not_waited_for() {
    let mut d = dictate(&sound(1.0, 6000), "exec sleep 20", None, Loads);
    d.heard(1.0);
    d.tell("finish");
    let (said, pasted, _) = d.end();
    assert_eq!(said, ["listening", "working", "error stopped"]);
    assert_eq!(pasted, "hello. ");
}
