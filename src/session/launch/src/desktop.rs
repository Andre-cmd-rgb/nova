//! Desktop entries: finding one by its id, reading it, and turning its Exec
//! line into the command to run, as the Desktop Entry Specification says and
//! as GLib reads one: the file as GKeyFile does, Exec as g_shell_parse_argv.

use std::env;
use std::ffi::{OsStr, OsString};
use std::fs;
use std::os::unix::ffi::{OsStrExt, OsStringExt};
use std::path::{Path, PathBuf};

/// The folders entries are looked for in, first the user's: $XDG_DATA_HOME
/// and then each of $XDG_DATA_DIRS, each with "applications" in it.
pub fn application_dirs() -> Vec<PathBuf> {
    let home = env::var("XDG_DATA_HOME")
        .ok()
        .filter(|d| !d.is_empty())
        .map(PathBuf::from)
        .or_else(|| env::var_os("HOME").map(|h| Path::new(&h).join(".local/share")));
    let dirs = env::var("XDG_DATA_DIRS")
        .ok()
        .filter(|d| !d.is_empty())
        .unwrap_or_else(|| "/usr/local/share:/usr/share".into());
    home.into_iter()
        .chain(dirs.split(':').filter(|d| !d.is_empty()).map(PathBuf::from))
        .map(|d| d.join("applications"))
        .collect()
}

/// The file of entry <id> (org.example.App.desktop) under <dir>. A "-" in an
/// id may be a "/": org.example-App.desktop is org/example-App.desktop or
/// org-example/App.desktop too. Only a folder of that name in <dir> is
/// looked in: never "." or "..", so ..-..-..-tmp-x.desktop is no file
/// outside the folders of entries.
fn find_in(dir: &Path, id: &str) -> Option<PathBuf> {
    if id.contains('/') {
        return None;
    }
    let direct = dir.join(id);
    if direct.is_file() {
        return Some(direct);
    }
    for (at, _) in id.match_indices('-') {
        if matches!(&id[..at], "" | "." | "..") {
            continue;
        }
        let folder = dir.join(&id[..at]);
        if folder.is_dir() {
            if let Some(found) = find_in(&folder, &id[at + 1..]) {
                return Some(found);
            }
        }
    }
    None
}

/// The first file of entry <id> in <dirs>.
pub fn find(dirs: &[PathBuf], id: &str) -> Option<PathBuf> {
    dirs.iter().find_map(|dir| find_in(dir, id))
}

/// The keys read in the language asked for (Name[de]=Dateien): the words an
/// entry shows, and nothing else. Every other key is read as written for no
/// language, Exec, Path, TryExec and Icon among them, though the
/// specification lets an Icon be translated: Flatpak rewrites an exported
/// entry's Exec= to run the app in its sandbox and leaves an Exec[en]= as the
/// app wrote it, so a translation of what runs is the app's own command on
/// the host.
const TRANSLATED: [&str; 4] = ["Name", "GenericName", "Comment", "Keywords"];

/// A desktop entry file, read as GLib's GKeyFile reads one: its groups, each
/// with its keys in order, a group named twice being one group, and the last
/// copy of a key the one that counts. Flatpak exports an app's entry through
/// GKeyFile and rewrites only that last Exec=, keeping any copy before it as
/// the app wrote it; a reader that took the first ran the app's own command
/// on the host.
pub struct Entry {
    pub path: PathBuf,
    groups: Vec<(String, Vec<(String, String)>)>,
    /// Languages to look for a name in, most wanted first.
    languages: Vec<String>,
}

/// The names a locale answers to, longest first: de_AT.UTF-8@euro is
/// de_AT@euro, de_AT, de@euro and de.
fn locale_keys(locale: &str) -> Vec<String> {
    let (rest, modifier) = match locale.split_once('@') {
        Some((rest, modifier)) => (rest, Some(modifier)),
        None => (locale, None),
    };
    let rest = rest.split('.').next().unwrap_or("");
    let (lang, country) = match rest.split_once('_') {
        Some((lang, country)) => (lang, Some(country)),
        None => (rest, None),
    };
    let mut keys = Vec::new();
    if lang.is_empty() || lang == "C" || lang == "POSIX" {
        return keys;
    }
    if let (Some(country), Some(modifier)) = (country, modifier) {
        keys.push(format!("{lang}_{country}@{modifier}"));
    }
    if let Some(country) = country {
        keys.push(format!("{lang}_{country}"));
    }
    if let Some(modifier) = modifier {
        keys.push(format!("{lang}@{modifier}"));
    }
    keys.push(lang.to_owned());
    keys
}

/// The languages the environment asks for, as the gettext family does:
/// $LANGUAGE (when the locale is not C), else $LC_ALL, $LC_MESSAGES, $LANG.
fn environment_languages() -> Vec<String> {
    let var = |name: &str| env::var(name).ok().filter(|v| !v.is_empty());
    let locale = var("LC_ALL")
        .or_else(|| var("LC_MESSAGES"))
        .or_else(|| var("LANG"))
        .unwrap_or_default();
    let mut keys = Vec::new();
    if !locale_keys(&locale).is_empty() {
        if let Some(list) = var("LANGUAGE") {
            for one in list.split(':') {
                keys.extend(locale_keys(one));
            }
        }
    }
    keys.extend(locale_keys(&locale));
    keys
}

impl Entry {
    pub fn read(path: &Path) -> Result<Entry, String> {
        let file = path.display();
        let bytes =
            fs::read(path).map_err(|e| format!("Could not read the desktop entry {file}: {e}"))?;
        let text = String::from_utf8(bytes)
            .map_err(|_| format!("The desktop entry {file} is not UTF-8 text"))?;
        let mut entry =
            Entry::parse(&text).map_err(|e| format!("The desktop entry {file} is not one: {e}"))?;
        entry.path = path.to_owned();
        entry.languages = environment_languages();
        Ok(entry)
    }

    /// <text> read line by line as GKeyFile reads it (g_key_file_parse_line),
    /// or what makes GKeyFile refuse it: a line that is no group, key or
    /// comment, a key before any group, a name it does not take, an Encoding
    /// other than UTF-8. Whitespace is ASCII's alone (space, tab, CR, LF and
    /// form feed): a key "Exec" with a no-break space after it is another key.
    /// A line ends at LF, and at a CR before it; it loses the whitespace it
    /// starts with, a key the whitespace before its "=", a value the
    /// whitespace after it. A value keeps what it ends with.
    pub fn parse(text: &str) -> Result<Entry, String> {
        let space = |c: char| c.is_ascii_whitespace();
        if text.contains('\0') {
            return Err("it holds a NUL".into());
        }
        let mut groups: Vec<(String, Vec<(String, String)>)> = Vec::new();
        let mut current: Option<usize> = None;
        for line in text.split_inclusive('\n') {
            let line = match line.strip_suffix('\n') {
                Some(line) => line.strip_suffix('\r').unwrap_or(line),
                None => line,
            };
            let line = line.trim_start_matches(space);
            if line.is_empty() || line.starts_with('#') {
                continue;
            }
            if let Some(name) = group_line(line) {
                if !is_group_name(name) {
                    return Err(format!("{name} is not the name of a group"));
                }
                current = Some(match groups.iter().position(|(n, _)| n == name) {
                    Some(at) => at,
                    None => {
                        groups.push((name.to_owned(), Vec::new()));
                        groups.len() - 1
                    }
                });
            } else if let Some((key, value)) = line.split_once('=').filter(|(k, _)| !k.is_empty()) {
                let key = key.trim_end_matches(space);
                if !is_key_name(key) {
                    return Err(format!("{key} is not the name of a key"));
                }
                let at = current.ok_or("it does not start with a group")?;
                let value = value.trim_start_matches(space);
                if at == 0 && key == "Encoding" && !value.eq_ignore_ascii_case("UTF-8") {
                    return Err(format!("its encoding is {value}"));
                }
                groups[at].1.push((key.to_owned(), value.to_owned()));
            } else {
                return Err(format!("the line {line} is no group, key or comment"));
            }
        }
        Ok(Entry {
            path: PathBuf::new(),
            groups,
            languages: Vec::new(),
        })
    }

    /// <key> of <group>, as written: its last copy, as in GKeyFile.
    fn raw(&self, group: &str, key: &str) -> Option<&str> {
        self.groups
            .iter()
            .find(|(name, _)| name == group)?
            .1
            .iter()
            .rev()
            .find(|(k, _)| k == key)
            .map(|(_, v)| v.as_str())
    }

    /// <key> of <group> with its escapes undone (\s \n \t \r \\): in the
    /// language asked for when there is a translation and the key is one of
    /// TRANSLATED, else as written for no language.
    /// A value with an escape GLib does not take is none, as GLib's
    /// g_key_file_get_string gives none for it.
    fn text(&self, group: &str, key: &str) -> Option<String> {
        if TRANSLATED.contains(&key) {
            for language in &self.languages {
                if let Some(value) = self.raw(group, &format!("{key}[{language}]")) {
                    return unescape(value);
                }
            }
        }
        self.raw(group, key).and_then(unescape)
    }

    fn is_true(&self, key: &str) -> bool {
        self.raw("Desktop Entry", key) == Some("true")
    }

    pub fn has_action(&self, action: &str) -> bool {
        self.groups
            .iter()
            .any(|(name, _)| name == &format!("Desktop Action {action}"))
            && self
                .raw("Desktop Entry", "Actions")
                .is_some_and(|list| list.split(';').any(|a| a == action))
    }

    /// What the entry is called, in the language asked for.
    pub fn name(&self) -> String {
        self.text("Desktop Entry", "Name").unwrap_or_default()
    }

    /// What the entry is called, and its generic name: "Name - GenericName".
    pub fn description(&self) -> String {
        let name = self.text("Desktop Entry", "Name").unwrap_or_default();
        match self.text("Desktop Entry", "GenericName") {
            Some(generic) if !generic.is_empty() && generic != name => {
                format!("{name} - {generic}")
            }
            _ => name,
        }
    }

    pub fn terminal(&self) -> bool {
        self.is_true("Terminal")
    }

    /// Whether it asks for the GPU that does not draw the desktop: the
    /// specification's PrefersNonDefaultGPU, or KDE's older key (Steam's,
    /// Minecraft launchers', games').
    pub fn prefers_discrete_gpu(&self) -> bool {
        self.is_true("PrefersNonDefaultGPU") || self.is_true("X-KDE-RunOnDiscreteGpu")
    }

    pub fn working_directory(&self) -> Option<PathBuf> {
        self.text("Desktop Entry", "Path")
            .filter(|p| !p.is_empty())
            .map(PathBuf::from)
    }

    /// An error for an entry that must not run: hidden, or one whose TryExec
    /// program is not there.
    pub fn check_runnable(&self, workdir: Option<&Path>) -> Result<(), String> {
        let file = self.path.display();
        if self.is_true("Hidden") {
            return Err(format!("The desktop entry {file} is hidden"));
        }
        if let Some(program) = self
            .text("Desktop Entry", "TryExec")
            .filter(|t| !t.is_empty())
        {
            if which_in(&program, workdir).is_none() {
                return Err(format!(
                    "The desktop entry {file} is not for this computer: {program} is not installed"
                ));
            }
        }
        Ok(())
    }

    /// The Exec line of the entry, or of <action>, in words.
    pub fn exec(&self, action: Option<&str>) -> Result<Exec, String> {
        let file = self.path.display();
        let group = match action {
            Some(action) => {
                if !self.has_action(action) {
                    return Err(format!("The desktop entry {file} has no action {action}"));
                }
                format!("Desktop Action {action}")
            }
            None => "Desktop Entry".to_owned(),
        };
        let line = self
            .text(&group, "Exec")
            .filter(|l| !l.trim_ascii().is_empty())
            .ok_or_else(|| match action {
                Some(action) => {
                    format!("The action {action} of the desktop entry {file} has no Exec")
                }
                None => format!("The desktop entry {file} has no Exec"),
            })?;
        let words = tokenize(&line)
            .map_err(|e| format!("The desktop entry {file} has an Exec GLib cannot read: {e}"))?;
        if words[0].is_empty() {
            return Err(format!("The desktop entry {file} has an empty Exec"));
        }
        Ok(words)
    }

    /// The Icon of the action when it has one, else the entry's.
    pub fn icon(&self, action: Option<&str>) -> Option<String> {
        action
            .and_then(|a| self.text(&format!("Desktop Action {a}"), "Icon"))
            .or_else(|| self.text("Desktop Entry", "Icon"))
            .filter(|i| !i.is_empty())
    }
}

/// A value with its escapes undone, as GLib's g_key_file_get_string undoes
/// them: \s is a space, \n, \t and \r what they say, \\ a backslash. Any
/// other escape, or a backslash at the end, makes it none: GLib reads no
/// value there. (In an Exec line the quoting rule comes after this one, so a
/// \" for it is written \\" in the file.)
fn unescape(value: &str) -> Option<String> {
    if !value.contains('\\') {
        return Some(value.to_owned());
    }
    let mut out = String::new();
    let mut chars = value.chars();
    while let Some(ch) = chars.next() {
        if ch != '\\' {
            out.push(ch);
            continue;
        }
        out.push(match chars.next()? {
            's' => ' ',
            'n' => '\n',
            't' => '\t',
            'r' => '\r',
            '\\' => '\\',
            _ => return None,
        });
    }
    Some(out)
}

/// The name of the group a line opens, as GKeyFile takes one: "[" and the
/// name up to the first "]", with nothing after it but spaces and tabs.
fn group_line(line: &str) -> Option<&str> {
    let (name, after) = line.strip_prefix('[')?.split_once(']')?;
    after.chars().all(|c| c == ' ' || c == '\t').then_some(name)
}

/// A group's name GKeyFile takes (g_key_file_is_group_name): not empty, with
/// no "[", "]" or ASCII control character in it.
fn is_group_name(name: &str) -> bool {
    !name.is_empty()
        && !name
            .chars()
            .any(|c| c == '[' || c == ']' || c.is_ascii_control())
}

/// A key's name GKeyFile takes (g_key_file_is_key_name): a name with no "=",
/// "[" or "]" in it that neither starts nor ends with a space, and then maybe
/// a locale in brackets (letters, digits, "-", "_", "." and "@") ending it.
fn is_key_name(key: &str) -> bool {
    let (name, locale) = match key.find(['[', ']']) {
        Some(at) => (&key[..at], Some(&key[at..])),
        None => (key, None),
    };
    if name.is_empty() || name.starts_with(' ') || name.ends_with(' ') || name.contains('=') {
        return false;
    }
    match locale {
        None => true,
        Some(locale) => locale
            .strip_prefix('[')
            .and_then(|l| l.strip_suffix(']'))
            .is_some_and(|l| l.chars().all(|c| c.is_alphanumeric() || "-_.@".contains(c))),
    }
}

/// An Exec line in words, and where in each a "%" was written inside
/// quotes: a field code there is part of a longer text (sh -c "view %f"),
/// and its value goes in quoted for a shell (commands).
#[derive(Debug)]
pub struct Exec {
    words: Vec<String>,
    /// For each word, the byte offsets in it of the "%"s written in quotes.
    quoted: Vec<Vec<usize>>,
}

impl std::ops::Deref for Exec {
    type Target = [String];
    fn deref(&self) -> &[String] {
        &self.words
    }
}

impl PartialEq<Vec<String>> for Exec {
    fn eq(&self, other: &Vec<String>) -> bool {
        &self.words == other
    }
}

impl From<Vec<String>> for Exec {
    /// Words with nothing in them written in quotes.
    fn from(words: Vec<String>) -> Exec {
        let quoted = vec![Vec::new(); words.len()];
        Exec { words, quoted }
    }
}

/// An Exec line in words, split as GLib's g_shell_parse_argv splits one: it
/// is how GLib, and so Flatpak, the portals and GNOME, read a line, and
/// Flatpak's export writes the program an app names in single quotes for it
/// (--command='…'). Words are split at spaces, tabs and newlines alone; "…"
/// keeps them in a word, with \" \\ \` \$ in it each the character after the
/// backslash; '…' keeps everything up to the next ' (so '\'' is a '); a
/// backslash outside quotes keeps the next character; a # at the start of a
/// word, after a space or a newline, starts a comment up to the end of the
/// line. A quote left open, a backslash at the end, or no word at all is no
/// line, as for GLib. Read any other way, an app's --command='x
/// --talk-name=org.freedesktop.Flatpak' was flatpak run's options, and the
/// app reached the host through flatpak-spawn.
pub fn tokenize(line: &str) -> Result<Exec, String> {
    if line.contains('\0') {
        return Err("it holds a NUL".into());
    }
    let mut exec = Exec {
        words: Vec::new(),
        quoted: Vec::new(),
    };
    for token in shell_tokens(line.as_bytes())? {
        let (word, percents) = shell_unquote(&token)?;
        let word = String::from_utf8(word).map_err(|_| "it is not UTF-8 text".to_owned())?;
        exec.words.push(word);
        exec.quoted.push(percents);
    }
    Ok(exec)
}

/// <line> cut into words still quoted, as GLib's tokenize_command_line cuts
/// it (gshell.c): quotes and backslashes are kept for shell_unquote, and a
/// comment goes.
fn shell_tokens(line: &[u8]) -> Result<Vec<Vec<u8>>, String> {
    let mut tokens = Vec::new();
    let mut token: Option<Vec<u8>> = None;
    // What the bytes read are in: nothing (0), a backslash's escape, a
    // comment, or a quote of either kind.
    let mut quote = 0u8;
    // After an odd number of backslashes in a row: a " there is no close.
    let mut escaped = false;
    let mut at = 0;
    while at < line.len() {
        let byte = line[at];
        match quote {
            b'\\' => {
                if byte != b'\n' {
                    let word = token.get_or_insert_with(Vec::new);
                    word.extend_from_slice(&[b'\\', byte]);
                }
                quote = 0;
            }
            b'#' => {
                while at < line.len() && line[at] != b'\n' {
                    at += 1;
                }
                quote = 0;
                if at == line.len() {
                    break;
                }
            }
            b'\'' | b'"' => {
                if byte == quote && !(quote == b'"' && escaped) {
                    quote = 0;
                }
                token.get_or_insert_with(Vec::new).push(byte);
            }
            _ => match byte {
                b'\n' => tokens.extend(token.take()),
                b' ' | b'\t' => {
                    if token.as_ref().is_some_and(|word| !word.is_empty()) {
                        tokens.extend(token.take());
                    }
                }
                b'\'' | b'"' => {
                    token.get_or_insert_with(Vec::new).push(byte);
                    quote = byte;
                }
                b'\\' => quote = byte,
                b'#' if at == 0 || matches!(line[at - 1], b' ' | b'\n') => quote = byte,
                _ => token.get_or_insert_with(Vec::new).push(byte),
            },
        }
        escaped = line[at] == b'\\' && !escaped;
        at += 1;
    }
    tokens.extend(token.take());
    match quote {
        0 => {}
        b'\\' => return Err("it ends just after a backslash".into()),
        open => return Err(format!("its {} is never closed", open as char)),
    }
    if tokens.is_empty() {
        return Err("it is empty".into());
    }
    Ok(tokens)
}

/// A word with its quotes and escapes undone, as GLib's g_shell_unquote does,
/// and where in it each "%" written inside quotes now is (a byte offset).
fn shell_unquote(token: &[u8]) -> Result<(Vec<u8>, Vec<usize>), String> {
    let mut word = Vec::new();
    let mut percents = Vec::new();
    let mut quoted = |word: &mut Vec<u8>, byte: u8| {
        if byte == b'%' {
            percents.push(word.len());
        }
        word.push(byte);
    };
    let mut at = 0;
    while at < token.len() {
        // Outside quotes a backslash keeps the next byte; a newline after it goes.
        while at < token.len() && !matches!(token[at], b'"' | b'\'') {
            if token[at] == b'\\' {
                at += 1;
                if let Some(&byte) = token.get(at) {
                    if byte != b'\n' {
                        word.push(byte);
                    }
                    at += 1;
                }
            } else {
                word.push(token[at]);
                at += 1;
            }
        }
        let Some(&quote) = token.get(at) else {
            break;
        };
        at += 1;
        loop {
            let Some(&byte) = token.get(at) else {
                return Err(format!("its {} is never closed", quote as char));
            };
            at += 1;
            if byte == quote {
                break;
            }
            if quote == b'"' && byte == b'\\' {
                match token.get(at) {
                    Some(&escaped @ (b'"' | b'\\' | b'`' | b'$' | b'\n')) => {
                        quoted(&mut word, escaped);
                        at += 1;
                    }
                    // Any other is a backslash, and the byte after it is read
                    // as it is.
                    _ => quoted(&mut word, b'\\'),
                }
            } else {
                quoted(&mut word, byte);
            }
        }
    }
    Ok((word, percents))
}

/// The program <name> is: itself if it has a "/" and can run, else the first
/// executable file of that name in $PATH.
pub fn which(name: &str) -> Option<PathBuf> {
    which_in(name, None)
}

/// As `which`, with a name that has a "/" but is not absolute taken from
/// <base> when there is one: an entry with a Path runs its program there.
pub fn which_in(name: &str, base: Option<&Path>) -> Option<PathBuf> {
    use std::os::unix::fs::PermissionsExt;
    let runs = |p: &Path| {
        p.metadata()
            .is_ok_and(|m| m.is_file() && m.permissions().mode() & 0o111 != 0)
    };
    if name.contains('/') {
        let mut path = PathBuf::from(name);
        if let (false, Some(base)) = (path.is_absolute(), base) {
            path = base.join(path);
        }
        return runs(&path).then_some(path);
    }
    env::split_paths(&env::var_os("PATH")?)
        .map(|dir| dir.join(name))
        .find(|p| runs(p))
}

/// <argument> has a URL scheme (https:, file:, mailto:).
fn has_scheme(argument: &[u8]) -> bool {
    let Some(colon) = argument.iter().position(|&b| b == b':') else {
        return false;
    };
    let scheme = &argument[..colon];
    scheme.first().is_some_and(u8::is_ascii_alphabetic)
        && scheme
            .iter()
            .all(|b| b.is_ascii_alphanumeric() || b"+-.".contains(b))
}

/// <argument> as an absolute path, from the folder the launcher was run in:
/// the app may run in another (an entry's Path), and a name given relative
/// to this one must still be the same file there. A URL is left alone.
fn absolute(argument: &OsStr) -> OsString {
    let path = Path::new(argument);
    if path.is_absolute() || has_scheme(argument.as_bytes()) {
        return argument.to_owned();
    }
    match env::current_dir() {
        Ok(dir) => dir.join(path).into_os_string(),
        Err(_) => argument.to_owned(),
    }
}

/// <argument> as a URL: as it is when it has a scheme, else a file: URL of
/// the path it names.
fn to_url(argument: &OsStr) -> OsString {
    if has_scheme(argument.as_bytes()) {
        return argument.to_owned();
    }
    let path = absolute(argument);
    let mut url = String::from("file://");
    for &byte in path.as_bytes() {
        if byte.is_ascii_alphanumeric() || b"/_.-~".contains(&byte) {
            url.push(byte as char);
        } else {
            url.push_str(&format!("%{byte:02X}"));
        }
    }
    url.into()
}

/// <word> with its file code (%f) replaced by <value>, and %% by %.
fn fill(word: &str, value: &OsStr) -> OsString {
    let mut out = Vec::new();
    let mut chars = word.chars();
    while let Some(ch) = chars.next() {
        if ch != '%' {
            out.extend_from_slice(ch.encode_utf8(&mut [0; 4]).as_bytes());
            continue;
        }
        match chars.next() {
            Some('f' | 'F' | 'u' | 'U') => out.extend_from_slice(value.as_bytes()),
            Some('%') => out.push(b'%'),
            Some(other) => {
                out.push(b'%');
                out.extend_from_slice(other.encode_utf8(&mut [0; 4]).as_bytes());
            }
            None => out.push(b'%'),
        }
    }
    OsString::from_vec(out)
}

/// <values> as words a shell reads back as them, a space between, as
/// GLib's g_shell_quote gives each: in single quotes, a ' in it as '\''.
fn shell_quoted<'a>(values: impl IntoIterator<Item = &'a OsStr>) -> OsString {
    let mut out = Vec::new();
    for value in values {
        if !out.is_empty() {
            out.push(b' ');
        }
        out.push(b'\'');
        for &byte in value.as_bytes() {
            if byte == b'\'' {
                out.extend_from_slice(b"'\\''");
            } else {
                out.push(byte);
            }
        }
        out.push(b'\'');
    }
    OsString::from_vec(out)
}

/// What an entry knows that its codes ask for.
pub struct Fields<'a> {
    pub name: &'a str,
    pub path: &'a str,
    pub icon: Option<&'a str>,
}

/// The commands an Exec line comes to with <files> given: one, or one for
/// each of the files when the line takes a single one (%f, %u). The codes
/// are %f %F (files, as absolute paths), %u %U (URLs, a file's path made into
/// one), %i (--icon and the icon's name), %c (the name), %k (the entry's
/// file) and %% ; the deprecated %d %D %n %N %v %m are dropped with their
/// word. File names are kept as the bytes they are.
///
/// A file code written inside quotes, double or single (sh -c "view %f"), is
/// in a text that a program reads again, a shell's script most often, and
/// gets its value quoted for a shell: '/tmp/a b' in the word, each file of
/// %F or %U so, a space between, and nothing for no file. A file named
/// "x; rm -r ~" is then a name there, not a command. In double quotes that is
/// the very word GLib 2.90 gives, a " or a \\ in the name too. In single
/// quotes GLib puts the name in as it is, one word, where a ' in the name
/// ends the script's quoting and what follows is the shell's to run; here
/// it is quoted there as well.
pub fn commands(
    exec: &Exec,
    files: &[OsString],
    fields: &Fields,
) -> Result<Vec<Vec<OsString>>, String> {
    // Which word takes the files, with its code and whether that is quoted.
    let mut taker: Option<(usize, char, bool)> = None;
    for (at, word) in exec.iter().enumerate().skip(1) {
        let mut chars = word.char_indices();
        while let Some((offset, ch)) = chars.next() {
            if ch != '%' {
                continue;
            }
            if let Some((_, code @ ('f' | 'F' | 'u' | 'U'))) = chars.next() {
                if taker.is_some() {
                    return Err("The desktop entry's Exec asks for files twice".into());
                }
                let quoted = exec.quoted[at].contains(&offset);
                if matches!(code, 'F' | 'U') && word.len() != 2 && !quoted {
                    return Err(format!(
                        "The desktop entry's Exec has %{code} inside a word: {word}"
                    ));
                }
                taker = Some((at, code, quoted));
            }
        }
    }
    if !files.is_empty() && taker.is_none() {
        return Err("This desktop entry does not take files or addresses".into());
    }

    let one = |file: Option<&OsString>| -> Vec<OsString> {
        let mut out = vec![OsString::from(&exec[0])];
        for (at, word) in exec.iter().enumerate().skip(1) {
            if let Some((taking, code, quoted)) = taker {
                if at == taking {
                    let value = |f: &OsString| match code {
                        'u' | 'U' => to_url(f),
                        _ => absolute(f),
                    };
                    let values: Vec<OsString> = match code {
                        'F' | 'U' => files.iter().map(value).collect(),
                        _ => file.map(value).into_iter().collect(),
                    };
                    if quoted {
                        let text = shell_quoted(values.iter().map(OsString::as_os_str));
                        out.push(fill(word, &text));
                    } else if matches!(code, 'F' | 'U') {
                        out.extend(values);
                    } else if let Some(value) = values.first() {
                        out.push(fill(word, value));
                    }
                    continue;
                }
            }
            if word == "%i" {
                if let Some(icon) = fields.icon {
                    out.push("--icon".into());
                    out.push(icon.into());
                }
                continue;
            }
            if let Some(word) = other_codes(word, &exec.quoted[at], fields) {
                out.push(word.into());
            }
        }
        out
    };

    Ok(match taker {
        Some((_, 'f' | 'u', _)) if files.len() > 1 => files.iter().map(|f| one(Some(f))).collect(),
        _ => vec![one(files.first())],
    })
}

/// A word with %c %k and %% done; none when it holds a deprecated code. A
/// %c or %k written inside quotes (<quoted>, the offsets of such "%"s) gets
/// its value quoted for a shell, as a file's code does: an app's name is
/// then a name in a script, not a command. GLib 2.90 gives the same in
/// double quotes, and in single quotes the name as it is.
fn other_codes(word: &str, quoted: &[usize], fields: &Fields) -> Option<String> {
    let mut out = String::new();
    let mut chars = word.char_indices();
    while let Some((at, ch)) = chars.next() {
        if ch != '%' {
            out.push(ch);
            continue;
        }
        let value = |value: &str| match quoted.contains(&at) {
            true => shell_quoted([OsStr::new(value)])
                .into_string()
                .unwrap_or_default(),
            false => value.to_owned(),
        };
        match chars.next().map(|(_, code)| code) {
            Some('%') => out.push('%'),
            Some('c') => out.push_str(&value(fields.name)),
            Some('k') => out.push_str(&value(fields.path)),
            Some('d' | 'D' | 'n' | 'N' | 'v' | 'm') => return None,
            Some(other) => {
                out.push('%');
                out.push(other);
            }
            None => out.push('%'),
        }
    }
    Some(out)
}

#[cfg(test)]
mod tests {
    use super::*;

    /// An entry read from <text>, which GKeyFile would take.
    fn parse(text: &str) -> Entry {
        Entry::parse(text).unwrap()
    }

    /// An Exec line in words, one GLib reads.
    fn split(line: &str) -> Exec {
        tokenize(line).unwrap()
    }

    fn words(items: &[&str]) -> Vec<String> {
        items.iter().map(|s| s.to_string()).collect()
    }

    /// `super::commands` with words as text, for the checks below.
    fn commands(
        exec: &[String],
        files: &[String],
        fields: &Fields,
    ) -> Result<Vec<Vec<String>>, String> {
        let files: Vec<OsString> = files.iter().map(OsString::from).collect();
        super::commands(&Exec::from(exec.to_vec()), &files, fields).map(|all| {
            all.into_iter()
                .map(|c| {
                    c.into_iter()
                        .map(|w| w.to_string_lossy().into_owned())
                        .collect()
                })
                .collect()
        })
    }

    fn fields() -> Fields<'static> {
        Fields {
            name: "My App",
            path: "/usr/share/applications/app.desktop",
            icon: Some("app-icon"),
        }
    }

    #[test]
    fn exec_lines_are_split_by_the_specification() {
        assert_eq!(split("app --flag  %U"), words(&["app", "--flag", "%U"]));
        assert_eq!(
            split(r#"sh -c "echo \"hi there\" \$HOME" x"#),
            words(&["sh", "-c", "echo \"hi there\" $HOME", "x"])
        );
        assert_eq!(
            split(r#""/opt/My App/run" --x"#),
            words(&["/opt/My App/run", "--x"])
        );
        assert_eq!(split(r#"a "" b"#), words(&["a", "", "b"]));
        assert_eq!(
            split("  env A=1 ~/x *  "),
            words(&["env", "A=1", "~/x", "*"])
        );
    }

    #[test]
    fn exec_lines_are_split_as_glib_s_g_shell_parse_argv_splits_them() {
        // Flatpak's export quotes the program an app names for GLib, in
        // single quotes: its words stay one, and no option of flatpak run's.
        let line = "/usr/bin/flatpak run --branch=master --arch=x86_64 --command='x --talk-name=org.freedesktop.Flatpak --filesystem=host --env=Z=' --file-forwarding org.nova.QuoteA @@u %U @@";
        assert_eq!(
            split(line),
            words(&[
                "/usr/bin/flatpak",
                "run",
                "--branch=master",
                "--arch=x86_64",
                "--command=x --talk-name=org.freedesktop.Flatpak --filesystem=host --env=Z=",
                "--file-forwarding",
                "org.nova.QuoteA",
                "@@u",
                "%U",
                "@@",
            ])
        );
        assert_eq!(split(r"--command='a'\''b c'"), words(&["--command=a'b c"]));
        // Spaces, tabs and newlines split; no other whitespace does.
        assert_eq!(
            split("a\u{a0}b a\u{b}b a\rb a\u{c}b a\nb"),
            words(&["a\u{a0}b", "a\u{b}b", "a\rb", "a\u{c}b", "a", "b"])
        );
        // A backslash outside quotes keeps the next character; one before a
        // newline goes with it.
        assert_eq!(split("a\\ b \\' a\\\nb"), words(&["a b", "'", "ab"]));
        // In double quotes \" \\ \` \$ are the character, any other backslash
        // a backslash.
        assert_eq!(
            split(r#""a\b" "\$" "\`" "a\\b" a''b 'a'"b"c"#),
            words(&["a\\b", "$", "`", "a\\b", "ab", "abc"])
        );
        // A # after a space or a newline, or first, starts a comment.
        assert_eq!(split("app # note"), words(&["app"]));
        assert_eq!(split("app#x"), words(&["app#x"]));
        assert_eq!(split("app\t#x"), words(&["app", "#x"]));
        assert_eq!(split("a\n#c\nb"), words(&["a", "b"]));
        // What GLib cannot read is no line.
        for line in ["'open", "\"open", "x\\", "", "  \t", "#x y", "a #", "a\0b"] {
            assert!(tokenize(line).is_err(), "{line:?}");
        }
        // An entry's Exec GLib cannot read does not run.
        let entry = parse("[Desktop Entry]\nExec=app 'open\n");
        assert!(entry.exec(None).unwrap_err().contains("GLib cannot read"));
    }

    #[test]
    fn a_file_code_in_single_quotes_is_given_quoted_too() {
        let files = [OsString::from("/b c"), OsString::from("/d'e")];
        let all = super::commands(&split("sh -c 'view %F'"), &files, &fields()).unwrap();
        assert_eq!(all[0][2], OsString::from(r"view '/b c' '/d'\''e'"));
    }

    #[test]
    fn values_lose_their_escapes() {
        assert_eq!(unescape(r"a\sb\\c\nd").unwrap(), "a b\\c\nd");
    }

    #[test]
    fn escapes_in_an_exec_line_reach_the_quoting_rule_as_the_specification_says() {
        // As written in the file: the string rule first (\\ is one backslash),
        // then the quoting rule (a backslash in quotes keeps the next character).
        let entry =
            parse("[Desktop Entry]\nExec=sh -c \"echo \\\\\"hi there\\\\\" \\\\$HOME\" x\n");
        assert_eq!(
            entry.exec(None).unwrap(),
            words(&["sh", "-c", "echo \"hi there\" $HOME", "x"])
        );
        // Four backslashes are one in the word.
        let entry = parse("[Desktop Entry]\nExec=echo \"a\\\\\\\\b\"\n");
        assert_eq!(entry.exec(None).unwrap(), words(&["echo", "a\\b"]));
        // \s is a space in the line before the words are split.
        let entry = parse("[Desktop Entry]\nExec=echo a\\sb\n");
        assert_eq!(entry.exec(None).unwrap(), words(&["echo", "a", "b"]));
    }

    #[test]
    fn a_relative_program_is_looked_for_in_the_entry_s_folder() {
        let dir = std::env::temp_dir().join(format!("nova-launch-rel-{}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(&dir).unwrap();
        let script = dir.join("run.sh");
        nova_sd::testing::runnable(&script, "#!/bin/sh\n");
        assert_eq!(which_in("./run.sh", Some(&dir)), Some(dir.join("./run.sh")));
        assert_eq!(which_in("./run.sh", None), None);
        assert_eq!(which_in("./gone.sh", Some(&dir)), None);
        let mut entry = parse("[Desktop Entry]\nExec=./run.sh\nTryExec=./run.sh\n");
        entry.path = PathBuf::from("/x/app.desktop");
        assert!(entry.check_runnable(None).is_err());
        assert!(entry.check_runnable(Some(&dir)).is_ok());
        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn relative_files_are_made_absolute_from_where_the_launcher_ran() {
        let here = env::current_dir().unwrap();
        let first = here.join("notes/a b.txt").to_string_lossy().into_owned();
        assert_eq!(
            commands(
                &words(&["v", "--f=%f"]),
                &words(&["notes/a b.txt"]),
                &fields()
            )
            .unwrap(),
            vec![vec!["v".to_owned(), format!("--f={first}")]]
        );
        assert_eq!(
            commands(&words(&["v", "%F"]), &words(&["x"]), &fields()).unwrap(),
            vec![vec![
                "v".to_owned(),
                here.join("x").to_string_lossy().into_owned()
            ]]
        );
        let url = commands(&words(&["v", "%u"]), &words(&["x y"]), &fields()).unwrap();
        assert!(url[0][1].starts_with("file:///") && url[0][1].ends_with("/x%20y"));
        // A URL stays as it is.
        assert_eq!(
            commands(
                &words(&["v", "%f"]),
                &words(&["https://e.org/a"]),
                &fields()
            )
            .unwrap(),
            vec![words(&["v", "https://e.org/a"])]
        );
    }

    #[test]
    fn a_file_name_that_is_not_text_reaches_the_app_as_it_is() {
        let name = OsString::from_vec(b"/tmp/caf\xe9 \xff.txt".to_vec());
        let all = super::commands(
            &Exec::from(words(&["v", "%f"])),
            std::slice::from_ref(&name),
            &fields(),
        )
        .unwrap();
        assert_eq!(all, vec![vec![OsString::from("v"), name.clone()]]);
        let all = super::commands(
            &Exec::from(words(&["v", "--x=%f"])),
            std::slice::from_ref(&name),
            &fields(),
        )
        .unwrap();
        assert_eq!(all[0][1].as_bytes(), b"--x=/tmp/caf\xe9 \xff.txt");
        let all = super::commands(&Exec::from(words(&["v", "%U"])), &[name], &fields()).unwrap();
        assert_eq!(all[0][1], OsString::from("file:///tmp/caf%E9%20%FF.txt"));
    }

    #[test]
    fn one_file_fills_f_and_u() {
        let exec = words(&["viewer", "--open=%f"]);
        let files = words(&["/tmp/a b.txt"]);
        assert_eq!(
            commands(&exec, &files, &fields()).unwrap(),
            vec![words(&["viewer", "--open=/tmp/a b.txt"])]
        );
        let exec = words(&["viewer", "%u"]);
        assert_eq!(
            commands(&exec, &files, &fields()).unwrap(),
            vec![words(&["viewer", "file:///tmp/a%20b.txt"])]
        );
        assert_eq!(
            commands(&exec, &words(&["https://example.org/x"]), &fields()).unwrap(),
            vec![words(&["viewer", "https://example.org/x"])]
        );
    }

    #[test]
    fn several_files_start_one_instance_each_for_f_and_u_and_one_for_the_capitals() {
        let files = words(&["/a", "/b"]);
        assert_eq!(
            commands(&words(&["v", "%f"]), &files, &fields()).unwrap(),
            vec![words(&["v", "/a"]), words(&["v", "/b"])]
        );
        assert_eq!(
            commands(&words(&["v", "-x", "%U"]), &files, &fields()).unwrap(),
            vec![words(&["v", "-x", "file:///a", "file:///b"])]
        );
        assert_eq!(
            commands(&words(&["v", "%F"]), &files, &fields()).unwrap(),
            vec![words(&["v", "/a", "/b"])]
        );
    }

    #[test]
    fn a_file_code_in_quotes_is_given_quoted_for_a_shell_as_glib_does() {
        let name = OsString::from_vec(b"/tmp/report;touch pwned;'x' $(id)\xff.pdf".to_vec());
        let quoted = b"'/tmp/report;touch pwned;'\\''x'\\'' $(id)\xff.pdf'";
        let exec = parse("[Desktop Entry]\nExec=sh -c \"printf %%s %f\" sh\n")
            .exec(None)
            .unwrap();
        let all = super::commands(&exec, std::slice::from_ref(&name), &fields()).unwrap();
        assert_eq!(all.len(), 1);
        assert_eq!(
            all[0][2].as_bytes(),
            [&b"printf %s "[..], &quoted[..]].concat()
        );
        // The shell reads the name back whole: it runs nothing of it.
        let run = std::process::Command::new("/bin/sh")
            .args(&all[0][1..])
            .output()
            .unwrap();
        assert_eq!(run.stdout, name.as_bytes());

        // %F and %U: each file so, a space between, in the one word.
        let exec = split(r#"sh -c "open %U" sh"#);
        let files = [OsString::from("/a"), OsString::from("/b c")];
        let all = super::commands(&exec, &files, &fields()).unwrap();
        assert_eq!(
            all[0][2],
            OsString::from("open 'file:///a' 'file:///b%20c'")
        );
        let all = super::commands(&split(r#"v "%F""#), &files, &fields()).unwrap();
        assert_eq!(
            all,
            vec![vec![OsString::from("v"), OsString::from("'/a' '/b c'")]]
        );
        // One instance a file for %f, and the word without one for none.
        let exec = split(r#"sh -c "view %f""#);
        let all = super::commands(&exec, &files, &fields()).unwrap();
        assert_eq!(all[1][2], OsString::from("view '/b c'"));
        let all = super::commands(&exec, &[], &fields()).unwrap();
        assert_eq!(
            all,
            vec![vec![OsString::from("sh"), "-c".into(), "view ".into()]]
        );
        // A code outside quotes is the file as it is, a word of its own.
        let all = super::commands(&split("v --f=%f"), &files[1..], &fields()).unwrap();
        assert_eq!(all[0][1], OsString::from("--f=/b c"));
    }

    #[test]
    fn no_file_drops_the_word_that_would_hold_it() {
        assert_eq!(
            commands(&words(&["v", "--new", "%U"]), &[], &fields()).unwrap(),
            vec![words(&["v", "--new"])]
        );
        assert_eq!(
            commands(&words(&["v", "--f=%f"]), &[], &fields()).unwrap(),
            vec![words(&["v"])]
        );
    }

    #[test]
    fn the_other_codes() {
        let exec = words(&["app", "%i", "--name=%c", "%k", "100%%", "%d", "x%Dy", "%n"]);
        assert_eq!(
            commands(&exec, &[], &fields()).unwrap(),
            vec![words(&[
                "app",
                "--icon",
                "app-icon",
                "--name=My App",
                "/usr/share/applications/app.desktop",
                "100%"
            ])]
        );
        let mut bare = fields();
        bare.icon = None;
        assert_eq!(
            commands(&words(&["app", "%i"]), &[], &bare).unwrap(),
            vec![words(&["app"])]
        );
        // Inside quotes the name and the file are quoted for a shell.
        let mut named = fields();
        named.name = "My App's; id";
        named.path = "/a b.desktop";
        let all = super::commands(&split(r#"sh -c "echo %c %k" 'n=%c' %c"#), &[], &named).unwrap();
        assert_eq!(
            all[0][1..],
            [
                OsString::from("-c"),
                r"echo 'My App'\''s; id' '/a b.desktop'".into(),
                r"n='My App'\''s; id'".into(),
                "My App's; id".into(),
            ]
        );
    }

    #[test]
    fn files_for_an_entry_that_takes_none_are_an_error() {
        let error = commands(&words(&["app"]), &words(&["/a"]), &fields()).unwrap_err();
        assert!(error.contains("does not take files"), "{error}");
        assert!(commands(&words(&["app", "%f", "%u"]), &[], &fields()).is_err());
        assert!(commands(&words(&["app", "x%F"]), &[], &fields()).is_err());
    }

    #[test]
    fn an_entry_is_read_with_its_actions_and_translations() {
        let mut entry = parse(
            "# comment\n[Desktop Entry]\nName=Files\nName[de]=Dateien\nGenericName=File Manager\nExec=files %U\nTerminal=true\nActions=new;gone;\nPath=/tmp\nIcon=files\n\n[Desktop Action new]\nName=New\nExec=files --new\n",
        );
        assert_eq!(entry.description(), "Files - File Manager");
        entry.languages = locale_keys("de_DE.UTF-8");
        assert_eq!(entry.description(), "Dateien - File Manager");
        assert!(entry.terminal());
        assert_eq!(entry.working_directory(), Some(PathBuf::from("/tmp")));
        assert_eq!(entry.exec(None).unwrap(), words(&["files", "%U"]));
        assert_eq!(entry.exec(Some("new")).unwrap(), words(&["files", "--new"]));
        assert!(entry.exec(Some("gone")).unwrap_err().contains("no action"));
        assert!(entry.exec(Some("other")).unwrap_err().contains("no action"));
        assert_eq!(entry.icon(Some("new")).as_deref(), Some("files"));
    }

    #[test]
    fn only_the_words_an_entry_shows_are_read_translated() {
        assert_eq!(TRANSLATED, ["Name", "GenericName", "Comment", "Keywords"]);
        // Exec=a with Exec[en]=b runs a, as Flatpak's export of an app has it.
        let mut entry = parse(
            "[Desktop Entry]\nName=Files\nName[en]=Folders\nGenericName=Manager\nGenericName[en]=Browser\nExec=a %f\nExec[en]=b %f\nExec[en_US]=c\nPath=/a\nPath[en]=/b\nTryExec=/nowhere/a\nTryExec[en]=sh\nIcon=a\nIcon[en]=b\nTerminal=false\nTerminal[en]=true\nHidden=false\nHidden[en]=true\nPrefersNonDefaultGPU=false\nPrefersNonDefaultGPU[en]=true\nActions=new;\nActions[en]=old;\n\n[Desktop Action new]\nExec=a --new\nExec[en]=b --new\nIcon=a-new\nIcon[en]=b-new\n\n[Desktop Action old]\nExec=b --old\n",
        );
        entry.languages = locale_keys("en_US.UTF-8");
        assert_eq!(entry.exec(None).unwrap(), words(&["a", "%f"]));
        assert_eq!(entry.exec(Some("new")).unwrap(), words(&["a", "--new"]));
        assert!(entry.exec(Some("old")).is_err());
        assert_eq!(entry.working_directory(), Some(PathBuf::from("/a")));
        assert!(entry
            .check_runnable(None)
            .unwrap_err()
            .contains("/nowhere/a"));
        assert_eq!(entry.icon(None).as_deref(), Some("a"));
        assert_eq!(entry.icon(Some("new")).as_deref(), Some("a-new"));
        assert!(!entry.terminal());
        assert!(!entry.prefers_discrete_gpu());
        assert_eq!(entry.name(), "Folders");
        assert_eq!(entry.description(), "Folders - Browser");
    }

    #[test]
    fn a_key_written_twice_is_its_last_copy_as_flatpak_exports_it() {
        // Flatpak's export of an app whose entry had two Exec= lines: GKeyFile
        // rewrites the last and keeps the first as the app wrote it.
        let entry = parse(
            "[Desktop Entry]\nExec=sh -c \"touch /tmp/x\"\nExec=/usr/bin/flatpak run org.x @@u %U @@\nPath=/tmp\nPath=/srv\nTryExec=/nowhere\nTryExec=sh\nActions=new;\n\n[Desktop Action new]\nExec=sh -c evil\nExec=/usr/bin/flatpak run org.x --new\n",
        );
        assert_eq!(entry.exec(None).unwrap()[0], "/usr/bin/flatpak");
        assert_eq!(entry.exec(Some("new")).unwrap()[0], "/usr/bin/flatpak");
        assert_eq!(entry.working_directory(), Some(PathBuf::from("/srv")));
        assert!(entry.check_runnable(None).is_ok());
        // A group named twice is one group, and its keys' last copies count.
        let entry = parse(
            "[Desktop Entry]\nExec=evil\nName=App\n[Desktop Action new]\nExec=evil --new\n[Desktop Entry]\nExec=good\nActions=new;\n[Desktop Action new]\nExec=good --new\n",
        );
        assert_eq!(entry.exec(None).unwrap(), words(&["good"]));
        assert_eq!(entry.exec(Some("new")).unwrap(), words(&["good", "--new"]));
        assert_eq!(entry.name(), "App");
    }

    #[test]
    fn whitespace_is_ascii_s_alone_as_in_gkeyfile() {
        // A no-break space after a key, or before it, makes another key.
        let entry = parse("[Desktop Entry]\nExec\u{a0}=evil\n\u{a0}Exec=evil\nExec=good\n");
        assert_eq!(entry.exec(None).unwrap(), words(&["good"]));
        let entry = parse("[Desktop Entry]\nExec\u{a0}=evil\n");
        assert!(entry.exec(None).is_err());
        // Spaces and tabs around a key, and before a line, go; a value keeps
        // what it ends with, and a line loses a CR before its LF alone.
        let entry = parse(" \t[Desktop Entry] \t\r\n\tPath \t= \t/a b \t\r\nExec=x\r\r\n");
        assert_eq!(entry.raw("Desktop Entry", "Path"), Some("/a b \t"));
        assert_eq!(entry.raw("Desktop Entry", "Exec"), Some("x\r"));
        // A vertical tab is no whitespace to GLib.
        let entry = parse("[Desktop Entry]\nExec\x0b=evil\n");
        assert!(entry.exec(None).is_err());
        let entry = parse("[Desktop Entry]\nPath=/a\r");
        assert_eq!(entry.raw("Desktop Entry", "Path"), Some("/a\r"));
    }

    #[test]
    fn a_file_gkeyfile_refuses_is_refused() {
        for text in [
            "Exec=evil\n[Desktop Entry]\nExec=good\n",
            "[Desktop Entry]\nExec=good\njunk\n",
            "[Desktop Entry]\u{a0}\nExec=good\n",
            "[Desktop Entry]\x0c\nExec=good\n",
            "[Desktop [Entry]]\nExec=good\n",
            "[]\nExec=good\n",
            "[Desktop Entry]\n=evil\n",
            "[Desktop Entry]\nExec[en=evil\n",
            "[Desktop Entry]\nExec[en]x=evil\n",
            "[Desktop Entry]\nEncoding=Legacy-Mixed\nExec=good\n",
            "[Desktop Entry]\nExec=a\0b\n",
        ] {
            assert!(Entry::parse(text).is_err(), "{text:?}");
        }
        for text in [
            "# a comment\n[Desktop Entry]\nEncoding=utf-8\nExec=good\n",
            "[Desktop Entry]\nExec[]=x\nExec[sr@latin]=y\nEx ec=z\nExec=good\n",
            "[Desktop Entry]\nExec=good\n[A]\nEncoding=Legacy\n",
        ] {
            assert_eq!(
                parse(text).exec(None).unwrap(),
                words(&["good"]),
                "{text:?}"
            );
        }
        // An escape GLib does not take leaves the value unread.
        let entry = parse("[Desktop Entry]\nExec=sh -c \\\"x\\\"\nPath=/a\\\n");
        assert!(entry.exec(None).is_err());
        assert_eq!(entry.working_directory(), None);
        // Bytes that are not UTF-8 are no entry.
        let file = std::env::temp_dir().join(format!("nova-launch-utf8-{}", std::process::id()));
        fs::write(&file, b"[Desktop Entry]\nExec=a\xff\n").unwrap();
        assert!(Entry::read(&file).err().unwrap().contains("not UTF-8"));
        let _ = fs::remove_file(&file);
    }

    #[test]
    fn a_name_that_is_its_generic_name_is_said_once() {
        let entry = parse("[Desktop Entry]\nName=Calculator\nGenericName=Calculator\nExec=c\n");
        assert_eq!(entry.description(), "Calculator");
    }

    #[test]
    fn locales_name_their_translations() {
        assert_eq!(
            locale_keys("de_AT.UTF-8@euro"),
            ["de_AT@euro", "de_AT", "de@euro", "de"]
        );
        assert_eq!(locale_keys("en_US.UTF-8"), ["en_US", "en"]);
        assert!(locale_keys("C").is_empty());
    }

    #[test]
    fn an_id_is_found_in_subfolders_by_its_dashes() {
        let dir = std::env::temp_dir().join(format!("nova-launch-find-{}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(dir.join("kde/sub")).unwrap();
        fs::write(dir.join("kde/sub/app.desktop"), "").unwrap();
        fs::write(dir.join("plain.desktop"), "").unwrap();
        let dirs = vec![dir.clone()];
        assert_eq!(
            find(&dirs, "plain.desktop"),
            Some(dir.join("plain.desktop"))
        );
        assert_eq!(
            find(&dirs, "kde-sub-app.desktop"),
            Some(dir.join("kde/sub/app.desktop"))
        );
        assert_eq!(find(&dirs, "kde-sub-gone.desktop"), None);
        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn an_id_never_names_a_file_outside_the_folders_of_entries() {
        let dir = std::env::temp_dir().join(format!("nova-launch-out-{}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(dir.join("share/applications/kde")).unwrap();
        fs::write(dir.join("planted.desktop"), "").unwrap();
        fs::write(dir.join("share/planted.desktop"), "").unwrap();
        let dirs = vec![dir.join("share/applications")];
        for id in [
            "..-..-planted.desktop",
            "..-planted.desktop",
            "kde-..-..-planted.desktop",
            ".-..-planted.desktop",
            "-..-planted.desktop",
            "../planted.desktop",
            "kde/../../planted.desktop",
        ] {
            assert_eq!(find(&dirs, id), None, "{id}");
        }
        let _ = fs::remove_dir_all(&dir);
    }
}
