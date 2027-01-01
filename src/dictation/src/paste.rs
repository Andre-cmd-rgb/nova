//! Pastes a dictation's words where the cursor is.
//!
//! The words go on the clipboard marked sensitive, so that its history
//! passes them over, and stay there: nothing says when an app has taken a
//! paste, and putting back what was there too soon would paste that instead,
//! maybe a password.
//!
//! The keys are pressed only in the window that was active as the recording
//! ended, and never on a locked screen: hearing the end takes a moment, in
//! which another window can come up.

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

/// What Hyprland says <of> itself: "activewindow", "locked".
fn state(socket: &Path, of: &str) -> Option<Json> {
    json::parse(&ask(socket, &format!("j/{of}")).ok()?)
}

/// The active window, by its address.
pub fn window(socket: &Path) -> Option<String> {
    address(state(socket, "activewindow").as_ref())
}

fn address(window: Option<&Json>) -> Option<String> {
    Some(window?.get("address")?.as_str()?.to_owned())
}

/// Whether a <window> has the terminal tag, which a rule sets with a "*"
/// after it.
fn is_terminal(window: Option<&Json>) -> bool {
    let tags = window.and_then(|w| w.get("tags")?.as_array());
    tags.unwrap_or(&[])
        .iter()
        .filter_map(Json::as_str)
        .any(|tag| tag.trim_end_matches('*') == "terminal")
}

/// Pastes <text>, put on the clipboard by <copy> (wl-copy, but for tests),
/// with the keys Hyprland presses on its <socket>. False, with the words on
/// the clipboard, where <window> is no longer the one they would go to.
pub fn paste(
    text: &str,
    window: Option<&str>,
    mut copy: Command,
    socket: &Path,
) -> Result<bool, String> {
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
    let now = state(socket, "activewindow");
    let locked = state(socket, "locked").and_then(|s| s.get("locked").cloned());
    if address(now.as_ref()).as_deref() != window || locked == Some(Json::Bool(true)) {
        return Ok(false);
    }
    // A terminal takes Ctrl+V as a key of its own, and most paste what is
    // selected with Shift+Insert.
    let keys = if is_terminal(now.as_ref()) {
        r#"mods = "CTRL SHIFT", key = "V""#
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
        .map(|_| true)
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

    /// Pastes "Hello", meant for window 0x1, where Hyprland says that
    /// <window> is active and <locked>, copying with the shell command
    /// <copy>: the keys it was asked for, and what came of it.
    fn pasted(
        window: &'static str,
        locked: &'static str,
        copy: &str,
    ) -> (Vec<String>, Result<bool, String>) {
        let dir = nova_sd::testing::scratch("dictation-paste");
        let socket = dir.join("hyprland.sock");
        let listener = UnixListener::bind(&socket).unwrap();
        let hyprland = std::thread::spawn(move || {
            let mut keys = Vec::new();
            loop {
                let (mut stream, _) = listener.accept().unwrap();
                let mut request = [0; 512];
                let n = stream.read(&mut request).unwrap();
                let request = String::from_utf8_lossy(&request[..n]).into_owned();
                let answer = match request.as_str() {
                    "done" => return keys,
                    "j/activewindow" => window,
                    "j/locked" => locked,
                    _ => {
                        keys.push(request);
                        "ok"
                    }
                };
                stream.write_all(answer.as_bytes()).unwrap();
            }
        });
        let mut command = Command::new("sh");
        command.args(["-c", copy]).current_dir(dir.path());
        let result = paste("Hello", Some("0x1"), command, &socket);
        if let Ok(copied) = std::fs::read_to_string(dir.join("copied")) {
            assert_eq!(copied, "Hello");
        }
        ask(&socket, "done").unwrap();
        (hyprland.join().unwrap(), result)
    }

    const OPEN: &str = r#"{"locked": false}"#;

    #[test]
    fn the_keys_go_down_and_up_once_the_words_are_on_the_clipboard() {
        for (window, keys) in [
            (
                r#"{"address": "0x1", "tags": ["terminal*"]}"#,
                r#"mods = "CTRL SHIFT", key = "V""#,
            ),
            (
                r#"{"address": "0x1", "tags": ["terminals"]}"#,
                r#"mods = "CTRL", key = "V""#,
            ),
        ] {
            let (asked, result) = pasted(window, OPEN, "cat >copied");
            assert_eq!(result, Ok(true));
            let key = |state| {
                format!("/dispatch hl.dsp.send_key_state({{ {keys}, state = \"{state}\" }})")
            };
            assert_eq!(asked, [key("down"), key("up")]);
        }
    }

    #[test]
    fn no_key_is_pressed_in_another_window_nor_on_a_locked_screen() {
        let here = r#"{"address": "0x1", "tags": []}"#;
        for (window, locked) in [
            (r#"{"address": "0x2", "tags": []}"#, OPEN),
            ("{}", OPEN),
            (here, r#"{"locked": true}"#),
        ] {
            let (asked, result) = pasted(window, locked, "cat >copied");
            assert_eq!(result, Ok(false), "{window} {locked}");
            assert!(asked.is_empty(), "{asked:?}");
        }
    }

    #[test]
    fn no_key_is_pressed_where_the_clipboard_could_not_be_set() {
        let here = r#"{"address": "0x1"}"#;
        let (asked, result) = pasted(here, OPEN, "cat >/dev/null; exit 1");
        assert!(result.is_err());
        assert!(asked.is_empty(), "{asked:?}");
    }
}
