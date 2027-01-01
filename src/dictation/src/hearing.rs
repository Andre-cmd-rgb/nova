//! One dictation, from the press to its words: the recording as it comes,
//! when to hear it while it is said, and what is left to hear at the end.
//!
//! It is heard as a pause begins, or after three seconds of voice without
//! one, from where the settled text ends (settle.rs). At a pause Parakeet is
//! given whole words and the room after them, and that hearing is often the
//! whole dictation, done by the time the key is let go.
//!
//! Where hearings never agree (a television behind the voice) nothing would
//! settle and each would be longer than the last, so past UNSETTLED the
//! oldest part settles as heard.

use crate::engine::{Token, RATE};
use crate::settle::{join, said, Heard, Look};
use crate::voice::Voice;

/// The longest a dictation runs.
pub const MAX_SECONDS: f64 = 600.0;
/// The quiet after voice that is a pause worth hearing at.
const PAUSE: f64 = 0.5;
/// Voice for this long with no pause is heard anyway.
const STRIDE: f64 = 3.0;
/// Less than this is not a word yet.
const SHORTEST: f64 = 1.0 / 3.0;
/// A longer silence is heard as this long: in a long one Parakeet ends the
/// sentence, and makes words up.
const LONGEST_SILENCE: f64 = 0.6;
/// How long the part not yet settled may grow, as heard.
const UNSETTLED: f64 = 45.0;
/// The newest seconds of it that never settle by force.
const UNSETTLED_KEPT: f64 = 15.0;
/// The most one hearing is given: its memory grows with it.
const LONGEST_HEARING: f64 = 60.0;
/// A gap between two words this long, with voice through this much of it, is
/// speech Parakeet skipped.
const SKIP_GAP: f64 = 0.4;
const SKIP_VOICE: f64 = 0.3;

/// A part of the recording to hear, in seconds into it.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct Window {
    pub from: f64,
    pub end: f64,
    /// Of the end, which someone is waiting on.
    pub last: bool,
}

/// What comes after a let-go or a hearing.
#[derive(Debug, Clone, PartialEq)]
pub enum Next {
    Nothing,
    /// The dictation's words, all of them.
    Words(String),
    /// This is still to hear for the end; a hearing under way is no more use.
    Hear(Window),
}

#[derive(Debug, Default)]
pub struct Hearing {
    audio: Vec<i16>,
    voice: Voice,
    heard: Heard,
    under_way: Option<Window>,
    /// The end of the newest hearing begun while it was said.
    looked_to: f64,
    /// Let go.
    finishing: bool,
}

impl Hearing {
    /// How long the recording is.
    pub fn seconds(&self) -> f64 {
        self.audio.len() as f64 / RATE as f64
    }

    /// The next samples of the recording.
    pub fn push(&mut self, samples: &[i16]) {
        self.audio.extend_from_slice(samples);
        self.voice.push(samples);
    }

    /// Whether there was a sound in the last <seconds>.
    pub fn sound_within(&self, seconds: f64) -> bool {
        let sound = self.voice.sound_at();
        sound.is_some_and(|at| self.seconds() - at < seconds)
    }

    /// The part to hear now, while it is said, if it is time for one.
    pub fn due(&mut self) -> Option<Window> {
        let now = self.seconds();
        if self.finishing || self.under_way.is_some() || now - self.heard.from < 1.0 {
            return None;
        }
        let said = self.voice.voice_at().is_some_and(|v| v > self.looked_to);
        let voice = || self.voice.first_voice(self.looked_to, now);
        let window = Window {
            from: self.heard.from,
            end: now,
            last: false,
        };
        let due = said
            && (self.voice.quiet_for() >= PAUSE || voice().is_some_and(|at| now - at >= STRIDE))
            // Sound that is never voice piles up too.
            || now - self.looked_to >= STRIDE && length(&self.kept(window)) >= UNSETTLED;
        if !due {
            return None;
        }
        self.looked_to = now;
        Some(self.begin(window))
    }

    /// <window>, no longer than a hearing may be, as the one under way.
    fn begin(&mut self, window: Window) -> Window {
        let end = second(&self.kept(window), LONGEST_HEARING, true);
        let window = Window { end, ..window };
        self.under_way = Some(window);
        window
    }

    /// The parts of <window> that are heard: all of it but the middle of each
    /// long silence, where there is no sound at all.
    fn kept(&self, window: Window) -> Vec<(f64, f64)> {
        let mut parts = Vec::new();
        let mut from = window.from;
        for (start, end) in self
            .voice
            .silences(window.from, window.end, LONGEST_SILENCE)
        {
            parts.push((from, start + LONGEST_SILENCE / 2.0));
            from = end - LONGEST_SILENCE / 2.0;
        }
        parts.push((from, window.end));
        parts
    }

    /// The samples of <window>, as the engine takes them.
    pub fn samples(&self, window: Window) -> Vec<f32> {
        let at = |s: f64| ((s * RATE as f64).round() as usize).min(self.audio.len());
        self.kept(window)
            .iter()
            .flat_map(|&(a, b)| &self.audio[at(a)..at(b)])
            .map(|&s| f32::from(s) / 32768.0)
            .collect()
    }

    /// What was heard in <window>.
    pub fn heard(&mut self, window: Window, tokens: &[Token]) -> Next {
        if self.under_way != Some(window) {
            return Next::Nothing;
        }
        self.under_way = None;
        let parts = self.kept(window);
        let mut look = Look::new(tokens, window.end, |t, end| {
            second(&parts, t as f64 / 100.0, end)
        });
        if window.last && window.end >= self.seconds() {
            return Next::Words(join(&self.heard.text, &said(&look.words)));
        }
        look.skip = look.words.windows(2).enumerate().find_map(|(i, pair)| {
            let (start, end) = (pair[0].end + 0.1, pair[1].start - 0.1);
            let skipped =
                end - start >= SKIP_GAP && self.voice.longest_voice(start, end) >= SKIP_VOICE;
            let voice = self.voice.first_voice(start, end)?;
            skipped.then_some((i + 1, voice))
        });
        self.heard.settle(look.clone());
        if self.heard.from == window.from && (window.last || length(&parts) >= UNSETTLED) {
            self.force(&look, window.from, &parts);
        }
        if self.finishing {
            return self.finish();
        }
        Next::Nothing
    }

    /// Settles the oldest part of <look>, a hearing of <parts> from <from>,
    /// as it was heard: up to the last sentence's end before the newest
    /// seconds, else a clause's, else a word's. Speech that was skipped is
    /// not waited for: where hearings keep disagreeing it is skipped again.
    fn force(&mut self, look: &Look, from: f64, parts: &[(f64, f64)]) {
        let heard = length(parts);
        let latest = second(parts, (heard - UNSETTLED_KEPT).max(heard / 2.0), true);
        // Worth it only if it frees some seconds.
        let fits = |at: f64| at <= latest && at - from >= 5.0;
        let best = (1..look.words.len())
            .filter(|&n| fits(look.cut(n)))
            .max_by_key(|&n| (look.ends(n), n));
        let (n, at) = match best {
            Some(n) => (n, look.cut(n)),
            // As late as the gap between two words allows.
            None => {
                let n = look.words.iter().take_while(|w| w.end <= latest).count();
                let next = look.words.get(n).map_or(latest, |w| w.start - 0.1);
                (
                    n,
                    if next > from {
                        next.min(latest)
                    } else {
                        latest
                    },
                )
            }
        };
        self.heard.take(look, n, at);
    }

    /// The hearing of <window> came to nothing: it was stopped, or it failed.
    pub fn dropped(&mut self, window: Window) -> Next {
        if self.under_way != Some(window) {
            return Next::Nothing;
        }
        self.under_way = None;
        if self.finishing {
            return self.finish();
        }
        Next::Nothing
    }

    /// Let go: its words at once, where the newest hearing heard all that was
    /// said; nothing yet, where the one under way will; else what is left.
    pub fn finish(&mut self) -> Next {
        self.finishing = true;
        // The sound's end, not the voice's: a last word said softly counts.
        if let Some(sound) = self.voice.sound_at() {
            if self.heard.heard_all(sound) {
                return Next::Words(self.heard.words());
            }
            if self.under_way.is_some_and(|w| w.end > sound + 0.4) {
                return Next::Nothing;
            }
        }
        let window = Window {
            from: self.heard.from,
            end: self.seconds(),
            last: true,
        };
        if window.end - window.from < SHORTEST {
            return Next::Words(self.heard.words());
        }
        Next::Hear(self.begin(window))
    }

    /// What is settled so far.
    pub fn settled(&self) -> &str {
        &self.heard.text
    }
}

/// How long <parts> are, as heard.
fn length(parts: &[(f64, f64)]) -> f64 {
    parts.iter().map(|(a, b)| b - a).sum()
}

/// The second of the recording that is <seconds> into <parts>; where two of
/// them meet, the <end> of the one or the start of the other.
fn second(parts: &[(f64, f64)], seconds: f64, end: bool) -> f64 {
    let mut left = seconds;
    for &(a, b) in parts {
        if left < b - a || end && left <= b - a {
            return a + left;
        }
        left -= b - a;
    }
    parts.last().map_or(0.0, |&(_, b)| b)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::settle::tests::token;
    use crate::voice::tests::sound;

    fn speech(seconds: f64) -> Vec<i16> {
        sound(seconds, -22.0)
    }

    fn quiet(seconds: f64) -> Vec<i16> {
        sound(seconds, -62.0)
    }

    fn after(parts: &[Vec<i16>]) -> Hearing {
        let mut h = Hearing::default();
        parts.iter().for_each(|part| h.push(part));
        h
    }

    /// The words a test hears in <w>: "w<n>" at each whole second n.
    fn a_word_a_second(w: Window) -> Vec<Token> {
        let seconds = w.from.ceil() as usize..=(w.end - 0.4).floor() as usize;
        seconds
            .map(|n| {
                let start = ((n as f64 - w.from) * 100.0).round() as i64;
                token(&format!("\u{2581}w{n}"), start, start + 40)
            })
            .collect()
    }

    fn all_words(h: &mut Hearing, hear: impl Fn(Window) -> Vec<Token>) -> String {
        let mut next = h.finish();
        for _ in 0..20 {
            match next {
                Next::Hear(w) => {
                    assert!(length(&h.kept(w)) <= LONGEST_HEARING + 0.31);
                    next = h.heard(w, &hear(w));
                }
                Next::Words(words) => return words,
                Next::Nothing => panic!("nothing is under way to wait for"),
            }
        }
        panic!("the end is heard in parts that free nothing")
    }

    #[test]
    fn it_is_heard_once_at_a_pause_after_voice() {
        let mut h = after(&[quiet(3.0)]);
        assert_eq!(h.due(), None, "no voice yet");
        h.push(&speech(1.5));
        h.push(&quiet(0.3));
        assert_eq!(h.due(), None, "not a pause yet");
        h.push(&quiet(0.3));
        let w = h.due().expect("a hearing at the pause");
        assert_eq!((w.from, w.last), (0.0, false));
        assert!((w.end - 5.1).abs() < 1e-9);
        assert_eq!(h.due(), None, "one at a time");
        h.heard(w, &[token("\u{2581}Hello", 300, 400)]);
        h.push(&quiet(4.0));
        assert_eq!(h.due(), None, "nothing said since");
    }

    #[test]
    fn voice_with_no_pause_is_heard_every_few_seconds() {
        let mut h = after(&[speech(2.9)]);
        assert_eq!(h.due(), None);
        h.push(&speech(0.2));
        let w = h.due().expect("heard after three seconds of voice");
        h.dropped(w);
        h.push(&speech(2.0));
        assert_eq!(h.due(), None);
        h.push(&speech(1.1));
        assert!(h.due().is_some());
    }

    #[test]
    fn a_long_silence_is_heard_short_and_the_words_after_it_keep_their_place() {
        let h = after(&[quiet(0.2), speech(1.0), quiet(3.0), speech(1.0), quiet(0.5)]);
        let w = Window {
            from: 0.0,
            end: h.seconds(),
            last: false,
        };
        let parts = h.kept(w);
        let heard = h.samples(w).len() as f64 / RATE as f64;
        assert!((heard - 3.3).abs() < 0.1, "{heard}");
        // 0.6 s after the first word is where the second one starts.
        assert!((second(&parts, 1.84, false) - 4.2).abs() < 0.05);
        assert!((second(&parts, 1.0, false) - 1.0).abs() < 1e-9);
        // A word said softly is no silence.
        let h = after(&[
            speech(1.0),
            quiet(1.0),
            sound(0.3, -54.0),
            quiet(1.0),
            speech(1.0),
        ]);
        let w = Window {
            end: h.seconds(),
            ..w
        };
        assert!(h.samples(w).len() as f64 / RATE as f64 > 3.4);
    }

    #[test]
    fn let_go_after_a_hearing_that_heard_it_all_the_words_come_at_once() {
        let mut h = after(&[quiet(0.2), speech(1.2), quiet(0.6)]);
        let w = h.due().unwrap();
        h.heard(w, &[token("\u{2581}Hello", 30, 80), token(".", 80, 80)]);
        h.push(&quiet(0.3));
        assert_eq!(h.finish(), Next::Words("Hello.".into()));
    }

    #[test]
    fn let_go_after_a_word_said_softly_it_is_heard() {
        let mut h = after(&[quiet(0.2), speech(1.2), quiet(0.6)]);
        let w = h.due().unwrap();
        h.heard(w, &[token("\u{2581}Hello", 30, 80)]);
        h.push(&sound(0.4, -54.0));
        h.push(&quiet(0.2));
        assert!(matches!(h.finish(), Next::Hear(w) if w.last && w.from == 0.0));
    }

    #[test]
    fn let_go_in_a_hearing_it_is_waited_for_if_it_hears_all_and_dropped_if_not() {
        let mut h = after(&[speech(1.5), quiet(0.6)]);
        let w = h.due().unwrap();
        assert_eq!(h.finish(), Next::Nothing);
        let done = h.heard(w, &[token("\u{2581}Done", 20, 120)]);
        assert_eq!(done, Next::Words("Done".into()));

        let mut h = after(&[speech(1.5), quiet(0.6)]);
        let w = h.due().unwrap();
        h.push(&speech(1.0));
        let Next::Hear(end) = h.finish() else {
            panic!("the rest is to be heard");
        };
        // What was given up on changes nothing, stopped or not.
        assert_eq!(h.dropped(w), Next::Nothing);
        assert_eq!(h.heard(w, &[token("\u{2581}Half", 0, 9)]), Next::Nothing);
        let all = h.heard(end, &[token("\u{2581}All", 20, 120)]);
        assert_eq!(all, Next::Words("All".into()));
    }

    #[test]
    fn a_failed_hearing_that_was_waited_for_leaves_the_rest_to_hear() {
        let mut h = after(&[speech(1.5), quiet(0.6)]);
        let w = h.due().unwrap();
        assert_eq!(h.finish(), Next::Nothing);
        assert!(matches!(h.dropped(w), Next::Hear(end) if end.last));
    }

    #[test]
    fn a_touch_of_the_key_is_nothing() {
        assert_eq!(after(&[quiet(0.2)]).finish(), Next::Words(String::new()));
        assert!(matches!(after(&[quiet(1.0)]).finish(), Next::Hear(_)));
    }

    // Parakeet heard "Decisions." and then nothing until "Election", though
    // the voice went on in between.
    #[test]
    fn speech_parakeet_skipped_is_heard_again() {
        let mut h = after(&[
            quiet(0.1),
            speech(0.8),
            quiet(0.15),
            speech(1.6),
            quiet(0.4),
            speech(1.4),
            quiet(0.6),
        ]);
        let words = [
            token("\u{2581}Decisions", 10, 90),
            token(".", 90, 90),
            token("\u{2581}Election", 310, 380),
            token(".", 380, 380),
            token("\u{2581}And", 420, 440),
        ];
        for _ in 0..2 {
            let w = h.due().unwrap();
            h.heard(w, &words);
            h.push(&speech(1.0));
            h.push(&quiet(0.6));
        }
        assert_eq!(h.settled(), "Decisions.");
        assert!((0.9..1.05).contains(&h.heard.from), "{}", h.heard.from);
    }

    #[test]
    fn a_long_pause_to_think_does_not_end_the_sentence() {
        let mut h = after(&[speech(3.0), quiet(0.6)]);
        let w = h.due().unwrap();
        h.heard(w, &[token("\u{2581}At", 10, 250), token(".", 250, 250)]);
        h.push(&quiet(50.0));
        assert_eq!(h.due(), None);
        h.push(&speech(2.0));
        h.push(&quiet(0.6));
        let w = h.due().unwrap();
        assert_eq!(w.from, 0.0);
        h.heard(
            w,
            &[
                token("\u{2581}At", 10, 250),
                token("\u{2581}five", 380, 440),
            ],
        );
        assert_eq!(h.finish(), Next::Words("At five".into()));
    }

    // With no marks in it nothing ever settles by itself.
    #[test]
    fn a_dictation_without_sentences_is_never_heard_whole_and_loses_no_word() {
        let mut h = Hearing::default();
        for _ in 0..150 {
            h.push(&speech(0.8));
            h.push(&quiet(0.2));
            if let Some(w) = h.due() {
                assert!(w.end - w.from <= UNSETTLED + 5.0);
                h.heard(w, &a_word_a_second(w));
            }
        }
        let said: Vec<String> = (0..150).map(|n| format!("w{n}")).collect();
        assert_eq!(all_words(&mut h, a_word_a_second), said.join(" "));
    }

    #[test]
    fn where_every_hearing_failed_the_end_is_heard_in_parts_and_loses_no_word() {
        let mut h = Hearing::default();
        for _ in 0..150 {
            h.push(&speech(0.8));
            h.push(&quiet(0.2));
            if let Some(w) = h.due() {
                h.dropped(w);
            }
        }
        let said: Vec<String> = (0..150).map(|n| format!("w{n}")).collect();
        assert_eq!(all_words(&mut h, a_word_a_second), said.join(" "));
    }

    #[test]
    fn noise_with_no_words_in_it_is_never_heard_whole() {
        for noise in [speech(0.5), sound(0.5, -54.0)] {
            let mut h = after(&[speech(1.0)]);
            for _ in 0..200 {
                h.push(&noise);
                h.push(&quiet(0.3));
                if let Some(w) = h.due() {
                    assert!(length(&h.kept(w)) <= LONGEST_HEARING + 0.31);
                    h.heard(w, &[]);
                }
            }
            assert_eq!(all_words(&mut h, |_| Vec::new()), "");
        }
    }

    #[test]
    fn a_settling_by_force_takes_a_sentences_end_before_a_words() {
        let mut h = Hearing::default();
        for _ in 0..50 {
            h.push(&speech(0.8));
            h.push(&quiet(0.2));
        }
        let w = h.due().unwrap();
        let mut tokens = a_word_a_second(w);
        tokens.insert(21, token(".", 2040, 2040));
        h.heard(w, &tokens);
        assert!(h.settled().ends_with("w19 w20."), "{}", h.settled());
        assert!((20.4..21.0).contains(&h.heard.from), "{}", h.heard.from);
    }
}
