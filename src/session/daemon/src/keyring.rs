//! gnome-keyring's questions on Nova's card: a keyring's password when it
//! did not open at login, a new keyring's password twice, and its yes-or-no
//! ones. gpg's too, through pinentry-gnome3.
//!
//! They ask through gcr's system prompter, the session bus's
//! org.gnome.keyring.SystemPrompter, which gcr's GTK dialog is when nobody
//! holds the name. This duty holds it:
//!
//! - BeginPrompting(<callback>) is answered first; then, its turn come (one
//!   question at a time), the duty calls its callback's PromptReady("", {},
//!   <exchange>) with the duty's public value;
//! - PerformPrompt(<callback>, "password" | "confirm", <properties>,
//!   <exchange>) asks, on the card;
//! - the answer is PromptReady("yes" | "no", <properties>, <exchange>), the
//!   password in the exchange (exchange.rs), encrypted; the card stays, busy,
//!   for the next word: a wrong password is PerformPrompt again with a
//!   warning, which the card shakes for;
//! - StopPrompting(<callback>), or the asker leaving the bus, ends it: the
//!   card goes, and the next question, if any, has its turn.
//!
//! A card the shell cannot show yet (the keyring asks as the session starts)
//! is tried for a while before it is a "no". An asker that does not take
//! PromptReady is stopped too.

use std::collections::{HashMap, VecDeque};
use std::sync::mpsc::{self, Receiver, Sender};
use std::sync::Arc;
use std::thread;
use std::time::Duration;
use std::{cell::RefCell, rc::Rc};

use nova_sd::poll::{poll, PollFd, POLLIN};
use nova_sd::{
    Bus, Error, Interface, Message, Slot, Value, ERROR_FAILED, ERROR_INVALID_ARGS, NAME_QUEUE,
};

use crate::common::{Context, Waker};
use crate::exchange::Exchange;
use crate::filechooser::unmnemonic;
use crate::prompt::{Ask, Dialog, Field, Glyph, Hold, Toggle, Values, SHELL_STARTS};

pub const DUTY: &str = "keyring";

const NAME: &str = "org.gnome.keyring.SystemPrompter";
const PATH: &str = "/org/gnome/keyring/Prompter";
const INTERFACE: &str = "org.gnome.keyring.internal.Prompter";
const CALLBACK: &str = "org.gnome.keyring.internal.Prompter.Callback";
const FAILED: &str = ERROR_FAILED;
const INVALID_ARGS: &str = ERROR_INVALID_ARGS;

/// A question: the asker's unique name and its callback's path.
type Key = (String, String);

/// What the keyring said the question is to show (gcr's prompt properties;
/// an empty string is none).
#[derive(Debug, Default, Clone, PartialEq)]
struct Props {
    title: String,
    message: String,
    description: String,
    warning: String,
    continue_label: String,
    cancel_label: String,
    choice_label: String,
    password_new: bool,
    choice_chosen: bool,
}

impl Props {
    fn update(&mut self, dict: &Value) {
        for (key, value) in dict.as_dict().unwrap_or(&[]) {
            let text = || value.as_str().unwrap_or("").to_owned();
            let flag = || value.as_bool().unwrap_or(false);
            match key.as_str().unwrap_or("") {
                "title" => self.title = text(),
                "message" => self.message = text(),
                "description" => self.description = text(),
                "warning" => self.warning = text(),
                "continue-label" => self.continue_label = text(),
                "cancel-label" => self.cancel_label = text(),
                "choice-label" => self.choice_label = text(),
                "password-new" => self.password_new = flag(),
                "choice-chosen" => self.choice_chosen = flag(),
                _ => {}
            }
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq)]
enum Kind {
    Password,
    Confirm,
}

/// The keyring writes some words for markup that gcr's dialog shows plain.
fn plain(text: &str) -> String {
    text.replace("&lt;", "<")
        .replace("&gt;", ">")
        .replace("&quot;", "\"")
        .replace("&#39;", "'")
        .replace("&apos;", "'")
        .replace("&amp;", "&")
        .trim()
        .to_owned()
}

/// The card for a question.
fn ask(props: &Props, kind: Kind) -> Ask {
    let title = plain(&props.title);
    let mut ask = Ask::new(
        Glyph::Keyring,
        if title.is_empty() { "Keyring" } else { &title },
    );
    // "Authentication required", above every unlock, says nothing the
    // description does not.
    let message = plain(&props.message);
    let message = if message == "Authentication required" {
        String::new()
    } else {
        message
    };
    ask.text = [message, plain(&props.description)]
        .into_iter()
        .filter(|t| !t.is_empty())
        .collect::<Vec<_>>()
        .join("\n");
    if kind == Kind::Password {
        if props.password_new {
            ask.fields.push(Field::secret("password", "New password"));
            ask.fields
                .push(Field::secret("confirm", "Confirm password"));
        } else {
            ask.fields.push(Field::secret("password", "Password"));
        }
    }
    let accept = unmnemonic(&props.continue_label);
    ask.accept = if accept.is_empty() {
        "Continue".into()
    } else {
        accept
    };
    ask.cancel = unmnemonic(&props.cancel_label);
    if !props.choice_label.is_empty() {
        ask.toggles.push(Toggle {
            id: "remember".into(),
            label: unmnemonic(&plain(&props.choice_label)),
            value: props.choice_chosen,
        });
    }
    ask
}

/// What the duty tells a card's thread once the card was answered.
enum ToCard {
    /// Another question on the same card.
    Ask(Box<Ask>),
    /// The answer did not do: the card shakes and says so.
    Wrong(String),
    Done,
}

/// A card's answer, or none once it was cancelled or went.
type Answered = (Key, Option<Values>);

/// One question, from BeginPrompting to StopPrompting.
struct Prompt {
    exchange: Exchange,
    props: Props,
    kind: Kind,
    /// Its turn has come, and nothing is being asked: the keyring may
    /// PerformPrompt.
    ready: bool,
    /// The card's thread, while one is up, and what ends its question.
    card: Option<(Sender<ToCard>, Arc<Hold>)>,
    /// The asker's name, watched.
    _watch: Option<Slot>,
}

/// What the handler leaves for the loop to do once the calls are answered.
enum Call {
    Begin,
    Perform(Key),
    Stop(Key, bool),
}

#[derive(Default)]
struct State {
    prompts: HashMap<Key, Prompt>,
    active: Option<Key>,
    queue: VecDeque<Key>,
    calls: Vec<Call>,
}

fn failed(text: &str) -> Error {
    Error::bus(FAILED, text)
}

fn key_of(call: &Message, args: &[Value]) -> Result<Key, Error> {
    let sender = call.sender().ok_or_else(|| failed("no sender"))?;
    let path = args
        .first()
        .and_then(Value::as_str)
        .ok_or_else(|| failed("no callback"))?;
    Ok((sender.to_owned(), path.to_owned()))
}

/// The prompter's three methods.
fn handle(
    bus: &Bus,
    state: &Rc<RefCell<State>>,
    call: &Message,
    args: Vec<Value>,
) -> Result<Vec<Value>, Error> {
    let key = key_of(call, &args)?;
    let mut s = state.borrow_mut();
    match call.member().unwrap_or("") {
        "BeginPrompting" => {
            if s.prompts.contains_key(&key) {
                return Err(failed("Already begun prompting for this prompt callback"));
            }
            let weak = Rc::downgrade(state);
            let gone = key.clone();
            let watch = bus
                .watch_name(&key.0, move |owner| {
                    if owner.is_none() {
                        if let Some(state) = weak.upgrade() {
                            state
                                .borrow_mut()
                                .calls
                                .push(Call::Stop(gone.clone(), false));
                        }
                    }
                })
                .ok()
                .map(|(slot, _)| slot);
            s.prompts.insert(
                key.clone(),
                Prompt {
                    exchange: Exchange::new(),
                    props: Props::default(),
                    kind: Kind::Password,
                    ready: false,
                    card: None,
                    _watch: watch,
                },
            );
            s.queue.push_back(key.clone());
            s.calls.push(Call::Begin);
        }
        "PerformPrompt" => {
            let prompt = s
                .prompts
                .get_mut(&key)
                .ok_or_else(|| failed("Not begun prompting for this prompt callback"))?;
            if !prompt.ready {
                return Err(failed(
                    "Already performing a prompt for this prompt callback",
                ));
            }
            let kind = match args.get(1).and_then(Value::as_str) {
                Some("password") => Kind::Password,
                Some("confirm") => Kind::Confirm,
                _ => return Err(Error::bus(INVALID_ARGS, "Invalid type argument")),
            };
            let exchange = args.get(3).and_then(Value::as_str).unwrap_or("");
            if !prompt.exchange.receive(exchange) {
                return Err(Error::bus(INVALID_ARGS, "Invalid secret exchange received"));
            }
            if let Some(props) = args.get(2) {
                prompt.props.update(props);
            }
            prompt.kind = kind;
            prompt.ready = false;
            s.calls.push(Call::Perform(key));
        }
        "StopPrompting" => {
            if !s.prompts.contains_key(&key) {
                return Err(failed("Not begun prompting for this prompt callback"));
            }
            s.calls.push(Call::Stop(key, true));
        }
        _ => {}
    }
    Ok(vec![])
}

/// A card's life on its own thread: shown (tried for a while if the shell
/// does not listen yet), each answer handed back, and the duty's next word
/// waited for.
struct CardJob {
    ctx: Context,
    key: Key,
    first: Ask,
    told: Receiver<ToCard>,
    answers: Sender<Answered>,
    waker: Arc<Waker>,
    hold: Arc<Hold>,
    patience: Duration,
}

fn card(job: CardJob) {
    let tell = |answer: Option<Values>| {
        let _ = job.answers.send((job.key.clone(), answer));
        job.waker.wake();
    };
    let opened = Dialog::open_held(&job.ctx, &job.first, &job.hold, job.patience);
    let mut dialog = match opened {
        Ok(Some(dialog)) => dialog,
        // Over before its card was up.
        Ok(None) => return,
        Err(e) => {
            eprintln!("{DUTY}: no card to ask on ({e})");
            return tell(None);
        }
    };
    loop {
        let answer = dialog.answer();
        let gone = answer.is_none();
        tell(answer);
        if gone {
            break;
        }
        match job.told.recv() {
            Ok(ToCard::Ask(ask)) => {
                let _ = dialog.ask(&ask);
            }
            Ok(ToCard::Wrong(text)) => {
                let _ = dialog.wrong(&text);
            }
            Ok(ToCard::Done) | Err(_) => {
                dialog.done();
                break;
            }
        }
    }
}

struct Prompter<'a> {
    ctx: &'a Context,
    bus: &'a Bus,
    state: Rc<RefCell<State>>,
    answers: Sender<Answered>,
    waker: Arc<Waker>,
    patience: Duration,
}

impl Prompter<'_> {
    fn take(&self, call: Call) {
        match call {
            Call::Begin => self.next(),
            Call::Perform(key) => self.perform(key),
            Call::Stop(key, told) => self.stop(key, told),
        }
    }

    /// The next question in line has its turn, if none has it.
    fn next(&self) {
        let mut s = self.state.borrow_mut();
        if s.active.is_some() {
            return;
        }
        let Some(key) = s.queue.pop_front() else {
            return;
        };
        let Some(prompt) = s.prompts.get_mut(&key) else {
            drop(s);
            return self.next();
        };
        prompt.ready = true;
        let exchange = prompt.exchange.begin();
        s.active = Some(key.clone());
        drop(s);
        self.ready(&key, "", Vec::new(), exchange);
    }

    fn ready(&self, key: &Key, reply: &str, props: Vec<(&str, Value)>, exchange: String) {
        // gcr's prompter puts each property in a variant of its own inside
        // the dictionary's, and the keyring takes it out of both.
        let props = props
            .into_iter()
            .map(|(k, v)| (k, Value::variant(v)))
            .collect();
        // An asker that does not take it will ask nothing: the next has its turn.
        let (state, asker) = (Rc::downgrade(&self.state), key.clone());
        let taken = move |answer: Result<Vec<Value>, Error>| {
            if let (Err(_), Some(state)) = (answer, state.upgrade()) {
                state.borrow_mut().calls.push(Call::Stop(asker, false));
            }
        };
        let sent = self.bus.call_async(
            &key.0,
            &key.1,
            CALLBACK,
            "PromptReady",
            &[
                Value::str(reply),
                Value::options(props),
                Value::str(exchange),
            ],
            None,
            taken,
        );
        if let Err(e) = sent {
            eprintln!("{DUTY}: could not answer {}: {e}", key.0);
        }
    }

    fn perform(&self, key: Key) {
        let mut s = self.state.borrow_mut();
        let Some(prompt) = s.prompts.get_mut(&key) else {
            return;
        };
        let ask = ask(&prompt.props, prompt.kind);
        let warning = plain(&prompt.props.warning);
        if let Some((card, _)) = &prompt.card {
            // The card is up, busy since its last answer: a warning is the
            // last answer refused (the card shakes and says it), anything
            // else a new question on it.
            let word = if warning.is_empty() {
                ToCard::Ask(Box::new(ask.clone()))
            } else {
                ToCard::Wrong(warning.clone())
            };
            if card.send(word).is_ok() {
                return;
            }
        }
        let mut first = ask;
        if !warning.is_empty() {
            first.text = [warning, first.text]
                .into_iter()
                .filter(|t| !t.is_empty())
                .collect::<Vec<_>>()
                .join("\n");
        }
        let (tx, told) = mpsc::channel();
        let hold = Arc::new(Hold::default());
        prompt.card = Some((tx, hold.clone()));
        let job = CardJob {
            ctx: self.ctx.clone(),
            key: key.clone(),
            first,
            told,
            answers: self.answers.clone(),
            waker: self.waker.clone(),
            hold,
            patience: self.patience,
        };
        let spawned = thread::Builder::new()
            .name("keyring-card".into())
            .stack_size(256 * 1024)
            .spawn(move || card(job));
        if let Err(e) = spawned {
            eprintln!("{DUTY}: could not ask: {e}");
            let _ = self.answers.send((key, None));
            self.waker.wake();
        }
    }

    /// A card's answer: back to the keyring, or, two new passwords that
    /// differ, the card says so and is answered again.
    fn answered(&self, (key, answer): Answered) {
        let mut s = self.state.borrow_mut();
        let Some(prompt) = s.prompts.get_mut(&key) else {
            return;
        };
        if prompt.ready {
            return;
        }
        if answer.is_none() {
            prompt.card = None;
        }
        let mut props = Vec::new();
        let (reply, exchange) = match (prompt.kind, answer) {
            (Kind::Password, Some(mut values)) => {
                let mut password = values.remove("password").unwrap_or_default();
                let mut confirm = values.remove("confirm").unwrap_or_default();
                let differ = prompt.props.password_new && password != confirm;
                // SAFETY: zeroes are valid UTF-8.
                unsafe { confirm.as_bytes_mut().fill(0) };
                if differ {
                    // SAFETY: as above.
                    unsafe { password.as_bytes_mut().fill(0) };
                    if let Some((card, _)) = &prompt.card {
                        let _ = card.send(ToCard::Wrong("The passwords do not match.".into()));
                    }
                    return;
                }
                if !prompt.props.choice_label.is_empty() {
                    prompt.props.choice_chosen =
                        values.get("remember").is_some_and(|v| v == "true");
                }
                props.push((
                    "password-strength",
                    Value::Int32(i32::from(!password.is_empty())),
                ));
                let exchange = prompt.exchange.send(Some(password.as_bytes()));
                // SAFETY: as above.
                unsafe { password.as_bytes_mut().fill(0) };
                ("yes", exchange)
            }
            (Kind::Confirm, Some(values)) => {
                if !prompt.props.choice_label.is_empty() {
                    prompt.props.choice_chosen =
                        values.get("remember").is_some_and(|v| v == "true");
                }
                ("yes", prompt.exchange.send(None))
            }
            (_, None) => ("no", prompt.exchange.send(None)),
        };
        props.push(("choice-chosen", Value::Bool(prompt.props.choice_chosen)));
        prompt.ready = true;
        let exchange = exchange.unwrap_or_else(|| prompt.exchange.begin());
        drop(s);
        self.ready(&key, reply, props, exchange);
    }

    /// The question is over: told by the keyring (which hears PromptDone),
    /// or the keyring left.
    fn stop(&self, key: Key, told: bool) {
        let mut s = self.state.borrow_mut();
        let Some(prompt) = s.prompts.remove(&key) else {
            return;
        };
        s.queue.retain(|k| *k != key);
        let was_active = s.active.as_ref() == Some(&key);
        if was_active {
            s.active = None;
        }
        drop(s);
        if let Some((card, hold)) = prompt.card {
            // Answered, the card waits for the duty's word; else it waits
            // for the user, or for the shell, and is ended.
            let _ = card.send(ToCard::Done);
            if !prompt.ready {
                hold.end();
            }
        }
        if told {
            let _ = self
                .bus
                .call_no_reply(&key.0, &key.1, CALLBACK, "PromptDone", &[]);
        }
        if was_active {
            self.next();
        }
    }
}

pub fn serve(bus: &Bus, ctx: &Context, patience: Duration) -> Result<(), String> {
    let waker = Arc::new(Waker::new().map_err(|e| format!("cannot make a waker: {e}"))?);
    let (answers, answered) = mpsc::channel();
    let state: Rc<RefCell<State>> = Rc::default();
    let handler_state = state.clone();
    let handler_bus = bus.clone();
    let _object = bus
        .export(
            PATH,
            vec![Interface::new(INTERFACE)
                .method("BeginPrompting", "o", "")
                .method("PerformPrompt", "osa{sv}s", "")
                .method("StopPrompting", "o", "")],
            move |call: &Message, args: Vec<Value>| {
                handle(&handler_bus, &handler_state, call, args)
            },
        )
        .map_err(|e| format!("cannot put the prompter on the bus: {e}"))?;
    // Queued behind gcr's prompter if it runs just now; never let go to it.
    bus.request_name(NAME, NAME_QUEUE)
        .map_err(|e| format!("cannot ask for {NAME}: {e}"))?;
    let prompter = Prompter {
        ctx,
        bus,
        state: state.clone(),
        answers,
        waker: waker.clone(),
        patience,
    };
    loop {
        let mut fds = [bus.poll_fd(), PollFd::new(waker.fd(), POLLIN)];
        if let Err(e) = poll(&mut fds, bus.timeout()) {
            return Err(format!("could not wait: {e}"));
        }
        if let Err(e) = bus.dispatch() {
            return Err(format!("the session bus went: {e}"));
        }
        let calls = std::mem::take(&mut state.borrow_mut().calls);
        for call in calls {
            prompter.take(call);
        }
        if fds[1].ready() {
            waker.drain();
            while let Ok(answer) = answered.try_recv() {
                prompter.answered(answer);
            }
        }
    }
}

pub fn run(ctx: &Context) -> Result<(), String> {
    let bus = Bus::user().map_err(|e| e.to_string())?;
    serve(&bus, ctx, SHELL_STARTS)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::prompt::fake::Card;
    use crate::testing::{context, wait_until};
    use nova_sd::testing::{scratch, PrivateBus, Scratch};
    use std::time::Instant;

    #[test]
    fn the_card_says_what_the_keyring_asks() {
        let mut props = Props::default();
        props.update(&Value::options(vec![
            ("title", Value::str("Unlock Keyring")),
            ("message", Value::str("Authentication required")),
            ("description", Value::str(" “Tom &amp; Jerry” is locked ")),
            ("continue-label", Value::str("_Unlock")),
            ("choice-label", Value::str("Automatically _unlock")),
            ("choice-chosen", Value::Bool(true)),
        ]));
        let fields = |ask: &Ask| ask.fields.iter().map(|f| f.id.clone()).collect::<Vec<_>>();
        let card = ask(&props, Kind::Password);
        assert_eq!(
            [&card.title, &card.text, &card.accept],
            ["Unlock Keyring", "“Tom & Jerry” is locked", "Unlock"]
        );
        assert_eq!(fields(&card), ["password"]);
        assert_eq!(card.toggles[0].label, "Automatically unlock");
        assert!(card.toggles[0].value);

        props.password_new = true;
        props.choice_label.clear();
        let card = ask(&props, Kind::Password);
        assert_eq!(fields(&card), ["password", "confirm"]);
        assert!(card.toggles.is_empty());

        let props = Props {
            message: "Store passwords unencrypted?".into(),
            ..Props::default()
        };
        let card = ask(&props, Kind::Confirm);
        assert!(card.fields.is_empty());
        assert_eq!(
            [&card.title, &card.text, &card.accept],
            ["Keyring", "Store passwords unencrypted?", "Continue"]
        );
    }

    /// What the keyring's side hears on its callback.
    #[derive(Debug)]
    enum Heard {
        Ready(String, Vec<(Value, Value)>, String),
        Done,
    }

    /// The keyring's side, on its own connection: its callback object at
    /// <path>, and its calls to the prompter.
    struct Keyring {
        bus: Bus,
        path: &'static str,
        heard: Receiver<Heard>,
        exchange: RefCell<Exchange>,
        _slot: Slot,
    }

    /// An answer the keyring heard: the reply, what it says with it, and the
    /// password.
    struct Reply {
        reply: String,
        props: Vec<(Value, Value)>,
        password: Option<Vec<u8>>,
    }

    impl Reply {
        /// A property, out of both its variants.
        fn prop(&self, name: &str) -> Option<&Value> {
            let (_, value) = self.props.iter().find(|(k, _)| k.as_str() == Some(name))?;
            match value {
                Value::Variant(outer) => match outer.as_ref() {
                    Value::Variant(inner) => Some(inner),
                    _ => panic!("{name} is not in a variant of its own"),
                },
                _ => panic!("{name} is not in a variant"),
            }
        }
    }

    impl Keyring {
        fn new(address: &str, path: &'static str) -> Keyring {
            let bus = Bus::connect(address).unwrap();
            let (tx, heard) = mpsc::channel();
            let callback = Interface::new(CALLBACK)
                .method("PromptReady", "sa{sv}s", "")
                .method("PromptDone", "", "");
            let hear = move |_: &Message, args: Vec<Value>| {
                let text = |v: &Value| v.as_str().unwrap().to_owned();
                let heard = match &args[..] {
                    [reply, props, exchange] => {
                        let props = props.as_dict().unwrap().to_vec();
                        Heard::Ready(text(reply), props, text(exchange))
                    }
                    _ => Heard::Done,
                };
                tx.send(heard).unwrap();
                Ok(vec![])
            };
            let slot = bus.export(path, vec![callback], hear).unwrap();
            Keyring {
                bus,
                path,
                heard,
                exchange: RefCell::new(Exchange::new()),
                _slot: slot,
            }
        }

        fn call(&self, member: &str, rest: Vec<Value>) -> Result<(), Option<String>> {
            let args = [vec![Value::path(self.path)], rest].concat();
            match self.bus.call(NAME, PATH, INTERFACE, member, &args) {
                Ok(_) => Ok(()),
                Err(e) => Err(e.name().map(str::to_owned)),
            }
        }

        fn begin(&self) -> Result<(), Option<String>> {
            self.call("BeginPrompting", vec![])
        }

        fn stop(&self) -> Result<(), Option<String>> {
            self.call("StopPrompting", vec![])
        }

        fn perform(&self, kind: &str, props: Vec<(&str, Value)>) -> Result<(), Option<String>> {
            let exchange = self.exchange.borrow_mut().send(None).unwrap_or_default();
            let words = vec![
                Value::str(kind),
                Value::options(props),
                Value::str(exchange),
            ];
            self.call("PerformPrompt", words)
        }

        /// What is heard within <wait>, the bus turned meanwhile.
        fn hear(&self, wait: Duration) -> Option<Heard> {
            let until = Instant::now() + wait;
            while Instant::now() < until {
                self.bus.wait(Some(Duration::from_millis(20))).unwrap();
                self.bus.dispatch().unwrap();
                if let Ok(heard) = self.heard.try_recv() {
                    return Some(heard);
                }
            }
            None
        }

        fn ready(&self) -> Reply {
            let Some(Heard::Ready(reply, props, theirs)) = self.hear(Duration::from_secs(5)) else {
                panic!("no PromptReady")
            };
            let mut exchange = self.exchange.borrow_mut();
            assert!(exchange.receive(&theirs));
            Reply {
                reply,
                props,
                password: exchange.received().map(|p| p.to_vec()),
            }
        }

        fn done(&self) -> bool {
            matches!(self.hear(Duration::from_secs(5)), Some(Heard::Done))
        }
    }

    /// The duty on a bus.
    struct Duty {
        bus: PrivateBus,
        ctx: Context,
        _dir: Scratch,
    }

    fn start() -> Option<Duty> {
        let (bus, dir) = (PrivateBus::start()?, scratch("keyring"));
        let ctx = context(&dir);
        let (address, duty_ctx) = (bus.address.clone(), ctx.clone());
        thread::spawn(move || {
            let bus = Bus::connect(&address).unwrap();
            let _ = serve(&bus, &duty_ctx, Duration::from_millis(300));
        });
        let probe = Bus::connect(&bus.address).unwrap();
        wait_until("the name", || probe.name_owner(NAME).unwrap().is_some());
        Some(Duty {
            bus,
            ctx,
            _dir: dir,
        })
    }

    #[test]
    fn an_unlock_a_wrong_password_and_the_right_one() {
        let Some(duty) = start() else { return };
        let answers = [
            r#"{"password":"wrong","remember":"true"}"#,
            r#"{"password":"right","remember":"false"}"#,
        ];
        let card = Card::listen(&duty.ctx.runtime, &answers.map(Some));
        let keyring = Keyring::new(&duty.bus.address, "/p");
        keyring.begin().unwrap();
        let ready = keyring.ready();
        assert_eq!((ready.reply.as_str(), ready.props.len()), ("", 0));
        assert_eq!(ready.password, None);

        let choice = || ("choice-chosen", Value::Bool(false));
        let words = vec![
            ("title", Value::str("Unlock Login Keyring")),
            ("choice-label", Value::str("Automatically unlock")),
            choice(),
        ];
        keyring.perform("password", words).unwrap();
        let wrong = keyring.ready();
        assert_eq!(wrong.reply, "yes");
        assert_eq!(wrong.password.as_deref(), Some(&b"wrong"[..]));
        assert_eq!(wrong.prop("password-strength"), Some(&Value::Int32(1)));
        assert_eq!(wrong.prop("choice-chosen"), Some(&Value::Bool(true)));

        // Wrong: the keyring asks again with a warning; the card shakes.
        let warning = Value::str("The password was incorrect");
        keyring
            .perform("password", vec![("warning", warning), choice()])
            .unwrap();
        let right = keyring.ready();
        assert_eq!(right.password.as_deref(), Some(&b"right"[..]));
        assert_eq!(right.prop("choice-chosen"), Some(&Value::Bool(false)));
        keyring.stop().unwrap();
        assert!(keyring.done());

        let lines = card.lines_when_done();
        assert!(lines.iter().all(|(n, _)| *n == 0), "one card: {lines:?}");
        assert!(
            lines[0].1.contains(r#""title":"Unlock Login Keyring""#),
            "{lines:?}"
        );
        assert_eq!(
            lines[1].1,
            r#"{"type":"wrong","text":"The password was incorrect"}"#
        );
    }

    #[test]
    fn a_new_password_twice_a_cancel_and_one_question_at_a_time() {
        let Some(duty) = start() else { return };
        let answers = [
            r#"{"password":"one","confirm":"two"}"#,
            r#"{"password":"same","confirm":"same"}"#,
            "cancel",
        ];
        let card = Card::listen(&duty.ctx.runtime, &answers.map(Some));
        let first = Keyring::new(&duty.bus.address, "/p");
        let second = Keyring::new(&duty.bus.address, "/q");
        first.begin().unwrap();
        first.ready();
        second.begin().unwrap();
        assert!(second.hear(Duration::from_millis(200)).is_none());

        let new = vec![("password-new", Value::Bool(true))];
        first.perform("password", new).unwrap();
        assert_eq!(first.ready().password.as_deref(), Some(&b"same"[..]));
        let lines = card.lines();
        assert!(lines[1].1.contains("do not match"), "{lines:?}");
        first.stop().unwrap();
        assert!(first.done());

        // Now the second's turn; it is cancelled.
        second.ready();
        second.perform("confirm", vec![]).unwrap();
        let no = second.ready();
        assert!(no.reply == "no" && no.password.is_none());
        assert_eq!(no.prop("password-strength"), None);
    }

    #[test]
    fn calls_out_of_turn_are_refused_and_one_that_leaves_lets_the_next_ask() {
        let Some(duty) = start() else { return };
        // A card that never answers.
        let card = Card::listen(&duty.ctx.runtime, &[None]);
        let keyring = Keyring::new(&duty.bus.address, "/p");
        let failed = || Err(Some(FAILED.to_owned()));
        assert_eq!(keyring.perform("password", vec![]), failed());
        assert_eq!(keyring.stop(), failed());
        keyring.begin().unwrap();
        assert_eq!(keyring.begin(), failed());
        keyring.ready();
        let garbled = vec![
            Value::str("password"),
            Value::options(Vec::<(&str, Value)>::new()),
            Value::str("nonsense"),
        ];
        assert!(keyring.call("PerformPrompt", garbled).is_err());
        keyring.perform("password", vec![]).unwrap();
        wait_until("the card", || !card.lines().is_empty());
        assert_eq!(keyring.perform("password", vec![]), failed());
        assert_eq!(card.lines().len(), 1);

        let next = Keyring::new(&duty.bus.address, "/q");
        next.begin().unwrap();
        drop(keyring);
        next.ready();
        wait_until("the card's end", || card.ended() == [0]);
    }

    #[test]
    fn with_no_shell_to_ask_on_the_answer_is_no() {
        let Some(duty) = start() else { return };
        let keyring = Keyring::new(&duty.bus.address, "/p");
        keyring.begin().unwrap();
        keyring.ready();
        keyring.perform("password", vec![]).unwrap();
        assert_eq!(keyring.ready().reply, "no");
    }

    #[test]
    fn a_question_withdrawn_before_its_card_is_up_never_comes_up() {
        let Some(duty) = start() else { return };
        let keyring = Keyring::new(&duty.bus.address, "/p");
        keyring.begin().unwrap();
        keyring.ready();
        keyring.perform("password", vec![]).unwrap();
        // The shell does not listen yet: between two tries it is called off.
        thread::sleep(Duration::from_millis(50));
        keyring.stop().unwrap();
        let card = Card::listen(&duty.ctx.runtime, &[None]);
        thread::sleep(Duration::from_millis(600));
        assert!(card.lines().is_empty(), "{:?}", card.lines());
    }

    #[test]
    fn an_asker_that_does_not_hear_its_turn_lets_the_next_ask() {
        let Some(duty) = start() else { return };
        let keyring = Keyring::new(&duty.bus.address, "/p");
        let nowhere = [Value::path("/nowhere")];
        keyring
            .bus
            .call(NAME, PATH, INTERFACE, "BeginPrompting", &nowhere)
            .unwrap();
        keyring.begin().unwrap();
        keyring.ready();
    }
}
