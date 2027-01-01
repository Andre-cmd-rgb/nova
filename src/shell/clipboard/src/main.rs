//! What was copied, as the line of JSON the shell's clipboard history adds
//! (plugins/clipboard/History.qml), or nothing for a copy it does not keep:
//!
//!     nova-clipboard-capture text  <the copy
//!     nova-clipboard-capture image <the copy    a PNG, kept as a file
//!     nova-clipboard-capture tidy               deletes pictures of no entry
//!
//! wl-paste runs the first two at every copy, so this is a program and not a
//! script. A copy an app marks as a password is never read, let alone kept;
//! nor is anything kept where another account could read it.

mod text;

use std::collections::hash_map::DefaultHasher;
use std::env;
use std::fs;
use std::hash::Hasher;
use std::io::{self, Read, Write};
use std::os::unix::fs::{DirBuilderExt, OpenOptionsExt, PermissionsExt};
use std::path::{Path, PathBuf};
use std::process::{self, Command, Stdio};

/// The most a copy may be to be kept, in bytes: the history holds every text
/// in the shell's memory.
const TEXT_MOST: usize = 1 << 20;
const IMAGE_MOST: usize = 64 << 20;

/// The type a password manager offers beside a password it copies.
const PASSWORD: &str = "x-kde-passwordManagerHint";
/// The type of files copied in a file manager.
const FILES: &str = "text/uri-list";
const PNG: &[u8] = b"\x89PNG\r\n\x1a\n";

fn main() {
    let args: Vec<String> = env::args().skip(1).collect();
    let args: Vec<&str> = args.iter().map(String::as_str).collect();
    let entry = match args[..] {
        ["text"] => text_copied(),
        ["image"] => image_copied(),
        ["tidy"] => {
            let store = state().join("clipboard-images");
            let history = state().join("clipboard-history.json");
            secluded(&store, &history);
            tidy(&store, &history);
            None
        }
        _ => {
            eprintln!("Usage: nova-clipboard-capture text|image <the copy, or tidy");
            process::exit(2);
        }
    };
    if let Some(entry) = entry {
        // A shell gone is no one to tell.
        let _ = writeln!(io::stdout(), "{entry}");
    }
}

fn text_copied() -> Option<String> {
    if password() {
        return None;
    }
    let text = text::decoded(&whole(io::stdin().lock(), TEXT_MOST)?);
    // A picture copied in a browser comes with the HTML that shows it, which
    // is no text anyone copied.
    if text.trim_start().starts_with('<') && !plain(&offered()) {
        return None;
    }
    // Files copied come as text too, as their paths or however their app
    // writes them: kept as what they are, they can be pasted as files again.
    let paths = text.starts_with('/') || text.starts_with("file://");
    let list = (paths && offered().iter().any(|kind| kind == FILES))
        .then(|| files(&pasted(&["--no-newline", "--type", FILES])))
        .flatten();
    text_entry(&list.unwrap_or(text))
}

/// The file:// URIs of a <list>, a line each, or None where it has others.
fn files(list: &[u8]) -> Option<String> {
    let list = text::decoded(list);
    let lines = list.lines().map(str::trim);
    let uris: Vec<&str> = lines
        .filter(|line| !line.is_empty() && !line.starts_with('#'))
        .collect();
    let all = !uris.is_empty() && uris.iter().all(|uri| uri.starts_with("file://"));
    all.then(|| uris.join("\n"))
}

fn image_copied() -> Option<String> {
    // A spreadsheet's cells come as a picture too; the text is what was meant.
    if password() || plain(&offered()) {
        return None;
    }
    image_entry(&whole(io::stdin().lock(), IMAGE_MOST)?)
}

/// Whether the copy is a password: by wl-paste's word for it or, where it
/// says none, by the types on the clipboard.
fn password() -> bool {
    match env::var("CLIPBOARD_STATE") {
        Ok(state) if !state.is_empty() => state == "sensitive",
        _ => offered().iter().any(|kind| kind == PASSWORD),
    }
}

/// Whether plain text is among the <types>.
fn plain(types: &[String]) -> bool {
    types.iter().any(|kind| {
        kind.starts_with("text/plain") || ["UTF8_STRING", "STRING", "TEXT"].contains(&&kind[..])
    })
}

/// The types on the clipboard; none when there is nothing on it.
fn offered() -> Vec<String> {
    String::from_utf8_lossy(&pasted(&["--list-types"]))
        .lines()
        .map(String::from)
        .collect()
}

/// What wl-paste prints, run with <args>.
fn pasted(args: &[&str]) -> Vec<u8> {
    let done = Command::new("wl-paste")
        .args(args)
        .stdin(Stdio::null())
        .stderr(Stdio::null())
        .output();
    done.map(|done| done.stdout).unwrap_or_default()
}

/// All of <input>, or None for more than <most> bytes: read to its end either
/// way, so that the app copied from is not cut off.
fn whole(mut input: impl Read, most: usize) -> Option<Vec<u8>> {
    let mut copy = Vec::new();
    input
        .by_ref()
        .take(most as u64 + 1)
        .read_to_end(&mut copy)
        .ok()?;
    if copy.len() > most {
        let _ = io::copy(&mut input, &mut io::sink());
        return None;
    }
    Some(copy)
}

fn text_entry(text: &str) -> Option<String> {
    (!text.trim().is_empty())
        .then(|| format!("{{\"type\":\"text\",\"text\":{}}}", text::quoted(text)))
}

fn image_entry(bytes: &[u8]) -> Option<String> {
    kept(bytes, &state().join("clipboard-images"))
        .map(|file| format!("{{\"type\":\"image\",\"path\":{}}}", text::quoted(&file)))
}

/// The PNG <bytes> as a file of <store>, named for what it holds, so that the
/// same picture copied again is the same entry; None for anything else, which
/// the shell would show as what its bytes say it is.
fn kept(bytes: &[u8], store: &Path) -> Option<String> {
    if !bytes.starts_with(PNG) {
        return None;
    }
    let half = |salt: u8| {
        let mut hasher = DefaultHasher::new();
        hasher.write_u8(salt);
        hasher.write(bytes);
        hasher.finish()
    };
    let file = store.join(format!("{:016x}{:016x}.png", half(0), half(1)));
    if !file.exists() {
        private(store).ok()?;
        let part = store.join(format!("{}.part", process::id()));
        fs::write(&part, bytes)
            .and_then(|()| fs::rename(&part, &file))
            .ok()?;
    }
    file.to_str().map(String::from)
}

/// The folder <store>, made for its owner alone.
fn private(store: &Path) -> io::Result<()> {
    fs::DirBuilder::new()
        .recursive(true)
        .mode(0o700)
        .create(store)
}

/// Keeps <store> and the <history> from every other account. The shell writes
/// the history's file again at each copy, with the rights it has.
fn secluded(store: &Path, history: &Path) {
    let _ = private(store);
    let _ = fs::set_permissions(store, fs::Permissions::from_mode(0o700));
    let _ = fs::OpenOptions::new()
        .append(true)
        .create(true)
        .mode(0o600)
        .open(history);
    let _ = fs::set_permissions(history, fs::Permissions::from_mode(0o600));
}

/// Deletes the pictures of <store> the <history> does not name: those of a
/// shell that ended before it had written its history.
fn tidy(store: &Path, history: &Path) {
    let history = match fs::read_to_string(history) {
        Ok(history) => history,
        Err(error) if error.kind() == io::ErrorKind::NotFound => String::new(),
        Err(_) => return,
    };
    for file in fs::read_dir(store).into_iter().flatten().flatten() {
        if !history.contains(&*file.file_name().to_string_lossy()) {
            let _ = fs::remove_file(file.path());
        }
    }
}

/// Nova's state folder.
fn state() -> PathBuf {
    let set = env::var_os("XDG_STATE_HOME").filter(|folder| !folder.is_empty());
    let home = env::var_os("HOME").unwrap_or_default();
    set.map_or_else(|| Path::new(&home).join(".local/state"), PathBuf::from)
        .join("nova")
}

#[cfg(test)]
mod tests {
    use super::*;

    fn scratch(name: &str) -> PathBuf {
        let folder = env::temp_dir().join(format!("nova-clipboard-{}-{name}", process::id()));
        let _ = fs::remove_dir_all(&folder);
        fs::create_dir_all(&folder).expect("a scratch folder");
        folder
    }

    #[test]
    fn a_picture_is_one_file_however_often_it_is_copied() {
        let store = scratch("kept").join("images");
        let one = [PNG, b"one"].concat();
        let file = kept(&one, &store).expect("kept");
        assert_eq!(fs::read(&file).expect("its file"), one);
        assert_eq!(kept(&one, &store), Some(file.clone()));
        assert_ne!(kept(&[PNG, b"two"].concat(), &store), Some(file));
        assert_eq!(kept(b"<svg/>", &store), None);
        assert_eq!(fs::read_dir(&store).expect("the store").count(), 2);
    }

    #[test]
    fn the_pictures_no_entry_names_go() {
        let folder = scratch("tidy");
        let store = folder.join("images");
        let history = folder.join("history.json");
        let named = kept(&[PNG, b"named"].concat(), &store).expect("kept");
        kept(&[PNG, b"left"].concat(), &store).expect("kept");
        fs::write(store.join("123.part"), "cut short").expect("a part");
        fs::write(
            &history,
            format!("[{{\"type\":\"image\",\"path\":\"{named}\"}}]"),
        )
        .expect("a history");
        tidy(&store, &history);
        assert_eq!(fs::read_dir(&store).expect("the store").count(), 1);
        assert!(Path::new(&named).exists());
        // No history at all, and one that cannot be read.
        tidy(&store, &folder);
        assert!(Path::new(&named).exists());
        tidy(&store, &folder.join("none"));
        assert!(!Path::new(&named).exists());
    }

    #[test]
    fn a_copy_over_the_most_is_none_and_read_to_its_end() {
        assert_eq!(whole(&b"1234"[..], 4), Some(b"1234".to_vec()));
        let mut long = &b"12345678"[..];
        assert_eq!(whole(&mut long, 4), None);
        assert!(long.is_empty());
    }

    #[test]
    fn files_are_their_uris_and_nothing_else_is_files() {
        assert_eq!(
            files(b"# a comment\r\nfile:///a%20b\r\nfile:///c\r\n").as_deref(),
            Some("file:///a%20b\nfile:///c")
        );
        assert_eq!(files(b"file:///a\nhttps://example.org\n"), None);
        assert_eq!(files(b""), None);
    }

    #[test]
    fn blank_text_is_no_entry() {
        assert_eq!(text_entry(" \n\t"), None);
        assert_eq!(
            text_entry("a \"b\"\n").as_deref(),
            Some("{\"type\":\"text\",\"text\":\"a \\\"b\\\"\\u000a\"}")
        );
    }
}
