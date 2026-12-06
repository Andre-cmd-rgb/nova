//! nova-clipboard-capture text: a text copied, on standard input, as the
//! line of JSON the shell's clipboard history adds (plugins/clipboard).
//! wl-paste's watch runs it at every copy of text (History.qml), and
//! capture.sh for what is on the clipboard as the shell starts.
//!
//! It prints nothing for a copy an app marks as a password, nor for one
//! over 1 MiB, which stays on the clipboard but would be held in the
//! shell's memory and written out whole at every copy (text.rs). An app
//! marks a password by offering the type x-kde-passwordManagerHint beside
//! the text. wl-paste's watch says so itself: it sets CLIPBOARD_STATE to
//! "sensitive" for that offer, and to "data", "nil" or "clear" for any
//! other (wl-clipboard 2.2 and later, wl-clipboard(1)). Without that word
//! (run by capture.sh, or by an older wl-paste) it asks wl-paste for the
//! types on the clipboard, as capture.sh did at every copy.
//!
//! What a password manager marks is never read: the program ends with the
//! copy unread, as capture.sh did. Any other copy is read to its end, one
//! over 1 MiB too, so that the app copying from is never cut off mid-write.
//!
//! It takes the place of capture.sh and the Perl (Encode and JSON::PP) it
//! ran at every copy: six programs started for each (bash, mkdir, dirname,
//! wl-paste, grep, perl) and 18 ms on the P1, where this is the one program
//! and half a millisecond, its start included (docs/performance.md).

use std::env;
use std::io::{self, Read, Write};
use std::process::{self, Command, Stdio};

mod text;

/// The type a password manager offers beside a password it copies.
const PASSWORD_HINT: &[u8] = b"x-kde-passwordManagerHint";

fn main() {
    let mut args = env::args_os().skip(1);
    if args.next().as_deref() != Some("text".as_ref()) || args.next().is_some() {
        eprintln!("Usage: nova-clipboard-capture text <the copy");
        process::exit(2);
    }
    if password() {
        return;
    }
    let mut copied = Vec::new();
    let mut input = io::stdin().lock();
    // One byte past the limit says the copy is over it.
    if input
        .by_ref()
        .take(text::LIMIT as u64 + 1)
        .read_to_end(&mut copied)
        .is_err()
    {
        return;
    }
    if copied.len() > text::LIMIT {
        let _ = io::copy(&mut input, &mut io::sink());
        return;
    }
    if let Some(line) = text::entry(&copied) {
        // A shell gone is no one to tell.
        let _ = io::stdout().lock().write_all(&line);
    }
}

/// Whether the copy is one an app marks as a password: by wl-paste's word
/// for it, or, without one, by the types on the clipboard.
fn password() -> bool {
    match env::var_os("CLIPBOARD_STATE") {
        Some(state) if state == "sensitive" => true,
        Some(state) if state == "data" || state == "nil" || state == "clear" => false,
        _ => offered()
            .split(|&byte| byte == b'\n')
            .any(|kind| kind == PASSWORD_HINT),
    }
}

/// `wl-paste --list-types`: a type a line; nothing when it fails.
fn offered() -> Vec<u8> {
    Command::new("wl-paste")
        .arg("--list-types")
        .stdin(Stdio::null())
        .stderr(Stdio::null())
        .output()
        .map(|done| done.stdout)
        .unwrap_or_default()
}
