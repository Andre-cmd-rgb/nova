//! Nova's own dialogs, for what a duty needs from the person at the
//! computer: an encrypted drive's passphrase, a Bluetooth pairing's code, a
//! network's password. The shell asks, on the card it asks the
//! administrator's password on (its prompts plugin), and listens for the
//! duties on $XDG_RUNTIME_DIR/nova/prompts.sock, in the user's own private
//! runtime folder.
//!
//! One connection is one dialog, a line of JSON each way at a time:
//!
//!   duty   {"type":"ask","glyph":…,"title":…,"text":…,"code":…,"from":…,
//!           "fields":[{"id":…,"label":…,"secret":…,"value":…}],"accept":…,
//!           "cancel":…,"grants":…,"choices":[{"id":…,"label":…,
//!           "detail":…,"glyph":…,"section":…,"window":…}],"chosen":…,
//!           "toggles":[{"id":…,"label":…,"value":…}]}
//!   shell  {"type":"answer","values":{"<id>":"…"}}, or {"type":"cancel"}
//!   duty   {"type":"done"}               the card goes
//!          {"type":"wrong","text":…}     it shakes, its secret fields
//!                                        emptied, and is answered again
//!
//! Either side closing the connection ends the dialog: the card goes, and a
//! duty takes it as cancelled. What is typed goes through the socket only,
//! never through a program's arguments or a file.

use std::collections::BTreeMap;
use std::io::{self, BufRead, BufReader, Read, Write};
use std::net::Shutdown;
use std::os::unix::net::UnixStream;
use std::path::Path;
use std::sync::Mutex;
use std::thread;
use std::time::{Duration, Instant};

use crate::common::Context;
use nova_sd::json::{self, quote, Json};

/// The shell's socket, in the runtime folder.
pub const SOCKET: &str = "prompts.sock";

/// How long a card is tried for while the shell does not listen: it starts
/// with the session, or starts again.
pub const SHELL_STARTS: Duration = Duration::from_secs(30);

/// The longest line the shell's answer may be: a passphrase is far shorter.
const LONGEST: u64 = 64 * 1024;

/// What the card shows beside what it asks: what the question is about.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Glyph {
    Drive,
    Bluetooth,
    Network,
    Printer,
    Keyring,
    Share,
    Picture,
    App,
}

impl Glyph {
    fn name(self) -> &'static str {
        match self {
            Glyph::Drive => "drive",
            Glyph::Bluetooth => "bluetooth",
            Glyph::Network => "network",
            Glyph::Printer => "printer",
            Glyph::Keyring => "keyring",
            Glyph::Share => "share",
            Glyph::Picture => "picture",
            Glyph::App => "app",
        }
    }
}

/// A line to type in: its answer comes back under <id>; a secret one shows
/// dots, and is emptied when the answer was wrong.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Field {
    pub id: String,
    pub label: String,
    pub secret: bool,
    pub value: String,
}

impl Field {
    pub fn secret(id: &str, label: &str) -> Field {
        Field {
            id: id.to_owned(),
            label: label.to_owned(),
            secret: true,
            value: String::new(),
        }
    }

    pub fn plain(id: &str, label: &str, value: &str) -> Field {
        Field {
            id: id.to_owned(),
            label: label.to_owned(),
            secret: false,
            value: value.to_owned(),
        }
    }
}

/// One of a list to choose from: its answer is "choice", <id>. A choice
/// heads a section when its <section> is not the one before's.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Choice {
    pub id: String,
    pub label: String,
    pub detail: String,
    /// The card's name for its glyph: "monitor", "window", "region".
    pub glyph: String,
    pub section: String,
    /// The window it stands for, by its address in Hyprland, for the card to
    /// show a picture of; or "".
    pub window: String,
}

/// A switch: its answer is "true" or "false" under <id>.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Toggle {
    pub id: String,
    pub label: String,
    pub value: bool,
}

/// A question: its <title>, the app it is <from> where one asks, <code>
/// large (a pairing's digits), <text>, the fields, a list to choose one of
/// (<chosen> at first, else the first) and the switches. It is answered with
/// <accept> or Cancel (in <cancel>'s words, when given), or only waits, with
/// no <accept>. Return gives <accept>, but Cancel where it <grants> an app
/// something (a background, a look at the screen), until one of its list is
/// picked: none is at first. Such a question has no fields, and any are left
/// out, as Return there would answer yes.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Ask {
    pub glyph: Glyph,
    pub from: String,
    pub title: String,
    pub text: String,
    pub code: String,
    pub fields: Vec<Field>,
    pub accept: String,
    pub cancel: String,
    pub grants: bool,
    pub choices: Vec<Choice>,
    pub chosen: String,
    pub toggles: Vec<Toggle>,
}

impl Ask {
    pub fn new(glyph: Glyph, title: &str) -> Ask {
        Ask {
            glyph,
            from: String::new(),
            title: title.to_owned(),
            text: String::new(),
            code: String::new(),
            fields: Vec::new(),
            accept: String::new(),
            cancel: String::new(),
            grants: false,
            choices: Vec::new(),
            chosen: String::new(),
            toggles: Vec::new(),
        }
    }

    fn line(&self) -> String {
        let fields: Vec<String> = self
            .fields
            .iter()
            .filter(|_| !self.grants)
            .map(|f| {
                format!(
                    r#"{{"id":{},"label":{},"secret":{},"value":{}}}"#,
                    quote(&f.id),
                    quote(&f.label),
                    f.secret,
                    quote(&f.value)
                )
            })
            .collect();
        let choices: Vec<String> = self
            .choices
            .iter()
            .map(|c| {
                format!(
                    r#"{{"id":{},"label":{},"detail":{},"glyph":{},"section":{},"window":{}}}"#,
                    quote(&c.id),
                    quote(&c.label),
                    quote(&c.detail),
                    quote(&c.glyph),
                    quote(&c.section),
                    quote(&c.window)
                )
            })
            .collect();
        let toggles: Vec<String> = self
            .toggles
            .iter()
            .map(|t| {
                format!(
                    r#"{{"id":{},"label":{},"value":{}}}"#,
                    quote(&t.id),
                    quote(&t.label),
                    t.value
                )
            })
            .collect();
        format!(
            r#"{{"type":"ask","glyph":{},"title":{},"text":{},"code":{},"from":{},"fields":[{}],"accept":{},"cancel":{},"grants":{},"choices":[{}],"chosen":{},"toggles":[{}]}}"#,
            quote(self.glyph.name()),
            quote(&self.title),
            quote(&self.text),
            quote(&self.code),
            quote(&self.from),
            fields.join(","),
            quote(&self.accept),
            quote(&self.cancel),
            self.grants,
            choices.join(","),
            quote(&self.chosen),
            toggles.join(",")
        )
    }
}

/// What was typed in each field, by its id.
pub type Values = BTreeMap<String, String>;

/// A dialog on the shell's card, open until done() or dropped.
pub struct Dialog {
    stream: UnixStream,
    reader: BufReader<Timed>,
}

/// The dialog's socket as its answer is read: each read waits only for
/// what is left until <deadline>, so that an answer that trickles in, a
/// byte at a time and each within the wait, does not outlast it.
struct Timed {
    stream: UnixStream,
    deadline: Option<Instant>,
}

impl Read for Timed {
    fn read(&mut self, buf: &mut [u8]) -> io::Result<usize> {
        let left = match self.deadline {
            Some(deadline) => {
                let left = deadline.saturating_duration_since(Instant::now());
                if left.is_zero() {
                    return Err(io::ErrorKind::TimedOut.into());
                }
                Some(left)
            }
            None => None,
        };
        self.stream.set_read_timeout(left)?;
        self.stream.read(buf)
    }
}

/// Another thread's hold on a dialog, to end it from there (the drive went,
/// the device called the pairing off): the card goes, and the answer waited
/// for is none.
pub struct Ender(UnixStream);

impl Ender {
    pub fn end(&self) {
        let _ = self.0.shutdown(Shutdown::Both);
    }
}

/// Another thread's hold on a question from before its card is up until
/// after it: BlueZ calls the pairing off, the drive goes.
#[derive(Default)]
pub struct Hold(Mutex<(bool, Option<Ender>)>);

impl Hold {
    /// The question is over: its card goes, and none comes up for it.
    pub fn end(&self) {
        let mut state = self.0.lock().unwrap();
        state.0 = true;
        if let Some(card) = state.1.take() {
            card.end();
        }
    }

    /// Whether it was ended; <card> is what ends with it from now. An ended
    /// one holds no card, whose connection would keep it on the screen.
    pub fn ended(&self, card: Option<&Dialog>) -> bool {
        let mut state = self.0.lock().unwrap();
        let card = card.filter(|_| !state.0);
        state.1 = card.and_then(|card| card.ender().ok());
        state.0
    }
}

impl Dialog {
    /// Asks on the shell's card; an error when the shell is not listening.
    pub fn open(ctx: &Context, ask: &Ask) -> io::Result<Dialog> {
        Dialog::open_at(&ctx.runtime.join(SOCKET), ask)
    }

    /// Asks as open() does, for <patience> while the shell is not listening
    /// yet; none once <hold> is ended, before the card is up or since.
    pub fn open_held(
        ctx: &Context,
        ask: &Ask,
        hold: &Hold,
        patience: Duration,
    ) -> io::Result<Option<Dialog>> {
        let since = Instant::now();
        while !hold.ended(None) {
            match Dialog::open(ctx, ask) {
                Ok(dialog) => return Ok((!hold.ended(Some(&dialog))).then_some(dialog)),
                Err(e) if since.elapsed() >= patience => return Err(e),
                Err(_) => thread::sleep(Duration::from_millis(250)),
            }
        }
        Ok(None)
    }

    fn open_at(socket: &Path, ask: &Ask) -> io::Result<Dialog> {
        let stream = UnixStream::connect(socket)?;
        let reader = BufReader::new(Timed {
            stream: stream.try_clone()?,
            deadline: None,
        });
        let mut dialog = Dialog { stream, reader };
        dialog.send(&ask.line())?;
        Ok(dialog)
    }

    pub fn ender(&self) -> io::Result<Ender> {
        Ok(Ender(self.stream.try_clone()?))
    }

    fn send(&mut self, line: &str) -> io::Result<()> {
        self.stream.write_all(format!("{line}\n").as_bytes())
    }

    /// What was typed, once the card is answered; none when it was
    /// cancelled, or the dialog ended.
    pub fn answer(&mut self) -> Option<Values> {
        self.answer_by(None)
    }

    /// The answer, as answer() gives it, if it comes within <wait>; none
    /// after that, the card left for the caller to end (dropping it does).
    pub fn answer_within(&mut self, wait: Duration) -> Option<Values> {
        self.answer_by(Some(Instant::now() + wait))
    }

    fn answer_by(&mut self, deadline: Option<Instant>) -> Option<Values> {
        self.reader.get_mut().deadline = deadline;
        loop {
            let mut line = Vec::new();
            match (&mut self.reader)
                .take(LONGEST)
                .read_until(b'\n', &mut line)
            {
                Ok(0) | Err(_) => return None,
                // Longer than any answer: not the shell's.
                Ok(_) if line.last() != Some(&b'\n') => return None,
                Ok(_) => {}
            }
            let doc = std::str::from_utf8(&line).ok().and_then(json::parse);
            line.fill(0);
            let Some(doc) = doc else { continue };
            match doc.get("type").and_then(Json::as_str) {
                Some("answer") => return Some(values(doc.get("values"))),
                Some("cancel") => return None,
                _ => continue,
            }
        }
    }

    /// Another question on the same card, from the start: a prompt whose
    /// asker changed it (the keyring asking again with new words).
    pub fn ask(&mut self, ask: &Ask) -> io::Result<()> {
        self.send(&ask.line())
    }

    /// The answer did not do: the card shakes, says <text>, and is answered
    /// again.
    pub fn wrong(&mut self, text: &str) -> io::Result<()> {
        self.send(&format!(r#"{{"type":"wrong","text":{}}}"#, quote(text)))
    }

    /// The question is over: the card goes.
    pub fn done(mut self) {
        let _ = self.send(r#"{"type":"done"}"#);
        let _ = self.stream.shutdown(Shutdown::Both);
    }
}

fn values(doc: Option<&Json>) -> Values {
    doc.and_then(Json::as_object)
        .map(|fields| {
            fields
                .iter()
                .filter_map(|(k, v)| Some((k.clone(), v.as_str()?.to_owned())))
                .collect()
        })
        .unwrap_or_default()
}

/// The shell's card, as the duties' tests need it.
#[cfg(test)]
pub mod fake {
    use std::collections::VecDeque;
    use std::io::{BufRead, BufReader, Write};
    use std::os::unix::net::UnixListener;
    use std::path::Path;
    use std::sync::{Arc, Mutex};
    use std::thread;

    use super::SOCKET;

    /// Every line a duty sent, by the dialog it came on (numbered from 0),
    /// and the answers still to give.
    #[derive(Clone, Default)]
    pub struct Card {
        pub heard: Arc<Mutex<Vec<(usize, String)>>>,
        answers: Arc<Mutex<VecDeque<Option<String>>>>,
        ended: Arc<Mutex<Vec<usize>>>,
    }

    impl Card {
        /// Listens in <runtime>; each ask or wrong is answered with the next
        /// of <answers>: the values as JSON ({"passphrase":"right"}),
        /// "cancel" for Cancel, or none, for a card left unanswered until the
        /// duty ends it.
        pub fn listen(runtime: &Path, answers: &[Option<&str>]) -> Card {
            std::fs::create_dir_all(runtime).unwrap();
            let listener = UnixListener::bind(runtime.join(SOCKET)).unwrap();
            let card = Card {
                heard: Arc::default(),
                answers: Arc::new(Mutex::new(
                    answers.iter().map(|a| a.map(str::to_owned)).collect(),
                )),
                ended: Arc::default(),
            };
            let shared = card.clone();
            thread::spawn(move || {
                for (n, stream) in listener.incoming().enumerate() {
                    let Ok(stream) = stream else { return };
                    let card = shared.clone();
                    thread::spawn(move || card.serve(n, stream));
                }
            });
            card
        }

        fn serve(&self, n: usize, stream: std::os::unix::net::UnixStream) {
            let mut out = stream.try_clone().unwrap();
            for line in BufReader::new(stream).lines() {
                let Ok(line) = line else { break };
                self.heard.lock().unwrap().push((n, line.clone()));
                if line.starts_with(r#"{"type":"ask""#) || line.starts_with(r#"{"type":"wrong""#) {
                    let next = self.answers.lock().unwrap().pop_front().flatten();
                    match next.as_deref() {
                        Some("cancel") => {
                            let _ = writeln!(out, r#"{{"type":"cancel"}}"#);
                        }
                        Some(values) => {
                            let _ = writeln!(out, r#"{{"type":"answer","values":{values}}}"#);
                        }
                        None => {}
                    }
                }
            }
            self.ended.lock().unwrap().push(n);
        }

        /// The lines heard, by dialog.
        pub fn lines(&self) -> Vec<(usize, String)> {
            self.heard.lock().unwrap().clone()
        }

        /// The lines heard, once the last is the duty's "done". The asker
        /// has its answer before the card is told, so a test that reads the
        /// lines as soon as the asker is answered would miss it.
        pub fn lines_when_done(&self) -> Vec<(usize, String)> {
            crate::testing::wait_until("the card told it is done", || {
                self.lines()
                    .last()
                    .is_some_and(|(_, l)| l == r#"{"type":"done"}"#)
            });
            self.lines()
        }

        /// The dialogs the duty has closed, by number.
        pub fn ended(&self) -> Vec<usize> {
            self.ended.lock().unwrap().clone()
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::testing::context;
    use nova_sd::testing::{scratch, PrivateBus, Scratch};
    use nova_sd::{Bus, Value};
    use std::fs;
    use std::os::unix::fs::FileExt;
    use std::os::unix::net::UnixListener;

    fn listener() -> (Scratch, UnixListener) {
        let dir = scratch("prompt");
        let listener = UnixListener::bind(dir.join(SOCKET)).unwrap();
        (dir, listener)
    }

    fn passphrase_ask() -> Ask {
        let mut ask = Ask::new(Glyph::Drive, "“Samsung T7” is encrypted");
        ask.fields
            .push(Field::secret("passphrase", "Enter password"));
        ask.accept = "Unlock".into();
        ask
    }

    #[test]
    fn an_ask_is_one_line_of_json_the_shell_reads() {
        let mut ask = passphrase_ask();
        ask.text = "line one\nline \"two\"".into();
        ask.fields.push(Field::plain("user", "User name", "ada"));
        let line = ask.line();
        assert!(!line.contains('\n'));
        let doc = json::parse(&line).unwrap();
        assert_eq!(doc.get("type").and_then(Json::as_str), Some("ask"));
        assert_eq!(doc.get("glyph").and_then(Json::as_str), Some("drive"));
        assert_eq!(
            doc.get("title").and_then(Json::as_str),
            Some("“Samsung T7” is encrypted")
        );
        assert_eq!(
            doc.get("text").and_then(Json::as_str),
            Some("line one\nline \"two\"")
        );
        let fields = doc.get("fields").and_then(Json::as_array).unwrap();
        assert_eq!(fields.len(), 2);
        assert_eq!(fields[0].get("secret"), Some(&Json::Bool(true)));
        assert_eq!(fields[1].get("value").and_then(Json::as_str), Some("ada"));
        assert_eq!(doc.get("accept").and_then(Json::as_str), Some("Unlock"));
        assert_eq!(doc.get("grants"), Some(&Json::Bool(false)));
    }

    // In a field Return answers yes, whatever the person was typing.
    #[test]
    fn a_question_that_grants_an_app_something_has_no_fields() {
        let mut ask = Ask::new(Glyph::Share, "Share screen");
        ask.accept = "Share".into();
        ask.fields.push(Field::plain("user", "User name", "ada"));
        let fields = |ask: &Ask| {
            let doc = json::parse(&ask.line()).unwrap();
            doc.get("fields")
                .and_then(Json::as_array)
                .map(<[Json]>::len)
        };
        assert_eq!(fields(&ask), Some(1));
        ask.grants = true;
        assert_eq!(fields(&ask), Some(0));
    }

    #[test]
    fn asks_takes_the_answer_says_wrong_and_asks_again() {
        let (dir, listener) = listener();
        let shell = thread::spawn(move || {
            let (stream, _) = listener.accept().unwrap();
            let mut reader = BufReader::new(stream.try_clone().unwrap());
            let mut out = stream;
            let mut heard = Vec::new();
            let mut line = String::new();
            reader.read_line(&mut line).unwrap();
            heard.push(line.clone());
            // Something the duty does not know comes first, and is passed over.
            out.write_all(b"{\"type\":\"later\"}\nnot json\n").unwrap();
            out.write_all(b"{\"type\":\"answer\",\"values\":{\"passphrase\":\"one two \"}}\n")
                .unwrap();
            line.clear();
            reader.read_line(&mut line).unwrap();
            heard.push(line.clone());
            out.write_all(b"{\"type\":\"answer\",\"values\":{\"passphrase\":\"right\",\"n\":3}}\n")
                .unwrap();
            line.clear();
            reader.read_line(&mut line).unwrap();
            heard.push(line.clone());
            line.clear();
            // Then the duty closes it.
            assert_eq!(reader.read_line(&mut line).unwrap(), 0);
            heard
        });
        let mut dialog = Dialog::open_at(&dir.join(SOCKET), &passphrase_ask()).unwrap();
        let first = dialog.answer().unwrap();
        assert_eq!(
            first.get("passphrase").map(String::as_str),
            Some("one two ")
        );
        dialog.wrong("That passphrase did not open it.").unwrap();
        let second = dialog.answer().unwrap();
        assert_eq!(second.get("passphrase").map(String::as_str), Some("right"));
        // A value that is not a string is not one.
        assert_eq!(second.get("n"), None);
        dialog.done();
        let heard = shell.join().unwrap();
        assert!(heard[0].starts_with(r#"{"type":"ask","glyph":"drive""#));
        assert_eq!(
            heard[1],
            "{\"type\":\"wrong\",\"text\":\"That passphrase did not open it.\"}\n"
        );
        assert_eq!(heard[2], "{\"type\":\"done\"}\n");
    }

    #[test]
    fn a_cancel_or_a_closed_card_is_no_answer() {
        let (dir, listener) = listener();
        let shell = thread::spawn(move || {
            let (mut stream, _) = listener.accept().unwrap();
            stream.write_all(b"{\"type\":\"cancel\"}\n").unwrap();
            // The card closed once it has the question.
            let (stream, _) = listener.accept().unwrap();
            let mut line = String::new();
            BufReader::new(&stream).read_line(&mut line).unwrap();
            drop(stream);
        });
        let socket = dir.join(SOCKET);
        assert_eq!(
            Dialog::open_at(&socket, &passphrase_ask())
                .unwrap()
                .answer(),
            None
        );
        assert_eq!(
            Dialog::open_at(&socket, &passphrase_ask())
                .unwrap()
                .answer(),
            None
        );
        shell.join().unwrap();
    }

    #[test]
    fn an_ender_on_another_thread_ends_the_wait() {
        let (dir, listener) = listener();
        let shell = thread::spawn(move || {
            let (stream, _) = listener.accept().unwrap();
            let mut reader = BufReader::new(stream);
            let mut all = String::new();
            // The card hears the connection close.
            reader.read_to_string(&mut all).unwrap();
            all
        });
        let mut dialog = Dialog::open_at(&dir.join(SOCKET), &passphrase_ask()).unwrap();
        let ender = dialog.ender().unwrap();
        let ending = thread::spawn(move || {
            thread::sleep(std::time::Duration::from_millis(100));
            ender.end();
        });
        assert_eq!(dialog.answer(), None);
        ending.join().unwrap();
        assert!(shell.join().unwrap().starts_with(r#"{"type":"ask""#));
    }

    #[test]
    fn a_card_left_unanswered_is_no_answer_once_the_wait_is_over() {
        let (dir, listener) = listener();
        let shell = thread::spawn(move || {
            let (stream, _) = listener.accept().unwrap();
            let mut all = String::new();
            // Never answered: the card hears the connection close.
            BufReader::new(stream).read_to_string(&mut all).unwrap();
            all
        });
        let mut dialog = Dialog::open_at(&dir.join(SOCKET), &passphrase_ask()).unwrap();
        let started = Instant::now();
        assert_eq!(dialog.answer_within(Duration::from_millis(200)), None);
        assert!(started.elapsed() >= Duration::from_millis(200));
        drop(dialog);
        assert!(shell.join().unwrap().starts_with(r#"{"type":"ask""#));
    }

    #[test]
    fn an_answer_that_trickles_in_past_the_wait_is_none() {
        let (dir, listener) = listener();
        let shell = thread::spawn(move || {
            let (mut stream, _) = listener.accept().unwrap();
            let mut line = String::new();
            BufReader::new(&stream).read_line(&mut line).unwrap();
            // A byte every 30 ms, each well within the wait, the whole past it.
            for byte in b"{\"type\":\"answer\",\"values\":{}}\n" {
                if stream.write_all(&[*byte]).is_err() {
                    break;
                }
                thread::sleep(Duration::from_millis(30));
            }
        });
        let mut dialog = Dialog::open_at(&dir.join(SOCKET), &passphrase_ask()).unwrap();
        let started = Instant::now();
        assert_eq!(dialog.answer_within(Duration::from_millis(300)), None);
        assert!(
            started.elapsed() < Duration::from_millis(600),
            "{:?}",
            started.elapsed()
        );
        drop(dialog);
        shell.join().unwrap();
    }

    #[test]
    fn an_answer_longer_than_any_is_none() {
        let (dir, listener) = listener();
        let shell = thread::spawn(move || {
            let (mut stream, _) = listener.accept().unwrap();
            // The question read first, as the shell does: a card gone before
            // it was asked is another test's, and the ask would meet EPIPE.
            let mut line = String::new();
            BufReader::new(&stream).read_line(&mut line).unwrap();
            let long = vec![b'x'; LONGEST as usize + 10];
            let _ = stream.write_all(&long);
        });
        let mut dialog = Dialog::open_at(&dir.join(SOCKET), &passphrase_ask()).unwrap();
        assert_eq!(dialog.answer(), None);
        shell.join().unwrap();
    }

    #[test]
    fn no_shell_listening_is_an_error() {
        let dir = scratch("prompt");
        assert!(Dialog::open_at(&dir.join(SOCKET), &passphrase_ask()).is_err());
    }

    /// Whether what this process can write to has the text <turned> is, each
    /// of its bytes turned over, so that it is not found in itself.
    fn in_memory(turned: &[u8]) -> bool {
        let maps = fs::read_to_string("/proc/self/maps").unwrap();
        let memory = fs::File::open("/proc/self/mem").unwrap();
        let mut page = vec![0; 1 << 16];
        for line in maps.lines().filter(|l| l.contains(" rw-p ")) {
            let (from, to) = line.split(' ').next().unwrap().split_once('-').unwrap();
            let [mut at, end] = [from, to].map(|hex| u64::from_str_radix(hex, 16).unwrap());
            while at < end {
                let most = page.len().min((end - at) as usize);
                // Another test's memory may have gone since.
                let read = memory.read_at(&mut page[..most], at).unwrap_or(0);
                let mut places = page[..read].windows(turned.len());
                if places.any(|found| found.iter().zip(turned).all(|(a, b)| *a == !b)) {
                    return true;
                }
                // What lies across two pages is in the next.
                at += (page.len() - turned.len()) as u64;
            }
        }
        false
    }

    #[test]
    fn a_password_is_nowhere_in_memory_once_it_was_used() {
        let Some(private) = PrivateBus::start() else {
            return;
        };
        let dir = scratch("memory");
        let ctx = context(&dir);
        // Not a constant, which the program itself would hold.
        let turned: Vec<u8> = (0..24).map(|n| !(b'a' + n * 7 % 26)).collect();
        let typed: String = turned.iter().map(|b| char::from(!b)).collect();
        let answer = format!(r#"{{"passphrase":"{typed}"}}"#);
        let card = fake::Card::listen(&ctx.runtime, &[Some(&answer)]);
        drop((typed, answer));
        let bus = Bus::connect(&private.address).unwrap();
        let mut dialog = Dialog::open(&ctx, &passphrase_ask()).unwrap();
        let passphrase = dialog.answer().unwrap().remove("passphrase").unwrap();
        assert!(in_memory(&turned));
        // Told to who wants it, here nobody.
        let words = [Value::Str(passphrase)];
        let told = bus.call("org.nova.Nobody", "/", "org.nova.Nobody", "Unlock", &words);
        assert!(told.is_err());
        drop(words);
        dialog.done();
        card.lines_when_done();
        assert!(!in_memory(&turned));
    }
}
