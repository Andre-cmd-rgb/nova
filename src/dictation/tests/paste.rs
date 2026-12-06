//! The paste (`nova-dictationd --paste <words>`, the shell pill's): the
//! words on the clipboard, marked sensitive, and only then Hyprland's paste
//! keys in the window that has the focus, pressed and released apart as
//! SUPER + V presses them. wl-copy is a stand-in that keeps what it is
//! given; Hyprland is a socket of the test's own that answers as Hyprland
//! does and keeps what it is asked, when, and whether the clipboard held
//! the words by then.

use std::io::{Read, Write};
use std::os::unix::net::{UnixListener, UnixStream};
use std::path::PathBuf;
use std::process::Command;
use std::sync::{Arc, Mutex};
use std::thread;
use std::time::{Duration, Instant};

use nova_dictation::paste::PRESS_FOR;

const CHROME: &str = r#"{"address":"0x1","class":"google-chrome","tags":["default-opacity*"]}"#;
const FOOT: &str = r#"{"address":"0x2","class":"foot","tags":["default-opacity*","terminal*"]}"#;

/// What Hyprland was asked: the request, when, and whether the clipboard
/// held the words then.
struct Asked {
    request: String,
    at: Instant,
    copied: bool,
}

struct Paste {
    dir: nova_sd::testing::Scratch,
    asked: Arc<Mutex<Vec<Asked>>>,
    hyprland: Option<thread::JoinHandle<()>>,
}

impl Paste {
    /// A Hyprland whose window with the focus is <window> (its answer to
    /// `j/activewindow`), and a wl-copy that fails where <copies> is false.
    fn new(window: &'static str, copies: bool) -> Paste {
        let dir = nova_sd::testing::scratch("paste");
        std::fs::create_dir_all(dir.join("bin")).unwrap();
        // Keeps its arguments and what it is given, the clipboard only once
        // it all is, as wl-copy returns once the clipboard is the words.
        let copy = if copies {
            "#!/bin/sh\nprintf '%s\\n' \"$*\" >\"$HOME/copied-with\"\n\
             /usr/bin/cat >\"$HOME/clipboard.part\" && /usr/bin/mv \"$HOME/clipboard.part\" \"$HOME/clipboard\"\n"
        } else {
            "#!/bin/sh\nprintf '%s\\n' \"$*\" >\"$HOME/copied-with\"\n/usr/bin/cat >/dev/null\nexit 1\n"
        };
        nova_sd::testing::runnable(&dir.join("bin/wl-copy"), copy);
        let socket = dir.join("hypr/test/.socket.sock");
        std::fs::create_dir_all(socket.parent().unwrap()).unwrap();
        let listener = UnixListener::bind(&socket).unwrap();
        let asked = Arc::new(Mutex::new(Vec::new()));
        let (kept, clipboard) = (asked.clone(), dir.join("clipboard"));
        let hyprland = thread::spawn(move || {
            for stream in listener.incoming() {
                let mut stream = stream.unwrap();
                let mut request = [0u8; 4096];
                // One request a connection, written at once, as hyprctl does.
                let n = stream.read(&mut request).unwrap();
                let request = String::from_utf8_lossy(&request[..n]).into_owned();
                if request == "stop" {
                    return;
                }
                kept.lock().unwrap().push(Asked {
                    request: request.clone(),
                    at: Instant::now(),
                    copied: clipboard.exists(),
                });
                let answer = if request == "j/activewindow" {
                    window
                } else {
                    "ok"
                };
                let _ = stream.write_all(answer.as_bytes());
            }
        });
        Paste {
            dir,
            asked,
            hyprland: Some(hyprland),
        }
    }

    /// Runs `nova-dictationd --paste <words>` as the shell would, in a
    /// Hyprland session (<in_hyprland>) or not; whether it succeeded.
    fn paste(&self, words: &str, in_hyprland: bool) -> bool {
        let mut command = Command::new(env!("CARGO_BIN_EXE_nova-dictationd"));
        command
            .args(["--paste", words])
            .env_clear()
            .env("PATH", self.dir.join("bin"))
            .env("HOME", self.dir.path())
            .env("XDG_RUNTIME_DIR", self.dir.path());
        if in_hyprland {
            command.env("HYPRLAND_INSTANCE_SIGNATURE", "test");
        }
        command.status().unwrap().success()
    }

    fn read(&self, name: &str) -> Option<String> {
        std::fs::read_to_string(self.dir.join(name)).ok()
    }

    fn asked(&self) -> Vec<String> {
        let asked = self.asked.lock().unwrap();
        asked.iter().map(|a| a.request.clone()).collect()
    }

    fn socket(&self) -> PathBuf {
        self.dir.join("hypr/test/.socket.sock")
    }
}

impl Drop for Paste {
    fn drop(&mut self) {
        if let Ok(mut stop) = UnixStream::connect(self.socket()) {
            let _ = stop.write_all(b"stop");
        }
        if let Some(hyprland) = self.hyprland.take() {
            let _ = hyprland.join();
        }
    }
}

fn key(mods: &str, key: &str, state: &str) -> String {
    format!(
        "/dispatch hl.dsp.send_key_state({{ mods = \"{mods}\", key = \"{key}\", state = \"{state}\" }})"
    )
}

#[test]
fn the_words_go_on_the_clipboard_as_sensitive_text_and_then_ctrl_v_is_pressed_and_released() {
    let paste = Paste::new(CHROME, true);
    assert!(paste.paste("Hola, ¿qué tal? ", true));
    assert_eq!(paste.read("clipboard").as_deref(), Some("Hola, ¿qué tal? "));
    assert_eq!(
        paste.read("copied-with").as_deref(),
        Some("--sensitive --type text/plain\n")
    );
    assert_eq!(
        paste.asked(),
        vec![
            "j/activewindow".to_owned(),
            key("CTRL", "V", "down"),
            key("CTRL", "V", "up")
        ]
    );
    let asked = paste.asked.lock().unwrap();
    // The keys only once the clipboard is the words: before, they would
    // paste what was there, maybe a password.
    assert!(
        asked.iter().all(|a| a.copied),
        "the clipboard was set first"
    );
    // Released apart from the press, as SUPER + V does.
    let held = asked[2].at - asked[1].at;
    assert!(held >= PRESS_FOR, "held for {held:?}");
    assert!(
        held < PRESS_FOR + Duration::from_secs(1),
        "held for {held:?}"
    );
}

#[test]
fn a_terminal_gets_shift_insert_as_super_v_gives_it() {
    let paste = Paste::new(FOOT, true);
    assert!(paste.paste("ls -la", true));
    assert_eq!(
        paste.asked(),
        vec![
            "j/activewindow".to_owned(),
            key("SHIFT", "Insert", "down"),
            key("SHIFT", "Insert", "up")
        ]
    );
}

#[test]
fn with_nothing_to_say_nothing_is_pasted() {
    let paste = Paste::new(CHROME, true);
    assert!(paste.paste("", true));
    assert_eq!(paste.read("copied-with"), None);
    assert!(paste.asked().is_empty());
}

#[test]
fn a_clipboard_that_could_not_be_set_presses_no_key() {
    let paste = Paste::new(CHROME, false);
    assert!(!paste.paste("Hello world.", true));
    assert_eq!(
        paste.read("copied-with").as_deref(),
        Some("--sensitive --type text/plain\n")
    );
    assert!(paste.asked().is_empty(), "{:?}", paste.asked());
}

#[test]
fn outside_hyprland_the_words_are_still_on_the_clipboard() {
    let paste = Paste::new(CHROME, true);
    assert!(!paste.paste("Hello world.", false));
    assert_eq!(paste.read("clipboard").as_deref(), Some("Hello world."));
    assert!(paste.asked().is_empty());
}

#[test]
fn a_window_hyprland_cannot_say_gets_ctrl_v() {
    let paste = Paste::new("Invalid", true);
    assert!(paste.paste("Hello world.", true));
    assert_eq!(paste.asked()[1], key("CTRL", "V", "down"));
}
