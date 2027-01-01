//! Which microphone a dictation records from.
//!
//! WirePlumber makes a Bluetooth headset's microphone the default input as
//! the headset connects. While the headset plays music that microphone is
//! off, and recording from it turns the headset to a call: the music stops,
//! comes back in a call's quality, and the first words are never heard. So
//! in its place dictation takes the best of the computer's other
//! microphones, as WirePlumber ranks them; and, with the lid closed over a
//! laptop's own microphone, any other. The one chosen in Settings is used
//! whenever it is connected.

use nova_sd::json::{self, Json};

#[derive(Debug, Clone, PartialEq)]
pub struct Microphone {
    /// Its node.name, which pw-record takes.
    pub node: String,
    /// Its name for people.
    pub label: String,
    /// A headset's that is off: nothing is heard until its call is up.
    pub wakes: bool,
    /// The name of a muted one: this, or the default it stands in for, as
    /// that is the one the microphone key mutes.
    pub muted: Option<String>,
}

#[derive(Debug, Clone)]
struct Source {
    microphone: Microphone,
    /// Something is plugged in, or there is no jack to say.
    plugged: bool,
    /// A sound card's or a USB microphone's, not Bluetooth's nor a filter's.
    hardware: bool,
    /// Inside the computer, under its lid.
    built_in: bool,
    /// WirePlumber's order: the priority, then the older.
    rank: (i64, i64),
}

fn get<'a>(value: &'a Json, path: &[&str]) -> Option<&'a Json> {
    path.iter().try_fold(value, |v, key| v.get(key))
}

fn text<'a>(value: &'a Json, path: &[&str]) -> &'a str {
    get(value, path).and_then(Json::as_str).unwrap_or_default()
}

/// pw-dump writes some numbers as strings.
fn whole(value: Option<&Json>) -> Option<i64> {
    match value? {
        Json::Str(s) => s.parse().ok(),
        v => v.as_f64().map(|n| n as i64),
    }
}

fn list<'a>(value: &'a Json, path: &[&str]) -> &'a [Json] {
    get(value, path).and_then(Json::as_array).unwrap_or(&[])
}

/// The routes of a <device> that say for its source <n>, as WirePlumber
/// reads them: the one in use for it, else every one that serves it.
fn routes(device: &Json, n: i64) -> Vec<&Json> {
    let in_use = list(device, &["info", "params", "Route"]).iter();
    let in_use = in_use.filter(|r| whole(r.get("device")) == Some(n)).take(1);
    let all = list(device, &["info", "params", "EnumRoute"]).iter();
    let serves = |r: &&Json| {
        list(r, &["devices"])
            .iter()
            .any(|d| whole(Some(d)) == Some(n))
    };
    let found: Vec<&Json> = in_use.collect();
    if found.is_empty() {
        return all.filter(serves).collect();
    }
    found
}

fn sources(objects: &[Json]) -> Vec<Source> {
    let of_type = |kind: &'static str| {
        let kind = format!("PipeWire:Interface:{kind}");
        objects.iter().filter(move |o| text(o, &["type"]) == kind)
    };
    let nodes: Vec<(&Json, &Json)> = of_type("Node")
        .filter_map(|node| Some((node, get(node, &["info", "props"])?)))
        .filter(|(_, props)| text(props, &["media.class"]).starts_with("Audio/Source"))
        .collect();
    let id = |props: &Json| whole(props.get("device.id"));
    let bluetooth = |props: &Json| text(props, &["device.api"]) == "bluez5";
    // WirePlumber's stand-in for a headset's microphone, there always; the
    // headset's own is beside it while the microphone is on.
    let stand_in = |props: &Json| {
        props
            .get("bluez5.loopback")
            .is_some_and(|v| *v == Json::Bool(true) || v.as_str() == Some("true"))
    };
    let on: Vec<Option<i64>> = nodes
        .iter()
        .filter(|(_, props)| bluetooth(props) && !stand_in(props))
        .map(|(_, props)| id(props))
        .collect();
    let source = |&(node, props): &(&Json, &Json)| {
        let device = id(props).and_then(|id| {
            let mut devices = of_type("Device");
            devices.find(|d| whole(d.get("id")) == Some(id))
        });
        let routes = device
            .zip(whole(props.get("card.profile.device")))
            .map(|(device, n)| routes(device, n))
            .unwrap_or_default();
        let available = |r: &Json| text(r, &["available"]).to_owned();
        let plugged = routes.is_empty() || routes.iter().any(|r| available(r) != "no");
        let inside = |r: &&Json| {
            let name = format!("{} {}", text(r, &["name"]), text(r, &["description"]));
            let name = name.to_lowercase();
            available(r) == "unknown" || name.contains("internal") || name.contains("built-in")
        };
        let own_card = device.is_some_and(|d| {
            text(d, &["info", "props", "device.api"]) == "alsa"
                && !["usb", "bluetooth"].contains(&text(d, &["info", "props", "device.bus"]))
        });
        let name = text(props, &["node.name"]);
        let label = ["node.nick", "node.description", "node.name"];
        let label = label.map(|key| text(props, &[key]));
        let label = label.into_iter().find(|l| !l.is_empty()).unwrap_or(name);
        let muted = list(node, &["info", "params", "Props"])
            .iter()
            .any(|p| p.get("mute") == Some(&Json::Bool(true)));
        Source {
            microphone: Microphone {
                node: name.to_owned(),
                label: label.to_owned(),
                wakes: stand_in(props) && !on.contains(&id(props)),
                muted: muted.then(|| label.to_owned()),
            },
            plugged,
            hardware: text(props, &["media.class"]) == "Audio/Source"
                && device.is_some()
                && !stand_in(props)
                && !bluetooth(props)
                && props.get("node.link-group").is_none(),
            built_in: own_card && !routes.is_empty() && routes.iter().all(inside),
            rank: (
                whole(props.get("priority.session")).unwrap_or(0),
                -whole(props.get("object.serial")).unwrap_or(i64::MAX),
            ),
        }
    };
    nodes.iter().map(source).collect()
}

/// The default input's node.name, from the "default" metadata, whose values
/// are JSON, written out or as a string.
fn default_source(objects: &[Json]) -> Option<String> {
    let metadata = objects
        .iter()
        .find(|o| text(o, &["props", "metadata.name"]) == "default")?;
    let entry = list(metadata, &["metadata"])
        .iter()
        .find(|e| text(e, &["key"]) == "default.audio.source")?;
    let value = match entry.get("value")? {
        Json::Str(s) => json::parse(s)?,
        v => v.clone(),
    };
    Some(text(&value, &["name"]).to_owned())
}

/// The microphone to record from, of those pw-dump's <dump> has: <wanted> (a
/// node.name) while it is connected, else Automatic's. None where there is
/// no input.
pub fn choose(dump: &str, wanted: Option<&str>, lid_closed: bool) -> Option<Microphone> {
    let dump = json::parse(dump)?;
    let objects = dump.as_array()?;
    let sources = sources(objects);
    let named = |name: &str| sources.iter().find(|s| s.microphone.node == name);
    if let Some(chosen) = wanted.and_then(named).filter(|s| s.plugged) {
        return Some(chosen.microphone.clone());
    }
    let default = named(&default_source(objects)?)?;
    let shut_in = |s: &Source| lid_closed && s.built_in;
    let other = sources
        .iter()
        .filter(|s| s.hardware && s.plugged && !shut_in(s))
        .max_by_key(|s| s.rank)
        .filter(|_| default.microphone.wakes || shut_in(default));
    let mut microphone = other.unwrap_or(default).microphone.clone();
    if microphone.muted.is_none() {
        microphone.muted = default.microphone.muted.clone();
    }
    Some(microphone)
}

/// Whether a laptop's lid is closed.
pub fn lid_closed() -> bool {
    let lids = std::fs::read_dir("/proc/acpi/button/lid");
    lids.into_iter().flatten().flatten().any(|lid| {
        std::fs::read_to_string(lid.path().join("state")).is_ok_and(|s| s.contains("closed"))
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    const BUILT_IN: &str = "alsa_input.pci.HiFi__Mic1__source";
    const JACK: &str = "alsa_input.pci.HiFi__Mic2__source";
    const HEADSET: &str = "bluez_input.00:1B:66:00:00:01";
    const USB: &str = "alsa_input.usb-Blue_Yeti-00.analog-stereo";

    /// A laptop with headphones playing music, whose microphone is the
    /// default input, and nothing in its headset jack, as pw-dump has it.
    const LAPTOP: &str = r#"
        {"id": 40, "type": "PipeWire:Interface:Metadata", "props": {"metadata.name": "default"},
         "metadata": [{"key": "default.audio.source", "value": {"name": "DEFAULT"}}]},
        {"id": 50, "type": "PipeWire:Interface:Device", "info": {
         "props": {"device.api": "alsa", "device.bus": "pci"},
         "params": {"Route": [{"device": 6, "name": "[In] Mic1", "available": "unknown"}],
          "EnumRoute": [{"devices": [6], "name": "[In] Mic1", "available": "unknown"},
                        {"devices": [7], "name": "[In] Mic2", "available": "no"}]}}},
        {"id": 105, "type": "PipeWire:Interface:Device", "info": {"props": {"device.api": "bluez5"}}},
        {"id": 60, "type": "PipeWire:Interface:Node", "info": {"props": {
         "media.class": "Audio/Source", "node.name": "alsa_input.pci.HiFi__Mic2__source",
         "node.nick": "Stereo Microphone", "device.id": 50, "card.profile.device": 7,
         "priority.session": 2000, "object.serial": 60}}},
        {"id": 61, "type": "PipeWire:Interface:Node", "info": {"props": {
         "media.class": "Audio/Source", "node.name": "alsa_input.pci.HiFi__Mic1__source",
         "node.nick": "Digital Microphone", "device.id": "50", "card.profile.device": 6,
         "priority.session": 1648, "object.serial": 61}}},
        {"id": 62, "type": "PipeWire:Interface:Node", "info": {"props": {
         "media.class": "Audio/Source", "node.name": "bluez_input.00:1B:66:00:00:01",
         "node.description": "HD 450SE", "device.id": "105", "bluez5.loopback": true,
         "priority.session": 2010, "object.serial": 62}}}"#;

    /// The headphones' own microphone, which is there during a call.
    const CALL: &str = r#",{"id": 70, "type": "PipeWire:Interface:Node", "info": {"props": {
         "media.class": "Audio/Source", "node.name": "bluez_input.00_1B_66_00_00_01.0",
         "device.id": 105, "device.api": "bluez5", "priority.session": 2010}}}"#;

    /// A USB microphone.
    const YETI: &str = r#",{"id": 80, "type": "PipeWire:Interface:Device", "info": {
         "props": {"device.api": "alsa", "device.bus": "usb"}}},
        {"id": 81, "type": "PipeWire:Interface:Node", "info": {"props": {
         "media.class": "Audio/Source", "node.name": "alsa_input.usb-Blue_Yeti-00.analog-stereo",
         "node.nick": "Yeti", "device.id": 80, "priority.session": 1000, "object.serial": 81}}}"#;

    /// The one chosen on the laptop with <more>, its default input <default>.
    fn on(more: &str, default: &str, wanted: Option<&str>, lid_closed: bool) -> Microphone {
        let dump = format!("[{LAPTOP}{more}]").replace("DEFAULT", default);
        choose(&dump, wanted, lid_closed).expect("a microphone")
    }

    /// The laptop's dump with the source <node> muted.
    fn muted(node: &str) -> String {
        let name = format!("\"node.name\": \"{node}\"");
        let (before, after) = LAPTOP.split_once(&name).unwrap();
        let after = after.replacen("}}}", r#"}, "params": {"Props": [{"mute": true}]}}}"#, 1);
        format!("[{before}{name}{after}]").replace("DEFAULT", HEADSET)
    }

    #[test]
    fn headphones_are_left_to_their_music_and_recorded_from_in_a_call() {
        let instead = on("", HEADSET, None, false);
        assert_eq!((instead.node.as_str(), instead.wakes), (BUILT_IN, false));
        assert_eq!(instead.label, "Digital Microphone");
        let call = on(CALL, HEADSET, None, false);
        assert_eq!((call.node.as_str(), call.wakes), (HEADSET, false));
    }

    #[test]
    fn a_headset_is_recorded_from_where_there_is_nothing_else() {
        // The built-in one is shut in, and the jack is empty.
        let headset = on("", HEADSET, None, true);
        assert_eq!((headset.node.as_str(), headset.wakes), (HEADSET, true));
        assert_eq!(headset.label, "HD 450SE");
    }

    #[test]
    fn another_default_is_recorded_from_whatever_its_rank() {
        assert_eq!(on(YETI, BUILT_IN, None, false).node, BUILT_IN);
        assert_eq!(on(YETI, USB, None, false).node, USB);
    }

    #[test]
    fn under_a_closed_lid_any_other_microphone_is_better() {
        assert_eq!(on(YETI, BUILT_IN, None, true).node, USB);
        assert_eq!(on(YETI, HEADSET, None, true).node, USB);
        assert_eq!(on("", BUILT_IN, None, true).node, BUILT_IN);
    }

    #[test]
    fn the_one_chosen_is_used_while_it_is_connected() {
        assert_eq!(on("", BUILT_IN, Some(HEADSET), false).node, HEADSET);
        assert_eq!(on("", HEADSET, Some(USB), false).node, BUILT_IN);
        assert_eq!(on("", HEADSET, Some(JACK), false).node, BUILT_IN);
    }

    #[test]
    fn muted_is_the_one_used_or_the_default_it_stands_in_for() {
        let name = |dump: &str, wanted| choose(dump, wanted, false).unwrap().muted;
        let built_in = muted(BUILT_IN);
        assert_eq!(name(&built_in, None).as_deref(), Some("Digital Microphone"));
        assert_eq!(name(&built_in, Some(HEADSET)), None);
        let headset = muted(HEADSET);
        assert_eq!(name(&headset, None).as_deref(), Some("HD 450SE"));
        assert_eq!(name(&headset, Some(BUILT_IN)), None);
    }

    #[test]
    fn with_no_input_there_is_none() {
        assert_eq!(choose("[]", None, false), None);
        assert_eq!(choose("not JSON", None, false), None);
        let gone = format!("[{LAPTOP}]").replace("DEFAULT", "gone");
        assert_eq!(choose(&gone, None, false), None);
    }
}
