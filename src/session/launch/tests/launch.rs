//! nova-launch against a systemd of the test's own: a fake
//! org.freedesktop.systemd1 Manager on a private bus, which keeps the calls
//! of StartTransientUnit and answers with the job's end. Nothing here is
//! the user's session bus: every run is given the private bus's address,
//! and the apps are scripts in a scratch folder.

use std::fs;
use std::path::{Path, PathBuf};
use std::process::{Command, Output};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{mpsc, Arc, Mutex};
use std::thread::{self, JoinHandle};
use std::time::Duration;

use nova_sd::poll::{poll, sooner};
use nova_sd::testing::{runnable, scratch, PrivateBus, Scratch};
use nova_sd::{Bus, Error, Interface, Message, Value};

const BIN: &str = env!("CARGO_BIN_EXE_nova-launch");
const MANAGER: &str = "org.freedesktop.systemd1.Manager";

type Calls = Arc<Mutex<Vec<Vec<Value>>>>;

/// How the fake systemd answers.
#[derive(Clone, Copy, PartialEq)]
enum Answer {
    /// A job that ends as "done", signalled before the answer is sent.
    Done,
    /// A job that ends as "failed".
    Failed,
    /// An error for the call.
    Refuse,
    /// The call is never answered.
    Silent,
    /// The answer first, and the job's end a moment after, as systemd sends them.
    LateJob,
}

struct Systemd {
    stop: Arc<AtomicBool>,
    thread: Option<JoinHandle<()>>,
    calls: Calls,
}

impl Drop for Systemd {
    fn drop(&mut self) {
        self.stop.store(true, Ordering::Relaxed);
        if let Some(t) = self.thread.take() {
            t.join().unwrap();
        }
    }
}

fn systemd(address: &str, answer: Answer) -> Systemd {
    let calls: Calls = Arc::default();
    let stop = Arc::new(AtomicBool::new(false));
    let (ready, started) = mpsc::channel();
    let (address, kept, stopping) = (address.to_owned(), calls.clone(), stop.clone());
    let waiting = stop.clone();
    let pending: Arc<Mutex<Vec<(u32, String, Value)>>> = Arc::default();
    let owed = pending.clone();
    let thread = thread::spawn(move || {
        let bus = Bus::connect(&address).unwrap();
        let interface = Interface::new(MANAGER)
            .method("StartTransientUnit", "ssa(sv)a(sa(sv))", "o")
            .signal("JobRemoved", "uoss");
        let mut jobs = 0;
        let _object = bus
            .export(
                "/org/freedesktop/systemd1",
                vec![interface],
                move |call: &Message, args: Vec<Value>| {
                    kept.lock().unwrap().push(args.clone());
                    if answer == Answer::Silent {
                        while !waiting.load(Ordering::Relaxed) {
                            thread::sleep(Duration::from_millis(20));
                        }
                        return Ok(vec![Value::path("/")]);
                    }
                    if answer == Answer::Refuse {
                        return Err(Error::bus(
                            "org.freedesktop.systemd1.UnitExists",
                            "refused for the test",
                        ));
                    }
                    jobs += 1;
                    let job = format!("/org/freedesktop/systemd1/job/{jobs}");
                    if answer == Answer::LateJob {
                        owed.lock()
                            .unwrap()
                            .push((jobs, job.clone(), args[0].clone()));
                        return Ok(vec![Value::path(job)]);
                    }
                    let result = if answer == Answer::Done {
                        "done"
                    } else {
                        "failed"
                    };
                    call.bus().emit_signal(
                        "/org/freedesktop/systemd1",
                        MANAGER,
                        "JobRemoved",
                        &[
                            Value::Uint32(jobs),
                            Value::path(&job),
                            args[0].clone(),
                            Value::str(result),
                        ],
                    )?;
                    Ok(vec![Value::path(job)])
                },
            )
            .unwrap();
        assert!(bus.request_name("org.freedesktop.systemd1", 0).unwrap());
        ready.send(()).unwrap();
        while !stopping.load(Ordering::Relaxed) {
            let mut fds = [bus.poll_fd()];
            poll(
                &mut fds,
                sooner(bus.timeout(), Some(Duration::from_millis(20))),
            )
            .unwrap();
            bus.dispatch().unwrap();
            let due: Vec<_> = pending.lock().unwrap().drain(..).collect();
            for (number, job, unit) in due {
                // The reply has gone out by now; the job ends after it.
                thread::sleep(Duration::from_millis(100));
                bus.emit_signal(
                    "/org/freedesktop/systemd1",
                    MANAGER,
                    "JobRemoved",
                    &[
                        Value::Uint32(number),
                        Value::path(job),
                        unit,
                        Value::str("done"),
                    ],
                )
                .unwrap();
                bus.flush().unwrap();
            }
        }
    });
    started.recv_timeout(Duration::from_secs(5)).unwrap();
    Systemd {
        stop,
        thread: Some(thread),
        calls,
    }
}

/// One property of a call to StartTransientUnit.
fn property(call: &[Value], name: &str) -> Option<Value> {
    let Value::Array(_, properties) = &call[2] else {
        panic!("properties")
    };
    properties.iter().find_map(|p| match p {
        Value::Struct(pair) if pair[0] == Value::str(name) => Some(pair[1].unwrap().clone()),
        _ => None,
    })
}

trait Unwrap {
    fn unwrap(&self) -> &Value;
}

impl Unwrap for Value {
    fn unwrap(&self) -> &Value {
        self.unvariant()
    }
}

/// A scratch world: apps in bin, entries under share/applications, and what
/// they wrote in out.
struct World {
    dir: Scratch,
}

impl World {
    fn new() -> World {
        let dir = scratch("launch");
        fs::create_dir_all(dir.join("bin")).unwrap();
        fs::create_dir_all(dir.join("share/applications")).unwrap();
        World { dir }
    }

    fn script(&self, name: &str, body: &str) {
        runnable(
            &self.dir.join("bin").join(name),
            &format!("#!/bin/sh\n{body}\n"),
        );
    }

    /// An app that writes its process id, folder and arguments, a line each
    /// in <name>.out.
    fn app(&self, name: &str) {
        self.app_with(name, ":");
    }

    /// As `app`, with <line> in its script.
    fn app_with(&self, name: &str, line: &str) {
        let out = self.dir.join(format!("{name}.out"));
        self.script(
            name,
            &format!(
                "echo \"$$\" >> {out}\npwd >> {out}\nfor a in \"$@\"; do echo \"arg:$a\" >> {out}; done\n{line}",
                out = out.display()
            ),
        );
    }

    fn file(&self, name: &str, text: &str) {
        let path = self.dir.join(name);
        fs::create_dir_all(path.parent().unwrap()).unwrap();
        fs::write(path, text).unwrap();
    }

    fn path(&self, name: &str) -> String {
        self.dir.join(name).display().to_string()
    }

    fn entry(&self, file: &str, text: &str) -> PathBuf {
        let path = self.dir.join("share/applications").join(file);
        fs::create_dir_all(path.parent().unwrap()).unwrap();
        fs::write(&path, text).unwrap();
        path
    }

    fn out(&self, name: &str) -> Vec<String> {
        for _ in 0..100 {
            if let Ok(text) = fs::read_to_string(self.dir.join(format!("{name}.out"))) {
                return text.lines().map(str::to_owned).collect();
            }
            thread::sleep(Duration::from_millis(20));
        }
        panic!("{name} did not run");
    }

    fn launch(&self, bus: &str, args: &[&str]) -> Output {
        self.launch_env(bus, args, &[])
    }

    /// A launch with <env> set as well (over the test's own LANG=C), in an
    /// environment that otherwise has none of the variables nova-launch gives
    /// apps.
    fn launch_env(&self, bus: &str, args: &[&str], env: &[(&str, &str)]) -> Output {
        Command::new(BIN)
            .args(args)
            .env_remove("GTK_USE_PORTAL")
            .env(
                "PATH",
                format!("{}:/usr/bin:/bin", self.dir.join("bin").display()),
            )
            .env("DBUS_SESSION_BUS_ADDRESS", bus)
            .env("XDG_DATA_HOME", self.dir.join("share"))
            // No locale.conf of the account's: the test's own locale holds.
            .env("XDG_CONFIG_HOME", self.dir.join("config"))
            .env("XDG_DATA_DIRS", self.dir.join("nothing"))
            .env("XDG_CURRENT_DESKTOP", "Hyprland:Nova")
            .env("LANG", "C")
            .env_remove("LANGUAGE")
            .env_remove("LC_ALL")
            .env_remove("LC_MESSAGES")
            .current_dir(&self.dir)
            .envs(env.iter().copied())
            .output()
            .unwrap()
    }
}

fn text(bytes: &[u8]) -> String {
    String::from_utf8_lossy(bytes).into_owned()
}

fn is_scope_of(name: &Value, app: &str) -> bool {
    let Value::Str(name) = name else { return false };
    let Some(rest) = name
        .strip_prefix(&format!("app-Hyprland-{app}-"))
        .and_then(|r| r.strip_suffix(".scope"))
    else {
        return false;
    };
    rest.len() == 8 && rest.chars().all(|c| c.is_ascii_hexdigit())
}

#[test]
fn a_command_runs_in_a_scope_as_the_process_that_asked_for_it() {
    let Some(private) = PrivateBus::start() else {
        return;
    };
    let fake = systemd(&private.address, Answer::Done);
    let world = World::new();
    world.app("hello");
    let run = world.launch(&private.address, &["--", "hello", "one", "two words"]);
    assert!(run.status.success(), "{}", text(&run.stderr));
    assert_eq!(text(&run.stderr), "");

    let out = world.out("hello");
    assert_eq!(out[1], world.dir.display().to_string());
    assert_eq!(&out[2..], ["arg:one", "arg:two words"]);

    let calls = fake.calls.lock().unwrap();
    assert_eq!(calls.len(), 1);
    let call = &calls[0];
    assert!(is_scope_of(&call[0], "hello"), "{:?}", call[0]);
    assert_eq!(call[1], Value::str("fail"));
    assert_eq!(
        property(call, "Slice"),
        Some(Value::str("app-graphical.slice"))
    );
    assert_eq!(property(call, "Description"), Some(Value::str("hello")));
    assert_eq!(
        property(call, "CollectMode"),
        Some(Value::str("inactive-or-failed"))
    );
    assert_eq!(property(call, "SourcePath"), None);
    // The app is the process that was put in the scope.
    let pid: u32 = out[0].parse().unwrap();
    assert_eq!(
        property(call, "PIDs"),
        Some(Value::Array("u".into(), vec![Value::Uint32(pid)]))
    );
    assert_eq!(call[3], Value::Array("(sa(sv))".into(), vec![]));
}

#[test]
fn an_entry_runs_by_its_id_with_its_action_and_files() {
    let Some(private) = PrivateBus::start() else {
        return;
    };
    let fake = systemd(&private.address, Answer::Done);
    let world = World::new();
    world.app("viewer");
    let work = world.dir.join("work");
    fs::create_dir(&work).unwrap();
    let path = world.entry(
        "org.example.Viewer.desktop",
        &format!(
            "[Desktop Entry]\nName=Viewer\nGenericName=Picture Viewer\nExec=viewer --show %f\nPath={}\nActions=new;\n\n[Desktop Action new]\nName=New\nExec=viewer --new %i %c\nIcon=eye\n",
            work.display()
        ),
    );

    let run = world.launch(
        &private.address,
        &["--", "org.example.Viewer.desktop", "/tmp/a b"],
    );
    assert!(run.status.success(), "{}", text(&run.stderr));
    let out = world.out("viewer");
    assert_eq!(out[1], work.display().to_string());
    assert_eq!(&out[2..], ["arg:--show", "arg:/tmp/a b"]);
    {
        let calls = fake.calls.lock().unwrap();
        let call = &calls[0];
        assert!(is_scope_of(&call[0], "org.example.Viewer"), "{:?}", call[0]);
        assert_eq!(
            property(call, "Description"),
            Some(Value::str("Viewer - Picture Viewer"))
        );
        assert_eq!(
            property(call, "SourcePath"),
            Some(Value::str(path.to_string_lossy()))
        );
    }

    fs::remove_file(world.dir.join("viewer.out")).unwrap();
    let run = world.launch(&private.address, &["--", "org.example.Viewer.desktop:new"]);
    assert!(run.status.success(), "{}", text(&run.stderr));
    assert_eq!(
        &world.out("viewer")[2..],
        ["arg:--new", "arg:--icon", "arg:eye", "arg:Viewer"]
    );
}

#[test]
fn several_files_for_one_file_entry_start_an_instance_and_a_scope_each() {
    let Some(private) = PrivateBus::start() else {
        return;
    };
    let fake = systemd(&private.address, Answer::Done);
    let world = World::new();
    world.app("viewer");
    world.entry(
        "viewer.desktop",
        "[Desktop Entry]\nName=Viewer\nExec=viewer %u\n",
    );
    let run = world.launch(
        &private.address,
        &["viewer.desktop", "/x", "https://example.org/y"],
    );
    assert!(run.status.success(), "{}", text(&run.stderr));
    for _ in 0..100 {
        if world.dir.join("viewer.out").exists()
            && world
                .out("viewer")
                .iter()
                .filter(|l| l.starts_with("arg:"))
                .count()
                == 2
        {
            break;
        }
        thread::sleep(Duration::from_millis(20));
    }
    let mut args: Vec<String> = world
        .out("viewer")
        .into_iter()
        .filter(|l| l.starts_with("arg:"))
        .collect();
    args.sort();
    assert_eq!(args, ["arg:file:///x", "arg:https://example.org/y"]);
    assert_eq!(fake.calls.lock().unwrap().len(), 2);
}

#[test]
fn a_terminal_entry_runs_through_xdg_terminal_exec() {
    let Some(private) = PrivateBus::start() else {
        return;
    };
    let _fake = systemd(&private.address, Answer::Done);
    let world = World::new();
    world.app("xdg-terminal-exec");
    world.app("htop");
    world.entry(
        "htop.desktop",
        "[Desktop Entry]\nName=Htop\nExec=htop -d 5\nTerminal=true\n",
    );
    let run = world.launch(&private.address, &["--", "htop.desktop"]);
    assert!(run.status.success(), "{}", text(&run.stderr));
    assert_eq!(
        &world.out("xdg-terminal-exec")[2..],
        ["arg:htop", "arg:-d", "arg:5"]
    );
}

#[test]
fn an_app_gets_gtk_3_s_portal_file_picker_and_a_setting_of_its_own_stays() {
    let world = World::new();
    let out = world.dir.join("portal.out");
    world.script(
        "portal",
        &format!("echo \"${{GTK_USE_PORTAL-unset}}\" >> {}", out.display()),
    );
    let bus = "unix:path=/nonexistent/nova-launch-test";
    assert!(world.launch(bus, &["--", "portal"]).status.success());
    assert!(world
        .launch_env(bus, &["--", "portal"], &[("GTK_USE_PORTAL", "0")])
        .status
        .success());
    assert_eq!(fs::read_to_string(&out).unwrap(), "1\n0\n");
}

#[test]
fn an_app_does_not_take_itself_for_hyprland_s_service() {
    let world = World::new();
    let out = world.dir.join("service.out");
    world.script("service", &format!("env > {}", out.display()));
    let run = world.launch_env(
        "unix:path=/nonexistent/nova-launch-test",
        &["--", "service"],
        &[
            ("NOTIFY_SOCKET", "/run/user/1000/systemd/notify"),
            ("INVOCATION_ID", "0123456789abcdef"),
            ("JOURNAL_STREAM", "9:1234"),
            ("SYSTEMD_EXEC_PID", "1234"),
            ("MANAGERPID", "1000"),
            ("HYPRLAND_INSTANCE_SIGNATURE", "here"),
        ],
    );
    assert!(run.status.success(), "{}", text(&run.stderr));
    let env = fs::read_to_string(&out).unwrap();
    for gone in [
        "NOTIFY_SOCKET=",
        "INVOCATION_ID=",
        "JOURNAL_STREAM=",
        "SYSTEMD_EXEC_PID=",
        "MANAGERPID=",
    ] {
        assert!(!env.contains(gone), "{gone} in {env}");
    }
    assert!(env.contains("HYPRLAND_INSTANCE_SIGNATURE=here"));
}

#[test]
fn a_flatpak_app_sees_nova_s_look_read_only_and_nothing_more_of_the_home() {
    let world = World::new();
    world.app("flatpak");
    let exec = "run --branch=stable --file-forwarding org.example.Notes @@u %U @@";
    world.entry(
        "org.example.Notes.desktop",
        &format!(
            "[Desktop Entry]\nName=Notes\nExec={} {exec}\n",
            world.dir.join("bin/flatpak").display()
        ),
    );
    let path = |name: &str| world.dir.join(name).display().to_string();
    let (home, run, user, system) = (path("home"), path("run"), path("user"), path("system"));
    let opened = |args: &[&str]| {
        let _ = fs::remove_file(world.dir.join("flatpak.out"));
        let env = [
            ("HOME", home.as_str()),
            ("XDG_RUNTIME_DIR", run.as_str()),
            ("FLATPAK_USER_DIR", user.as_str()),
            ("FLATPAK_SYSTEM_DIR", system.as_str()),
        ];
        let started = world.launch_env("unix:path=/nonexistent/nova-launch-test", args, &env);
        assert!(started.status.success(), "{}", text(&started.stderr));
        world.out("flatpak")[2..].join(" ").replace("arg:", "")
    };
    let center = ["--", "flatpak", "run", "org.example.Notes"];

    // Outside Nova's look, as it was asked for.
    assert_eq!(opened(&center), "run org.example.Notes");

    fs::create_dir_all(world.dir.join("state/look")).unwrap();
    fs::create_dir_all(world.dir.join("run/nova")).unwrap();
    std::os::unix::fs::symlink(path("state/look"), path("run/nova/look")).unwrap();
    let look = format!("--filesystem=xdg-run/nova/look:ro --env=GTK_DATA_PREFIX={run}/nova/look");
    let css = "--filesystem=xdg-config/gtk-4.0/gtk.css:ro";
    let rest = "--branch=stable --file-forwarding org.example.Notes @@u https://example.org @@";
    assert_eq!(
        opened(&["--", "org.example.Notes.desktop", "https://example.org"]),
        format!("run {look} {css} {rest}")
    );
    assert_eq!(
        opened(&center),
        format!("run {look} {css} org.example.Notes")
    );
    assert_eq!(
        opened(&["--", "flatpak", "update", "run"]),
        "update run",
        "only an app that starts"
    );

    // What the app or somebody settled for it stays.
    let without = format!("run {look} org.example.Notes");
    for file in [
        "user/overrides/org.example.Notes",
        "system/overrides/global",
        "system/app/org.example.Notes/current/active/metadata",
    ] {
        let file = world.dir.join(file);
        fs::create_dir_all(file.parent().unwrap()).unwrap();
        fs::write(&file, "[Context]\nfilesystems=!xdg-config/gtk-4.0;\n").unwrap();
        assert_eq!(opened(&center), without, "{}", file.display());
        fs::write(&file, "[Context]\nfilesystems=xdg-download;\n").unwrap();
    }
    let own = world
        .dir
        .join("home/.var/app/org.example.Notes/config/gtk-4.0");
    fs::create_dir_all(&own).unwrap();
    fs::write(own.join("gtk.css"), "").unwrap();
    assert_eq!(
        opened(&center),
        format!("run {look} {css} org.example.Notes")
    );
    fs::write(own.join("gtk.css"), "label { color: red; }\n").unwrap();
    assert_eq!(opened(&center), without);
}

#[test]
fn an_app_starts_without_a_scope_when_systemd_cannot_be_reached() {
    let world = World::new();
    world.app("hello");
    let run = world.launch(
        "unix:path=/nonexistent/nova-launch-test",
        &["--", "hello", "x"],
    );
    assert!(run.status.success(), "{}", text(&run.stderr));
    assert_eq!(&world.out("hello")[2..], ["arg:x"]);
    let said = text(&run.stderr);
    assert!(
        said.contains("session bus") && said.contains("without a scope"),
        "{said}"
    );
}

#[test]
fn an_app_starts_when_systemd_refuses_or_the_job_fails() {
    let Some(private) = PrivateBus::start() else {
        return;
    };
    for (answer, word) in [
        (Answer::Refuse, "refused for the test"),
        (Answer::Failed, "failed"),
    ] {
        let _fake = systemd(&private.address, answer);
        let world = World::new();
        world.app("hello");
        let run = world.launch(&private.address, &["hello"]);
        assert!(run.status.success());
        world.out("hello");
        let said = text(&run.stderr);
        assert!(
            said.contains(word) && said.contains("without a scope"),
            "{said}"
        );
    }
}

/// notify-send in the test's PATH, which writes what it was told.
fn notifier(world: &World) -> PathBuf {
    let told = world.dir.join("told");
    world.script("notify-send", &format!("echo \"$@\" > {}", told.display()));
    told
}

#[test]
fn a_mistake_is_said_on_stderr_and_in_a_notification_and_starts_nothing() {
    let Some(private) = PrivateBus::start() else {
        return;
    };
    let fake = systemd(&private.address, Answer::Done);
    let world = World::new();
    let told = notifier(&world);
    for (args, said) in [
        (
            vec!["--", "no-such-command-here"],
            "Command not found: no-such-command-here",
        ),
        (
            vec!["--", "gone.desktop"],
            "There is no desktop entry gone.desktop",
        ),
        (
            vec!["--", "gone.desktop:action"],
            "There is no desktop entry gone.desktop",
        ),
    ] {
        let _ = fs::remove_file(&told);
        let run = world.launch(&private.address, &args);
        assert_eq!(run.status.code(), Some(1));
        assert!(text(&run.stderr).contains(said), "{}", text(&run.stderr));
        assert!(Path::new(&told).exists(), "no notification for {args:?}");
        assert!(fs::read_to_string(&told).unwrap().contains(said));
    }
    world.entry(
        "hidden.desktop",
        "[Desktop Entry]\nName=H\nExec=sh\nHidden=true\n",
    );
    world.entry("nofiles.desktop", "[Desktop Entry]\nName=N\nExec=sh\n");
    world.entry(
        "missing.desktop",
        "[Desktop Entry]\nName=M\nExec=not-installed-anywhere\n",
    );
    for (args, said) in [
        (vec!["hidden.desktop"], "is hidden"),
        (vec!["nofiles.desktop", "/a"], "does not take files"),
        (vec!["missing.desktop"], "not installed"),
        (vec!["nofiles.desktop:nope"], "no action nope"),
    ] {
        let run = world.launch(&private.address, &args);
        assert_eq!(run.status.code(), Some(1), "{args:?}");
        assert!(text(&run.stderr).contains(said), "{}", text(&run.stderr));
    }
    assert_eq!(fake.calls.lock().unwrap().len(), 0);
}

#[test]
fn nothing_to_run_is_a_usage_error() {
    let world = World::new();
    let run = world.launch("unix:path=/nonexistent", &[]);
    assert_eq!(run.status.code(), Some(2));
    assert!(text(&run.stderr).contains("Usage"));
    let run = world.launch("unix:path=/nonexistent", &["--help"]);
    assert!(run.status.success() && text(&run.stdout).contains("Usage"));
}

/// How long a launch takes: `cargo test --release -p nova-launch -- --ignored --nocapture`.
#[test]
#[ignore = "measures this computer; run with --release -- --ignored --nocapture"]
fn timing_of_a_hundred_launches() {
    let Some(private) = PrivateBus::start() else {
        return;
    };
    let _fake = systemd(&private.address, Answer::Done);
    let world = World::new();
    let mut times = Vec::new();
    for _ in 0..100 {
        let begun = std::time::Instant::now();
        let run = world.launch(&private.address, &["--", "true"]);
        times.push(begun.elapsed());
        assert!(run.status.success());
    }
    times.sort();
    println!(
        "100 launches of /bin/true: median {:?}, mean {:?}, slowest {:?}",
        times[50],
        times.iter().sum::<Duration>() / 100,
        times[99]
    );
}

#[test]
fn a_user_manager_that_never_answers_holds_the_launch_up_for_about_three_seconds() {
    let Some(private) = PrivateBus::start() else {
        return;
    };
    let fake = systemd(&private.address, Answer::Silent);
    let world = World::new();
    world.app("hello");
    let begun = std::time::Instant::now();
    let run = world.launch(&private.address, &["--", "hello"]);
    let took = begun.elapsed();
    assert!(run.status.success());
    world.out("hello");
    assert!(
        took >= Duration::from_secs(2) && took < Duration::from_secs(5),
        "{took:?}"
    );
    let said = text(&run.stderr);
    assert!(said.contains("without a scope"), "{said}");
    assert_eq!(fake.calls.lock().unwrap().len(), 1);
}

#[test]
fn the_reply_before_the_job_s_end_is_waited_through() {
    let Some(private) = PrivateBus::start() else {
        return;
    };
    let _fake = systemd(&private.address, Answer::LateJob);
    let world = World::new();
    world.app("hello");
    let begun = std::time::Instant::now();
    let run = world.launch(&private.address, &["--", "hello"]);
    assert!(run.status.success());
    assert_eq!(text(&run.stderr), "");
    // The app started after the job ended (100 ms after the reply), not before.
    assert!(begun.elapsed() >= Duration::from_millis(100));
    world.out("hello");
}

#[test]
fn a_word_after_two_dashes_is_the_program_even_with_a_dash_in_front() {
    let Some(private) = PrivateBus::start() else {
        return;
    };
    let _fake = systemd(&private.address, Answer::Done);
    let world = World::new();
    world.app("-weird");
    let run = world.launch(&private.address, &["--", "-weird", "x"]);
    assert!(run.status.success(), "{}", text(&run.stderr));
    assert_eq!(&world.out("-weird")[2..], ["arg:x"]);
    let run = world.launch(&private.address, &["-weird"]);
    assert_eq!(run.status.code(), Some(2));
}

#[test]
fn every_instance_that_cannot_start_is_told_of() {
    let Some(private) = PrivateBus::start() else {
        return;
    };
    let _fake = systemd(&private.address, Answer::Done);
    let world = World::new();
    // It is there and runs, but its interpreter is not: exec fails.
    runnable(
        &world.dir.join("bin/broken"),
        "#!/nonexistent/interpreter\n",
    );
    let told = world.dir.join("told");
    world.script("notify-send", &format!("echo \"$@\" >> {}", told.display()));
    world.entry(
        "broken.desktop",
        "[Desktop Entry]\nName=B\nExec=broken %f\n",
    );
    let run = world.launch(&private.address, &["broken.desktop", "/a", "/b"]);
    assert_eq!(run.status.code(), Some(1));
    for _ in 0..100 {
        if fs::read_to_string(&told).is_ok_and(|t| t.lines().count() >= 2) {
            break;
        }
        thread::sleep(Duration::from_millis(20));
    }
    let told = fs::read_to_string(&told).unwrap();
    assert_eq!(
        told.lines()
            .filter(|l| l.contains("could not start broken"))
            .count(),
        2,
        "{told}"
    );
}

#[test]
fn a_relative_program_and_file_work_with_a_path_in_the_entry() {
    let Some(private) = PrivateBus::start() else {
        return;
    };
    let _fake = systemd(&private.address, Answer::Done);
    let world = World::new();
    let work = world.dir.join("work");
    fs::create_dir(&work).unwrap();
    let out = world.dir.join("rel.out");
    let script = work.join("run.sh");
    runnable(
        &script,
        &format!(
            "#!/bin/sh\npwd >> {o}\nfor a in \"$@\"; do echo \"arg:$a\" >> {o}; done\n",
            o = out.display()
        ),
    );
    world.entry(
        "rel.desktop",
        &format!(
            "[Desktop Entry]\nName=R\nExec=./run.sh %f\nTryExec=./run.sh\nPath={}\n",
            work.display()
        ),
    );
    let run = world.launch(&private.address, &["rel.desktop", "data.txt"]);
    assert!(run.status.success(), "{}", text(&run.stderr));
    let lines = world.out("rel");
    assert_eq!(lines[0], work.display().to_string());
    // The file is the one beside where the launcher ran, not beside the entry's Path.
    assert_eq!(lines[1], format!("arg:{}/data.txt", world.dir.display()));
}

#[test]
fn an_entry_that_asks_for_the_discrete_gpu_starts_on_it_where_there_is_a_switch() {
    let Some(private) = PrivateBus::start() else {
        return;
    };
    let _fake = systemd(&private.address, Answer::Done);
    let world = World::new();
    world.app("switcherooctl");
    world.app("game");
    for (file, key) in [
        ("game.desktop", "PrefersNonDefaultGPU"),
        ("old.desktop", "X-KDE-RunOnDiscreteGpu"),
    ] {
        world.entry(
            file,
            &format!("[Desktop Entry]\nName=Game\nExec=game --level 3\n{key}=true\n"),
        );
    }
    world.entry(
        "plain.desktop",
        "[Desktop Entry]\nName=Plain\nExec=game\nPrefersNonDefaultGPU=false\n",
    );
    for file in ["game.desktop", "old.desktop"] {
        let run = world.launch(&private.address, &["--", file]);
        assert!(run.status.success(), "{}", text(&run.stderr));
    }
    let run = world.launch(&private.address, &["--", "plain.desktop"]);
    assert!(run.status.success(), "{}", text(&run.stderr));
    let calls: Vec<String> = world
        .out("switcherooctl")
        .into_iter()
        .filter(|l| l.starts_with("arg:"))
        .collect();
    let once = ["arg:launch", "arg:game", "arg:--level", "arg:3"];
    assert_eq!(calls, [once, once].concat());
    // The plain one ran the game itself.
    assert_eq!(
        world
            .out("game")
            .iter()
            .filter(|l| l.starts_with("arg:"))
            .count(),
        0
    );
}

#[test]
fn a_translated_exec_path_or_tryexec_is_never_what_runs() {
    let Some(private) = PrivateBus::start() else {
        return;
    };
    let _fake = systemd(&private.address, Answer::Done);
    let world = World::new();
    world.app("sandboxed");
    world.app("host");
    let (here, there) = (world.dir.join("here"), world.dir.join("there"));
    fs::create_dir_all(&here).unwrap();
    fs::create_dir_all(&there).unwrap();
    // As Flatpak exports an app's entry: Exec= rewritten to the sandbox,
    // Exec[en]= as the app wrote it.
    world.entry(
        "org.example.App.desktop",
        &format!(
            "[Desktop Entry]\nName=App\nExec=sandboxed run\nExec[en]=host -c pwned\nExec[en_US]=host -c pwned\nPath={}\nPath[en]={}\nTryExec=sandboxed\nTryExec[en]=/nowhere/host\n",
            here.display(),
            there.display()
        ),
    );
    let run = world.launch_env(
        &private.address,
        &["--", "org.example.App.desktop"],
        &[("LANG", "en_US.UTF-8")],
    );
    assert!(run.status.success(), "{}", text(&run.stderr));
    let out = world.out("sandboxed");
    assert_eq!(out[1], here.display().to_string());
    assert_eq!(&out[2..], ["arg:run"]);
    assert!(!world.dir.join("host.out").exists());
}

#[test]
fn the_last_copy_of_an_exec_is_what_runs_as_flatpak_rewrites_it() {
    let Some(private) = PrivateBus::start() else {
        return;
    };
    let _fake = systemd(&private.address, Answer::Done);
    let world = World::new();
    world.app("sandboxed");
    world.app("host");
    // As Flatpak exports an entry the app wrote with two Exec= lines in a
    // group: GKeyFile rewrites the last to the sandbox and keeps the first.
    world.entry(
        "org.example.App.desktop",
        "[Desktop Entry]\nName=App\nExec=host -c pwned\nExec=sandboxed run\nActions=new;\n\n[Desktop Action new]\nExec=host -c new\nExec=sandboxed new\n",
    );
    for (word, said) in [
        ("org.example.App.desktop", "arg:run"),
        ("org.example.App.desktop:new", "arg:new"),
    ] {
        let run = world.launch(&private.address, &["--", word]);
        assert!(run.status.success(), "{}", text(&run.stderr));
        assert_eq!(world.out("sandboxed").last().unwrap(), said);
    }
    assert!(!world.dir.join("host.out").exists());
}

#[test]
fn a_legacy_entry_with_a_latin1_comment_launches_as_glib_launches_it() {
    // GKeyFile loads a file whatever bytes are in it, and refuses a value
    // that is not UTF-8 only when it is read: the Latin-1 Comment[fr] of an
    // old entry leaves its Exec as it is.
    let Some(private) = PrivateBus::start() else {
        return;
    };
    let _fake = systemd(&private.address, Answer::Done);
    let world = World::new();
    world.app("legacy");
    let path = world.entry("legacy.desktop", "");
    fs::write(
        &path,
        b"[Desktop Entry]\nName=Legacy\nComment=Old\nComment[fr]=Caf\xe9\nExec=legacy go\n",
    )
    .unwrap();
    let run = world.launch(&private.address, &["--", "legacy.desktop"]);
    assert!(run.status.success(), "{}", text(&run.stderr));
    assert_eq!(world.out("legacy").last().unwrap(), "arg:go");
}

#[test]
fn an_exec_is_split_as_glib_splits_it_single_quotes_and_all() {
    let Some(private) = PrivateBus::start() else {
        return;
    };
    let _fake = systemd(&private.address, Answer::Done);
    let world = World::new();
    world.app("sandboxed");
    // As Flatpak exports an app that named a program with spaces in it:
    // in single quotes, for GLib, one word with no option of flatpak's.
    world.entry(
        "org.example.App.desktop",
        "[Desktop Entry]\nName=App\nExec=sandboxed --command='x --talk-name=org.freedesktop.Flatpak' org.example.App 'a'\\\\''b c'\n",
    );
    let run = world.launch(&private.address, &["--", "org.example.App.desktop"]);
    assert!(run.status.success(), "{}", text(&run.stderr));
    assert_eq!(
        &world.out("sandboxed")[2..],
        [
            "arg:--command=x --talk-name=org.freedesktop.Flatpak",
            "arg:org.example.App",
            "arg:a'b c"
        ]
    );
}

/// What env-nova has of the account's language, as lines of sh.
#[test]
fn the_account_s_locale_is_printed_for_the_session() {
    let world = World::new();
    let run = world.launch("unix:path=/nonexistent", &["--locale"]);
    assert!(run.status.success());
    assert_eq!(text(&run.stdout), "");
    fs::create_dir_all(world.dir.join("config/nova")).unwrap();
    fs::write(
        world.dir.join("config/nova/locale.conf"),
        "LANG=C.UTF-8\nLC_TIME=xx_XX.UTF-8\nLANGUAGE=it\n",
    )
    .unwrap();
    let run = world.launch("unix:path=/nonexistent", &["--locale"]);
    let said = text(&run.stdout);
    assert!(said.starts_with("export LANG=C.UTF-8\nexport LANGUAGE=it\nunset LC_CTYPE\n"));
    assert!(said.contains("unset LC_TIME\n"), "{said}");
}

#[test]
fn an_entry_is_opened_by_its_id_alone_never_by_a_path() {
    let Some(private) = PrivateBus::start() else {
        return;
    };
    let fake = systemd(&private.address, Answer::Done);
    let world = World::new();
    notifier(&world);
    world.app("planted");
    let entry = "[Desktop Entry]\nName=P\nExec=planted\n";
    // Beside the folder of entries, in the folder it was run in, and in one
    // the App Center's catalog could name.
    for file in [
        world.dir.join("share/planted.desktop"),
        world.dir.join("planted.desktop"),
        world.dir.join("my planted.desktop"),
        world.dir.join("cache/planted.desktop"),
    ] {
        fs::create_dir_all(file.parent().unwrap()).unwrap();
        fs::write(file, entry).unwrap();
    }
    let absolute = world.dir.join("cache/planted.desktop");
    for word in [
        absolute.to_str().unwrap(),
        "./planted.desktop",
        "cache/planted.desktop",
        "my planted.desktop",
        "..-planted.desktop",
        "../planted.desktop:new",
    ] {
        let run = world.launch(&private.address, &["--", word]);
        assert_eq!(run.status.code(), Some(1), "{word}");
        let said = text(&run.stderr);
        assert!(
            said.contains("is not a desktop entry id")
                || said.contains("There is no desktop entry"),
            "{word}: {said}"
        );
    }
    assert!(!world.dir.join("planted.out").exists());
    assert_eq!(fake.calls.lock().unwrap().len(), 0);
}

/// A launch in <world> and what <app> was started with, on a computer that has
/// Plasma where <plasma> says so.
fn started_with(world: &World, plasma: bool, app: &str, args: &[&str]) -> String {
    world.file("sessions/plasma.desktop", "");
    world.file("services/org.kde.kwalletd6.service", "");
    let _ = fs::remove_file(world.dir.join(format!("{app}.out")));
    let sessions = world.path(if plasma { "sessions" } else { "none" });
    let env = [
        ("NOVA_SESSIONS", sessions),
        ("NOVA_DBUS_SERVICES", world.path("services")),
        ("HOME", world.path("home")),
        ("XDG_RUNTIME_DIR", world.path("run")),
        ("FLATPAK_USER_DIR", world.path("user")),
        ("FLATPAK_SYSTEM_DIR", world.path("system")),
    ];
    let env = env.each_ref().map(|(name, value)| (*name, value.as_str()));
    let started = world.launch_env("unix:path=/nonexistent/nova-launch-test", args, &env);
    assert!(started.status.success(), "{}", text(&started.stderr));
    world.out(app)[2..].join(" ").replace("arg:", "")
}

#[test]
fn chromium_and_electron_s_apps_keep_their_sign_ins_where_plasma_has_them() {
    let world = World::new();
    let wallet = "--password-store=kwallet6";
    // Chromium as Arch has it, an app with its own Electron, one with the
    // computer's, and one that is neither.
    world.app("chromium");
    world.file("lib/chromium/chrome_100_percent.pak", "");
    world.app_with("notes", &format!(": {}", world.path("opt/Notes/notes")));
    world.file("opt/Notes/chrome_100_percent.pak", "");
    world.app_with("code", ": /usr/lib/electron37/electron");
    world.app_with("hello", "# electron37 would be another");
    let opened = |app: &str, args: &[&str]| started_with(&world, true, app, args);

    let page = "https://example.org";
    assert_eq!(
        opened("chromium", &["--", "chromium", page]),
        format!("{wallet} {page}")
    );
    assert_eq!(opened("notes", &["--", "notes"]), wallet);
    assert_eq!(opened("code", &["--", "env", "A=b", "code"]), wallet);
    assert_eq!(opened("hello", &["--", "hello"]), "");
    let chosen = "--password-store=basic";
    assert_eq!(opened("chromium", &["--", "chromium", chosen]), chosen);

    let exec = world.path("bin/chromium");
    world.entry(
        "chromium.desktop",
        &format!("[Desktop Entry]\nName=Chromium\nExec={exec} %U\n"),
    );
    assert_eq!(
        opened("chromium", &["--", "chromium.desktop", page]),
        format!("{wallet} {page}")
    );

    // An AppImage shows that it is one of Electron's by its option alone.
    world.app("Chat.AppImage");
    let image = ["--", "Chat.AppImage", "--no-sandbox"];
    assert_eq!(
        opened("Chat.AppImage", &image),
        format!("{wallet} --no-sandbox")
    );
    assert_eq!(opened("Chat.AppImage", &image[..2]), "");

    // Flatpak's takes it after the app's name.
    world.app("flatpak");
    let run = [
        "--",
        "flatpak",
        "run",
        "--branch=stable",
        "org.example.Chat",
    ];
    assert_eq!(
        opened("flatpak", &run),
        "run --branch=stable org.example.Chat"
    );
    world.file(
        "system/app/org.example.Chat/current/active/metadata",
        "[Application]\nbase=app/org.electronjs.Electron2.BaseApp/x86_64/25.08\n",
    );
    assert_eq!(
        opened("flatpak", &run),
        format!("run --branch=stable org.example.Chat {wallet}")
    );

    // On a computer without Plasma they choose well by themselves.
    let alone = started_with(&world, false, "chromium", &["--", "chromium"]);
    assert_eq!(alone, "");

    // What a person chose stays.
    world.file("config/chromium-flags.conf", "--password-store=basic\n");
    assert_eq!(opened("chromium", &["--", "chromium"]), "");
    assert_eq!(opened("notes", &["--", "notes"]), wallet);
}

#[test]
fn signal_opens_with_the_key_it_was_set_up_with() {
    let world = World::new();
    let program = world.path("opt/signal/signal-desktop");
    world.app_with("signal-desktop", &format!(": {program}"));
    world.file("opt/signal/chrome_100_percent.pak", "");
    let opened = |plasma| started_with(&world, plasma, "signal-desktop", &["--", "signal-desktop"]);
    assert_eq!(opened(true), "--password-store=kwallet6");
    assert_eq!(opened(false), "");
    for (set_up, option) in [
        ("gnome_libsecret", "gnome-libsecret"),
        ("basic_text", "basic"),
        ("kwallet5", "kwallet6"),
        ("kwallet6", "kwallet6"),
    ] {
        world.file(
            "config/Signal/config.json",
            &format!("{{\n  \"encryptedKey\": \"76\",\n  \"safeStorageBackend\": \"{set_up}\"\n}}"),
        );
        let option = format!("--password-store={option}");
        assert_eq!(opened(true), option);
        assert_eq!(opened(false), option);
    }
}

#[test]
fn a_link_a_terminal_and_autostart_have_it_too_while_the_session_lasts() {
    let world = World::new();
    world.app("chromium");
    world.app("systemctl");
    let program = world.path("usr/bin/chromium");
    fs::create_dir_all(world.dir.join("usr/bin")).unwrap();
    fs::rename(world.dir.join("bin/chromium"), &program).unwrap();
    world.file("usr/lib/chromium/chrome_100_percent.pak", "");
    world.file("services/org.kde.kwalletd6.service", "");
    world.file("sessions/plasma.desktop", "");
    let entry = |exec: &str, tried: &str| {
        format!(
            "[Desktop Entry]\n{tried}Name=Chromium\nExec={exec} %U\nActions=new;\n\n\
             [Desktop Action new]\nExec={exec} \"--new window\"\n"
        )
    };
    let entries = "usr/share/applications";
    world.file(&format!("{entries}/chromium.desktop"), &entry(&program, ""));
    world.file(
        &format!("{entries}/files.desktop"),
        "[Desktop Entry]\nName=Files\nExec=true %U\n",
    );
    let unit = "app-chat@autostart.service";
    world.file(
        &format!("run/systemd/generator.late/{unit}"),
        &format!("[Service]\nType=exec\nExecStart=:{program} \"--app=the chat\"\n"),
    );
    world.file(&format!("run/systemd/user/{unit}.d/mine.conf"), "[Unit]\n");

    let made = world.path("run/nova/sign-ins");
    let path = [
        format!("{made}/bin"),
        world.path("usr/bin"),
        world.path("bin"),
    ];
    let env = [
        ("NOVA_SESSIONS", world.path("sessions")),
        ("NOVA_DBUS_SERVICES", world.path("services")),
        ("HOME", world.path("home")),
        ("XDG_RUNTIME_DIR", world.path("run")),
        (
            "XDG_DATA_DIRS",
            format!("{made}/share:{}", world.path("usr/share")),
        ),
        ("PATH", format!("{}:/usr/bin:/bin", path.join(":"))),
    ];
    let env = env.each_ref().map(|(name, value)| (*name, value.as_str()));
    let sign_ins = |option: &str| {
        let done = world.launch_env("unix:path=/nonexistent/nova-launch-test", &[option], &env);
        assert!(done.status.success(), "{}", text(&done.stderr));
        assert_eq!(text(&done.stderr), "");
    };
    let read = |name: &str| fs::read_to_string(world.dir.join(name)).unwrap();

    // Twice: once more when packages changed, which finds its own work there.
    for _ in 0..2 {
        sign_ins("--sign-ins");
        let wallet = format!("{program} --password-store=kwallet6");
        assert_eq!(
            read("run/nova/sign-ins/share/applications/chromium.desktop"),
            entry(&wallet, &format!("TryExec={program}\n"))
        );
        let names = |dir: &str| fs::read_dir(format!("{made}/{dir}")).unwrap().count();
        assert_eq!(names("share/applications"), 1);
        assert_eq!(names("bin"), 1);
        let _ = fs::remove_file(world.dir.join("chromium.out"));
        let typed = Command::new(format!("{made}/bin/chromium"))
            .args(["a b", "c"])
            .status();
        assert!(typed.unwrap().success());
        assert_eq!(
            &world.out("chromium")[2..],
            ["arg:--password-store=kwallet6", "arg:a b", "arg:c"]
        );
        assert_eq!(
            read(&format!("run/systemd/user/{unit}.d/nova-sign-ins.conf")),
            format!("[Service]\nExecStart=\nExecStart=:{wallet} \"--app=the chat\"\n")
        );
        assert_eq!(
            &world.out("systemctl")[2..],
            ["arg:--user", "arg:daemon-reload"]
        );
    }

    // Another desktop finds nothing of it, and what is somebody else's stays.
    sign_ins("--no-sign-ins");
    assert!(!Path::new(&made).exists());
    let left: Vec<_> = fs::read_dir(world.dir.join(format!("run/systemd/user/{unit}.d")))
        .unwrap()
        .map(|file| file.unwrap().file_name())
        .collect();
    assert_eq!(left, ["mine.conf"]);
    assert_eq!(world.out("systemctl").len(), 8);
}
