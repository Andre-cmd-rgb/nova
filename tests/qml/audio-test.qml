import QtQuick
import Quickshell
import "Commons/AudioNodes.js" as AudioNodes
import "plugins/panels/audio/Model.js" as Model

// The sound menu's rules: which nodes are outputs, inputs and streams, what
// each is called and shown as, and which player a stream is.
ShellRoot {
  function check(ok, what) {
    console.log((ok ? "ok   " : "FAIL ") + what)
  }

  // JSON leaves out what is undefined, and so does the test's answer.
  function same(one, other) {
    return JSON.stringify(one === undefined ? null : one) === JSON.stringify(other)
  }

  function nodes() {
    return [
      { id: 1, name: "alsa_output.pci", description: "Built-in Audio Analog Stereo Output", isSink: true, isStream: false, audio: {}, ready: true, properties: { "device.icon-name": "audio-card" } },
      { id: 2, name: "bluez_output.buds", description: "Galaxy Buds", nickname: "", isSink: true, isStream: false, audio: {}, ready: true, properties: { "device.icon-name": "audio-headphones-bluetooth", "node.nick": "Buds" } },
      { id: 3, name: "hdmi", description: "HDMI Display Output", isSink: true, isStream: false, audio: {}, ready: false, properties: { "device.icon-name": "video-display" } },
      { id: 4, name: "alsa_input.pci", description: "sof-soundwire Digital Microphones Input", isSink: false, isStream: false, audio: {}, ready: true, properties: {} },
      { id: 5, name: "quickshell", description: "Quickshell", isSink: false, isStream: false, audio: {}, ready: true, properties: {} },
      { id: 6, name: "webcam", description: "C920 Webcam", isSink: false, isStream: false, audio: null, type: "AudioSource", ready: true, properties: { "device.icon-name": "camera-web" } },
      { id: 7, name: "firefox", description: "Firefox", isSink: true, isStream: true, audio: {}, ready: true, properties: { "application.name": "Firefox" } },
      { id: 8, name: "spotify", description: "", isSink: false, isStream: true, type: "PwNodeType.AudioOutStream", audio: {}, ready: true, properties: { "application.name": "audio-src" } },
      { id: 9, name: "effects", description: "Tuning", isSink: true, isStream: true, audio: {}, ready: true, properties: {} },
      { id: 10, name: "rec", description: "Recorder", isSink: false, isStream: true, type: "AudioInStream", audio: {}, ready: true, properties: {} },
      { id: 11, name: "silent", description: "No audio", isSink: true, isStream: true, audio: null, ready: true, properties: {} },
      null,
      { id: 12, name: "headset_in", description: "USB Headset Input", isSink: false, isStream: false, audio: {}, ready: true, properties: { "device.icon-name": "audio-headset" } },
      { id: 13, name: "bt_in", description: "BT", isSink: false, isStream: false, audio: {}, ready: true, properties: { "device.icon-name": "bluetooth" } }
    ]
  }
  function ids(list) {
    return list.map(n => n.id)
  }
  function players() {
    return [
      { identity: "Spotify", desktopEntry: "spotify", dbusName: "org.mpris.MediaPlayer2.spotify", isPlaying: true, canPlay: true },
      { identity: "Mozilla Firefox", desktopEntry: "firefox", dbusName: "org.mpris.MediaPlayer2.firefox", isPlaying: false, canPlay: true },
      { identity: "playerctld", desktopEntry: "", dbusName: "org.mpris.MediaPlayer2.playerctld", isPlaying: true, canPlay: true }
    ]
  }

  // A turn later: Quickshell takes Qt.quit() only once the shell is up.
  Component.onCompleted: Qt.callLater(run)

  function run() {
    check(same(ids(Model.sinks(nodes())), [1,2,3]), "the outputs")
    check(same(ids(AudioNodes.inputs(nodes())), [4,6,12,13]), "the inputs, not the shell's")
    check(same(ids(Model.streams(nodes())), [7,8,9]), "the streams: those that play, with a volume to set")
    check(same([ids(Model.withDefault(Model.sinks(nodes()).slice(1), nodes()[0])), ids(Model.withDefault([], null))], [[1,2,3],[]]), "the default, when the list lacks it, first")
    check(same([AudioNodes.isInput({ audio: {} }), AudioNodes.isInput({ type: "AudioSource" }), AudioNodes.isInput({ type: "Sink" }), AudioNodes.isInput({}), AudioNodes.isInput({ audio: {}, isStream: true }), AudioNodes.isInput({ audio: {}, name: "quickshell" }), AudioNodes.isInput(null)], [true,true,false,false,false,false,false]), "what an input is")
    var standIn = { audio: {}, name: "bluez_input.00:1B:66:00:00:01" }
    var call = { audio: {}, name: "bluez_input.00_1B_66_00_00_01.0" }
    var leAudio = { audio: {}, name: "bluez_input.00_1B_66_00_00_02.0" }
    check(same(AudioNodes.inputs([standIn, call, leAudio, null]).map(n => n.name), [standIn.name, leAudio.name]),
      "a headset's own microphone in a call is listed once, by its stand-in; one with no stand-in is listed")
    check(same([standIn.name, call.name, "bluez_source.00_1B_66_00_00_01.1", "alsa_input.usb-Yeti"].map(AudioNodes.headset), [true,true,true,false]),
      "what a Bluetooth headset's microphone is")
    check(same(nodes().filter(n => n).map(n => AudioNodes.name(n)), ["Analog Stereo","Buds","HDMI Display","Digital Microphone","Quickshell","C920 Webcam","Firefox","spotify","Tuning","Recorder","No audio","USB Headset","BT"]), "a device's name")
    check(same([AudioNodes.name(null), AudioNodes.name({ name: "" }), AudioNodes.name({ name: "x", nick: " Nick Output " })], ["Unknown","Unknown","Nick"]), "and none")
    check(same(nodes().slice(0, 3).map(n => Model.sinkIcon(n)).concat([Model.sinkIcon(null), Model.sinkIcon({ name: "AirPods Pro" })]), ["󰓃","󰋋","󰍹","󰓃","󰋋"]), "the outputs' glyphs")
    check(same([3, 5, 12, 13].map(i => Model.sourceIcon(nodes()[i])).concat([Model.sourceIcon(null)]), ["󰍬","󰄀","󰋋","󰂯","󰍬"]), "the inputs' glyphs")
    check(same([1, 0.67, 0.5, 0.34, 0.2, 0.01, 0].map(v => Model.speakerIcon(nodes()[0], false, v)).concat([Model.speakerIcon(nodes()[0], true, 1), Model.speakerIcon(nodes()[1], false, 1), Model.speakerIcon(nodes()[1], true, 1), Model.speakerIcon(null, false, 1), Model.speakerIcon({ audio: null }, false, 1)]), ["","","","","","","","","󰋋","󰟎","",""]), "the speaker's glyph by the volume")
    check(same([Model.appName(" spotify "), Model.appName("Firefox"), Model.appName(""), Model.appName(null), Model.appName("Two\nlines")], ["Spotify","Firefox","","","Two lines"]), "applications' names")
    const streams = Model.streams(nodes()).slice(0, 2)
    check(same(streams.map(n => Model.streamName(n, players(), streams)), ["Firefox","Spotify"]), "a stream that does not say its name is the player no other stream is")
    check(same(streams.map(n => Model.streamName(n, [], streams)), ["Firefox","Unnamed app"]), "with no players, it has none")
    check(same(Model.streamName(streams[1], [players()[1], players()[2]], streams), "Unnamed app"), "and the players' stand-in is no application")

    console.log("DONE")
    Qt.quit()
  }
}
