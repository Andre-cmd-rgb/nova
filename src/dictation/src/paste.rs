//! The paste: a dictation's words pasted where the cursor is, as SUPER + V
//! does (data/hypr/keys/clipboard.lua), for the shell's pill
//! (`nova-dictationd --paste <words>`, which `nova dictation insert` runs
//! too).
//!
//! The words go on the clipboard through wl-copy, marked sensitive, as a
//! password manager marks a password: the clipboard's history passes them
//! over, so that dictations do not fill it. They are said to be text
//! (text/plain, which wl-copy offers as each kind of text an app may ask
//! for): left to guess, wl-copy ran xdg-mime, a dozen programs and about
//! 15 ms, and words that begin as a file of another kind would ("GIF89a",
//! "%PDF-") were offered as that kind alone, which no text field pastes.
//! They stay there, so that a paste that went to the wrong window can be
//! made again (and `nova dictation last` has them). What was on the
//! clipboard before is not put back: the paste is the app's to ask for,
//! whenever it gets to the keys, and nothing says when it has; put back
//! after a guess, a slow app would paste the old clipboard, maybe a
//! password, into the text, and wl-copy can put back only one of the kinds
//! an image or a document offers.
//!
//! wl-copy returns once the clipboard is the words (its copy that serves
//! them stays behind), and only then does Hyprland press the paste keys in
//! the window that has the focus, with modifiers of their own: Shift+Insert
//! in a terminal (a window with the terminal tag, data/hypr/rules.lua), which
//! takes Ctrl+V as a key of its own, and Ctrl+V in the rest. Typed by wtype
//! instead, the words would merge with the SUPER still held from the
//! shortcut into shortcuts. The press and the release go apart, the release
//! PRESS_FOR later, as SUPER + V's do: Hyprland's send_shortcut can leave
//! the key it sends held and repeating
//! (https://github.com/hyprwm/Hyprland/discussions/14099). Every press that
//! reached Hyprland is released.
//!
//! Hyprland is asked on its request socket, as hyprctl asks it, and wl-copy
//! is the one program started. The paste was a Bash script that started
//! seven (itself, wl-copy, hyprctl and jq for the window's tags, hyprctl for
//! each key and a sleep between them), and wl-copy a dozen more to guess the
//! type: on the P1, against a stand-in Hyprland, the paste key went down 21
//! to 27 ms after the start, and now 2.6 ms (docs/performance.md).

use std::io::{self, Read, Write};
use std::os::unix::net::UnixStream;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::time::Duration;

use nova_sd::json;

/// How long the paste keys are held, as SUPER + V holds them (clipboard.lua's
/// tap). The words are pasted as the keys go down; this only keeps the
/// release from coming with the press.
pub const PRESS_FOR: Duration = Duration::from_millis(50);

/// Hyprland's request socket for this session:
/// $XDG_RUNTIME_DIR/hypr/$HYPRLAND_INSTANCE_SIGNATURE/.socket.sock, none
/// outside a Hyprland session.
pub fn hyprland_socket() -> Option<PathBuf> {
    let runtime = std::env::var_os("XDG_RUNTIME_DIR").filter(|v| !v.is_empty())?;
    let session = std::env::var("HYPRLAND_INSTANCE_SIGNATURE").ok()?;
    (!session.is_empty() && !session.contains('/')).then(|| {
        PathBuf::from(runtime)
            .join("hypr")
            .join(session)
            .join(".socket.sock")
    })
}

/// Asks Hyprland, as `hyprctl` would ("j/activewindow" for `hyprctl -j
/// activewindow`, "/dispatch <what>" for `hyprctl dispatch <what>`), and
/// gives its answer; two seconds at most.
fn ask(socket: &Path, request: &str) -> io::Result<String> {
    exchange(UnixStream::connect(socket)?, request)
}

fn exchange(mut stream: UnixStream, request: &str) -> io::Result<String> {
    stream.set_read_timeout(Some(Duration::from_secs(2)))?;
    stream.set_write_timeout(Some(Duration::from_secs(2)))?;
    stream.write_all(request.as_bytes())?;
    let mut answer = String::new();
    stream.read_to_string(&mut answer)?;
    Ok(answer)
}

/// Whether Hyprland's answer about a window (`j/activewindow`) has the
/// terminal tag: a tag a rule set dynamically carries a trailing "*".
pub fn is_terminal(window: &str) -> bool {
    json::parse(window)
        .as_ref()
        .and_then(|w| w.get("tags"))
        .and_then(|tags| tags.as_array())
        .is_some_and(|tags| {
            tags.iter()
                .filter_map(|t| t.as_str())
                .any(|t| t.strip_suffix('*').unwrap_or(t) == "terminal")
        })
}

/// The paste keys for a window: (modifiers, key).
pub fn keys_for(terminal: bool) -> (&'static str, &'static str) {
    if terminal {
        ("SHIFT", "Insert")
    } else {
        ("CTRL", "V")
    }
}

/// Hyprland's dispatch that moves the paste key <state> ("down", "up").
pub fn key_request(mods: &str, key: &str, state: &str) -> String {
    format!(
        "/dispatch hl.dsp.send_key_state({{ mods = \"{mods}\", key = \"{key}\", state = \"{state}\" }})"
    )
}

/// Pastes <text> where the cursor is: on the clipboard through <copy> (the
/// program and its arguments, wl-copy's in use), then the paste keys
/// through Hyprland's request <socket> (none outside Hyprland). Nothing for
/// no text. Fails, with no key pressed, where the clipboard could not be
/// set: the keys would paste whatever was there before.
pub fn paste(text: &str, copy: &[String], socket: Option<&Path>) -> Result<(), String> {
    if text.is_empty() {
        return Ok(());
    }
    let (program, args) = copy
        .split_first()
        .ok_or_else(|| "nothing to copy with".to_owned())?;
    let mut copier = Command::new(program)
        .args(args)
        .stdin(Stdio::piped())
        .stdout(Stdio::null())
        .spawn()
        .map_err(|e| format!("{program}: {e}"))?;
    let written = copier
        .stdin
        .take()
        .map(|mut input| input.write_all(text.as_bytes()));
    let status = copier.wait().map_err(|e| format!("{program}: {e}"))?;
    if !status.success() || !matches!(written, Some(Ok(()))) {
        return Err(format!("{program} could not set the clipboard"));
    }
    let socket = socket.ok_or_else(|| "this is not a Hyprland session".to_owned())?;
    // A window that cannot be asked about pastes with Ctrl+V.
    let terminal = ask(socket, "j/activewindow").is_ok_and(|w| is_terminal(&w));
    let (mods, key) = keys_for(terminal);
    let hyprland = |e: io::Error| format!("Hyprland: {e}");
    let down = UnixStream::connect(socket).map_err(hyprland)?;
    // Sent, the press is released whatever Hyprland answers, or when.
    let pressed = exchange(down, &key_request(mods, key, "down"));
    std::thread::sleep(PRESS_FOR);
    let released = ask(socket, &key_request(mods, key, "up"));
    pressed.and(released).map(drop).map_err(hyprland)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_terminal_tag_is_read_with_or_without_its_star() {
        assert!(is_terminal(r#"{"class":"foot","tags":["terminal*"]}"#));
        assert!(is_terminal(
            r#"{"class":"kitty","tags":["default-opacity*","terminal"]}"#
        ));
        assert!(!is_terminal(
            r#"{"class":"google-chrome","tags":["default-opacity*"]}"#
        ));
        assert!(!is_terminal(r#"{"class":"x","tags":["terminals*"]}"#));
        assert!(!is_terminal(r#"{"class":"x"}"#));
        // No window has the focus: Hyprland answers "{}" or words.
        assert!(!is_terminal("{}"));
        assert!(!is_terminal("Invalid"));
    }

    #[test]
    fn the_keys_are_supers_paste() {
        assert_eq!(keys_for(true), ("SHIFT", "Insert"));
        assert_eq!(keys_for(false), ("CTRL", "V"));
        assert_eq!(
            key_request("CTRL", "V", "down"),
            r#"/dispatch hl.dsp.send_key_state({ mods = "CTRL", key = "V", state = "down" })"#
        );
    }
}
