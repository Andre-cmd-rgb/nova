//! Hearing it while it is said: which words are settled.
//!
//! The recording is heard again and again from where the text not yet settled
//! starts. A sentence settles once words follow it and the hearing before
//! heard it the same. Parakeet hears a piece of speech alone as a whole
//! sentence, full stop and all, so a pause to think in mid-sentence gives
//! "I come at." and then, heard with what follows, "I come at five": the two
//! disagree, and nothing settles until the sentence has truly ended.
//!
//! What settles is not heard again: the recording is cut in the pause after
//! it, so that however long the dictation, its end has only the last sentence
//! or two to hear.

use crate::engine::Token;

/// How long the part not yet settled grows, in seconds, before a comma will
/// do as well as a sentence's end.
const SOFT_AFTER: f64 = 25.0;
/// The shortest pause after a mark that makes it an end: "3.5" has none.
const END_PAUSE: f64 = 0.12;
/// The furthest after a word the recording is cut. A longer gap may be
/// speech Parakeet skipped, which the next hearing is to hear.
const CUT_AFTER: f64 = 0.3;

/// A full stop after these is not a sentence's end.
const ABBREVIATIONS: [&str; 16] = [
    "dr", "mr", "mrs", "ms", "st", "prof", "jr", "sr", "vs", "etc", "sig", "dott", "ing", "avv",
    "geom", "rag",
];

/// A word with its marks, and where it is in the recording, in seconds.
#[derive(Debug, Clone, PartialEq)]
pub struct Word {
    pub text: String,
    pub start: f64,
    pub end: f64,
}

/// What one hearing heard.
#[derive(Debug, Clone, PartialEq, Default)]
pub struct Look {
    pub words: Vec<Word>,
    /// The second it heard up to.
    pub end: f64,
    /// Where Parakeet skipped speech: how many words come before it, and the
    /// second the voice went on at.
    pub skip: Option<(usize, f64)>,
}

/// How good a place to cut the recording at the end of a word is.
#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord)]
pub enum End {
    Word,
    Clause,
    Sentence,
}

impl Look {
    /// The words of <tokens>, which <at> gives the second of (a token's
    /// time, and whether it is an end).
    pub fn new(tokens: &[Token], end: f64, at: impl Fn(i64, bool) -> f64) -> Look {
        let mut words: Vec<Word> = Vec::new();
        for token in tokens {
            let (piece, starts) = match token.text.strip_prefix('\u{2581}') {
                Some(piece) => (piece, true),
                None => (token.text.as_str(), words.is_empty()),
            };
            if starts {
                words.push(Word {
                    text: String::new(),
                    start: at(token.start, false),
                    end: 0.0,
                });
            }
            if let Some(word) = words.last_mut() {
                word.text.push_str(piece);
                word.end = at(token.end, true).max(word.start);
            }
        }
        words.retain(|w| !w.text.is_empty());
        Look {
            words,
            end,
            skip: None,
        }
    }

    /// Where to cut the recording after its first <n> words: the middle of
    /// the pause there, and before any speech that was skipped.
    pub fn cut(&self, n: usize) -> f64 {
        let end = self.words[n - 1].end;
        let next = match self.skip {
            Some((before, voice)) if before == n => voice,
            _ => self.words.get(n).map_or(self.end, |w| w.start),
        };
        end + ((next - end) / 2.0).clamp(0.0, CUT_AFTER)
    }

    /// What its first <n> words end, where more follow.
    pub fn ends(&self, n: usize) -> End {
        let word = &self.words[n - 1];
        let pause = self.words.get(n).map_or(0.0, |next| next.start - word.end);
        if pause < END_PAUSE - 1e-6 {
            return End::Word;
        }
        let text = word.text.as_str();
        if text.ends_with([',', '…']) || text.ends_with("...") {
            End::Clause
        } else if text.ends_with(['?', '!'])
            || text.ends_with('.') && !ABBREVIATIONS.contains(&bare(text).as_str())
        {
            End::Sentence
        } else {
            End::Word
        }
    }
}

/// What has been heard so far.
#[derive(Debug, Clone, PartialEq, Default)]
pub struct Heard {
    /// The settled text.
    pub text: String,
    /// The second of the recording where it ends and the next hearing starts.
    pub from: f64,
    /// The newest hearing's words after it, which the next is to agree with.
    pub newest: Vec<Word>,
    /// The second the newest hearing heard up to.
    pub until: f64,
}

impl Heard {
    /// Takes in a hearing from <self.from>: what it and the one before heard
    /// the same settles, up to the last sentence's end.
    pub fn settle(&mut self, look: Look) {
        let agreed = look
            .words
            .iter()
            .zip(&self.newest)
            .take_while(|(a, b)| same_word(&a.text, &b.text))
            .count()
            .min(look.skip.map_or(usize::MAX, |(before, _)| before));
        let enough = if look.end - self.from >= SOFT_AFTER {
            End::Clause
        } else {
            End::Sentence
        };
        let keep = (1..=agreed).rev().find(|&n| look.ends(n) >= enough);
        self.until = look.end;
        match keep {
            Some(n) => self.take(&look, n, look.cut(n)),
            None => self.newest = look.words,
        }
    }

    /// Settles <look>'s first <n> words, and cuts the recording at <at>.
    pub fn take(&mut self, look: &Look, n: usize, at: f64) {
        self.text = join(&self.text, &said(&look.words[..n]));
        self.newest = look.words[n..].to_vec();
        self.from = at;
    }

    /// Whether the newest hearing heard all that was said: the last sound was
    /// at <sound_at>, well before that hearing's end.
    pub fn heard_all(&self, sound_at: f64) -> bool {
        sound_at + 0.4 < self.until
    }

    /// The settled text and the newest words after it.
    pub fn words(&self) -> String {
        join(&self.text, &said(&self.newest))
    }
}

pub fn said(words: &[Word]) -> String {
    let words: Vec<&str> = words.iter().map(|w| w.text.as_str()).collect();
    words.join(" ")
}

/// A word as compared: lower case, without the marks around it.
pub fn bare(word: &str) -> String {
    word.trim_matches(is_mark).to_lowercase()
}

/// The marks a word can carry before or after it.
pub fn is_mark(c: char) -> bool {
    ".,!?;:…\"“”'‘’«»()[]¿¡-".contains(c)
}

/// Whether two hearings wrote the same word, in any case and with a comma or
/// without: Parakeet changes its mind on those. A full stop is held to.
fn same_word(a: &str, b: &str) -> bool {
    let soft = |w: &str| w.trim_end_matches([',', ';', ':']).to_lowercase();
    soft(a) == soft(b)
}

/// <next> after <text>. After a cut in mid-sentence Parakeet starts the next
/// part with a capital, which goes unless it looks like a name's: "I", "NASA",
/// "Dr.", "Lieutenant Colonel".
pub fn join(text: &str, next: &str) -> String {
    if text.is_empty() || next.is_empty() {
        return format!("{text}{next}");
    }
    let mut words = next.split(' ');
    let first = words.next().unwrap_or("");
    let capital = |word: &str| word.chars().next().is_some_and(char::is_uppercase);
    let name = bare(first.split(['\'', '’']).next().unwrap_or("")) == "i"
        || first.ends_with('.')
        || first.chars().skip(1).any(char::is_uppercase)
        || words.next().is_some_and(capital);
    if text.ends_with(['.', '!', '?']) || name || !capital(first) {
        return format!("{text} {next}");
    }
    let mut rest = next.chars();
    let head = rest.next().into_iter().flat_map(char::to_lowercase);
    format!("{text} {}{}", head.collect::<String>(), rest.as_str())
}

#[cfg(test)]
pub(crate) mod tests {
    use super::*;

    /// A token as the engine gives it, at hundredths of a second.
    pub fn token(text: &str, start: i64, end: i64) -> Token {
        Token {
            text: text.into(),
            start,
            end,
        }
    }

    fn heard(tokens: &[Token], end: f64) -> Look {
        Look::new(tokens, end, |t, _| t as f64 / 100.0)
    }

    /// A hearing of words 0.3 s long, 0.1 s apart, and 0.3 s after a mark.
    fn look(text: &str) -> Look {
        let mut at = 0;
        let mut tokens = Vec::new();
        for word in text.split(' ') {
            tokens.push(token(&format!("\u{2581}{word}"), at, at + 30));
            at += if word.ends_with(is_mark) { 60 } else { 40 };
        }
        heard(&tokens, at as f64 / 100.0 + 0.5)
    }

    #[test]
    fn pieces_make_words_and_a_mark_ends_a_sentence_only_before_a_pause() {
        let look = heard(
            &[
                token("\u{2581}The", 10, 30),
                token("\u{2581}U", 30, 40),
                token(".", 40, 40),
                token("S", 42, 50),
                token(".", 50, 50),
                token("\u{2581}paid", 52, 80),
                token("\u{2581}", 80, 84),
                token("3", 84, 90),
                token(".", 90, 90),
                token("5", 92, 100),
                token(".", 100, 100),
                token("\u{2581}Dr", 140, 150),
                token(".", 150, 150),
                token("\u{2581}Who", 170, 190),
            ],
            2.5,
        );
        assert_eq!(said(&look.words), "The U.S. paid 3.5. Dr. Who");
        let ends: Vec<End> = (1..=look.words.len()).map(|n| look.ends(n)).collect();
        use End::{Sentence, Word};
        assert_eq!(ends, [Word, Word, Word, Sentence, Word, Word]);
        assert!((look.cut(4) - 1.2).abs() < 1e-9);
        // Never far into what may be speech that was skipped.
        assert!((look.cut(6) - 2.2).abs() < 1e-9);
    }

    #[test]
    fn a_sentence_settles_once_two_hearings_agree_on_it_and_words_follow() {
        let mut so_far = Heard::default();
        so_far.settle(look("This day has come. At nine"));
        assert_eq!((so_far.text.as_str(), so_far.from), ("", 0.0));
        // In any case, and with or without a comma.
        let second = look("This Day, has come. At nine o'clock, mission control");
        so_far.settle(second.clone());
        assert_eq!(so_far.text, "This Day, has come.");
        assert_eq!(so_far.from, second.cut(4));
        assert_eq!(said(&so_far.newest), "At nine o'clock, mission control");
    }

    #[test]
    fn a_pause_to_think_in_mid_sentence_gets_no_full_stop() {
        let mut so_far = Heard::default();
        so_far.settle(look("I have an appointment at."));
        so_far.settle(look("I have an appointment at five. With the doctor"));
        assert_eq!(so_far.text, "");
        so_far.settle(look("I have an appointment at five. With the doctor. Bye"));
        assert_eq!(so_far.text, "I have an appointment at five.");
    }

    #[test]
    fn a_long_sentence_is_cut_at_a_comma() {
        let long = format!("{}end, and more", "word ".repeat(70));
        let mut so_far = Heard::default();
        so_far.settle(look(&long));
        so_far.settle(look(&long));
        assert!(so_far.text.ends_with("word end,"), "{}", so_far.text);
        assert_eq!(said(&so_far.newest), "and more");
    }

    #[test]
    fn a_cut_in_mid_sentence_leaves_no_capital_but_a_names() {
        for (next, joined) in [
            ("And then", "We went, and then"),
            ("I did", "We went, I did"),
            ("I'm home", "We went, I'm home"),
            ("NASA said", "We went, NASA said"),
            ("Dr. Who", "We went, Dr. Who"),
            ("Lieutenant Colonel Ray", "We went, Lieutenant Colonel Ray"),
            ("", "We went,"),
        ] {
            assert_eq!(join("We went,", next), joined);
        }
        assert_eq!(join("We went.", "And then"), "We went. And then");
        assert_eq!(join("", "And then"), "And then");
    }
}
