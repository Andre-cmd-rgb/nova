//! Pastes a dictation's words where the cursor is, as SUPER + V does
//! (data/hypr/keys/clipboard.lua).
//!
//! The words go on the clipboard marked sensitive, so that its history
//! passes them over, and stay there: nothing says when an app has taken a
//! paste, and putting back what was there too soon would paste that instead,
//! maybe a password.

use std::io::{self, Read, Write};
use std::os::unix::net::UnixStream;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::time::Duration;

use nova_sd::json::{self, Json};

/// How long the keys are held.
const PRESS: Duration = Duration::from_millis(50);

/// This session's Hyprland: its request socket.
pub fn hyprland() -> Option<PathBuf> {
    let runtime = std::env::var_os("XDG_RUNTIME_DIR")?;
    let session = std::env::var_os("HYPRLAND_INSTANCE_SIGNATURE")?;
    Some(
        Path::new(&runtime)
            .join("hypr")
            .join(session)
            .join(".socket.sock"),
    )
}

/// Asks Hyprland, as hyprctl does.
fn ask(socket: &Path, request: &str) -> io::Result<String> {
    let mut stream = UnixStream::connect(socket)?;
    stream.set_read_timeout(Some(Duration::from_secs(2)))?;
    stream.write_all(request.as_bytes())?;
    let mut answer = String::new();
    stream.read_to_string(&mut answer)?;
    Ok(answer)
}

/// Whether the <window> Hyprland describes has the terminal tag, which a
/// rule sets with a "*" after it.
fn is_terminal(window: &str) -> bool {
    let window = json::parse(window);
    let tags = window.as_ref().and_then(|w| w.get("tags")?.as_array());
    tags.unwrap_or(&[])
        .iter()
        .filter_map(Json::as_str)
        .any(|tag| tag.trim_end_matches('*') == "terminal")
}

/// Pastes <text>, put on the clipboard by <copy> (wl-copy, but for tests),
/// with the keys Hyprland presses on its <socket>.
pub fn paste(text: &str, mut copy: Command, socket: &Path) -> Result<(), String> {
    let mut copier = copy
        .stdin(Stdio::piped())
        .stdout(Stdio::null())
        .spawn()
        .map_err(|e| format!("wl-copy: {e}"))?;
    let written = copier
        .stdin
        .take()
        .is_some_and(|mut input| input.write_all(text.as_bytes()).is_ok());
    let copied = copier.wait().is_ok_and(|status| status.success());
    if !written || !copied {
        // The keys would paste what was there before.
        return Err("the clipboard could not be set".into());
    }
    // A terminal takes Ctrl+V as a key of its own.
    let terminal = ask(socket, "j/activewindow").is_ok_and(|w| is_terminal(&w));
    let keys = if terminal {
        r#"mods = "SHIFT", key = "Insert""#
    } else {
        r#"mods = "CTRL", key = "V""#
    };
    let goes = |state: &str| {
        let key = format!("/dispatch hl.dsp.send_key_state({{ {keys}, state = \"{state}\" }})");
        ask(socket, &key)
    };
    let pressed = goes("down");
    std::thread::sleep(PRESS);
    // Let go whatever became of the press: a key must never stay down.
    let released = goes("up");
    pressed
        .and(released)
        .map(drop)
        .map_err(|e| format!("Hyprland: {e}"))
}

/// wl-copy, told that it is text, as it would otherwise guess.
pub fn clipboard() -> Command {
    let mut copy = Command::new("wl-copy");
    copy.args(["--sensitive", "--type", "text/plain"]);
    copy
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::os::unix::net::UnixListener;

    /// Pastes "Hello" in a <window>, copying with the shell command <copy>:
    /// what Hyprland was asked, and what came of it.
    fn pasted(window: &'static str, copy: &str) -> (Vec<String>, Result<(), String>) {
        let dir = nova_sd::testing::scratch("dictation-paste");
        let socket = dir.join("hyprland.sock");
        let listener = UnixListener::bind(&socket).unwrap();
        let hyprland = std::thread::spawn(move || {
            let mut asked = Vec::new();
            loop {
                let (mut stream, _) = listener.accept().unwrap();
                let mut request = [0; 512];
                let n = stream.read(&mut request).unwrap();
                let request = String::from_utf8_lossy(&request[..n]).into_owned();
                if request == "done" {
                    return asked;
                }
                let answer = if request == "j/activewindow" {
                    window
                } else {
                    "ok"
                };
                stream.write_all(answer.as_bytes()).unwrap();
                asked.push(request);
            }
        });
        let mut command = Command::new("sh");
        command.args(["-c", copy]).current_dir(dir.path());
        let result = paste("Hello", command, &socket);
        if let Ok(copied) = std::fs::read_to_string(dir.join("copied")) {
            assert_eq!(copied, "Hello");
        }
        ask(&socket, "done").unwrap();
        (hyprland.join().unwrap(), result)
    }

    #[test]
    fn the_keys_go_down_and_up_once_the_words_are_on_the_clipboard() {
        for (window, keys) in [
            (
                r#"{"tags": ["terminal*"]}"#,
                r#"mods = "SHIFT", key = "Insert""#,
            ),
            (r#"{"tags": ["terminals"]}"#, r#"mods = "CTRL", key = "V""#),
            ("Invalid", r#"mods = "CTRL", key = "V""#),
        ] {
            let (asked, result) = pasted(window, "cat >copied");
            assert_eq!(result, Ok(()));
            let key = |state| {
                format!("/dispatch hl.dsp.send_key_state({{ {keys}, state = \"{state}\" }})")
            };
            assert_eq!(asked, ["j/activewindow".into(), key("down"), key("up")]);
        }
    }

    #[test]
    fn no_key_is_pressed_where_the_clipboard_could_not_be_set() {
        let (asked, result) = pasted("{}", "cat >/dev/null; exit 1");
        assert!(result.is_err());
        assert!(asked.is_empty(), "{asked:?}");
    }
}
