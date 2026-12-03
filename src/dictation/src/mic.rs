//! Which microphone a dictation records from.
//!
//! WirePlumber offers a Bluetooth headset's microphone as soon as the
//! headset connects, whatever the headset is doing: bluez_input.<address>,
//! a stand-in (bluez5.loopback) ranked above a laptop's own microphones
//! (priority 2010, to their 2000 at most), so that it becomes the default
//! input unless another was chosen. While the headset plays music (A2DP),
//! that microphone is off: the first recording from it has WirePlumber
//! switch the headset to its call profile (HFP; its
//! bluetooth.autoswitch-to-headset-profile), half a second on. The music
//! then stops for a second or two, and comes back in a call's quality
//! until four seconds after the recording ends, and the first words are
//! never heard.
//!
//! Dictation is not a call. Automatic, as the user leaves it, records from
//! the default input, but in place of a headset's microphone that is off it
//! takes the one WirePlumber would make the default without the headset:
//! the best of the computer's own (or a USB one), its route there (not a
//! headset jack's with nothing plugged in), as WirePlumber ranks them. A
//! headset already in a call, or one whose codec carries its microphone
//! along (A2DP duplex, LE Audio), is recorded from as it is, and so is one
//! where the computer has no other microphone. A microphone chosen for
//! dictation (Settings → Dictation, ~/.config/nova/dictation/microphone) is
//! used whenever it is there.
//!
//! What there is comes from pw-dump: the default input (the "default"
//! metadata), the sources, and their devices' routes. The choice is made
//! afresh at each dictation, before pw-record starts, and pw-record is
//! told it (--target): nothing is left to a race with WirePlumber.

use std::collections::{BTreeMap, BTreeSet};
use std::io::{self, Read};
use std::os::fd::AsRawFd;
use std::path::Path;
use std::process::{Command, Stdio};
use std::time::{Duration, Instant};

use nova_sd::poll::{poll, PollFd, POLLIN};

// pw-dump's JSON, read with nova-sessiond's reader: one copy for both.
#[allow(dead_code)]
#[path = "../../session/daemon/src/json.rs"]
mod json;

use json::Json;

/// How long pw-dump may take: about 15 ms on a ThinkPad P1 Gen 4i. Past it,
/// PipeWire is not answering, and the default input is left to pw-record.
const GRAPH_WAIT: Duration = Duration::from_secs(1);

/// A microphone, as PipeWire has it.
#[derive(Debug, Clone, PartialEq)]
pub struct Source {
    /// Its node.name: what pw-record's --target takes, and what is kept as
    /// the user's choice.
    pub name: String,
    /// Its name for people: node.nick, as Settings → Sound shows it
    /// ("Digital Microphone"), else node.description.
    pub description: String,
    /// A Bluetooth device's.
    pub bluetooth: bool,
    /// A Bluetooth headset's microphone that is off: recording from it
    /// would switch the headset from its music to a call.
    pub off: bool,
    pub muted: bool,
    /// A device's own source (a sound card's, a USB microphone's), not a
    /// filter's or a virtual one, with its route there: one that may stand
    /// in for a headset's.
    pub hardware: bool,
    /// WirePlumber's ranking of a default: priority.session, then the
    /// older (the lower object.serial).
    pub priority: i64,
    pub serial: u64,
}

/// PipeWire's microphones, and the default one.
#[derive(Debug, Clone, Default, PartialEq)]
pub struct Graph {
    /// The default input's node.name.
    pub default: Option<String>,
    pub sources: Vec<Source>,
}

/// Why a microphone was chosen.
#[derive(Debug, Clone, PartialEq)]
pub enum Why {
    /// The user chose it for dictation.
    Chosen,
    /// The default input.
    Default,
    /// In place of the default input, a Bluetooth headset's microphone that
    /// is off: the headset's name.
    InPlaceOf(String),
}

#[derive(Debug, Clone, PartialEq)]
pub struct Choice {
    pub source: Source,
    pub why: Why,
    /// Muted: the microphone chosen, or the default one it stands in for
    /// (the microphone key mutes the default input, and means it).
    pub muted: bool,
}

impl Choice {
    /// What the journal says of it.
    pub fn said(&self) -> String {
        match &self.why {
            Why::Chosen => format!("{}, chosen for dictation", self.source.description),
            Why::Default => self.source.description.clone(),
            Why::InPlaceOf(headset) => format!(
                "{}, in place of {headset}'s, which would have stopped its music",
                self.source.description
            ),
        }
    }
}

/// The microphone to record from: <wanted> (a node.name) while it is
/// there, else Automatic's. None where there is no default input, which
/// pw-record then waits for.
pub fn choose(graph: &Graph, wanted: Option<&str>) -> Option<Choice> {
    let named = |name: &str| graph.sources.iter().find(|s| s.name == name);
    if let Some(source) = wanted.and_then(named) {
        return Some(Choice {
            source: source.clone(),
            why: Why::Chosen,
            muted: source.muted,
        });
    }
    let default = named(graph.default.as_deref()?)?;
    if default.off {
        let best = graph
            .sources
            .iter()
            .filter(|s| s.hardware && !s.bluetooth)
            .max_by(|a, b| a.priority.cmp(&b.priority).then(b.serial.cmp(&a.serial)));
        if let Some(best) = best {
            return Some(Choice {
                source: best.clone(),
                why: Why::InPlaceOf(default.description.clone()),
                muted: best.muted || default.muted,
            });
        }
    }
    Some(Choice {
        source: default.clone(),
        why: Why::Default,
        muted: default.muted,
    })
}

/// The microphone the user chose for dictation: the first line of <path>
/// (a node.name; its second line is its name for people, for Settings).
/// None for Automatic: no file, an empty one, or "automatic".
pub fn wanted(path: &Path) -> Option<String> {
    let text = std::fs::read_to_string(path).ok()?;
    let name = text.lines().next()?.trim();
    (!name.is_empty() && name != "automatic").then(|| name.to_owned())
}

/// What <command> (pw-dump) says of PipeWire, read within GRAPH_WAIT.
pub fn read_graph(command: &[String]) -> Result<Graph, String> {
    let (program, args) = command
        .split_first()
        .ok_or_else(|| "nothing to ask PipeWire with".to_owned())?;
    let mut child = Command::new(program)
        .args(args)
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::null())
        .spawn()
        .map_err(|e| format!("{program}: {e}"))?;
    let mut out = child.stdout.take().ok_or("no pipe")?;
    let started = Instant::now();
    let mut text = Vec::new();
    let mut buf = [0u8; 65536];
    let read = loop {
        let left = GRAPH_WAIT.saturating_sub(started.elapsed());
        if left.is_zero() {
            break Err(format!("{program} did not answer within a second"));
        }
        let mut fds = [PollFd::new(out.as_raw_fd(), POLLIN)];
        if let Err(e) = poll(&mut fds, Some(left)) {
            break Err(format!("could not wait for {program}: {e}"));
        }
        if !fds[0].ready() {
            continue;
        }
        match out.read(&mut buf) {
            Err(e) if e.kind() == io::ErrorKind::Interrupted => {}
            Err(e) => break Err(format!("{program}: {e}")),
            Ok(0) => break Ok(()),
            Ok(n) => text.extend_from_slice(&buf[..n]),
        }
    };
    // Ended, it is reaped; else killed, and reaped.
    if read.is_err() || !matches!(child.try_wait(), Ok(Some(_))) {
        if read.is_err() {
            let _ = child.kill();
        }
        let _ = child.wait();
    }
    read?;
    let text = String::from_utf8(text).map_err(|_| format!("{program} wrote no text"))?;
    Graph::read(&text).ok_or_else(|| format!("{program} wrote nothing PipeWire-like"))
}

/// A number, as pw-dump writes some (priority.session: 2000) or as a
/// string (device.id: "105", on some nodes).
fn number(value: Option<&Json>) -> Option<f64> {
    match value? {
        Json::Number(n) => Some(*n),
        Json::Str(s) => s.trim().parse().ok(),
        _ => None,
    }
}

fn whole(value: Option<&Json>) -> Option<i64> {
    number(value).filter(|n| n.fract() == 0.0).map(|n| n as i64)
}

fn yes(value: Option<&Json>) -> bool {
    matches!(value, Some(Json::Bool(true))) || value.and_then(Json::as_str) == Some("true")
}

fn text<'a>(props: &'a Json, key: &str) -> Option<&'a str> {
    props.get(key).and_then(Json::as_str)
}

/// A device's routes, as far as they say whether a source's is there.
struct Device {
    bluetooth: bool,
    /// The routes in use: their card.profile.device, and whether they are
    /// there ("no" when a jack has nothing in it).
    routes: Vec<(i64, bool)>,
    /// All of them: the card.profile.devices each serves, and whether it is
    /// there.
    all_routes: Vec<(Vec<i64>, bool)>,
}

impl Device {
    fn read(info: &Json) -> Device {
        let params = info.get("params");
        let list = |name: &str| {
            params
                .and_then(|p| p.get(name))
                .and_then(Json::as_array)
                .unwrap_or_default()
        };
        let there = |route: &Json| text(route, "available") != Some("no");
        Device {
            bluetooth: info
                .get("props")
                .is_some_and(|p| text(p, "device.api") == Some("bluez5")),
            routes: list("Route")
                .iter()
                .filter_map(|r| Some((whole(r.get("device"))?, there(r))))
                .collect(),
            all_routes: list("EnumRoute")
                .iter()
                .map(|r| {
                    let devices = r
                        .get("devices")
                        .and_then(Json::as_array)
                        .unwrap_or_default()
                        .iter()
                        .filter_map(|d| whole(Some(d)))
                        .collect();
                    (devices, there(r))
                })
                .collect(),
        }
    }

    /// Whether the source of its <card_device> (card.profile.device) is
    /// there, as WirePlumber decides it for a default
    /// (linking-utils.lua's haveAvailableRoutes): the route in use for it
    /// says, else any route that serves it; with none, it is.
    fn has(&self, card_device: i64) -> bool {
        if let Some(&(_, there)) = self.routes.iter().find(|(d, _)| *d == card_device) {
            return there;
        }
        let serving: Vec<bool> = self
            .all_routes
            .iter()
            .filter(|(devices, _)| devices.contains(&card_device))
            .map(|&(_, there)| there)
            .collect();
        serving.is_empty() || serving.contains(&true)
    }
}

/// The default input's node.name from the "default" metadata's
/// default.audio.source: {"name": "…"}, or that as a string.
fn default_source(metadata: &Json) -> Option<String> {
    let entry = metadata
        .get("metadata")?
        .as_array()?
        .iter()
        .find(|e| text(e, "key") == Some("default.audio.source"))?;
    let value = entry.get("value")?;
    let parsed;
    let value = match value {
        Json::Str(s) => {
            parsed = json::parse(s)?;
            &parsed
        }
        v => v,
    };
    text(value, "name").map(str::to_owned)
}

impl Graph {
    /// pw-dump's <dump>; none for one that is not.
    pub fn read(dump: &str) -> Option<Graph> {
        let doc = json::parse(dump)?;
        let objects = doc.as_array()?;
        let kind = |o: &Json| text(o, "type").unwrap_or_default().to_owned();
        let mut graph = Graph::default();
        let mut devices = BTreeMap::new();
        for object in objects {
            match kind(object).as_str() {
                "PipeWire:Interface:Metadata" => {
                    if object
                        .get("props")
                        .is_some_and(|p| text(p, "metadata.name") == Some("default"))
                    {
                        graph.default = default_source(object);
                    }
                }
                "PipeWire:Interface:Device" => {
                    if let (Some(id), Some(info)) = (whole(object.get("id")), object.get("info")) {
                        devices.insert(id, Device::read(info));
                    }
                }
                _ => {}
            }
        }
        // A Bluetooth device whose microphone is on: a source of its own
        // (in a call, or a duplex codec's) beside the stand-in.
        let mut on = BTreeSet::new();
        let mut nodes = Vec::new();
        for object in objects {
            if kind(object) != "PipeWire:Interface:Node" {
                continue;
            }
            let Some(info) = object.get("info") else {
                continue;
            };
            let Some(props) = info.get("props") else {
                continue;
            };
            let class = text(props, "media.class").unwrap_or_default();
            if !class.starts_with("Audio/Source") {
                continue;
            }
            let device_id = whole(props.get("device.id"));
            let stand_in = yes(props.get("bluez5.loopback"));
            let of_bluetooth = text(props, "device.api") == Some("bluez5")
                || device_id
                    .and_then(|id| devices.get(&id))
                    .is_some_and(|d: &Device| d.bluetooth);
            if !stand_in && of_bluetooth {
                on.extend(device_id);
            }
            nodes.push((info, props, class.to_owned(), device_id, stand_in));
        }
        for (info, props, class, device_id, stand_in) in nodes {
            let Some(name) = text(props, "node.name") else {
                continue;
            };
            let device = device_id.and_then(|id| devices.get(&id));
            let bluetooth = stand_in
                || text(props, "device.api") == Some("bluez5")
                || device.is_some_and(|d| d.bluetooth);
            let there = match (device, whole(props.get("card.profile.device"))) {
                (Some(device), Some(card_device)) => device.has(card_device),
                _ => true,
            };
            let muted = info
                .get("params")
                .and_then(|p| p.get("Props"))
                .and_then(Json::as_array)
                .unwrap_or_default()
                .iter()
                .any(|p| p.get("mute") == Some(&Json::Bool(true)));
            graph.sources.push(Source {
                name: name.to_owned(),
                description: text(props, "node.nick")
                    .or_else(|| text(props, "node.description"))
                    .unwrap_or(name)
                    .to_owned(),
                bluetooth,
                off: stand_in && !device_id.is_some_and(|id| on.contains(&id)),
                muted,
                hardware: class == "Audio/Source"
                    && device.is_some()
                    && !stand_in
                    && props.get("node.link-group").is_none()
                    && there,
                priority: whole(props.get("priority.session"))
                    .or_else(|| whole(props.get("priority.driver")))
                    .unwrap_or(0),
                serial: whole(props.get("object.serial"))
                    .and_then(|s| u64::try_from(s).ok())
                    .unwrap_or(u64::MAX),
            });
        }
        Some(graph)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    // A ThinkPad P1 Gen 4i with Bluetooth headphones playing music, as
    // pw-dump said it (trimmed, the headphones' address made up): the
    // headphones' microphone is the default input, the headset jack's
    // (Stereo Microphone, 2000) has nothing plugged in, and the built-in
    // one is the Digital Microphone (1648).
    const P1: &str = include_str!("../tests/graphs/p1-headphones.json");
    const BUILT_IN: &str =
        "alsa_input.pci-0000_00_1f.3-platform-skl_hda_dsp_generic.HiFi__Mic1__source";
    const JACK: &str =
        "alsa_input.pci-0000_00_1f.3-platform-skl_hda_dsp_generic.HiFi__Mic2__source";
    const HEADSET: &str = "bluez_input.00:1B:66:00:00:01";

    fn p1() -> Graph {
        Graph::read(P1).expect("pw-dump's graph")
    }

    fn source<'a>(graph: &'a Graph, name: &str) -> &'a Source {
        graph.sources.iter().find(|s| s.name == name).unwrap()
    }

    /// The P1 with its headphones in a call: their microphone on, a source
    /// of their own beside the stand-in, as WirePlumber makes it then.
    fn in_a_call() -> Graph {
        let call = r#"{"id": 300, "type": "PipeWire:Interface:Node", "info": {"props": {
            "object.serial": 3000, "device.id": 105, "device.api": "bluez5",
            "media.class": "Audio/Source", "factory.name": "api.bluez5.sco.source",
            "api.bluez5.profile": "headset-head-unit", "api.bluez5.internal": true,
            "node.name": "bluez_input.00_1B_66_00_00_01.0", "node.description": "HD 450SE",
            "priority.session": 2010, "card.profile.device": 0}, "params": {}}}"#;
        let at = P1.rfind(']').unwrap();
        Graph::read(&format!("{}, {call}]", &P1[..at])).unwrap()
    }

    #[test]
    fn pw_dumps_graph_is_read() {
        let graph = p1();
        assert_eq!(graph.default.as_deref(), Some(HEADSET));
        let names: Vec<&str> = graph.sources.iter().map(|s| s.name.as_str()).collect();
        assert_eq!(names, [JACK, BUILT_IN, HEADSET]);
        let built_in = source(&graph, BUILT_IN);
        assert_eq!(built_in.description, "Digital Microphone");
        assert!(built_in.hardware && !built_in.bluetooth && !built_in.off && !built_in.muted);
        assert_eq!(built_in.priority, 1648);
        // The jack's route says nothing is plugged in.
        assert!(!source(&graph, JACK).hardware);
        let headset = source(&graph, HEADSET);
        assert!(headset.bluetooth && headset.off && !headset.hardware);
        assert_eq!(headset.description, "HD 450SE");
    }

    #[test]
    fn headphones_playing_music_are_left_to_it_and_the_built_in_microphone_records() {
        let choice = choose(&p1(), None).unwrap();
        assert_eq!(choice.source.name, BUILT_IN);
        assert_eq!(choice.why, Why::InPlaceOf("HD 450SE".into()));
        assert!(!choice.muted);
        assert_eq!(
            choice.said(),
            "Digital Microphone, in place of HD 450SE's, which would have stopped its music"
        );
    }

    #[test]
    fn headphones_in_a_call_are_recorded_from_as_they_are() {
        let graph = in_a_call();
        assert!(!source(&graph, HEADSET).off);
        let choice = choose(&graph, None).unwrap();
        assert_eq!(choice.source.name, HEADSET);
        assert_eq!(choice.why, Why::Default);
    }

    #[test]
    fn a_default_that_is_not_a_headsets_is_recorded_from() {
        let mut graph = p1();
        graph.default = Some(BUILT_IN.into());
        let choice = choose(&graph, None).unwrap();
        assert_eq!(
            (choice.source.name.as_str(), choice.why),
            (BUILT_IN, Why::Default)
        );
        // Even one WirePlumber would not rank first: the user's choice.
        graph.default = Some(JACK.into());
        assert_eq!(choice_name(&graph, None), JACK);
    }

    fn choice_name(graph: &Graph, wanted: Option<&str>) -> String {
        choose(graph, wanted).unwrap().source.name
    }

    #[test]
    fn a_headset_with_no_other_microphone_is_recorded_from() {
        let mut graph = p1();
        graph.sources.retain(|s| s.bluetooth);
        let choice = choose(&graph, None).unwrap();
        assert_eq!(
            (choice.source.name.as_str(), choice.why),
            (HEADSET, Why::Default)
        );
    }

    #[test]
    fn the_best_other_microphone_stands_in_as_wireplumber_ranks_them() {
        let mut graph = p1();
        let usb = Source {
            name: "alsa_input.usb-Blue_Yeti-00.analog-stereo".into(),
            description: "Yeti".into(),
            bluetooth: false,
            off: false,
            muted: false,
            hardware: true,
            priority: 1800,
            serial: 4000,
        };
        graph.sources.push(usb.clone());
        assert_eq!(choice_name(&graph, None), usb.name);
        // On a tie, the older.
        graph.sources.last_mut().unwrap().priority = 1648;
        assert_eq!(choice_name(&graph, None), BUILT_IN);
        // A filter's or a virtual source never stands in.
        graph.sources.last_mut().unwrap().priority = 1900;
        graph.sources.last_mut().unwrap().hardware = false;
        assert_eq!(choice_name(&graph, None), BUILT_IN);
    }

    #[test]
    fn a_microphone_chosen_for_dictation_is_used_while_it_is_there() {
        let graph = p1();
        let choice = choose(&graph, Some(HEADSET)).unwrap();
        assert_eq!(
            (choice.source.name.as_str(), choice.why),
            (HEADSET, Why::Chosen)
        );
        assert_eq!(choice_name(&graph, Some(JACK)), JACK);
        // Unplugged, Automatic's.
        assert_eq!(choice_name(&graph, Some("alsa_input.usb-gone")), BUILT_IN);
    }

    #[test]
    fn muted_is_the_microphone_chosen_or_the_default_it_stands_in_for() {
        let mut graph = p1();
        graph
            .sources
            .iter_mut()
            .find(|s| s.name == HEADSET)
            .unwrap()
            .muted = true;
        assert!(
            choose(&graph, None).unwrap().muted,
            "the key muted the default"
        );
        assert!(!choose(&graph, Some(BUILT_IN)).unwrap().muted);
        graph
            .sources
            .iter_mut()
            .for_each(|s| s.muted = s.name == BUILT_IN);
        assert!(choose(&graph, None).unwrap().muted);
    }

    #[test]
    fn with_no_default_input_there_is_no_choice() {
        let mut graph = p1();
        graph.default = None;
        assert_eq!(choose(&graph, None), None);
        graph.default = Some("gone".into());
        assert_eq!(choose(&graph, None), None);
        assert_eq!(choose(&Graph::default(), None), None);
    }

    #[test]
    fn the_default_may_be_written_as_a_string() {
        let dump = r#"[{"id": 40, "type": "PipeWire:Interface:Metadata", "props": {"metadata.name": "default"},
            "metadata": [{"subject": 0, "key": "default.audio.source", "type": "Spa:String:JSON",
            "value": "{\"name\":\"mic\"}"}]}]"#;
        assert_eq!(Graph::read(dump).unwrap().default.as_deref(), Some("mic"));
        assert_eq!(Graph::read("not json"), None);
        assert_eq!(Graph::read("{}"), None);
    }

    #[test]
    fn the_users_choice_is_read_from_its_file() {
        let dir = nova_sd::testing::scratch("dictation-mic");
        let file = dir.join("microphone");
        assert_eq!(wanted(&file), None, "no file: Automatic");
        for (text, choice) in [
            ("alsa_input.usb-Yeti\nYeti\n", Some("alsa_input.usb-Yeti")),
            ("  bluez_input.00:1B:66:00:00:01  \n", Some(HEADSET)),
            ("automatic\n", None),
            ("\n", None),
            ("", None),
        ] {
            std::fs::write(&file, text).unwrap();
            assert_eq!(wanted(&file).as_deref(), choice, "{text:?}");
        }
    }

    #[test]
    fn the_graph_is_read_from_a_command_and_one_that_hangs_is_not_waited_for() {
        let dir = nova_sd::testing::scratch("dictation-graph");
        let dump = dir.join("dump.json");
        std::fs::write(&dump, P1).unwrap();
        let cat = vec!["cat".to_owned(), dump.display().to_string()];
        assert_eq!(read_graph(&cat).unwrap(), p1());
        let started = Instant::now();
        let hung = vec!["sleep".to_owned(), "30".to_owned()];
        assert!(read_graph(&hung).is_err());
        assert!(started.elapsed() < Duration::from_secs(3));
        assert!(read_graph(&["/nonexistent/pw-dump".to_owned()]).is_err());
        assert!(read_graph(&["true".to_owned()]).is_err());
    }
}
