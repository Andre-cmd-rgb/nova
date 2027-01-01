//! The password of a network that connects by itself, asked on the shell's
//! card: one that is not saved on this computer, or that the network does
//! not take any more.
//!
//! NetworkManager asks its secret agents, of which this is one, for what it
//! lacks. What the user has it connect is left to where they did that: the
//! network menu, Settings and nmcli ask in their own place once it says that
//! a password is missing. NetworkManager saves what is typed, and after a
//! Cancel leaves the network alone until it is asked to connect.

use std::cell::RefCell;
use std::rc::Rc;
use std::sync::{mpsc, Arc};
use std::thread;
use std::time::{Duration, Instant};

use nova_sd::poll::{poll, sooner, PollFd, POLLIN};
use nova_sd::{Bus, Deferred, Error, Interface, Message, Value};

use crate::common::{Context, Waker};
use crate::idle::one_line;
use crate::prompt::{Ask, Dialog, Field, Glyph, Hold, SHELL_STARTS};
use crate::say;

pub const DUTY: &str = "network-password";
const NM: &str = "org.freedesktop.NetworkManager";
const MANAGER_PATH: &str = "/org/freedesktop/NetworkManager/AgentManager";
const MANAGER: &str = "org.freedesktop.NetworkManager.AgentManager";
const AGENT_PATH: &str = "/org/freedesktop/NetworkManager/SecretAgent";
const AGENT: &str = "org.freedesktop.NetworkManager.SecretAgent";
const NO_SECRETS: &str = "org.freedesktop.NetworkManager.SecretAgent.NoSecrets";
const USER_CANCELED: &str = "org.freedesktop.NetworkManager.SecretAgent.UserCanceled";
const AGENT_CANCELED: &str = "org.freedesktop.NetworkManager.SecretAgent.AgentCanceled";
const NOT_AUTHORIZED: &str = "org.freedesktop.NetworkManager.SecretAgent.NotAuthorized";

/// GetSecrets' flags: the user may be asked; the password there is was
/// refused; the user had it connect.
const MAY_ASK: u64 = 1;
const REFUSED: u64 = 2;
const BY_HAND: u64 = 4;

const WIFI: &str = "802-11-wireless-security";
const SIGN_IN: &str = "802-1x";

/// NetworkManager waits two minutes for an answer.
const PATIENCE: Duration = Duration::from_secs(110);

/// What is asked about a network.
#[derive(Debug, Clone, PartialEq)]
struct Question {
    /// Its name, as the card shows it.
    network: String,
    /// The part of its settings the password is in, and its name there.
    setting: String,
    key: &'static str,
    /// Who signs in with it, where the network asks that.
    user: String,
    refused: bool,
}

/// GetSecrets' arguments, read; none for what is not asked about here.
fn question(args: &[Value]) -> Option<Question> {
    let [connection, _, setting, hints, flags] = args else {
        return None;
    };
    let flags = flags.as_u64()?;
    if flags & MAY_ASK == 0 || flags & BY_HAND != 0 {
        return None;
    }
    let setting = setting.as_str()?;
    let key = match setting {
        WIFI => "psk",
        SIGN_IN => "password",
        _ => return None,
    };
    // What it lacks may be another secret, a private key's password.
    let hints = hints.as_list().unwrap_or_default();
    if !hints.is_empty() && !hints.iter().any(|hint| hint.as_str() == Some(key)) {
        return None;
    }
    let of = |setting: &str, name: &str| connection.get(setting).and_then(|s| s.get(name));
    let text = |value: Option<&Value>| value.and_then(Value::as_str).unwrap_or("").to_owned();
    let ssid = of("802-11-wireless", "ssid").and_then(Value::as_bytes);
    let network = match ssid {
        Some(ssid) => String::from_utf8_lossy(&ssid).into_owned(),
        None => text(of("connection", "id")),
    };
    Some(Question {
        network: one_line(&network, 40),
        setting: setting.to_owned(),
        key,
        user: one_line(&text(of(SIGN_IN, "identity")), 60),
        refused: flags & REFUSED != 0,
    })
}

impl Question {
    fn card(&self) -> Ask {
        let mut ask = Ask::new(Glyph::Network, &format!("Connect to “{}”", self.network));
        ask.text = if self.refused {
            "It does not take the password saved for it.".into()
        } else {
            "Its password is not saved on this computer.".into()
        };
        let label = match self.user.as_str() {
            "" => "Password".into(),
            user => format!("Password for {user}"),
        };
        ask.fields.push(Field::secret("password", &label));
        ask.accept = "Connect".into();
        ask
    }

    /// The answer typed on the card, as NetworkManager takes it.
    fn ask(&self, ctx: &Context, card: &Hold) -> Option<Value> {
        let until = Instant::now() + PATIENCE;
        // NetworkManager asks as the session starts, before the shell listens.
        let mut dialog = Dialog::open_held(ctx, &self.card(), card, SHELL_STARTS)
            .inspect_err(|e| say!(DUTY, "no card to ask on: {e}"))
            .ok()??;
        loop {
            if card.ended(Some(&dialog)) {
                return None;
            }
            let left = until.saturating_duration_since(Instant::now());
            let typed = dialog.answer_within(left)?.remove("password")?;
            // Or 64, the key itself in hexadecimal.
            if self.key == "psk" && !(8..=64).contains(&typed.len()) {
                let _ = dialog.wrong("A Wi-Fi password has 8 to 63 characters.");
                continue;
            }
            if typed.is_empty() {
                let _ = dialog.wrong("Type the password.");
                continue;
            }
            dialog.done();
            let secrets = Value::options(vec![(self.key, Value::Str(typed))]);
            let settings = vec![(Value::str(&self.setting), secrets)];
            return Some(Value::Dict("s".into(), "a{sv}".into(), settings));
        }
    }
}

/// A question, as NetworkManager names it: the network's path, and the part
/// of its settings.
type Key = (String, String);

enum Call {
    Ask(Key, Question, Deferred),
    Cancel(Key),
}

/// What the agent's handler leaves for the loop.
#[derive(Default)]
struct Shared {
    /// NetworkManager's name on the bus, and whether it is a new one.
    owner: Option<String>,
    met: bool,
    calls: Vec<Call>,
}

fn take(shared: &mut Shared, call: &Message, args: &[Value]) -> nova_sd::Result<Vec<Value>> {
    if shared.owner.is_none() || call.sender() != shared.owner.as_deref() {
        return Err(Error::bus(NOT_AUTHORIZED, "only NetworkManager asks this"));
    }
    let key = |at: usize| {
        let word = |at: usize| args.get(at).and_then(Value::as_str).unwrap_or("");
        (word(at).to_owned(), word(at + 1).to_owned())
    };
    match call.member() {
        Some("GetSecrets") => {
            let question = question(args)
                .ok_or_else(|| Error::bus(NO_SECRETS, "not a password Nova asks for"))?;
            let asked = Call::Ask(key(1), question, call.defer()?);
            shared.calls.push(asked);
        }
        Some("CancelGetSecrets") => shared.calls.push(Call::Cancel(key(0))),
        // SaveSecrets, DeleteSecrets: none are kept here.
        _ => {}
    }
    Ok(vec![])
}

fn interface() -> Interface {
    Interface::new(AGENT)
        .method("GetSecrets", "a{sa{sv}}osasu", "a{sa{sv}}")
        .method("CancelGetSecrets", "os", "")
        .method("SaveSecrets", "a{sa{sv}}o", "")
        .method("DeleteSecrets", "a{sa{sv}}o", "")
}

/// Has NetworkManager ask here.
fn register(bus: &Bus) {
    let name = [Value::str("nova-sessiond")];
    for _ in 0..10 {
        match bus.call(NM, MANAGER_PATH, MANAGER, "Register", &name) {
            // Just started, it has its name before its objects.
            Err(e) if e.name().is_some_and(|n| n.contains(".Error.Unknown")) => {
                thread::sleep(Duration::from_millis(300));
            }
            Err(e) => return say!(DUTY, "NetworkManager will not ask here: {e}"),
            Ok(_) => return,
        }
    }
    say!(DUTY, "NetworkManager has no secret agents");
}

/// A question on its card, and the call it answers.
struct Open {
    key: Key,
    card: Arc<Hold>,
    kept: Deferred,
}

/// Takes the cards of <which> away, unanswered.
fn end(open: &mut Vec<Open>, which: impl Fn(&Key) -> bool) {
    while let Some(at) = open.iter().position(|one| which(&one.key)) {
        let one = open.swap_remove(at);
        one.card.end();
        let _ = one
            .kept
            .reply(Err(Error::bus(AGENT_CANCELED, "called off")));
    }
}

/// Answers NetworkManager on <bus>, whenever there is one, until the bus goes.
pub fn serve(bus: &Bus, ctx: &Context) -> Result<(), String> {
    let waker = Arc::new(Waker::new().map_err(|e| format!("cannot make a waker: {e}"))?);
    let (tell, answered) = mpsc::channel::<(Arc<Hold>, Option<Value>)>();
    let shared = Rc::new(RefCell::new(Shared::default()));
    let calls = shared.clone();
    let _agent = bus
        .export(
            AGENT_PATH,
            vec![interface()],
            move |call: &Message, args: Vec<Value>| take(&mut calls.borrow_mut(), call, &args),
        )
        .map_err(|e| e.to_string())?;
    let met = shared.clone();
    let (_watch, owner) = bus
        .watch_name(NM, move |owner| {
            let mut shared = met.borrow_mut();
            shared.owner = owner.map(str::to_owned);
            shared.met = true;
        })
        .map_err(|e| e.to_string())?;
    {
        let mut shared = shared.borrow_mut();
        shared.owner = owner;
        shared.met = true;
    }
    let mut open: Vec<Open> = Vec::new();
    loop {
        if std::mem::take(&mut shared.borrow_mut().met) {
            end(&mut open, |_| true);
            let there = shared.borrow().owner.is_some();
            if there {
                register(bus);
            }
        }
        let calls = std::mem::take(&mut shared.borrow_mut().calls);
        for call in calls {
            let (key, question, kept) = match call {
                Call::Ask(key, question, kept) => (key, question, kept),
                Call::Cancel(key) => {
                    end(&mut open, |other| *other == key);
                    continue;
                }
            };
            end(&mut open, |other| *other == key);
            let card = Arc::new(Hold::default());
            open.push(Open {
                key: key.clone(),
                card: card.clone(),
                kept,
            });
            let (ctx, tell, waker) = (ctx.clone(), tell.clone(), waker.clone());
            let started = thread::Builder::new()
                .name("network-ask".into())
                .stack_size(256 * 1024)
                .spawn(move || {
                    let answer = question.ask(&ctx, &card);
                    let _ = tell.send((card, answer));
                    waker.wake();
                });
            if let Err(e) = started {
                say!(DUTY, "could not ask: {e}");
                end(&mut open, |other| *other == key);
            }
        }
        for (card, answer) in answered.try_iter() {
            // One called off has been answered.
            let Some(at) = open.iter().position(|one| Arc::ptr_eq(&one.card, &card)) else {
                continue;
            };
            let answer = answer
                .map(|secrets| vec![secrets])
                .ok_or_else(|| Error::bus(USER_CANCELED, "no password was given"));
            if let Err(e) = open.swap_remove(at).kept.reply(answer) {
                say!(DUTY, "could not answer NetworkManager: {e}");
            }
        }
        let mut fds = [bus.poll_fd(), PollFd::new(waker.fd(), POLLIN)];
        poll(&mut fds, sooner(bus.timeout(), None)).map_err(|e| format!("could not wait: {e}"))?;
        if fds[1].ready() {
            waker.drain();
        }
        if let Err(e) = bus.dispatch() {
            end(&mut open, |_| true);
            return Err(format!("the system bus went: {e}"));
        }
    }
}

pub fn run(ctx: &Context) -> Result<(), String> {
    let bus = ctx.system_bus().map_err(|e| e.to_string())?;
    serve(&bus, ctx)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::prompt::fake::Card;
    use crate::testing::{context, duty, wait_until, Service};
    use nova_sd::testing::{scratch, PrivateBus};
    use std::any::Any;
    use std::sync::Mutex;

    const HOME: &str = "/org/freedesktop/NetworkManager/Settings/1";

    fn settings(entries: Vec<(&str, Vec<(&str, Value)>)>) -> Value {
        let entries = entries
            .into_iter()
            .map(|(name, options)| (Value::str(name), Value::options(options)));
        Value::Dict("s".into(), "a{sv}".into(), entries.collect())
    }

    fn home() -> Value {
        let ssid = b"Home\n5G".iter().map(|b| Value::Byte(*b)).collect();
        settings(vec![
            ("connection", vec![("id", Value::str("Home 1"))]),
            (
                "802-11-wireless",
                vec![("ssid", Value::Array("y".into(), ssid))],
            ),
        ])
    }

    fn asked(connection: Value, setting: &str, hint: &str, flags: u64) -> Vec<Value> {
        vec![
            connection,
            Value::path(HOME),
            Value::str(setting),
            Value::strings(&[hint]),
            Value::Uint32(flags as u32),
        ]
    }

    #[test]
    fn a_question_is_read_and_what_is_asked_elsewhere_is_left() {
        let wifi = |flags| question(&asked(home(), WIFI, "psk", flags));
        let asks = wifi(MAY_ASK).unwrap();
        assert_eq!((asks.network.as_str(), asks.key), ("Home 5G", "psk"));
        assert_eq!(
            asks.card().text,
            "Its password is not saved on this computer."
        );
        assert!(wifi(MAY_ASK | REFUSED).unwrap().refused);
        // By hand, in the menu, which asks itself; and by nobody.
        assert_eq!(wifi(MAY_ASK | REFUSED | BY_HAND), None);
        assert_eq!(wifi(REFUSED), None);

        let office = || {
            settings(vec![
                ("connection", vec![("id", Value::str("Office"))]),
                (SIGN_IN, vec![("identity", Value::str("ada@example.org"))]),
            ])
        };
        let asks = question(&asked(office(), SIGN_IN, "password", MAY_ASK)).unwrap();
        let card = asks.card();
        assert_eq!(card.title, "Connect to “Office”");
        assert_eq!(card.fields[0].label, "Password for ada@example.org");
        let key = asked(office(), SIGN_IN, "private-key-password", MAY_ASK);
        assert_eq!(question(&key), None);
        assert_eq!(question(&asked(office(), "vpn", "password", MAY_ASK)), None);
    }

    /// NetworkManager, as far as an agent knows it, and the agent that
    /// registered with it.
    fn manager(address: &str) -> (Service, Arc<Mutex<Option<String>>>) {
        let agent: Arc<Mutex<Option<String>>> = Arc::default();
        let who = agent.clone();
        let service = Service::start(address, move |bus| {
            let register = move |call: &Message, _: Vec<Value>| {
                *who.lock().unwrap() = call.sender().map(str::to_owned);
                Ok(vec![])
            };
            let is = vec![Interface::new(MANAGER).method("Register", "s", "")];
            let manager = bus.export(MANAGER_PATH, is, register).unwrap();
            assert!(bus.request_name(NM, 0).unwrap());
            Box::new(manager) as Box<dyn Any>
        });
        wait_until("an agent", || agent.lock().unwrap().is_some());
        (service, agent)
    }

    #[test]
    fn a_network_that_connects_by_itself_is_asked_about_on_the_card() {
        let Some(private) = PrivateBus::start() else {
            return;
        };
        let dir = scratch("network");
        let ctx = context(&dir);
        let answers = [
            Some(r#"{"password":"short"}"#),
            Some(r#"{"password":"long enough"}"#),
            Some("cancel"),
            None,
        ];
        // Before there is a NetworkManager, and as another takes its place.
        let _duty = duty(&private.address, &ctx, serve);
        drop(manager(&private.address));
        let (service, agent) = manager(&private.address);
        let agent = agent.lock().unwrap().clone().unwrap();

        // Has the manager call the agent; its answer is heard as the
        // password, "ok", or the error's last word.
        let heard: Arc<Mutex<Vec<String>>> = Arc::default();
        let call = |member: &'static str, args: Vec<Value>| {
            let (agent, heard) = (agent.clone(), heard.clone());
            let answered = move |answer: nova_sd::Result<Vec<Value>>| {
                let said = match &answer {
                    Ok(values) => values
                        .first()
                        .and_then(|all| all.get(WIFI)?.get("psk")?.as_str())
                        .unwrap_or("ok"),
                    Err(e) => e.name().unwrap_or("?").rsplit('.').next().unwrap(),
                };
                heard.lock().unwrap().push(said.to_owned());
            };
            service.send(move |bus, _| {
                bus.call_async(&agent, AGENT_PATH, AGENT, member, &args, None, answered)
                    .unwrap();
            });
        };
        let secrets = |flags| call("GetSecrets", asked(home(), WIFI, "psk", flags));
        let hears = |said: &str| {
            wait_until(said, || heard.lock().unwrap().iter().any(|l| l == said));
        };

        secrets(MAY_ASK | BY_HAND);
        hears("NoSecrets");
        // Asked as the session starts: the shell listens only later.
        secrets(MAY_ASK | REFUSED);
        thread::sleep(Duration::from_millis(400));
        assert!(!heard.lock().unwrap().iter().any(|l| l == "UserCanceled"));
        let card = Card::listen(&ctx.runtime, &answers);
        hears("long enough");
        let lines = card.lines();
        let asks = r#""glyph":"network","title":"Connect to “Home 5G”""#;
        assert!(lines[0].1.contains(asks), "{lines:?}");
        assert!(lines[1].1.contains("8 to 63 characters"), "{lines:?}");
        secrets(MAY_ASK);
        hears("UserCanceled");
        // Called off, the card goes.
        wait_until("the cards gone", || card.ended().len() == 2);
        let before = card.lines().len();
        secrets(MAY_ASK);
        wait_until("the card", || card.lines().len() > before);
        let args = vec![Value::path(HOME), Value::str(WIFI)];
        call("CancelGetSecrets", args);
        hears("AgentCanceled");
        wait_until("no card left", || card.ended().len() == 3);

        // Nobody else is told a password, or has one asked for.
        let stranger = Bus::connect(&private.address).unwrap();
        let args = asked(home(), WIFI, "psk", MAY_ASK);
        let answer = stranger.call(&agent, AGENT_PATH, AGENT, "GetSecrets", &args);
        assert_eq!(answer.unwrap_err().name(), Some(NOT_AUTHORIZED));
    }
}
