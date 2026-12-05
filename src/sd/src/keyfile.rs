//! Key files, desktop entries most of all, read as GLib's GKeyFile reads
//! them, and an entry's Exec split into words as GLib's g_shell_parse_argv
//! splits it (tokenize), for nova-launch, which runs an entry's Exec, and
//! nova-sessiond, which tells apps by their entries (crash.rs, trayquit.rs).
//!
//! Flatpak exports an app's entry through GKeyFile, and so does the portal's
//! DynamicLauncher: Flatpak rewrites only the last copy of Exec= in each
//! group and keeps any copy before it as the app wrote it, so a reader that
//! took the first ran, or took the app for, the app's own command on the
//! host; and it writes the program an app names in single quotes for GLib's
//! split. Whatever reads an entry, or splits its Exec, does it here.

/// A key file: its groups, each with its keys in order, a group named twice
/// being one group, and the last copy of a key the one that counts. Names
/// and values are the bytes written: GKeyFile takes a file whatever bytes
/// are in it, and refuses a value that is not UTF-8 only when it is read as
/// a string.
pub struct KeyFile {
    groups: Vec<Group>,
}

/// A group's name, and its keys with their values in order.
type Group = (Vec<u8>, Vec<(Vec<u8>, Vec<u8>)>);

impl KeyFile {
    /// <data> read line by line as GKeyFile reads it (g_key_file_parse_line),
    /// or what makes GKeyFile refuse it: a line that is no group, key or
    /// comment, a key before any group, a name it does not take, an Encoding
    /// other than UTF-8, a NUL. A byte that is not UTF-8 refuses nothing but
    /// its value, as string() reads it (a legacy entry's Latin-1 Comment[fr]
    /// leaves its Exec as it is). Whitespace is ASCII's alone (space, tab, CR,
    /// LF and form feed): a key "Exec" with a no-break space after it is
    /// another key. A line ends at LF, and at a CR before it; it loses the
    /// whitespace it starts with, a key the whitespace before its "=", a
    /// value the whitespace after it. A value keeps what it ends with.
    pub fn parse(data: &[u8]) -> Result<KeyFile, String> {
        let text = |bytes: &[u8]| String::from_utf8_lossy(bytes).into_owned();
        if data.contains(&0) {
            return Err("it holds a NUL".into());
        }
        let mut groups: Vec<Group> = Vec::new();
        let mut current: Option<usize> = None;
        for line in data.split_inclusive(|&b| b == b'\n') {
            let line = match line.strip_suffix(b"\n") {
                Some(line) => line.strip_suffix(b"\r").unwrap_or(line),
                None => line,
            };
            let line = trim_start(line);
            if line.is_empty() || line[0] == b'#' {
                continue;
            }
            if let Some(name) = group_line(line) {
                if !is_group_name(name) {
                    return Err(format!("{} is not the name of a group", text(name)));
                }
                current = Some(match groups.iter().position(|(n, _)| n == name) {
                    Some(at) => at,
                    None => {
                        groups.push((name.to_owned(), Vec::new()));
                        groups.len() - 1
                    }
                });
            } else if let Some(eq) = line.iter().position(|&b| b == b'=').filter(|&eq| eq > 0) {
                let key = trim_end(&line[..eq]);
                if !is_key_name(key) {
                    return Err(format!("{} is not the name of a key", text(key)));
                }
                let at = current.ok_or("it does not start with a group")?;
                let value = trim_start(&line[eq + 1..]);
                if at == 0 && key == b"Encoding" && !value.eq_ignore_ascii_case(b"UTF-8") {
                    return Err(format!("its encoding is {}", text(value)));
                }
                groups[at].1.push((key.to_owned(), value.to_owned()));
            } else {
                return Err(format!(
                    "the line {} is no group, key or comment",
                    text(line)
                ));
            }
        }
        Ok(KeyFile { groups })
    }

    /// The file at <path> read so, none when it cannot be read or GKeyFile
    /// would refuse it.
    pub fn read(path: &std::path::Path) -> Option<KeyFile> {
        KeyFile::parse(&std::fs::read(path).ok()?).ok()
    }

    /// <key> of <group>, the bytes written: its last copy, as in GKeyFile
    /// (g_key_file_get_value).
    pub fn raw(&self, group: &str, key: &str) -> Option<&[u8]> {
        self.groups
            .iter()
            .find(|(name, _)| name == group.as_bytes())?
            .1
            .iter()
            .rev()
            .find(|(k, _)| k == key.as_bytes())
            .map(|(_, v)| v.as_slice())
    }

    /// <key> of <group> as g_key_file_get_string gives it: UTF-8, its
    /// escapes undone; none for a value that is not UTF-8, or has an escape
    /// GLib does not take.
    pub fn string(&self, group: &str, key: &str) -> Option<String> {
        std::str::from_utf8(self.raw(group, key)?)
            .ok()
            .and_then(unescape)
    }

    /// Whether a group of that name is in the file.
    pub fn has_group(&self, group: &str) -> bool {
        self.groups.iter().any(|(name, _)| name == group.as_bytes())
    }
}

/// <bytes> without the ASCII whitespace they start with.
fn trim_start(bytes: &[u8]) -> &[u8] {
    let at = bytes
        .iter()
        .position(|b| !b.is_ascii_whitespace())
        .unwrap_or(bytes.len());
    &bytes[at..]
}

/// <bytes> without the ASCII whitespace they end with.
fn trim_end(bytes: &[u8]) -> &[u8] {
    let end = bytes
        .iter()
        .rposition(|b| !b.is_ascii_whitespace())
        .map_or(0, |at| at + 1);
    &bytes[..end]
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

/// An Exec line in words, and where in each a "%" was written inside
/// quotes: a field code there is part of a longer text (sh -c "view %f"),
/// and nova-launch puts its value in quoted for a shell.
#[derive(Debug)]
pub struct Exec {
    words: Vec<String>,
    /// For each word, the byte offsets in it of the "%"s written in quotes.
    quoted: Vec<Vec<usize>>,
}

impl Exec {
    /// The byte offsets in word <at> of the "%"s written in quotes.
    pub fn quoted(&self, at: usize) -> &[usize] {
        self.quoted.get(at).map_or(&[], Vec::as_slice)
    }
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

/// The name of the group a line opens, as GKeyFile takes one: "[" and the
/// name up to the first "]", with nothing after it but spaces and tabs.
fn group_line(line: &[u8]) -> Option<&[u8]> {
    let rest = line.strip_prefix(b"[")?;
    let end = rest.iter().position(|&b| b == b']')?;
    rest[end + 1..]
        .iter()
        .all(|&b| b == b' ' || b == b'\t')
        .then_some(&rest[..end])
}

/// A group's name GKeyFile takes (g_key_file_is_group_name): not empty, with
/// no "[", "]" or ASCII control character in it.
fn is_group_name(name: &[u8]) -> bool {
    !name.is_empty()
        && !name
            .iter()
            .any(|&b| b == b'[' || b == b']' || b.is_ascii_control())
}

/// A key's name GKeyFile takes (g_key_file_is_key_name): a name with no "=",
/// "[" or "]" in it that neither starts nor ends with a space, its bytes
/// any others, and then maybe a locale in brackets ending it, of letters and
/// digits (UTF-8's, as g_unichar_isalnum takes them), "-", "_", "." and "@".
fn is_key_name(key: &[u8]) -> bool {
    let (name, locale) = match key.iter().position(|&b| b == b'[' || b == b']') {
        Some(at) => (&key[..at], Some(&key[at..])),
        None => (key, None),
    };
    if name.is_empty() || name.starts_with(b" ") || name.ends_with(b" ") || name.contains(&b'=') {
        return false;
    }
    match locale {
        None => true,
        Some(locale) => locale
            .strip_prefix(b"[")
            .and_then(|l| l.strip_suffix(b"]"))
            .and_then(|l| std::str::from_utf8(l).ok())
            .is_some_and(|l| l.chars().all(|c| c.is_alphanumeric() || "-_.@".contains(c))),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn bytes_that_are_not_utf8_refuse_their_value_alone() {
        // As GLib: the file loads, g_key_file_get_value gives the bytes and
        // g_key_file_get_string refuses them.
        let file =
            KeyFile::parse(b"[Desktop Entry]\nComment[fr]=Caf\xe9\nName=Tool\n# \xff\n").unwrap();
        assert_eq!(
            file.raw("Desktop Entry", "Comment[fr]"),
            Some(&b"Caf\xe9"[..])
        );
        assert_eq!(file.string("Desktop Entry", "Comment[fr]"), None);
        assert_eq!(
            file.string("Desktop Entry", "Name").as_deref(),
            Some("Tool")
        );
        // Before its escapes are undone: an escaped byte is no better.
        let file = KeyFile::parse(b"[A]\nK=a\\\xe9\nL=\xed\xa0\x80\n").unwrap();
        assert_eq!(file.string("A", "K"), None);
        assert_eq!(file.string("A", "L"), None);
        // In a group's or key's name GLib takes such bytes.
        let file = KeyFile::parse(b"[Gr\xe9]\nK\xe9y=1\n").unwrap();
        assert!(file.groups[0].0 == b"Gr\xe9" && file.groups[0].1[0].0 == b"K\xe9y");
    }

    #[test]
    fn what_gkeyfile_refuses_in_bytes_is_refused() {
        for data in [
            &b"[Desktop Entry]\nName[x\xe9]=1\n"[..],
            b"\xef\xbb\xbf[Desktop Entry]\nExec=a\n",
            b"[Desktop Entry]\nEncoding=UTF-8\xe9\n",
            b"[Desktop Entry]\nExec=a\0\n",
            b"[Desktop Entry]\n\xe9\n",
        ] {
            assert!(KeyFile::parse(data).is_err(), "{data:?}");
        }
    }

    /// An Exec line in words, one GLib reads.
    fn split(line: &str) -> Exec {
        tokenize(line).unwrap()
    }

    fn words(items: &[&str]) -> Vec<String> {
        items.iter().map(|s| s.to_string()).collect()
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
    }
}
