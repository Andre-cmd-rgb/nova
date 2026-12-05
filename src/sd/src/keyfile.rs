//! Key files, desktop entries most of all, read as GLib's GKeyFile reads
//! them, for nova-launch, which runs an entry's Exec, and nova-sessiond,
//! which tells apps by their entries (crash.rs, trayquit.rs).
//!
//! Flatpak exports an app's entry through GKeyFile, and so does the portal's
//! DynamicLauncher: Flatpak rewrites only the last copy of Exec= in each
//! group and keeps any copy before it as the app wrote it, so a reader that
//! took the first ran, or took the app for, the app's own command on the
//! host. Whatever reads an entry reads it here.

/// A key file: its groups, each with its keys in order, a group named twice
/// being one group, and the last copy of a key the one that counts.
pub struct KeyFile {
    groups: Vec<(String, Vec<(String, String)>)>,
}

impl KeyFile {
    /// <text> read line by line as GKeyFile reads it (g_key_file_parse_line),
    /// or what makes GKeyFile refuse it: a line that is no group, key or
    /// comment, a key before any group, a name it does not take, an Encoding
    /// other than UTF-8, a NUL. Whitespace is ASCII's alone (space, tab, CR,
    /// LF and form feed): a key "Exec" with a no-break space after it is
    /// another key. A line ends at LF, and at a CR before it; it loses the
    /// whitespace it starts with, a key the whitespace before its "=", a
    /// value the whitespace after it. A value keeps what it ends with.
    pub fn parse(text: &str) -> Result<KeyFile, String> {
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
        Ok(KeyFile { groups })
    }

    /// The file at <path> read so, none when it cannot be read, is not UTF-8
    /// text or GKeyFile would refuse it.
    pub fn read(path: &std::path::Path) -> Option<KeyFile> {
        let text = std::fs::read_to_string(path).ok()?;
        KeyFile::parse(&text).ok()
    }

    /// <key> of <group>, as written: its last copy, as in GKeyFile.
    pub fn raw(&self, group: &str, key: &str) -> Option<&str> {
        self.groups
            .iter()
            .find(|(name, _)| name == group)?
            .1
            .iter()
            .rev()
            .find(|(k, _)| k == key)
            .map(|(_, v)| v.as_str())
    }

    /// <key> of <group> with its escapes undone, as g_key_file_get_string
    /// gives it: none for one with an escape GLib does not take.
    pub fn string(&self, group: &str, key: &str) -> Option<String> {
        self.raw(group, key).and_then(unescape)
    }

    /// Whether a group of that name is in the file.
    pub fn has_group(&self, group: &str) -> bool {
        self.groups.iter().any(|(name, _)| name == group)
    }
}

/// A value with its escapes undone, as GLib's g_key_file_get_string undoes
/// them: \s is a space, \n, \t and \r what they say, \\ a backslash. Any
/// other escape, or a backslash at the end, makes it none: GLib reads no
/// value there. (In an Exec line the quoting rule comes after this one, so a
/// \" for it is written \\" in the file.)
pub fn unescape(value: &str) -> Option<String> {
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
