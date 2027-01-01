//! What an app is called, by the name of the file it came in. nova-sessiond
//! has this file too (download.rs), so that its card and the menu agree.

/// Whether <word> is a version, or says what computer the file is for.
pub fn extra(word: &str) -> bool {
    let word = word.to_lowercase();
    let version = word.strip_prefix('v').unwrap_or(&word);
    version.starts_with(|c: char| c.is_ascii_digit())
        || [
            "x86", "x64", "amd64", "aarch64", "arm64", "linux", "latest", "stable",
        ]
        .iter()
        .any(|start| word.starts_with(start))
}

/// "krita-5.2.2-x86_64" is Krita: the words before the first extra() one.
pub fn app(stem: &str) -> String {
    let words: Vec<&str> = stem
        .split(['-', '_', ' '])
        .filter(|word| !word.is_empty())
        .collect();
    let plain = words.iter().take_while(|word| !extra(word)).count();
    let name = if plain > 0 {
        words[..plain].join(" ")
    } else {
        stem.to_owned()
    };
    let mut chars = name.chars();
    chars.next().map_or_else(String::new, |first| {
        first.to_uppercase().chain(chars).collect()
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn an_app_is_called_what_it_is() {
        assert_eq!(app("Obsidian-1.5.3"), "Obsidian");
        assert_eq!(app("LM_Studio-linux-x64"), "LM Studio");
        assert_eq!(app("krita-5.2.2-x86_64"), "Krita");
        assert_eq!(app("7zip"), "7zip");
    }
}
