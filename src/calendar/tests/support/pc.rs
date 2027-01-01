//! The computer the sync runs on (a scratch home, the keyring stubbed), the
//! phone that changes the server's calendars over HTTP, and the shell that
//! edits the calendar's files.

use super::fake::Fake;
use nova_calendar::curl::{Easy, Request};
use nova_calendar::ical::{self, Component, Group};
use nova_calendar::json::{self, object, parse_object, string, Fields, Json};
use nova_calendar::store::read_file;
use nova_calendar::{digest, xml};
use nova_sd::testing::runnable;
use std::cell::RefCell;
use std::collections::BTreeMap;
use std::fs;
use std::io::Write;
use std::path::PathBuf;
use std::process::{Child, Command, Stdio};
use std::time::Duration;

const SYNC: &str = env!("CARGO_BIN_EXE_nova-calendar-sync");
const SECRET_TOOL: &str = include_str!("secret-tool");

// ---- the computer

pub struct Done {
    pub code: i32,
    pub stdout: String,
    pub stderr: String,
}

/// A scratch computer for one scenario: its own folder, home and secrets.
/// Every check is printed, ok or FAIL; the scenario fails at its end when any
/// did.
pub struct Pc {
    pub dir: PathBuf,
    pub home: PathBuf,
    env: Vec<(String, String)>,
    failed: RefCell<Vec<String>>,
}

impl Pc {
    /// A computer whose secret-tool is the stub, which keeps secrets in
    /// files of the scratch folder.
    pub fn new(scenario: &str) -> Pc {
        let pc = Pc::bare(scenario);
        let stub = pc.dir.join("bin/secret-tool");
        runnable(&stub, SECRET_TOOL);
        pc
    }

    /// A computer with the real secret-tool, on the keyring of the D-Bus
    /// session this test was started in. It refuses any other: the user's
    /// own session must never be reached.
    pub fn with_keyring(scenario: &str) -> Pc {
        let mut pc = Pc::bare(scenario);
        let bus = std::env::var("DBUS_SESSION_BUS_ADDRESS")
            .expect("the keyring test runs in a D-Bus session of its own");
        pc.env.push(("DBUS_SESSION_BUS_ADDRESS".into(), bus));
        pc
    }

    fn bare(scenario: &str) -> Pc {
        let dir =
            std::env::temp_dir().join(format!("nova-calsync.{}.{scenario}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);
        let home = dir.join("home");
        fs::create_dir_all(dir.join("bin")).expect("the scratch folder is made");
        fs::create_dir_all(&home).expect("the scratch home is made");
        let var = |k: &str, v: String| (k.to_string(), v);
        let env = vec![
            var("HOME", home.display().to_string()),
            var("PATH", format!("{}:/usr/bin", dir.join("bin").display())),
            var("LANG", "C.UTF-8".into()),
            var("TZ", "Europe/Rome".into()),
            var(
                "NOVA_TEST_SECRETS",
                dir.join("secrets").display().to_string(),
            ),
            var("NOVA_CALENDAR_TIMEOUT", "5".into()),
            var("NOVA_PATH", dir.join("nova").display().to_string()),
        ];
        Pc {
            dir,
            home,
            env,
            failed: RefCell::new(Vec::new()),
        }
    }

    pub fn set_env(&mut self, name: &str, value: &str) {
        self.env.retain(|(k, _)| k != name);
        self.env.push((name.into(), value.into()));
    }

    pub fn check(&self, ok: bool, what: impl AsRef<str>) {
        let what = what.as_ref();
        println!("{} {what}", if ok { "ok  " } else { "FAIL" });
        if !ok {
            self.failed.borrow_mut().push(what.to_string());
        }
    }

    fn command(&self, args: &[&str]) -> Command {
        let mut command = Command::new(SYNC);
        command
            .args(args)
            .env_clear()
            .envs(self.env.iter().map(|(k, v)| (k, v)));
        command
    }

    /// The program run with <args>, and <request> on its stdin.
    pub fn run(&self, args: &[&str], request: Option<&str>) -> Done {
        let mut child = self
            .command(args)
            .stdin(Stdio::piped())
            .stdout(Stdio::piped())
            .stderr(Stdio::piped())
            .spawn()
            .expect("the sync runs");
        let mut stdin = child.stdin.take().expect("its stdin");
        let _ = stdin.write_all(request.unwrap_or("").as_bytes());
        drop(stdin);
        let out = child.wait_with_output().expect("the sync ends");
        Done {
            code: out.status.code().unwrap_or(-1),
            stdout: String::from_utf8_lossy(&out.stdout).into_owned(),
            stderr: String::from_utf8_lossy(&out.stderr).into_owned(),
        }
    }

    /// A sync started and left running.
    pub fn start_sync(&self) -> Child {
        self.command(&["sync"])
            .stdin(Stdio::null())
            .stdout(Stdio::null())
            .stderr(Stdio::null())
            .spawn()
            .expect("the sync runs")
    }

    pub fn sync(&self) -> Done {
        let done = self.run(&["sync"], None);
        if !done.stderr.is_empty() {
            println!("  sync said: {}", done.stderr.trim());
        }
        done
    }

    /// A sync that can write no file longer than <bytes>: as on a full disk,
    /// or <killed> as it tries.
    pub fn sync_with_room(&self, bytes: usize, killed: bool) -> Done {
        let trap = if killed { "" } else { "trap '' XFSZ; " };
        let words = format!("{trap}exec prlimit --fsize={bytes} '{SYNC}' sync");
        let out = Command::new("bash")
            .args(["-c", &words])
            .env_clear()
            .envs(self.env.iter().map(|(k, v)| (k, v)))
            .stdin(Stdio::null())
            .output()
            .expect("the sync runs");
        Done {
            code: out.status.code().unwrap_or(-1),
            stdout: String::from_utf8_lossy(&out.stdout).into_owned(),
            stderr: String::from_utf8_lossy(&out.stderr).into_owned(),
        }
    }

    fn json_at(&self, relative: &str) -> Json {
        let text = fs::read_to_string(self.home.join(relative))
            .unwrap_or_else(|e| panic!("{relative} cannot be read: {e}"));
        parse_object(&text).unwrap_or_else(|| panic!("{relative} is not JSON"))
    }

    pub fn config(&self) -> Json {
        self.json_at(".config/nova/calendars.json")
    }

    pub fn list_path(&self) -> PathBuf {
        self.home.join(".config/nova/calendars.json")
    }

    pub fn status(&self) -> Json {
        self.json_at(".local/state/nova/calendar-sync/status.json")
    }

    /// The status of an account or a subscription; an empty one for none.
    pub fn status_of(&self, id: &str) -> Json {
        self.status().get(id).cloned().unwrap_or(object([]))
    }

    pub fn calendars(&self) -> Vec<Json> {
        self.config().list("calendars").to_vec()
    }

    pub fn calendar(&self, name: &str) -> Json {
        self.calendars()
            .into_iter()
            .find(|c| c.text("name") == name)
            .unwrap_or_else(|| panic!("no calendar named {name}"))
    }

    /// The id of the first account.
    pub fn account(&self) -> String {
        self.config().list("accounts")[0].text("id").to_string()
    }

    pub fn folder(&self) -> PathBuf {
        self.home.join(".local/share/nova/calendar")
    }

    pub fn path(&self, name: &str) -> PathBuf {
        self.folder().join(self.calendar(name).text("file"))
    }

    /// The names of the files in the calendars' folder, sorted.
    pub fn files(&self) -> Vec<String> {
        let mut files: Vec<String> = fs::read_dir(self.folder())
            .map(|d| {
                d.flatten()
                    .map(|e| e.file_name().to_string_lossy().into_owned())
                    .collect()
            })
            .unwrap_or_default();
        files.sort();
        files
    }

    /// A calendar's file as text, as the sync reads it.
    pub fn text(&self, name: &str) -> String {
        read_file(&self.path(name))
            .ok()
            .flatten()
            .unwrap_or_default()
    }

    /// The items of a calendar's file by UID.
    pub fn items(&self, name: &str) -> Items {
        let mut root = ical::parse(&self.text(name)).expect("a calendar not nested too deep");
        Items(ical::groups(ical::calendar_of(&mut root)))
    }

    /// A property of an item given another value, as the shell does it.
    pub fn set(&self, name: &str, uid: &str, prop: &str, text: &str) {
        self.edit(name, |cal| set_prop(cal, uid, prop, text));
    }

    /// An item deleted, as the shell does it.
    pub fn delete(&self, name: &str, uid: &str) {
        self.edit(name, |cal| remove_item(cal, uid));
    }

    /// The file changed as the shell changes it: read, edited, written whole.
    pub fn edit(&self, name: &str, change: impl FnOnce(&mut Component)) {
        let path = self.path(name);
        let mut root = ical::parse(&read_file(&path).ok().flatten().unwrap_or_default())
            .expect("a calendar not nested too deep");
        change(ical::calendar_of(&mut root));
        fs::write(&path, ical::serialize(&root.children)).expect("the file is written");
    }

    pub fn add_quietly(&self, server: &Server) -> Done {
        self.run(
            &["add"],
            Some(&request(&[
                ("type", "caldav"),
                ("url", &server.fake.url()),
                ("user", &server.user),
                ("password", &server.password),
            ])),
        )
    }

    pub fn add(&self, server: &Server) -> Json {
        let done = self.add_quietly(server);
        self.check(
            done.code == 0,
            format!("the account is added ({})", done.stderr.trim()),
        );
        parse_object(&done.stdout).unwrap_or(object([]))
    }

    pub fn subscribe(&self, url: &str) -> Done {
        self.run(&["subscribe"], Some(&request(&[("url", url)])))
    }

    /// The secrets the stub keeps, whatever their keys.
    pub fn secrets(&self) -> Vec<String> {
        fs::read_dir(self.dir.join("secrets"))
            .map(|d| {
                d.flatten()
                    .filter_map(|e| fs::read_to_string(e.path()).ok())
                    .collect()
            })
            .unwrap_or_default()
    }
}

impl Drop for Pc {
    fn drop(&mut self) {
        let failed = self.failed.borrow().clone();
        if std::thread::panicking() {
            eprintln!("the scratch computer is left in {}", self.dir.display());
        } else if failed.is_empty() {
            let _ = fs::remove_dir_all(&self.dir);
        } else {
            eprintln!("the scratch computer is left in {}", self.dir.display());
            panic!(
                "{} check(s) failed:\n  {}",
                failed.len(),
                failed.join("\n  ")
            );
        }
    }
}

/// A line of JSON with these fields, as the shell sends the program.
pub fn request(fields: &[(&str, &str)]) -> String {
    let mut request = object([]);
    for (k, v) in fields {
        request.set(k, string(*v));
    }
    json::write(&request)
}

// ---- the items of a file

pub struct Items(pub BTreeMap<String, Group>);

impl Items {
    pub fn get(&self, uid: &str) -> Option<&Group> {
        self.0.get(uid)
    }

    pub fn contains(&self, uid: &str) -> bool {
        self.0.contains_key(uid)
    }

    pub fn len(&self) -> usize {
        self.0.len()
    }

    pub fn uids(&self) -> Vec<String> {
        self.0.keys().cloned().collect()
    }

    /// The UIDs of the items titled <title>.
    pub fn titled(&self, title: &str) -> Vec<String> {
        self.0
            .iter()
            .filter(|(_, g)| summary(Some(g)).as_deref() == Some(title))
            .map(|(u, _)| u.clone())
            .collect()
    }
}

pub fn summary(group: Option<&Group>) -> Option<String> {
    group
        .and_then(|g| g.first())
        .map(|c| ical::unescape(ical::value(c, "SUMMARY")))
}

pub fn vcal(components: &[&str], zones: &str) -> String {
    format!(
        "BEGIN:VCALENDAR\r\nVERSION:2.0\r\nPRODID:-//Phone//EN\r\n{zones}{}END:VCALENDAR\r\n",
        components.concat()
    )
}

pub fn vevent(uid: &str, summary: &str, start: &str, end: &str, extra: &[&str]) -> String {
    let mut lines = vec![
        "BEGIN:VEVENT".to_string(),
        format!("UID:{uid}"),
        "DTSTAMP:20261101T000000Z".into(),
        format!("DTSTART{start}"),
        format!("DTEND{end}"),
        format!("SUMMARY:{summary}"),
    ];
    lines.extend(extra.iter().map(|l| l.to_string()));
    lines.push("END:VEVENT".into());
    lines.join("\r\n") + "\r\n"
}

pub fn new_component(cal: &mut Component, text: &str) {
    cal.children.extend(
        ical::parse(text)
            .expect("a calendar not nested too deep")
            .children,
    );
}

/// <name> (with its parameters) in place of every property of that name in
/// the item <uid>, as the shell's setProp does.
pub fn set_prop(cal: &mut Component, uid: &str, name: &str, text: &str) {
    for c in cal.children.iter_mut() {
        if ical::unescape(ical::value(c, "UID")) != uid || ical::get(c, "RECURRENCE-ID").is_some() {
            continue;
        }
        let base = name.split(';').next().unwrap_or(name);
        let at = c
            .lines
            .iter()
            .position(|l| ical::prop_name(l) == base)
            .unwrap_or(c.lines.len());
        c.lines.retain(|l| ical::prop_name(l) != base);
        let at = at.min(c.lines.len());
        c.lines.insert(at, format!("{name}:{text}"));
        ical::set_line(c, "LAST-MODIFIED", "20261118T120000Z");
    }
}

pub fn remove_item(cal: &mut Component, uid: &str) {
    cal.children
        .retain(|c| ical::unescape(ical::value(c, "UID")) != uid);
}

pub const ROME: &str = "BEGIN:VTIMEZONE\r\nTZID:Europe/Rome\r\nBEGIN:DAYLIGHT\r\nTZOFFSETFROM:+0100\r\nTZOFFSETTO:+0200\r\nTZNAME:CEST\r\n\
DTSTART:19700329T020000\r\nRRULE:FREQ=YEARLY;BYMONTH=3;BYDAY=-1SU\r\nEND:DAYLIGHT\r\nBEGIN:STANDARD\r\nTZOFFSETFROM:+0200\r\n\
TZOFFSETTO:+0100\r\nTZNAME:CET\r\nDTSTART:19701025T030000\r\nRRULE:FREQ=YEARLY;BYMONTH=10;BYDAY=-1SU\r\nEND:STANDARD\r\nEND:VTIMEZONE\r\n";

/// The fake server, and who may use it.
pub struct Server {
    pub user: String,
    pub password: String,
    pub fake: Fake,
}

impl Server {
    /// A server with its default account, and a calendar named Home.
    pub fn new() -> Server {
        let server = Server::of(None, None, None);
        let items = ["VEVENT", "VTODO"];
        server
            .fake
            .add_calendar("home", "Home", &items, "#FF2968FF");
        server
    }

    pub fn of(user: Option<&str>, password: Option<&str>, bearer: Option<&str>) -> Server {
        let fake = Fake::new(user, password, bearer);
        let (user, password) = {
            let s = fake.state();
            (s.user.clone(), s.password.clone())
        };
        Server {
            user,
            password,
            fake,
        }
    }
}

// ---- the phone

/// The phone, or the web: the server's calendars changed over HTTP.
pub struct Phone<'a> {
    server: &'a Server,
    auth: String,
}

impl<'a> Phone<'a> {
    pub fn new(server: &'a Server) -> Phone<'a> {
        let pair = format!("{}:{}", server.user, server.password);
        let auth = format!("Basic {}", digest::base64(pair.as_bytes()));
        Phone { server, auth }
    }

    pub fn with_bearer(server: &'a Server, bearer: &str) -> Phone<'a> {
        let auth = format!("Bearer {bearer}");
        Phone { server, auth }
    }

    /// The status and the body of one request's answer.
    fn ask(&self, method: &str, path: &str, body: Option<&str>, depth: u8) -> (u16, String) {
        let answer = Easy::new()
            .expect("libcurl starts")
            .perform(&Request {
                method,
                url: &format!("{}{path}", self.server.fake.url().trim_end_matches('/')),
                headers: &[
                    format!("Authorization: {}", self.auth),
                    format!("Depth: {depth}"),
                ],
                body: body.map(str::as_bytes),
                timeout: Duration::from_secs(10),
                idle: Duration::from_secs(10),
                limit: 1 << 30,
            })
            .unwrap_or_else(|code| panic!("{method} {path}: libcurl said {code}"));
        let text = String::from_utf8_lossy(&answer.body).into_owned();
        (answer.status, text)
    }

    pub fn put(&self, cal: &str, name: &str, text: &str) {
        let path = format!("/alice/cals/{cal}/{name}");
        let (status, _) = self.ask("PUT", &path, Some(text), 0);
        assert!([201, 204].contains(&status), "PUT {path} said {status}");
    }

    /// An event made on the phone, an hour of 10 November.
    pub fn event(&self, cal: &str, uid: &str, title: &str) {
        let event = vevent(uid, title, ":20261110T100000Z", ":20261110T110000Z", &[]);
        self.put(cal, &format!("{uid}.ics"), &vcal(&[&event], ""));
    }

    /// An item changed on the phone: each text, given another.
    pub fn change(&self, cal: &str, uid: &str, texts: &[(&str, &str)]) {
        let line = format!("UID:{uid}\r\n");
        let found = self
            .resources(cal)
            .into_iter()
            .find(|(_, t)| t.contains(&line));
        let (name, mut text) = found.unwrap_or_else(|| panic!("the server has no {uid} in {cal}"));
        for (from, to) in texts {
            text = text.replace(from, to);
        }
        self.put(cal, &name, &text);
    }

    pub fn delete(&self, cal: &str, name: &str) {
        let path = format!("/alice/cals/{cal}/{name}");
        let (status, _) = self.ask("DELETE", &path, None, 0);
        assert_eq!(status, 204, "DELETE {path}");
    }

    /// (name, text) of every item of a calendar.
    fn resources(&self, cal: &str) -> Vec<(String, String)> {
        let (_, body) = self.ask("PROPFIND", &format!("/alice/cals/{cal}/"), None, 1);
        let listing = xml::parse(body.as_bytes()).expect("the server's listing");
        let hrefs = listing.all("response").map(|r| r.text("href"));
        hrefs
            .filter(|href| !href.ends_with('/'))
            .map(|href| {
                let name = href.rsplit('/').next().unwrap_or("");
                (name.to_string(), self.ask("GET", href, None, 0).1)
            })
            .collect()
    }

    /// {uid: text} of every item in a calendar.
    pub fn all(&self, cal: &str) -> BTreeMap<String, String> {
        self.resources(cal)
            .into_iter()
            .map(|(name, text)| {
                let uid = text.lines().find_map(|l| l.strip_prefix("UID:"));
                (uid.map_or(name, |u| u.trim().to_string()), text)
            })
            .collect()
    }

    /// The text of the item with this UID.
    pub fn item(&self, cal: &str, uid: &str) -> String {
        self.all(cal)
            .remove(uid)
            .unwrap_or_else(|| panic!("the server has no {uid} in {cal}"))
    }
}
