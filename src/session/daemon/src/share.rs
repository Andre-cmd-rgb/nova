//! nova-share-picker: what an app may show of the screen, chosen on Nova's
//! card: a screen, a window, or an area drawn with slurp.
//!
//! xdg-desktop-portal-hyprland runs it for each request (custom_picker_binary
//! in data/skel/.config/hypr/xdph.conf), with the windows it can share in
//! XDPH_WINDOW_SHARING_LIST and the screens in XDPH_OUTPUT_SHARING_LIST, and
//! reads the choice from its standard output: "[SELECTION]<flags>/<what>",
//! with "r" in the flags when the app may share it again without asking.
//! Nothing printed is a cancel. Without a Nova shell to ask on, Hyprland's own
//! picker asks.
//!
//! xdph says neither which app asks nor for what; nova-sessiond, which the app
//! asks first (screencast.rs), does, and is told what was chosen.

use std::collections::BTreeMap;
use std::ffi::c_int;
use std::io::{self, Write};
use std::process::Command;
use std::time::Duration;

use crate::common::{retry_busy, Context};
use crate::idle::one_line;
use crate::prompt::{Ask, Choice, Dialog, Glyph, Toggle};
use crate::{apps, hypr, screencast};
use nova_sd::json::{self, Json};
use nova_sd::{Bus, Value};

/// How long nova-sessiond is waited for.
const PATIENCE: Duration = Duration::from_secs(3);

/// The kinds an app takes, as the desktop portal numbers them.
const SCREEN: u32 = 1;
const WINDOW: u32 = 2;
const PART: u32 = 4;

extern "C" {
    fn setpgid(pid: c_int, group: c_int) -> c_int;
}

/// Who asks, by nova-sessiond.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Asker {
    /// The app's name, or "" for one that is not known.
    pub name: String,
    pub kinds: u32,
    /// Whether it would share the same again without asking.
    pub again: bool,
    /// It is not to be asked for: the app gave up, or was told no too often.
    pub refused: bool,
    /// What it goes on with, as it was kept, or "": a dialog of its own had it
    /// from this card a moment ago.
    pub before: String,
}

/// What is offered where nobody says who asks.
impl Default for Asker {
    fn default() -> Asker {
        Asker {
            name: String::new(),
            kinds: SCREEN | WINDOW | PART,
            again: true,
            refused: false,
            before: String::new(),
        }
    }
}

impl Asker {
    /// The app xdph runs this program for.
    fn now(bus: &Bus) -> Option<Asker> {
        let me = [Value::Uint32(std::process::id())];
        let said = ours(bus, "Asking", &me)?;
        Some(Asker {
            name: said.first()?.as_str()?.to_owned(),
            kinds: said.get(1)?.as_u64()? as u32,
            again: said.get(2)?.as_bool()?,
            refused: said.get(3)?.as_bool()?,
            // The daemon before an update does not say it.
            before: said.get(4).and_then(Value::as_str).unwrap_or("").to_owned(),
        })
    }
}

fn ours(bus: &Bus, member: &str, args: &[Value]) -> Option<Vec<Value>> {
    let (name, path, ours) = (screencast::NAME, screencast::PATH, screencast::OURS);
    bus.call_timeout(name, path, ours, member, args, Some(PATIENCE))
        .ok()
}

/// A window xdph can share: <handle> is what the answer names it by, and
/// <address> what Hyprland does.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Window {
    pub handle: String,
    pub class: String,
    pub title: String,
    pub address: String,
}

/// A screen xdph can share, at its logical size.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Output {
    pub name: String,
    pub width: u32,
    pub height: u32,
}

/// XDPH_WINDOW_SHARING_LIST: "<handle>[HC>]<class>[HT>]<title>[HE>]<address>[HA>]"
/// after one another. xdph takes the markers out of titles, so a title cannot
/// make one; an entry whose handle is not a number is left out, as xdph's own
/// picker does.
pub fn windows(list: &str) -> Vec<Window> {
    list.split("[HA>]")
        .filter_map(|entry| {
            let (handle, rest) = entry.split_once("[HC>]")?;
            let (class, rest) = rest.split_once("[HT>]")?;
            let (title, address) = rest.split_once("[HE>]")?;
            handle.parse::<u32>().ok()?;
            Some(Window {
                handle: handle.to_owned(),
                class: class.trim().to_owned(),
                title: one_line(title, 120),
                address: address
                    .parse::<u64>()
                    .map_or_else(|_| String::new(), |address| format!("{address:x}")),
            })
        })
        .collect()
}

/// XDPH_OUTPUT_SHARING_LIST: "<length>:<name>:<x>:<y>:<width>:<height>;" for
/// each screen, the name's length first so that it may hold a colon.
pub fn outputs(list: &str) -> Vec<Output> {
    let mut found = Vec::new();
    let mut rest = list;
    while let Some((length, after)) = rest.split_once(':') {
        let Ok(length) = length.parse::<usize>() else {
            break;
        };
        let (Some(name), Some(after)) = (after.get(..length), after.get(length..)) else {
            break;
        };
        let Some(after) = after.strip_prefix(':') else {
            break;
        };
        let (record, next) = after.split_once(';').unwrap_or((after, ""));
        let numbers: Vec<&str> = record.split(':').collect();
        if let [_, _, width, height] = numbers[..] {
            if let (Ok(width), Ok(height)) = (width.parse(), height.parse()) {
                found.push(Output {
                    name: name.to_owned(),
                    width,
                    height,
                });
            }
        }
        rest = next;
    }
    found
}

/// What a screen is called and its size in pixels, from Hyprland
/// (`j/monitors`): the built-in one is the built-in display, another its
/// model.
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct Screen {
    pub label: String,
    pub pixels: Option<(u32, u32)>,
}

pub fn screens(monitors: &str) -> BTreeMap<String, Screen> {
    let doc = json::parse(monitors);
    let list = doc.as_ref().and_then(Json::as_array).unwrap_or(&[]);
    list.iter()
        .filter_map(|m| {
            let name = m.get("name")?.as_str()?.to_owned();
            let text = |key: &str| m.get(key).and_then(Json::as_str).unwrap_or("").trim();
            let label =
                if name.starts_with("eDP") || name.starts_with("LVDS") || name.starts_with("DSI") {
                    "Built-in display".to_owned()
                } else if !text("model").is_empty() {
                    text("model").to_owned()
                } else {
                    text("description").to_owned()
                };
            let number = |key: &str| m.get(key).and_then(Json::as_f64).filter(|n| *n > 0.0);
            let pixels = number("width")
                .zip(number("height"))
                .map(|(w, h)| (w as u32, h as u32));
            Some((name, Screen { label, pixels }))
        })
        .collect()
}

/// The card: of the screens, the windows (each by its title and its app), and
/// an area to draw, those the app takes, or all where it takes none there is;
/// and for an app that wants it the switch that lets it share the same again
/// without asking, on when xdph says so. It grants the app a look at the
/// screen: none of them is picked at first, and Return is Cancel until one is.
pub fn ask(
    asker: &Asker,
    outputs: &[Output],
    screens: &BTreeMap<String, Screen>,
    windows: &[Window],
    apps: &dyn Fn(&str) -> String,
    allow_again: bool,
) -> Ask {
    let app = match asker.name.as_str() {
        "" => "the app",
        name => name,
    };
    // An app that takes windows alone, where none is open, is offered all.
    let all = asker.kinds & (SCREEN | PART) == 0 && windows.is_empty();
    let takes = |kinds: u32| all || asker.kinds & kinds != 0;
    let outputs = if takes(SCREEN) { outputs } else { &[] };
    let windows = if takes(WINDOW) { windows } else { &[] };
    let mut ask = Ask::new(Glyph::Share, "Share screen");
    ask.text = format!("Choose what {app} will see.");
    ask.accept = "Share".into();
    ask.grants = true;
    for output in outputs {
        let screen = screens.get(&output.name).cloned().unwrap_or_default();
        let label = if screen.label.is_empty() {
            output.name.clone()
        } else {
            screen.label
        };
        let (w, h) = screen.pixels.unwrap_or((output.width, output.height));
        ask.choices.push(Choice {
            id: format!("screen:{}", output.name),
            label,
            detail: format!("{w} × {h}"),
            glyph: "monitor".into(),
            section: "Displays".into(),
            window: String::new(),
        });
    }
    // Two screens of the same model: their names tell them apart.
    let labels: Vec<String> = ask.choices.iter().map(|c| c.label.clone()).collect();
    for (choice, output) in ask.choices.iter_mut().zip(outputs) {
        if labels.iter().filter(|l| **l == choice.label).count() > 1 {
            choice.detail = format!("{}  ·  {}", output.name, choice.detail);
        }
    }
    for window in windows {
        let its = apps(&window.class);
        let (label, detail) = if window.title.is_empty() {
            (its, String::new())
        } else {
            (window.title.clone(), its)
        };
        ask.choices.push(Choice {
            id: format!("window:{}", window.handle),
            label,
            detail,
            glyph: "window".into(),
            section: "Windows".into(),
            window: window.address.clone(),
        });
    }
    if takes(SCREEN | PART) {
        ask.choices.push(Choice {
            id: "region".into(),
            label: "Part of the screen…".into(),
            detail: "Draw the area to share".into(),
            glyph: "region".into(),
            section: "Area".into(),
            window: String::new(),
        });
    }
    if asker.again {
        ask.toggles.push(Toggle {
            id: "again".into(),
            label: format!("Let {app} share it again without asking"),
            value: allow_again,
        });
    }
    ask
}

/// slurp's "<output> <x> <y> <width> <height>" as xdph's region: the place
/// relative to that screen, in its logical pixels, as slurp's %X %Y give it.
pub fn region(drawn: &str, outputs: &[Output]) -> Option<String> {
    let parts: Vec<&str> = drawn.split_whitespace().collect();
    let [output, x, y, w, h] = parts[..] else {
        return None;
    };
    let [x, y, w, h] = [x, y, w, h].map(|n| n.parse::<u32>().ok());
    let (x, y, w, h) = (x?, y?, w?, h?);
    if w == 0 || h == 0 || [x, y, w, h].iter().any(|n| *n > i32::MAX as u32) {
        return None;
    }
    outputs
        .iter()
        .any(|o| o.name == output)
        .then(|| format!("region:{output}@{x},{y},{w},{h}"))
}

/// The line xdph reads.
pub fn selection(what: &str, again: bool) -> String {
    format!("[SELECTION]{}/{what}", if again { "r" } else { "" })
}

/// A choice as nova-sessiond keeps it: a window by Hyprland's address.
fn kept(what: &str, windows: &[Window]) -> String {
    match what.split_once(':') {
        Some(("window", handle)) => {
            let window = windows.iter().find(|w| w.handle == handle);
            format!("window:{}", window.map_or("", |w| &w.address))
        }
        _ => what.to_owned(),
    }
}

/// The choice kept as <before>, where that very screen or window is there.
fn same(before: &str, outputs: &[Output], windows: &[Window]) -> Option<String> {
    let (kind, which) = before.split_once(':')?;
    if kind == "window" {
        // "" and 0 are of one whose address xdph does not know.
        let window = windows.iter().find(|w| w.address == which)?;
        return (!matches!(which, "" | "0")).then(|| format!("window:{}", window.handle));
    }
    let screen = which.rsplit_once('@').map_or(which, |(screen, _)| screen);
    let there = outputs.iter().any(|o| o.name == screen);
    there.then(|| before.to_owned())
}

/// What came of the card.
#[derive(Debug, PartialEq, Eq)]
enum Said {
    /// What is shared, and whether the app may share it again without asking.
    Yes(String, bool),
    No,
    /// The card could not ask, or its answer was none it offered.
    Nothing,
}

/// Asks until the user chooses or cancels: an area whose drawing was
/// cancelled asks again.
fn choose(
    ctx: &Context,
    ask: &Ask,
    outputs: &[Output],
    slurp: &dyn Fn() -> Option<String>,
) -> Said {
    loop {
        let Ok(mut dialog) = Dialog::open(ctx, ask) else {
            return Said::Nothing;
        };
        let values = dialog.answer();
        dialog.done();
        let Some(values) = values else {
            return Said::No;
        };
        let again = values.get("again").is_some_and(|v| v == "true");
        let Some(choice) = ask
            .choices
            .iter()
            .find(|c| values.get("choice") == Some(&c.id))
        else {
            return Said::Nothing;
        };
        if choice.id != "region" {
            return Said::Yes(choice.id.clone(), again);
        }
        if let Some(area) = slurp().as_deref().and_then(|drawn| region(drawn, outputs)) {
            return Said::Yes(area, again);
        }
    }
}

fn slurp() -> Option<String> {
    let mut command = Command::new("slurp");
    command.args(["-f", "%o %X %Y %W %H"]);
    let out = retry_busy(|| command.output()).ok()?;
    out.status
        .success()
        .then(|| String::from_utf8_lossy(&out.stdout).trim().to_owned())
}

/// Hyprland's own picker, with what xdph gave this one.
fn hand_over() -> i32 {
    use std::os::unix::process::CommandExt;
    let args: Vec<String> = std::env::args().skip(1).collect();
    let error = Command::new("hyprland-share-picker").args(args).exec();
    eprintln!("nova-share-picker: could not run hyprland-share-picker: {error}");
    1
}

pub fn main() -> i32 {
    // SAFETY: a plain system call: this program leads a group of its own, by
    // which nova-sessiond ends it and the slurp it runs.
    unsafe { setpgid(0, 0) };
    let ctx = match Context::from_env() {
        Ok(ctx) if shell_listens(&ctx) => ctx,
        _ => return hand_over(),
    };
    let bus = Bus::user().ok();
    let asker = bus.as_ref().and_then(Asker::now).unwrap_or_default();
    if asker.refused {
        return 0;
    }
    let allow_again = std::env::args().skip(1).any(|a| a == "--allow-token");
    let outputs = outputs(&std::env::var("XDPH_OUTPUT_SHARING_LIST").unwrap_or_default());
    let windows = windows(&std::env::var("XDPH_WINDOW_SHARING_LIST").unwrap_or_default());
    let screens = ctx
        .hypr
        .as_deref()
        .and_then(|h| hypr::request(h, "j/monitors").ok())
        .map(|m| screens(&m))
        .unwrap_or_default();
    let dirs = apps::data_dirs();
    let apps = |class: &str| apps::name(class, &dirs);
    let ask = ask(&asker, &outputs, &screens, &windows, &apps, allow_again);
    let said = match same(&asker.before, &outputs, &windows) {
        Some(what) => Said::Yes(what, false),
        None => choose(&ctx, &ask, &outputs, &slurp),
    };
    // nova-sessiond first: xdph goes on as soon as the line is there.
    let chose = |what: String| {
        if let Some(bus) = &bus {
            ours(bus, "Chose", &[Value::str(what)]);
        }
    };
    match said {
        Said::Yes(what, again) => {
            chose(kept(&what, &windows));
            let mut out = io::stdout().lock();
            let _ = writeln!(out, "{}", selection(&what, again));
            let _ = out.flush();
        }
        Said::No => chose(String::new()),
        Said::Nothing => {}
    }
    0
}

fn shell_listens(ctx: &Context) -> bool {
    std::os::unix::net::UnixStream::connect(ctx.runtime.join(crate::prompt::SOCKET)).is_ok()
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::prompt::fake::Card;
    use crate::testing::context;
    use nova_sd::testing::scratch;

    const WINDOWS: &str = "12[HC>]firefox[HT>]Nova — Mozilla Firefox[HE>]94046733433904[HA>]\
        7[HC>]foot[HT>]\u{202e}[HE>]0[HA>]x[HC>]bad[HT>]No handle[HE>]0[HA>]";
    const OUTPUTS: &str =
        "5:eDP-1:0:0:1707:1067;4:DP-2:1707:0:2560:1440;6:HDMI:3:4267:0:1920:1080;";

    #[test]
    fn xdphs_lists_are_read_as_it_writes_them() {
        assert_eq!(
            windows(WINDOWS),
            vec![
                Window {
                    handle: "12".into(),
                    class: "firefox".into(),
                    title: "Nova — Mozilla Firefox".into(),
                    address: "5588f6237c30".into()
                },
                Window {
                    handle: "7".into(),
                    class: "foot".into(),
                    title: "".into(),
                    address: "0".into()
                },
            ]
        );
        assert_eq!(
            outputs(OUTPUTS),
            vec![
                Output {
                    name: "eDP-1".into(),
                    width: 1707,
                    height: 1067
                },
                Output {
                    name: "DP-2".into(),
                    width: 2560,
                    height: 1440
                },
                Output {
                    name: "HDMI:3".into(),
                    width: 1920,
                    height: 1080
                },
            ]
        );
        assert!(windows("").is_empty() && outputs("").is_empty());
        assert!(outputs("99:short").is_empty());
    }

    #[test]
    fn screens_are_named_as_a_person_would() {
        let monitors = r#"[{"name":"eDP-1","description":"BOE 0x0BCA","make":"BOE","model":"0x0BCA","width":2560,"height":1600},
            {"name":"DP-2","description":"Dell Inc. DELL U2720Q 1","make":"Dell Inc.","model":"DELL U2720Q","width":3840,"height":2160}]"#;
        let s = screens(monitors);
        assert_eq!(
            s["eDP-1"],
            Screen {
                label: "Built-in display".into(),
                pixels: Some((2560, 1600))
            }
        );
        assert_eq!(
            s["DP-2"],
            Screen {
                label: "DELL U2720Q".into(),
                pixels: Some((3840, 2160))
            }
        );
        assert!(screens("not json").is_empty());
    }

    #[test]
    fn the_card_lists_screens_windows_and_an_area() {
        let outs = outputs(OUTPUTS);
        let mut scr = BTreeMap::new();
        scr.insert(
            "eDP-1".to_string(),
            Screen {
                label: "Built-in display".into(),
                pixels: Some((2560, 1600)),
            },
        );
        scr.insert(
            "DP-2".to_string(),
            Screen {
                label: "U2720Q".into(),
                pixels: None,
            },
        );
        scr.insert(
            "HDMI:3".to_string(),
            Screen {
                label: "U2720Q".into(),
                pixels: None,
            },
        );
        let apps = |c: &str| {
            if c == "firefox" {
                "Firefox".to_string()
            } else {
                c.to_string()
            }
        };
        let firefox = Asker {
            name: "Firefox".into(),
            ..Asker::default()
        };
        let all = ask(&firefox, &outs, &scr, &windows(WINDOWS), &apps, false);
        let rows: Vec<(&str, &str, &str, &str)> = all
            .choices
            .iter()
            .map(|c| {
                (
                    c.id.as_str(),
                    c.label.as_str(),
                    c.detail.as_str(),
                    c.section.as_str(),
                )
            })
            .collect();
        assert_eq!(
            rows,
            vec![
                (
                    "screen:eDP-1",
                    "Built-in display",
                    "2560 × 1600",
                    "Displays"
                ),
                ("screen:DP-2", "U2720Q", "DP-2  ·  2560 × 1440", "Displays"),
                (
                    "screen:HDMI:3",
                    "U2720Q",
                    "HDMI:3  ·  1920 × 1080",
                    "Displays"
                ),
                ("window:12", "Nova — Mozilla Firefox", "Firefox", "Windows"),
                ("window:7", "foot", "", "Windows"),
                (
                    "region",
                    "Part of the screen…",
                    "Draw the area to share",
                    "Area"
                ),
            ]
        );
        // A window's row has its picture, by its address.
        let pictured = all.choices.iter().filter(|c| !c.window.is_empty());
        let pictured: Vec<&str> = pictured.map(|c| c.window.as_str()).collect();
        let addresses: Vec<String> = windows(WINDOWS).into_iter().map(|w| w.address).collect();
        assert_eq!(pictured, addresses);
        assert_eq!(all.text, "Choose what Firefox will see.");
        let again = &all.toggles[0];
        assert_eq!(again.label, "Let Firefox share it again without asking");
        assert!(!again.value);
        assert_eq!(all.accept, "Share");
        assert!(all.grants);

        // What the app does not take is not offered, and no switch to one
        // that would not ask again by itself. A choice there always is.
        let ids = |kinds: u32, windows: &[Window]| {
            let asker = Asker {
                kinds,
                again: false,
                ..Asker::default()
            };
            let some = ask(&asker, &outs[..1], &scr, windows, &apps, true);
            assert!(some.toggles.is_empty());
            assert_eq!(some.text, "Choose what the app will see.");
            let ids: Vec<String> = some.choices.into_iter().map(|c| c.id).collect();
            ids.join(" ")
        };
        let open = windows(WINDOWS);
        assert_eq!(ids(WINDOW, &open), "window:12 window:7");
        assert_eq!(ids(SCREEN, &open), "screen:eDP-1 region");
        assert_eq!(ids(WINDOW, &[]), "screen:eDP-1 region");
    }

    #[test]
    fn a_choice_is_kept_as_hyprland_calls_it() {
        let open = windows(WINDOWS);
        assert_eq!(kept("window:12", &open), "window:5588f6237c30");
        assert_eq!(kept("window:99", &open), "window:");
        assert_eq!(kept("screen:HDMI:3", &open), "screen:HDMI:3");
        assert_eq!(kept("region:DP-2@1,2,3,4", &open), "region:DP-2@1,2,3,4");
    }

    #[test]
    fn an_app_goes_on_with_the_very_window_or_screen() {
        let (open, outs) = (windows(WINDOWS), outputs(OUTPUTS));
        let same = |before: &str| same(before, &outs, &open);
        assert_eq!(same("window:5588f6237c30").as_deref(), Some("window:12"));
        assert_eq!(same("screen:HDMI:3").as_deref(), Some("screen:HDMI:3"));
        let part = "region:DP-2@1,2,3,4";
        assert_eq!(same(part).as_deref(), Some(part));
        // One that is gone, or cannot be told, is asked for.
        for gone in ["", "window:", "window:0", "window:5588", "screen:DP-9"] {
            assert_eq!(same(gone), None, "{gone}");
        }
    }

    #[test]
    fn an_area_is_xdphs_region_on_a_screen_it_knows() {
        let outs = outputs(OUTPUTS);
        assert_eq!(
            region("DP-2 10 20 300 200", &outs).as_deref(),
            Some("region:DP-2@10,20,300,200")
        );
        assert_eq!(region("DP-9 10 20 300 200", &outs), None);
        assert_eq!(region("DP-2 -1 20 300 200", &outs), None);
        assert_eq!(region("DP-2 10 20 0 200", &outs), None);
        assert_eq!(region("DP-2 10 20", &outs), None);
        assert_eq!(selection("screen:DP-2", true), "[SELECTION]r/screen:DP-2");
        assert_eq!(selection("window:12", false), "[SELECTION]/window:12");
    }

    #[test]
    fn the_answer_is_the_choice_and_a_cancelled_area_asks_again() {
        let dir = scratch("share-choose");
        let ctx = context(&dir);
        let outs = outputs(OUTPUTS);
        let apps = |c: &str| c.to_string();
        let open = windows(WINDOWS);
        let screens = BTreeMap::new();
        let ask = ask(&Asker::default(), &outs, &screens, &open, &apps, false);

        let card = Card::listen(
            &ctx.runtime,
            &[
                Some(r#"{"choice":"window:12","again":"true"}"#),
                Some(r#"{"choice":"region","again":"false"}"#),
                Some(r#"{"choice":"region","again":"false"}"#),
                Some("cancel"),
                Some(r#"{"choice":"screen:DP-7"}"#),
            ],
        );
        assert_eq!(
            choose(&ctx, &ask, &outs, &|| None),
            Said::Yes("window:12".into(), true)
        );

        // An area whose drawing was cancelled asks again; then one drawn.
        let tries = std::cell::Cell::new(0);
        let drawn = || {
            tries.set(tries.get() + 1);
            (tries.get() == 2).then(|| "eDP-1 5 6 70 80".to_string())
        };
        assert_eq!(
            choose(&ctx, &ask, &outs, &drawn),
            Said::Yes("region:eDP-1@5,6,70,80".into(), false)
        );
        let asks = |card: &Card| {
            card.lines()
                .iter()
                .filter(|(_, l)| l.starts_with(r#"{"type":"ask""#))
                .count()
        };
        assert_eq!(asks(&card), 3);

        // Cancelled, and a choice the card did not offer.
        assert_eq!(choose(&ctx, &ask, &outs, &|| None), Said::No);
        assert_eq!(choose(&ctx, &ask, &outs, &|| None), Said::Nothing);
        assert_eq!(asks(&card), 5);
    }
}
