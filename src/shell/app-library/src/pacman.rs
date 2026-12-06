//! pacman's local database, read from its files as `nova-pacman-local`
//! (src/cli/nova-pacman-local) reads it, for the one question the menu has:
//! which of the desktop entries are a helper's (entries.rs). pacman itself,
//! asked anything, starts gpgconf, gpg and gpgsm seven times in all.
//!
//! The database is a folder a package, `<name>-<pkgver>-<pkgrel>`; in it,
//! `desc` says the package, a section a key (`%NAME%`, `%REASON%`,
//! `%DEPENDS%`), its values a line each up to an empty line, and `files`
//! lists in its `%FILES%` the paths the package installed, without the
//! leading `/`. It is where pacman.conf puts it, read as pacman reads it:
//! the first `DBPath` in `[options]`, else `var/lib/pacman` under its
//! `RootDir`, else `/var/lib/pacman`, an `Include` there read in its place,
//! ten deep at most; its folder `local`. `NOVA_PACMAN_DB` names a test's.

use std::collections::{HashMap, HashSet};
use std::ffi::OsStr;
use std::fs;
use std::os::unix::ffi::OsStrExt;

use crate::walk;

/// A desc or pacman.conf is a few kilobytes; this is far past any.
const SMALL: usize = 1 << 20;
/// The longest list of files on an Arch system (a TeX Live package's) is
/// tens of megabytes.
const LIST: usize = 256 << 20;

/// The `local` folder of pacman's database: `db` (NOVA_PACMAN_DB) when it
/// is given, else where `conf` (pacman.conf) puts it.
pub fn local_db(db: Option<&[u8]>, conf: &[u8]) -> Vec<u8> {
    if let Some(db) = db.filter(|db| !db.is_empty()) {
        return db.to_vec();
    }
    let mut read = Conf::default();
    read_conf(conf, 0, &mut read);
    let mut db = read.db;
    if db.is_empty() {
        db = trailing_slash_off(&read.root).to_vec();
        db.extend_from_slice(b"/var/lib/pacman");
    }
    let mut local = trailing_slash_off(&db).to_vec();
    local.extend_from_slice(b"/local");
    local
}

/// What pacman.conf has said so far: the section a line is in (an Include
/// read in a line's place goes on in it, and leaves its own last section to
/// the lines after it, as in pacman) and the first DBPath and RootDir of
/// `[options]`.
#[derive(Default)]
struct Conf {
    section: Vec<u8>,
    db: Vec<u8>,
    root: Vec<u8>,
}

fn read_conf(file: &[u8], depth: u32, conf: &mut Conf) {
    let Some(text) = walk::read(file, SMALL) else {
        return;
    };
    // A line a line, the last without its newline too; NUL bytes dropped,
    // as bash's read drops them; from a # on, a comment.
    let mut text = text;
    text.retain(|&b| b != 0);
    if text.last() == Some(&b'\n') {
        text.pop();
    }
    for line in text.split(|&b| b == b'\n') {
        let line = line.split(|&b| b == b'#').next().unwrap_or_default();
        let bare = trim(line);
        if bare.len() >= 2 && bare[0] == b'[' && bare[bare.len() - 1] == b']' {
            conf.section = bare[1..bare.len() - 1].to_vec();
            continue;
        }
        if conf.section != b"options" {
            continue;
        }
        let Some((key, value)) = option(line) else {
            continue;
        };
        match key {
            b"DBPath" if conf.db.is_empty() => conf.db = value.to_vec(),
            b"RootDir" if conf.root.is_empty() => conf.root = value.to_vec(),
            b"Include" if depth < 10 => {
                for path in glob(value) {
                    read_conf(&path, depth + 1, conf);
                }
            }
            _ => {}
        }
    }
}

/// `DBPath`, `RootDir` or `Include`, then `=` and a value, spaces allowed
/// around each, the value without those at its ends: a value of only
/// spaces, or none, is no option.
fn option(line: &[u8]) -> Option<(&[u8], &[u8])> {
    let line = &line[line.iter().take_while(|&&b| space(b)).count()..];
    let key = [&b"DBPath"[..], b"RootDir", b"Include"]
        .into_iter()
        .find(|key| line.starts_with(key))?;
    let rest = &line[key.len()..];
    let rest = &rest[rest.iter().take_while(|&&b| space(b)).count()..];
    let value = trim(rest.strip_prefix(b"=")?);
    (!value.is_empty()).then_some((key, value))
}

/// The packages installed as another's dependency (pacman -Qqd): those
/// whose desc has a `%REASON%` of 1, by their `%NAME%`.
pub fn dependencies(db: &[u8]) -> HashSet<Vec<u8>> {
    let mut found = HashSet::new();
    for folder in listing(db) {
        let Some(desc) = walk::read(&join(&[db, &folder, b"desc"]), SMALL) else {
            continue;
        };
        let (mut name, mut section): (&[u8], &[u8]) = (b"", b"");
        for line in lines(&desc) {
            if is_key(line) {
                section = line;
                continue;
            }
            if line.is_empty() {
                section = b"";
                continue;
            }
            if section == b"%NAME%" {
                name = line;
            }
            if section == b"%REASON%" && line == b"1" && !name.is_empty() {
                found.insert(name.to_vec());
            }
        }
    }
    found
}

/// What the package installed as `name` depends on, without the versions
/// ("nautilus>=49" is nautilus): pacman -Qi's Depends On. A package that
/// is not there, or is half there (a folder with no desc yet: pacman
/// writes it once its files are in), depends on nothing.
pub fn depends(db: &[u8], name: &[u8]) -> HashSet<Vec<u8>> {
    let mut found = HashSet::new();
    let Some(desc) = package_folder(db, name)
        .and_then(|folder| walk::read(&join(&[db, &folder, b"desc"]), SMALL))
    else {
        return found;
    };
    let mut on = false;
    for line in lines(&desc) {
        if line == b"%DEPENDS%" {
            on = true;
            continue;
        }
        if on && line.is_empty() {
            on = false;
        }
        if on {
            let end = line
                .iter()
                .position(|b| b"<>=:".contains(b))
                .unwrap_or(line.len());
            if end > 0 {
                found.insert(line[..end].to_vec());
            }
        }
    }
    found
}

/// The folder of the package installed as `name`: `<name>-<version>`, its
/// version with exactly one dash (a longer name that begins with this one's,
/// "nova-greeter" for "nova", has more), and a desc there.
fn package_folder(db: &[u8], name: &[u8]) -> Option<Vec<u8>> {
    let mut prefix = name.to_vec();
    prefix.push(b'-');
    listing(db).into_iter().find(|folder| {
        let Some(version) = folder.strip_prefix(&prefix[..]) else {
            return false;
        };
        let Some(dash) = version.iter().rposition(|&b| b == b'-') else {
            return false;
        };
        !version[..dash].contains(&b'-')
            && fs::File::open(OsStr::from_bytes(&join(&[db, folder, b"desc"]))).is_ok()
    })
}

/// Which of `paths` (absolute) a package in `packages` installed, by their
/// places in `paths`, where pacman -Qo would say so: only those packages'
/// lists are read, not every package's.
pub fn owned(db: &[u8], packages: &HashSet<Vec<u8>>, paths: &[Vec<u8>]) -> HashSet<usize> {
    let mut found = HashSet::new();
    if packages.is_empty() {
        return found;
    }
    // A path as the lists write it, without its leading /.
    let mut wanted: HashMap<&[u8], Vec<usize>> = HashMap::new();
    for (at, path) in paths.iter().enumerate() {
        if let Some(listed) = path.strip_prefix(b"/") {
            wanted.entry(listed).or_default().push(at);
        }
    }
    if wanted.is_empty() {
        return found;
    }
    // The end the paths share (".desktop"), and a line that ends so: most
    // lists have no such line, and are passed over after one quick search.
    let mut shared = wanted.keys().next().copied().unwrap_or_default();
    for path in wanted.keys() {
        let same = shared
            .iter()
            .rev()
            .zip(path.iter().rev())
            .take_while(|(a, b)| a == b)
            .count();
        shared = &shared[shared.len() - same..];
    }
    let shared = std::str::from_utf8(&shared[shared.len().saturating_sub(31)..]).unwrap_or("");
    let line_end = format!("{shared}\n");
    for folder in listing(db) {
        // <name>-<pkgver>-<pkgrel>, neither of the last two with a dash.
        let name = dash_off(dash_off(&folder));
        if !packages.contains(name) {
            continue;
        }
        let at = join(&[db, &folder]);
        if !fs::metadata(OsStr::from_bytes(&at)).is_ok_and(|meta| meta.is_dir()) {
            continue;
        }
        let Some(list) = walk::read(&join(&[&at, b"files"]), LIST) else {
            continue;
        };
        if let Ok(text) = std::str::from_utf8(&list) {
            if !text.contains(line_end.as_str()) && !text.ends_with(shared) {
                continue;
            }
        }
        let mut on = false;
        for line in lines(&list) {
            if line == b"%FILES%" {
                on = true;
                continue;
            }
            if on && line.is_empty() {
                on = false;
            }
            if on && line.ends_with(shared.as_bytes()) {
                if let Some(places) = wanted.get(line) {
                    found.extend(places);
                }
            }
        }
    }
    found
}

/// The names in `folder` a glob's `*` takes: not those that begin with a
/// dot, in byte order.
fn listing(folder: &[u8]) -> Vec<Vec<u8>> {
    let Ok(entries) = fs::read_dir(OsStr::from_bytes(folder)) else {
        return Vec::new();
    };
    let mut names: Vec<Vec<u8>> = entries
        .filter_map(|entry| entry.ok())
        .map(|entry| entry.file_name().as_bytes().to_vec())
        .filter(|name| !name.starts_with(b"."))
        .collect();
    names.sort();
    names
}

/// A file's lines, as awk reads them: a last newline ends a line and
/// starts none.
fn lines(text: &[u8]) -> impl Iterator<Item = &[u8]> {
    let mut rest = (!text.is_empty()).then(|| text.strip_suffix(b"\n").unwrap_or(text));
    std::iter::from_fn(move || {
        let now = rest?;
        match now.iter().position(|&b| b == b'\n') {
            Some(end) => {
                rest = Some(&now[end + 1..]);
                Some(&now[..end])
            }
            None => {
                rest = None;
                Some(now)
            }
        }
    })
}

/// `%NAME%` and its kind: a section's key in a desc.
fn is_key(line: &[u8]) -> bool {
    line.len() >= 3
        && line[0] == b'%'
        && line[line.len() - 1] == b'%'
        && line[1..line.len() - 1]
            .iter()
            .all(|b| b.is_ascii_uppercase() || b.is_ascii_digit())
}

fn dash_off(name: &[u8]) -> &[u8] {
    name.iter()
        .rposition(|&b| b == b'-')
        .map_or(name, |dash| &name[..dash])
}

fn trailing_slash_off(path: &[u8]) -> &[u8] {
    path.strip_suffix(b"/").unwrap_or(path)
}

fn join(parts: &[&[u8]]) -> Vec<u8> {
    parts.join(&b'/')
}

/// [[:space:]] in the C and UTF-8 locales.
fn space(b: u8) -> bool {
    matches!(b, b' ' | b'\t' | b'\n' | 0x0b | 0x0c | b'\r')
}

fn trim(text: &[u8]) -> &[u8] {
    let start = text.iter().take_while(|&&b| space(b)).count();
    let end = text.len()
        - text[start..]
            .iter()
            .rev()
            .take_while(|&&b| space(b))
            .count();
    &text[start..end]
}

/// The paths a glob names that are there, as bash's `compgen -G` gives
/// them for an Include: `*`, `?` and `[…]` in a part of the path take the
/// names of that folder that match, a dot at a name's start only by a dot
/// in the pattern; a pattern with none of them is its one path, if that is
/// there. In byte order.
fn glob(pattern: &[u8]) -> Vec<Vec<u8>> {
    let parts: Vec<&[u8]> = pattern.split(|&b| b == b'/').collect();
    let mut built: Vec<Vec<u8>> = vec![Vec::new()];
    for (at, part) in parts.iter().enumerate() {
        let mut next = Vec::new();
        for path in built {
            let mut with = path.clone();
            if at > 0 {
                with.push(b'/');
            }
            if !magic(part) {
                with.extend(unescape(part));
                next.push(with);
                continue;
            }
            let folder: &[u8] = match (path.is_empty(), at) {
                (true, 0) => b".",
                (true, _) => b"/",
                _ => &path,
            };
            let Ok(entries) = fs::read_dir(OsStr::from_bytes(folder)) else {
                continue;
            };
            for entry in entries.filter_map(|entry| entry.ok()) {
                let name = entry.file_name();
                let name = name.as_bytes();
                if name.starts_with(b".") && !part.starts_with(b".") {
                    continue;
                }
                if matches(part, name) {
                    let mut found = with.clone();
                    found.extend_from_slice(name);
                    next.push(found);
                }
            }
        }
        built = next;
    }
    built.retain(|path| fs::symlink_metadata(OsStr::from_bytes(path)).is_ok());
    built.sort();
    built
}

fn magic(part: &[u8]) -> bool {
    let mut escaped = false;
    for &b in part {
        match b {
            _ if escaped => escaped = false,
            b'\\' => escaped = true,
            b'*' | b'?' | b'[' => return true,
            _ => {}
        }
    }
    false
}

fn unescape(part: &[u8]) -> Vec<u8> {
    let mut out = Vec::with_capacity(part.len());
    let mut escaped = false;
    for &b in part {
        if !escaped && b == b'\\' {
            escaped = true;
            continue;
        }
        escaped = false;
        out.push(b);
    }
    out
}

/// Whether `name` matches the glob `pattern`: `*` any run, `?` any one
/// byte, `[…]` one of a set (`!` or `^` first for none of it, `a-z` a
/// range, `]` first for itself), `\` the next byte as it is.
fn matches(pattern: &[u8], name: &[u8]) -> bool {
    let (mut p, mut n) = (0, 0);
    // Where the last * was, and the name's place it was tried at.
    let mut star: Option<(usize, usize)> = None;
    while n < name.len() {
        let step = match pattern.get(p) {
            Some(b'*') => {
                star = Some((p + 1, n));
                p += 1;
                continue;
            }
            Some(b'?') => Some(p + 1),
            Some(b'[') => match set(pattern, p, name[n]) {
                Some((true, end)) => Some(end),
                Some((false, _)) => None,
                None => (name[n] == b'[').then_some(p + 1),
            },
            Some(b'\\') if p + 1 < pattern.len() => (pattern[p + 1] == name[n]).then_some(p + 2),
            Some(&b) => (b == name[n]).then_some(p + 1),
            None => None,
        };
        match (step, star) {
            (Some(end), _) => {
                p = end;
                n += 1;
            }
            (None, Some((after, tried))) => {
                p = after;
                n = tried + 1;
                star = Some((after, tried + 1));
            }
            (None, None) => return false,
        }
    }
    pattern[p..].iter().all(|&b| b == b'*')
}

/// The set that begins at `pattern[open]` (a `[`): whether `b` is in it,
/// and where the pattern goes on after it; none when it is never closed,
/// and the `[` stands for itself.
fn set(pattern: &[u8], open: usize, b: u8) -> Option<(bool, usize)> {
    let mut at = open + 1;
    let negated = matches!(pattern.get(at), Some(b'!' | b'^'));
    if negated {
        at += 1;
    }
    let mut hit = false;
    let mut first = true;
    loop {
        let mut low = *pattern.get(at)?;
        if low == b']' && !first {
            return Some((hit != negated, at + 1));
        }
        first = false;
        if low == b'\\' {
            at += 1;
            low = *pattern.get(at)?;
        }
        at += 1;
        if pattern.get(at) == Some(&b'-') && pattern.get(at + 1).is_some_and(|&high| high != b']') {
            let mut high = pattern[at + 1];
            at += 2;
            if high == b'\\' {
                high = *pattern.get(at)?;
                at += 1;
            }
            hit |= low <= b && b <= high;
        } else {
            hit |= low == b;
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_glob_matches_as_bash_does() {
        assert!(matches(b"*.conf", b"a.conf"));
        assert!(matches(b"*.conf", b".conf"));
        assert!(!matches(b"*.conf", b"a.confx"));
        assert!(matches(b"a*b*c", b"aXbYbZc"));
        assert!(matches(b"?x", b"ax"));
        assert!(!matches(b"?x", b"x"));
        assert!(matches(b"[ab].conf", b"b.conf"));
        assert!(!matches(b"[!ab].conf", b"b.conf"));
        assert!(matches(b"[^ab].conf", b"c.conf"));
        assert!(matches(b"[a-c]", b"b"));
        assert!(matches(b"[]x]", b"]"));
        assert!(matches(b"[a-]", b"-"));
        assert!(matches(b"\\*", b"*"));
        assert!(!matches(b"\\*", b"a"));
        assert!(matches(b"[x", b"[x"));
        assert!(matches(b"**", b""));
    }

    #[test]
    fn an_option_is_read_with_its_spaces_off() {
        assert_eq!(
            option(b"  DBPath =  /db/ "),
            Some((&b"DBPath"[..], &b"/db/"[..]))
        );
        assert_eq!(
            option(b"Include=/a b/*.conf"),
            Some((&b"Include"[..], &b"/a b/*.conf"[..]))
        );
        assert_eq!(option(b"DBPathX = /db"), None);
        assert_eq!(option(b"RootDir =   "), None);
        assert_eq!(option(b"Architecture = auto"), None);
    }

    #[test]
    fn lines_are_awks() {
        assert_eq!(
            lines(b"a\n\nb\n").collect::<Vec<_>>(),
            [&b"a"[..], b"", b"b"]
        );
        assert_eq!(lines(b"a\nb").collect::<Vec<_>>(), [&b"a"[..], b"b"]);
        assert_eq!(lines(b"").count(), 0);
        assert_eq!(lines(b"\n").collect::<Vec<_>>(), [&b""[..]]);
    }
}
