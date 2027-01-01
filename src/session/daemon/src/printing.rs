//! Printing: what a printer asks of the user while their documents wait for
//! it, and the name and password it wants for a job.
//!
//! CUPS's D-Bus notifier sends its signals to whoever has a subscription:
//! `nova-printers subscribe` takes one, and does nothing while CUPS is not
//! running, so that nothing here starts it. The signals say no job's owner,
//! so a job created is a look, no more: `nova-printers watch` says how the
//! printers holding this user's jobs are, every few seconds while there are
//! any.

use std::cell::RefCell;
use std::collections::{HashMap, HashSet};
use std::fs;
use std::io::Write;
use std::path::Path;
use std::process::Stdio;
use std::rc::Rc;
use std::sync::mpsc::{self, Sender};
use std::sync::{Arc, Mutex};
use std::thread;
use std::time::{Duration, Instant};

use nova_sd::json::quote;
use nova_sd::poll::{poll, sooner, PollFd, POLLIN};
use nova_sd::{Bus, Message, Value};

use crate::clock::STAMP;
use crate::common::{retry_busy, Context, FolderWatch, IN_CLOSE_WRITE, IN_CREATE, IN_MOVED_TO};
use crate::idle::one_line;
use crate::prompt::{Ask, Dialog, Ender, Field, Glyph};
use crate::say;

pub const DUTY: &str = "printing";
const NOTIFIER_PATH: &str = "/org/cups/cupsd/Notifier";
const NOTIFIER: &str = "org.cups.cupsd.Notifier";
/// What `nova-printers sign-in` writes in the runtime folder: the printer and
/// the held job to ask about again, a line each.
const SWITCH: &str = "printer-sign-in";
/// The answers a card takes before it goes; the job stays held.
const TRIES: u32 = 3;
pub const SYSTEMD: &str = "org.freedesktop.systemd1";
pub const SYSTEMD_PATH: &str = "/org/freedesktop/systemd1";
pub const MANAGER: &str = "org.freedesktop.systemd1.Manager";
const GLYPH: &str = "\u{f042a}";

#[derive(Clone)]
pub struct Setup {
    /// After a signal of CUPS's, how long it is let settle.
    pub settle: Duration,
    /// How often the printers are asked while jobs are left.
    pub watch: Duration,
    /// How often the subscription, a day long, is renewed while CUPS runs.
    pub renew: Duration,
    /// How often a job is looked at once its password was given, and for how
    /// long at most, to know whether the printer took it.
    pub check: Duration,
    pub patience: Duration,
    /// Whose jobs count.
    pub user: String,
}

impl Default for Setup {
    fn default() -> Setup {
        Setup {
            settle: Duration::from_secs(2),
            watch: Duration::from_secs(5),
            renew: Duration::from_secs(12 * 3600),
            check: Duration::from_secs(1),
            patience: Duration::from_secs(30),
            user: std::env::var("USER").unwrap_or_default(),
        }
    }
}

/// A notification with a button that opens Settings' Printers page.
#[derive(Debug, Clone, PartialEq)]
pub struct Notice {
    pub headline: &'static str,
    pub text: String,
    /// What the page is to show.
    pub payload: String,
}

/// A printer, as `nova-printers watch` says it.
#[derive(Debug, Clone, PartialEq)]
pub struct Printer {
    pub name: String,
    /// IPP's printer-state: 3 idle, 4 printing, 5 stopped.
    pub state: i32,
    pub reasons: Vec<String>,
}

/// A job of the user's, as `nova-printers watch` says it.
#[derive(Debug, Clone, PartialEq)]
pub struct Job {
    pub printer: String,
    pub id: String,
    pub reasons: Vec<String>,
    pub name: String,
}

#[derive(Debug, Default, PartialEq)]
pub struct Watched {
    pub printers: Vec<Printer>,
    pub jobs: Vec<Job>,
}

/// What `nova-printers watch` printed: a tab-separated line for each printer
/// the user has jobs on (`printer name state reasons accepting`) and for each
/// of their jobs (`job printer id state reasons name`).
pub fn parse_watch(text: &str) -> Watched {
    let mut watched = Watched::default();
    let reasons = |field: &str| -> Vec<String> {
        let reasons = field.split(',').filter(|r| !r.is_empty());
        reasons.map(String::from).collect()
    };
    for line in text.lines() {
        match line.split('\t').collect::<Vec<_>>()[..] {
            ["printer", name, state, why, ..] => watched.printers.push(Printer {
                name: name.into(),
                state: state.parse().unwrap_or(3),
                reasons: reasons(why),
            }),
            ["job", printer, id, _state, why, name] => watched.jobs.push(Job {
                printer: printer.into(),
                id: id.into(),
                reasons: reasons(why),
                name: name.into(),
            }),
            _ => {}
        }
    }
    watched
}

/// Whether <reasons> has one of <words>: IPP's keywords end in -error,
/// -warning or -report to say how bad.
fn has(reasons: &[String], words: &[&str]) -> bool {
    reasons.iter().any(|reason| {
        let keyword = ["-error", "-warning", "-report"]
            .iter()
            .find_map(|suffix| reason.strip_suffix(suffix))
            .unwrap_or(reason);
        words.contains(&keyword)
    })
}

impl Job {
    fn asks_for_password(&self) -> bool {
        let words = ["cups-held-for-authentication", "auth-info-required"];
        has(&self.reasons, &words)
    }

    /// Its problem's key.
    fn key(&self) -> String {
        format!("{}/auth/{}", self.printer, self.id)
    }
}

/// A problem the user has to do something about, and the notice for it. <key>
/// says which problem of which printer or job it is. A held job's name and
/// password are asked for on a card, and the notice is for when there is none.
#[derive(Debug, PartialEq)]
pub struct Problem {
    pub key: String,
    pub notice: Notice,
    pub sign_in: Option<Job>,
}

/// What a printer's reasons ask of the user: the problem, the reasons, the
/// headline and what follows the printer's name.
const NEEDS: [(&str, &[&str], &str, &str); 5] = [
    (
        "paper",
        &["media-empty", "media-needed"],
        "Printer out of paper",
        "is out of paper. Add paper and printing carries on.",
    ),
    (
        "jam",
        &["media-jam"],
        "Paper jam",
        "has a paper jam. Clear it and printing carries on.",
    ),
    (
        "cover",
        &["cover-open", "door-open", "interlock-open"],
        "Printer cover open",
        "has a cover open. Close it and printing carries on.",
    ),
    (
        "supply",
        &["toner-empty", "marker-supply-empty"],
        "Printer out of ink or toner",
        "is out of ink or toner. Replace it and printing carries on.",
    ),
    (
        "offline",
        &["offline"],
        "Printer cannot be reached",
        "cannot be reached. Check that it is on and connected.",
    ),
];

/// What is wrong with the printers and the jobs, in plain words. A name comes
/// from a device or an app: one plain line of it.
pub fn problems(watched: &Watched) -> Vec<Problem> {
    let mut found = Vec::new();
    for printer in &watched.printers {
        let r = &printer.reasons;
        let mut say = |kind: &str, headline, text: &str| {
            let quoted = quote(&printer.name);
            found.push(Problem {
                key: format!("{}/{kind}", printer.name),
                notice: Notice {
                    headline,
                    text: format!("“{}” {text}", one_line(&printer.name, 80)),
                    payload: format!(r#"{{"page":"printers","printer":{quoted}}}"#),
                },
                sign_in: None,
            });
        };
        for (kind, reasons, headline, text) in NEEDS {
            if has(r, reasons) {
                say(kind, headline, text);
            }
        }
        // Stopped by none of these, nor by the user, who paused it.
        let paused = has(r, &["paused", "moving-to-paused"]);
        if printer.state == 5 && !paused && !NEEDS.iter().any(|(_, why, ..)| has(r, why)) {
            say(
                "stopped",
                "Printer stopped",
                "has stopped. Check the printer.",
            );
        }
    }
    for job in watched.jobs.iter().filter(|job| job.asks_for_password()) {
        let (printer, document) = (one_line(&job.printer, 80), one_line(&job.name, 80));
        found.push(Problem {
            key: job.key(),
            notice: Notice {
                headline: "Printer asks for a password",
                text: format!(
                    "“{printer}” asks for a user name and password to print “{document}”."
                ),
                payload: format!(
                    r#"{{"page":"printers","printer":{},"job":{}}}"#,
                    quote(&job.printer),
                    quote(&job.id)
                ),
            },
            sign_in: Some(job.clone()),
        });
    }
    found
}

/// The problems of <found> that were not said already. What is said stays
/// said for as long as the problem lasts.
pub fn news(told: &mut HashSet<String>, found: Vec<Problem>) -> Vec<Problem> {
    told.retain(|key| found.iter().any(|p| &p.key == key));
    found
        .into_iter()
        .filter(|p| told.insert(p.key.clone()))
        .collect()
}

/// The card for <job>, with <user> as the name to begin with: a printer at
/// work often wants the same name as the computer.
pub fn sign_in_ask(job: &Job, user: &str) -> Ask {
    let (printer, document) = (one_line(&job.printer, 80), one_line(&job.name, 80));
    let mut ask = Ask::new(Glyph::Printer, &format!("Sign in to “{printer}”"));
    ask.text = if document.is_empty() {
        "The printer asks for a user name and password.".into()
    } else {
        format!("To print “{document}”, the printer asks for a user name and password.")
    };
    ask.fields.push(Field::plain("user", "User name", user));
    ask.fields.push(Field::secret("password", "Password"));
    ask.accept = "Print".into();
    ask
}

/// The cards up, by their problem's key, with the hold on each once it is
/// open; a key taken away calls the card off.
type Cards = Arc<Mutex<HashMap<String, Option<Ender>>>>;

/// What the threads that ask for a password share.
#[derive(Clone)]
struct Asker {
    ctx: Context,
    setup: Setup,
    tell: Sender<Notice>,
    cards: Cards,
}

impl Asker {
    /// How the printers holding the user's jobs are. Nothing when CUPS cannot
    /// be asked, which is no job left to watch.
    fn watched(&self) -> Watched {
        let mut command = self.ctx.command("nova-printers");
        command.args(["watch", &self.setup.user]);
        match retry_busy(|| command.output()) {
            Ok(out) if out.status.success() => parse_watch(&String::from_utf8_lossy(&out.stdout)),
            Ok(_) => Watched::default(),
            Err(e) => {
                say!(DUTY, "could not run nova-printers: {e}");
                Watched::default()
            }
        }
    }

    /// Hands <user> and <password> to CUPS for the held job on nova-printers'
    /// standard input, never as an argument, which anyone may read. The
    /// printer has not seen them yet.
    fn authenticate(&self, job: &Job, user: &str, password: &str) -> std::io::Result<bool> {
        let mut command = self.ctx.command("nova-printers");
        command
            .args(["authenticate", &job.printer, &job.id])
            .stdin(Stdio::piped())
            .stdout(Stdio::null());
        let mut child = retry_busy(|| command.spawn())?;
        if let Some(mut stdin) = child.stdin.take() {
            let mut lines = format!("{user}\n{password}\n").into_bytes();
            let _ = stdin.write_all(&lines);
            lines.fill(0);
        }
        Ok(child.wait()?.success())
    }

    /// Whether the printer took the answer to <job>: CUPS lets the job go at
    /// once, and holds it again when the printer refuses.
    fn taken(&self, job: &Job) -> bool {
        let until = Instant::now() + self.setup.patience;
        while Instant::now() < until {
            thread::sleep(self.setup.check);
            let jobs = self.watched().jobs;
            match jobs.iter().find(|now| now.key() == job.key()) {
                None => break,
                Some(now) if now.asks_for_password() => return false,
                Some(_) => {}
            }
        }
        true
    }

    /// Asks for <job>'s user name and password until the printer takes them,
    /// the card is cancelled or called off, or TRIES answers did not do.
    fn sign_in(&self, job: &Job, notice: Notice) {
        let mut dialog = match Dialog::open(&self.ctx, &sign_in_ask(job, &self.setup.user)) {
            Ok(dialog) => dialog,
            Err(e) => {
                say!(DUTY, "no card to ask for a printer's password on: {e}");
                let _ = self.tell.send(notice);
                return;
            }
        };
        match self.cards.lock().unwrap().get_mut(&job.key()) {
            Some(slot) => *slot = dialog.ender().ok(),
            // Called off while it opened: the job went.
            None => return,
        }
        for tries in 1..=TRIES {
            let Some(mut values) = dialog.answer() else {
                return;
            };
            let name = values.remove("user").unwrap_or_default();
            let mut password = values.remove("password").unwrap_or_default();
            let given = self.authenticate(job, name.trim(), &password);
            // SAFETY: zeroes are valid UTF-8.
            unsafe { password.as_bytes_mut().fill(0) };
            let wrong = match given {
                Ok(true) if self.taken(job) => break,
                Ok(true) => "That user name and password did not work.",
                _ => "The printer could not be asked. Try again.",
            };
            let _ = dialog.wrong(wrong);
            if tries == TRIES {
                break;
            }
        }
        dialog.done();
    }

    /// The card for <job>, on a thread of its own, unless one is up already.
    fn start_sign_in(&self, job: Job, notice: Notice) {
        let key = job.key();
        if self.cards.lock().unwrap().contains_key(&key) {
            return;
        }
        self.cards.lock().unwrap().insert(key.clone(), None);
        let (asker, said) = (self.clone(), notice.clone());
        let started = thread::Builder::new()
            .name("printing-sign-in".into())
            .stack_size(256 * 1024)
            .spawn(move || {
                asker.sign_in(&job, notice);
                asker.cards.lock().unwrap().remove(&job.key());
            });
        if let Err(e) = started {
            say!(DUTY, "could not ask for a printer's password: {e}");
            self.cards.lock().unwrap().remove(&key);
            let _ = self.tell.send(said);
        }
    }

    /// Calls off the cards of jobs that are gone: printed, or cancelled.
    fn call_off(&self, watched: &Watched) {
        self.cards.lock().unwrap().retain(|key, ender| {
            let here = watched.jobs.iter().any(|job| job.key() == *key);
            if let (false, Some(ender)) = (here, ender) {
                ender.end();
            }
            here
        });
    }
}

/// The held job the switch names, as its problem's key. The switch is taken
/// away: it says it once.
fn switched(runtime: &Path) -> Option<String> {
    let path = runtime.join(SWITCH);
    let text = fs::read_to_string(&path).ok()?;
    let _ = fs::remove_file(&path);
    let (printer, job) = text.trim_end().split_once('\n')?;
    Some(format!("{printer}/auth/{job}"))
}

/// Sends the notices one after another on a thread of its own, so that
/// asking the printers never waits for one.
fn notifier(ctx: &Context) -> Result<Sender<Notice>, String> {
    let (tell, told) = mpsc::channel::<Notice>();
    let ctx = ctx.clone();
    thread::Builder::new()
        .name("printing-say".into())
        .stack_size(128 * 1024)
        .spawn(move || {
            for notice in told {
                let mut command = ctx.command("nova-notification-send");
                // After --, both are text whatever a printer calls itself,
                // and the second is markup, where a document's name says none.
                let text = notice.text.replace('&', "&amp;").replace('<', "&lt;");
                command.args(["-u", "normal", "-g", GLYPH, "--"]);
                command.args([notice.headline, &text]);
                command.args(["--button", "Open printers", "--exec", "nova-shell"]);
                command.args(["shell", "summon", "nova.settings", &notice.payload]);
                if let Err(e) = retry_busy(|| command.output()) {
                    say!(DUTY, "could not run nova-notification-send: {e}");
                }
            }
        })
        .map_err(|e| format!("could not start the notices' thread: {e}"))?;
    Ok(tell)
}

/// The subscription to CUPS's signals, made or renewed on a thread of its own:
/// it asks CUPS, which can take a moment.
fn subscribe(ctx: &Context) {
    let mut command = ctx.command("nova-printers");
    command.arg("subscribe");
    let started = thread::Builder::new()
        .name("printing-subscribe".into())
        .stack_size(128 * 1024)
        .spawn(move || {
            if let Err(e) = retry_busy(|| command.status()) {
                say!(DUTY, "could not run nova-printers: {e}");
            }
        });
    if let Err(e) = started {
        say!(DUTY, "could not subscribe to CUPS's signals: {e}");
    }
}

/// Whether CUPS runs, as systemd has it. Asking starts nothing.
fn cups_runs(system: &Bus) -> bool {
    let unit = "/org/freedesktop/systemd1/unit/cups_2eservice";
    let asked = system.call_timeout(
        SYSTEMD,
        unit,
        "org.freedesktop.DBus.Properties",
        "Get",
        &[
            Value::str("org.freedesktop.systemd1.Unit"),
            Value::str("ActiveState"),
        ],
        Some(Duration::from_secs(5)),
    );
    let state = asked.ok().and_then(|answer| answer.into_iter().next());
    state.is_some_and(|state| state.unvariant().as_str() == Some("active"))
}

enum Event {
    /// A job was created: the user's, or another's.
    Queued,
    /// CUPS said something else about a printer or a job.
    Changed,
    /// systemd started CUPS, or stopped it.
    Cups,
}

pub fn serve(system: &Bus, ctx: &Context, setup: Setup) -> Result<(), String> {
    let runtime = ctx
        .runtime_dir()
        .map_err(|e| format!("no runtime folder: {e}"))?
        .to_owned();
    let switch = FolderWatch::new(&runtime, IN_CLOSE_WRITE | IN_MOVED_TO | IN_CREATE)
        .map_err(|e| format!("cannot watch {}: {e}", runtime.display()))?;
    let asker = Asker {
        ctx: ctx.clone(),
        setup: setup.clone(),
        tell: notifier(ctx)?,
        cards: Cards::default(),
    };
    // CUPS may run already, with jobs.
    let events = Rc::new(RefCell::new(vec![Event::Cups]));

    let queue = events.clone();
    let rule = nova_sd::rule(&[
        ("type", "signal"),
        ("path", NOTIFIER_PATH),
        ("interface", NOTIFIER),
    ])
    .map_err(|e| e.to_string())?;
    let _notifier = system
        .add_match(&rule, move |m: &Message| {
            queue.borrow_mut().push(match m.member() {
                Some("JobCreated") => Event::Queued,
                _ => Event::Changed,
            });
        })
        .map_err(|e| e.to_string())?;

    // systemd sends its jobs' ends to the ones that subscribed.
    let queue = events.clone();
    let rule = nova_sd::rule(&[
        ("type", "signal"),
        ("sender", SYSTEMD),
        ("interface", MANAGER),
        ("member", "JobRemoved"),
    ])
    .map_err(|e| e.to_string())?;
    let _cups = system
        .add_match(&rule, move |m: &Message| {
            // JobRemoved's id, job, unit and result.
            if matches!(
                m.args().as_deref(),
                Ok([_, _, unit, result])
                    if unit.as_str() == Some("cups.service") && result.as_str() == Some("done")
            ) {
                queue.borrow_mut().push(Event::Cups);
            }
        })
        .map_err(|e| e.to_string())?;
    let asked = system.call_no_reply(SYSTEMD, SYSTEMD_PATH, MANAGER, "Subscribe", &[]);
    if let Err(e) = asked {
        say!(DUTY, "could not subscribe to systemd's jobs: {e}");
    }

    let mut told: HashSet<String> = HashSet::new();
    let mut look_at: Option<Instant> = None;
    let mut renew_at: Option<Instant> = None;
    loop {
        let now = Instant::now();
        let mut renew = renew_at.is_some_and(|at| at <= now);
        let mut look = false;
        for event in events.borrow_mut().drain(..) {
            match event {
                Event::Queued => look = true,
                // No look by itself, but one that is due comes sooner.
                Event::Changed => look |= look_at.is_some(),
                Event::Cups => (renew, look) = (true, true),
            }
        }
        if renew {
            renew_at = cups_runs(system).then(|| now + setup.renew);
            match renew_at {
                Some(_) => subscribe(ctx),
                // A look would start CUPS.
                None => look = false,
            }
        }
        if look {
            let soon = now + setup.settle;
            look_at = Some(look_at.map_or(soon, |at| at.min(soon)));
        }
        if look_at.is_some_and(|at| at <= now) {
            let watched = asker.watched();
            asker.call_off(&watched);
            look_at = (!watched.jobs.is_empty()).then(|| now + setup.watch);
            let found = if watched.jobs.is_empty() {
                Vec::new()
            } else {
                problems(&watched)
            };
            for problem in news(&mut told, found) {
                match problem.sign_in {
                    Some(job) => asker.start_sign_in(job, problem.notice),
                    None => drop(asker.tell.send(problem.notice)),
                }
            }
        }
        let until = match (renew_at, look_at) {
            (Some(renew), Some(look)) => Some(renew.min(look)),
            (renew, look) => renew.or(look),
        };
        let until = until.map(|at| at.saturating_duration_since(Instant::now()));
        let mut fds = [system.poll_fd(), PollFd::new(switch.fd(), POLLIN)];
        poll(&mut fds, sooner(system.timeout(), until))
            .map_err(|e| format!("could not wait: {e}"))?;
        if fds[1].ready() {
            let names = switch.names();
            // The subscription may have run out while the computer slept.
            if names.iter().any(|n| n == STAMP) {
                events.borrow_mut().push(Event::Cups);
            }
            // Printers' Sign in: the job is asked about again, at once.
            if names.iter().any(|n| n == SWITCH) {
                if let Some(key) = switched(&runtime) {
                    told.remove(&key);
                    look_at = Some(Instant::now());
                }
            }
        }
        system
            .dispatch()
            .map_err(|e| format!("the system bus went: {e}"))?;
    }
}

pub fn run(ctx: &Context) -> Result<(), String> {
    let system = ctx.system_bus().map_err(|e| e.to_string())?;
    serve(&system, ctx, Setup::default())
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::prompt::fake::Card;
    use crate::testing::{calls, context, stub, wait_until, Service};
    use nova_sd::testing::{scratch, PrivateBus, Scratch};
    use nova_sd::{Handler, Interface};
    use std::any::Any;

    fn printer(name: &str, state: i32, reasons: &[&str]) -> Printer {
        Printer {
            name: name.into(),
            state,
            reasons: reasons.iter().map(|r| r.to_string()).collect(),
        }
    }

    fn job(printer: &str, reason: &str, name: &str) -> Job {
        Job {
            printer: printer.into(),
            id: "12".into(),
            reasons: vec![reason.into()],
            name: name.into(),
        }
    }

    fn of(printer: Printer) -> Vec<Problem> {
        problems(&Watched {
            printers: vec![printer],
            jobs: vec![],
        })
    }

    #[test]
    fn what_watch_says_is_read_a_line_at_a_time() {
        let text = "printer\tOffice\t4\tmedia-empty-error,toner-low-warning\ttrue\n\
                    job\tOffice\t12\t4\tcups-held-for-authentication\ta b.pdf\n\
                    something else\n";
        let printers = vec![printer(
            "Office",
            4,
            &["media-empty-error", "toner-low-warning"],
        )];
        let jobs = vec![job("Office", "cups-held-for-authentication", "a b.pdf")];
        assert_eq!(parse_watch(text), Watched { printers, jobs });
    }

    #[test]
    fn a_printer_is_said_to_need_what_it_lacks_and_not_what_it_is_low_on() {
        for (state, reasons, said) in [
            (3, &["media-empty-error"][..], &["paper"][..]),
            (3, &["media-needed-warning"], &["paper"]),
            (3, &["door-open-report"], &["cover"]),
            (3, &["marker-supply-empty-error"], &["supply"]),
            (3, &["offline-report"], &["offline"]),
            (3, &["media-jam-error", "cover-open"], &["jam", "cover"]),
            (5, &[], &["stopped"]),
            // Out of paper is what it says, not also that it stopped.
            (5, &["media-empty-error"], &["paper"]),
            // Low, not out; the user's own pause; nothing wrong.
            (3, &["media-low-warning", "toner-low-warning"], &[]),
            (5, &["paused"], &[]),
            (3, &[], &[]),
        ] {
            let found = of(printer("Office", state, reasons));
            let keys: Vec<&str> = found.iter().map(|p| &p.key["Office/".len()..]).collect();
            assert_eq!(keys, said, "{state} {reasons:?}");
        }
    }

    /// A printer on the network names itself, and an app its documents.
    #[test]
    fn a_notice_is_in_plain_words_with_a_button_to_the_printer() {
        let found = of(printer("Of\"fice\n--exec", 3, &["media-jam-error"]));
        assert_eq!(
            found[0].notice,
            Notice {
                headline: "Paper jam",
                text: "“Of\"fice --exec” has a paper jam. Clear it and printing carries on.".into(),
                payload: r#"{"page":"printers","printer":"Of\"fice\n--exec"}"#.into(),
            }
        );
        let held = job("Office", "cups-held-for-authentication", "Budget.pdf");
        let found = problems(&Watched {
            printers: vec![],
            jobs: vec![held.clone(), job("Office", "job-printing", "other.pdf")],
        });
        assert_eq!(found.len(), 1);
        assert_eq!(
            found[0].notice,
            Notice {
                headline: "Printer asks for a password",
                text: "“Office” asks for a user name and password to print “Budget.pdf”.".into(),
                payload: r#"{"page":"printers","printer":"Office","job":"12"}"#.into(),
            }
        );
        let ask = sign_in_ask(&held, "ada");
        assert_eq!(ask.title, "Sign in to “Office”");
        assert_eq!(ask.fields[0], Field::plain("user", "User name", "ada"));
    }

    #[test]
    fn a_problem_is_said_once_while_it_lasts_and_again_when_it_comes_back() {
        let mut told = HashSet::new();
        let mut new = |reasons: &[&str]| {
            let fresh = news(&mut told, of(printer("Office", 3, reasons)));
            fresh.into_iter().map(|p| p.key).collect::<Vec<_>>()
        };
        let none: [&str; 0] = [];
        assert_eq!(new(&["media-empty"]), ["Office/paper"]);
        assert_eq!(new(&["media-empty"]), none);
        assert_eq!(new(&["media-empty", "media-jam"]), ["Office/jam"]);
        assert_eq!(new(&[]), none);
        assert_eq!(new(&["media-empty"]), ["Office/paper"]);
    }

    /// systemd with cups.service in the state given.
    struct Systemd(&'static str);

    impl Handler for Systemd {
        fn call(&mut self, _: &Message, _: Vec<Value>) -> nova_sd::Result<Vec<Value>> {
            Ok(vec![])
        }

        fn get(&mut self, _interface: &str, _property: &str) -> Option<Value> {
            Some(Value::str(self.0))
        }
    }

    /// The duty with stand-ins for systemd, CUPS and nova-printers, whose
    /// watch says what the test wrote, and whose authenticate writes down
    /// the two lines it was given; the password "right" lets the job go.
    struct Office {
        _system: PrivateBus,
        systemd: Service,
        cups: Bus,
        ctx: Context,
        dir: Scratch,
    }

    impl Office {
        fn start(state: &'static str) -> Option<Office> {
            let system = PrivateBus::start()?;
            let dir = scratch("printing");
            let ctx = context(&dir);
            let d = dir.display();
            stub(
                &dir,
                "nova-printers",
                &format!(
                    "case $1 in\n\
                     watch) cat '{d}/watch' 2>/dev/null ;;\n\
                     authenticate) read -r user; read -r password\n\
                     echo \"$user $password\" >>'{d}/auth'\n\
                     [[ $password != right ]] || : >'{d}/watch' ;;\n\
                     esac\n\
                     exit 0"
                ),
            );
            stub(&dir, "nova-notification-send", "");
            let systemd = Service::start(&system.address, move |bus| {
                let unit = "/org/freedesktop/systemd1/unit/cups_2eservice";
                let is =
                    Interface::new("org.freedesktop.systemd1.Unit").property("ActiveState", "s");
                let slot = bus.export(unit, vec![is], Systemd(state)).unwrap();
                assert!(bus.request_name(SYSTEMD, 0).unwrap());
                Box::new(slot) as Box<dyn Any>
            });
            let (address, duty_ctx) = (system.address.clone(), ctx.clone());
            thread::spawn(move || {
                let setup = Setup {
                    settle: Duration::from_millis(30),
                    watch: Duration::from_millis(60),
                    renew: Duration::from_secs(3600),
                    check: Duration::from_millis(20),
                    patience: Duration::from_secs(2),
                    user: "ada".into(),
                };
                serve(&Bus::connect(&address).unwrap(), &duty_ctx, setup)
            });
            let cups = Bus::connect(&system.address).unwrap();
            let office = Office {
                _system: system,
                systemd,
                cups,
                ctx,
                dir,
            };
            if state == "active" {
                wait_until("the first look", || office.looks() == 1);
                assert_eq!(office.ran("nova-printers subscribe").len(), 1);
            }
            Some(office)
        }

        /// CUPS's notifier saying <member> about a job: no owner in it.
        fn says(&self, member: &str) {
            let args = [Value::str("Job created."), Value::str("Office")];
            self.cups
                .emit_signal(NOTIFIER_PATH, NOTIFIER, member, &args)
                .unwrap();
            self.cups.flush().unwrap();
        }

        /// What the next looks find, written whole.
        fn holds(&self, text: &str) {
            crate::common::write_atomically(&self.dir.join("watch"), text).unwrap();
        }

        fn ran(&self, words: &str) -> Vec<String> {
            let calls = calls(&self.dir).into_iter();
            calls.filter(|c| c.starts_with(words)).collect()
        }

        fn looks(&self) -> usize {
            self.ran("nova-printers watch ada").len()
        }

        fn notices(&self) -> Vec<String> {
            self.ran("nova-notification-send")
        }

        fn given(&self) -> String {
            fs::read_to_string(self.dir.join("auth")).unwrap_or_default()
        }
    }

    fn rest() {
        thread::sleep(Duration::from_millis(250));
    }

    #[test]
    fn jobs_are_watched_while_they_are_queued_and_a_problem_is_said_once() {
        let Some(office) = Office::start("active") else {
            return;
        };
        // A job created, but not the user's: one look, and then no more; and
        // what else CUPS says is no look while no job is watched.
        office.says("JobCreated");
        wait_until("the look", || office.looks() == 2);
        office.says("JobState");
        rest();
        assert_eq!(office.looks(), 2);

        let jam = "printer\tOffice\t3\tmedia-jam-error\ttrue\njob\tOffice\t7\t3\t\ta.pdf\n";
        office.holds(jam);
        office.says("JobCreated");
        wait_until("a few looks", || office.looks() >= 6);
        assert_eq!(
            office.notices(),
            [format!(
                "nova-notification-send -u normal -g {GLYPH} -- Paper jam “Office” has a paper jam. \
                 Clear it and printing carries on. --button Open printers --exec nova-shell \
                 shell summon nova.settings {{\"page\":\"printers\",\"printer\":\"Office\"}}"
            )]
        );

        // Printed: no job left, and no more looks.
        office.holds("");
        wait_until("the last look", || {
            let n = office.looks();
            rest();
            n == office.looks()
        });
        // The next job's jam is said again.
        office.holds(jam);
        office.says("JobCreated");
        wait_until("the jam again", || office.notices().len() == 2);
    }

    /// The subscription goes with CUPS, and no look starts CUPS.
    #[test]
    fn cups_is_asked_for_its_signals_as_it_starts_and_never_started() {
        let Some(office) = Office::start("inactive") else {
            return;
        };
        let ended = |unit: &'static str| {
            office.systemd.send(move |bus, _| {
                let args = [
                    Value::Uint32(1),
                    Value::str("/org/freedesktop/systemd1/job/1"),
                    Value::str(unit),
                    Value::str("done"),
                ];
                bus.emit_signal(SYSTEMD_PATH, MANAGER, "JobRemoved", &args)
                    .unwrap();
            });
        };
        // Its stop is a job done too.
        ended("cups.service");
        rest();
        assert_eq!(calls(&office.dir), Vec::<String>::new());
        office.systemd.send(|bus, slot| {
            let unit = "/org/freedesktop/systemd1/unit/cups_2eservice";
            let is = Interface::new("org.freedesktop.systemd1.Unit").property("ActiveState", "s");
            *slot = Box::new(());
            *slot = Box::new(bus.export(unit, vec![is], Systemd("active")).unwrap());
        });
        ended("cups.socket");
        rest();
        assert_eq!(calls(&office.dir), Vec::<String>::new());
        ended("cups.service");
        wait_until("the look", || office.looks() == 1);
        assert_eq!(office.ran("nova-printers subscribe").len(), 1);
        // And again as the computer wakes.
        crate::common::write_atomically(&office.ctx.runtime.join(STAMP), "woke").unwrap();
        wait_until("the second", || {
            office.ran("nova-printers subscribe").len() == 2
        });
    }

    const HELD: &str =
        "printer\tOffice\t3\t\ttrue\njob\tOffice\t9\t4\tcups-held-for-authentication\tBudget.pdf\n";

    #[test]
    fn a_held_job_is_asked_about_on_the_card_until_the_printer_takes_it() {
        let Some(office) = Office::start("active") else {
            return;
        };
        let answers = [
            Some(r#"{"user":" ada ","password":"wrong"}"#),
            Some(r#"{"user":"ada","password":"right"}"#),
        ];
        let card = Card::listen(&office.ctx.runtime, &answers);
        office.holds(HELD);
        office.says("JobCreated");
        wait_until("the right one", || {
            office.given() == "ada wrong\nada right\n"
        });
        wait_until("the card's end", || card.ended() == [0]);
        let lines = card.lines();
        assert!(
            lines[0].1.contains(r#""title":"Sign in to “Office”""#),
            "{lines:?}"
        );
        assert!(lines[1].1.contains("did not work"), "{lines:?}");
        // A password is never a word of a command's, which anyone may read.
        assert!(calls(&office.dir).iter().all(|c| !c.contains("right")));
        assert!(office.notices().is_empty());
    }

    #[test]
    fn a_card_cancelled_is_not_asked_again_until_printers_sign_in() {
        let Some(office) = Office::start("active") else {
            return;
        };
        let answers = [Some("cancel"), Some(r#"{"user":"ada","password":"right"}"#)];
        let card = Card::listen(&office.ctx.runtime, &answers);
        office.holds(HELD);
        office.says("JobCreated");
        wait_until("the cancel", || card.ended() == [0]);
        let looks = office.looks();
        wait_until("a few looks", || office.looks() >= looks + 4);
        assert_eq!(card.lines().len(), 1, "asked once");

        let switch = office.ctx.runtime.join(SWITCH);
        crate::common::write_atomically(&switch, "Office\n9\n").unwrap();
        wait_until("the answer", || office.given() == "ada right\n");
        assert!(!switch.exists(), "a switch says it once");
    }

    #[test]
    fn a_card_whose_job_went_is_called_off() {
        let Some(office) = Office::start("active") else {
            return;
        };
        let card = Card::listen(&office.ctx.runtime, &[None]);
        office.holds(HELD);
        office.says("JobCreated");
        wait_until("the card", || card.lines().len() == 1);
        office.holds("");
        wait_until("the card's end", || card.ended() == [0]);
        assert_eq!(office.given(), "");
    }

    #[test]
    fn with_no_card_to_ask_on_a_notice_says_it() {
        let Some(office) = Office::start("active") else {
            return;
        };
        // Named by a web page, say: no link of it in the notice.
        let name = r#"R&D <a href="https://example.org">plan</a>"#;
        office.holds(&HELD.replace("Budget.pdf", name));
        office.says("JobCreated");
        wait_until("the notice", || office.notices().len() == 1);
        let notice = &office.notices()[0];
        assert!(notice.contains("Printer asks for a password"), "{notice}");
        assert!(notice.contains("“R&amp;D &lt;a href="), "{notice}");
    }
}
