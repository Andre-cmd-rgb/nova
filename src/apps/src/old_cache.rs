//! What an older Nova kept in the cache, ~/.cache/nova/apps, before the
//! catalog and the apps' pictures moved to the state: removed, as it is
//! never read again (47 MB on the ThinkPad P1: the catalog, the list, 4,000
//! pages, Arch's icons and the pictures).
//!
//! Another program of the account's can write to the cache (a Flatpak given
//! xdg-cache), so only Nova's own names go, and only where each is what Nova
//! made there: a file where Nova wrote a file, a folder where Nova made one,
//! removed once it is empty. A link is left where it is and never followed,
//! nor is any folder below the cache that is one (`nova_sd::Folder`); a name
//! Nova never wrote stays, and so does the folder it is in. ~/.cache/nova
//! itself stays: other parts of Nova keep their files there.

use std::path::Path;

use nova_sd::Folder;

/// Clears ~/.cache/nova/apps, where <cache> is the user's cache, followed
/// as it is: Nova's files, then its folders once they are empty, then
/// apps/ itself. <catalog> is where the catalog is kept now, never touched
/// should a user have made it the same folder.
pub fn clear(cache: &Path, catalog: &Folder) {
    let Ok(Some(nova)) = Folder::find(cache, Path::new("nova")) else {
        return;
    };
    let Ok(apps) = nova.child("apps") else {
        return;
    };
    if apps.same(catalog) {
        return;
    }
    for name in apps.names() {
        if is_file_of_the_folder(&name) {
            let _ = apps.remove_file(&name);
        }
        if is_folder_of_pages(&name) {
            clear_folder(&apps, &name, |page| page.ends_with(".json"));
        } else if name == "icons" {
            if let Ok(icons) = apps.child("icons") {
                for repo in icons.names().into_iter().filter(|r| is_repo(r)) {
                    clear_folder(&icons, &repo, |icon| {
                        icon.len() > 4 && icon.ends_with(".png")
                    });
                }
            }
            let _ = apps.remove_empty("icons");
        } else if name == "shots" {
            if let Ok(shots) = apps.child("shots") {
                for shot in shots.names() {
                    if is_shot_made(&shot) {
                        clear_folder(&shots, &shot, |made| made == "made.png");
                    } else if is_shot(&shot) {
                        let _ = shots.remove_file(&shot);
                    }
                }
            }
            let _ = apps.remove_empty("shots");
        }
    }
    let _ = nova.remove_empty("apps");
}

/// In <parent>, the files of its folder <name> that <ours> says are Nova's
/// removed, then the folder, if that left it empty.
fn clear_folder(parent: &Folder, name: &str, ours: impl Fn(&str) -> bool) {
    if let Ok(folder) = parent.child(name) {
        for file in folder.names().into_iter().filter(|f| ours(f)) {
            let _ = folder.remove_file(&file);
        }
    }
    let _ = parent.remove_empty(name);
}

fn digits(s: &str) -> bool {
    !s.is_empty() && s.bytes().all(|b| b.is_ascii_digit())
}

/// What a write of Nova's begins under, `.nova-<pid>-…` (nova_sd's Folder,
/// a file or a folder of pages), left by one that was killed.
fn is_begun(name: &str) -> bool {
    name.strip_prefix(".nova-")
        .and_then(|rest| rest.split_once('-'))
        .is_some_and(|(pid, rest)| digits(pid) && !rest.is_empty())
}

/// The catalog's files, and what the writes of older versions began under
/// (`catalog.part.<pid>`, `list.part.<pid>`).
fn is_file_of_the_folder(name: &str) -> bool {
    matches!(name, "catalog.json" | "catalog.stamp" | "list.json")
        || ["catalog.part.", "list.part."]
            .iter()
            .any(|p| name.strip_prefix(p).is_some_and(digits))
        || is_begun(name)
}

/// The folder of pages, and those an older version made in its place
/// (`pages.new.<pid>`, `pages.old.<pid>`).
fn is_folder_of_pages(name: &str) -> bool {
    name == "pages"
        || ["pages.new.", "pages.old."]
            .iter()
            .any(|p| name.strip_prefix(p).is_some_and(digits))
        || is_begun(name)
}

/// A repository's folder of Arch's icons: core, extra, multilib.
fn is_repo(name: &str) -> bool {
    !name.is_empty()
        && !name.starts_with('-')
        && name
            .bytes()
            .all(|b| b.is_ascii_lowercase() || b.is_ascii_digit() || b == b'-')
}

/// mktemp's six letters or digits.
fn is_temp(s: &str) -> bool {
    s.len() == 6 && s.bytes().all(|b| b.is_ascii_alphanumeric())
}

/// <hash>.<ext> as nova-apps-shots names a picture, the first 32 hex digits
/// of its address's sha256, and what it returns the extension after.
fn shot_name(name: &str) -> Option<&str> {
    let (hash, ext) = name.split_at_checked(32)?;
    if !hash.bytes().all(|b| matches!(b, b'0'..=b'9' | b'a'..=b'f')) {
        return None;
    }
    ["png", "jpg", "jpeg"]
        .iter()
        .find_map(|e| ext.strip_prefix('.')?.strip_prefix(e))
}

/// A picture, or what a download of one began under (`<picture>.XXXXXX`).
fn is_shot(name: &str) -> bool {
    shot_name(name)
        .is_some_and(|rest| rest.is_empty() || rest.strip_prefix('.').is_some_and(is_temp))
}

/// The folder a picture was made a PNG in (`<picture>.making.XXXXXX`).
fn is_shot_made(name: &str) -> bool {
    shot_name(name)
        .and_then(|rest| rest.strip_prefix(".making."))
        .is_some_and(is_temp)
}

#[cfg(test)]
mod tests {
    use super::*;

    const HASH: &str = "0123456789abcdef0123456789abcdef";

    #[test]
    fn novas_names_are_known_and_no_other() {
        for name in [
            "catalog.json",
            "catalog.stamp",
            "list.json",
            "catalog.part.42",
            "list.part.7",
        ] {
            assert!(is_file_of_the_folder(name), "{name}");
        }
        for name in ["pages", "pages.new.42", "pages.old.42"] {
            assert!(is_folder_of_pages(name), "{name}");
        }
        for name in [
            ".nova-123-0-0123456789abcdef",
            ".nova-123-1.part",
            ".nova-9-0.new",
        ] {
            assert!(
                is_file_of_the_folder(name) && is_folder_of_pages(name),
                "{name}"
            );
        }
        for name in [
            "catalog.json.bak",
            "catalog.part.",
            "catalog.part.x",
            "list.part.1a",
            "notes.txt",
            ".nova-",
            ".nova-x-1",
            ".nova-123",
            ".nova-123-",
            "pages.new.",
            "pagesx",
            "icons",
            "shots",
        ] {
            assert!(
                !is_file_of_the_folder(name) && !is_folder_of_pages(name),
                "{name}"
            );
        }
        for name in ["core", "extra", "multilib", "extra-testing"] {
            assert!(is_repo(name), "{name}");
        }
        for name in ["", "-x", "Extra", "..", "a.b"] {
            assert!(!is_repo(name), "{name}");
        }
        for ext in ["png", "jpg", "jpeg", "png.Ab3dE9", "jpg.000000"] {
            assert!(is_shot(&format!("{HASH}.{ext}")), "{ext}");
        }
        assert!(is_shot_made(&format!("{HASH}.png.making.aB3dE9")));
        for name in [
            format!("{HASH}.gif"),
            format!("{HASH}.png.toolong"),
            format!("{HASH}.png.making.aB3dE9"),
            format!("{HASH}x.png"),
            format!("{}.png", HASH.to_uppercase()),
            format!("{}.png", &HASH[1..]),
            "holiday.png".to_string(),
            "é".repeat(20),
        ] {
            assert!(!is_shot(&name), "{name}");
        }
        assert!(!is_shot_made(&format!("{HASH}.png.making.x")));
        assert!(!is_shot_made(&format!("{HASH}.png")));
    }
}
