import QtQuick
import Quickshell
import Quickshell.Services.Pipewire
import qs.Commons
import "plugins/bar/widgets" as Widgets

// The bar's privacy indicator and the Microphone widget's light, on a fake
// bar, from Commons/Privacy.qml with PipeWire links that are plain objects:
// nothing shows while nothing is in use; an icon for each kind in use shows,
// in a fixed order, in the urgent colour, its tooltip naming the apps, and a
// click opens Settings → Privacy, or stops what is shared of the screen; and
// it all goes once the use ends. The
// microphone's is left to the Microphone widget where that is on the bar and
// lit, never hidden while it is not (the default microphone muted, a
// recording muted). The Microphone widget lights for the same recordings and
// for no others (a level meter). The indicator holds Privacy while it is
// there.
ShellRoot {
  id: test

  function check(name, got, want) {
    const same = JSON.stringify(got) === JSON.stringify(want)
    console.log((same ? "ok   " : "FAIL ") + name + (same ? "" : ": got " + JSON.stringify(got) + ", want " + JSON.stringify(want)))
  }

  property QtObject fakeBar: QtObject {
    readonly property int thickness: 30
    readonly property string fontFamily: "monospace"
    readonly property color textColour: "white"
    readonly property color urgent: "red"
    readonly property bool textFades: false
    readonly property bool peek: false
    property var ran: []
    property QtObject tip: QtObject {
      function ask(button, text) {}
      function withdraw(button) {}
    }
    property QtObject shell: QtObject {
      function serviceFor(id) { return null }
      property QtObject registry: QtObject {
        property var shown: []
        function inBar(id) { return shown.indexOf(id) >= 0 }
      }
    }
    function listButton(button, on) {}
    function run(command) { ran = ran.concat([command]) }
  }

  function node(id, name, type, props) {
    return { id: id, name: name, description: "", type: type, ready: true, properties: props || {}, audio: type & 1 ? { muted: false } : null }
  }
  function link(source, target) {
    return { source: source, target: target, state: PwLinkState.Active }
  }

  readonly property var mic: node(40, "alsa_input.usb", 1 | 8, {})
  readonly property var camera: node(50, "v4l2_input.usb", 2 | 8, { "media.role": "Camera" })
  readonly property var shared: node(60, "xdg-desktop-portal-hyprland", 2 | 8, { "media.name": "xdph-streaming-1" })
  readonly property var firefox: node(100, "Firefox", 1 | 8 | 4, { "application.process.binary": "firefox" })
  readonly property var meter: node(102, "Quickshell", 1 | 8 | 4, { "stream.monitor": "true" })
  readonly property var zoom: node(110, "Zoom", 0, { "application.name": "ZOOM VoiceEngine", "application.process.binary": "zoom" })

  // The default microphone, as Privacy hands it to the Microphone widget:
  // live.
  property QtObject liveMic: QtObject {
    property QtObject audio: QtObject {
      property bool muted: false
      property real volume: 0.5
    }
  }

  property Component indicatorMaker: Component {
    Widgets.PrivacyIndicator { bar: test.fakeBar }
  }
  property Item indicator: null
  // An item is shown only under one that is: one with no parent turns hidden
  // at its first change (the Microphone widget's, as Privacy hands it the
  // microphone).
  property Item stage: Item {
    Widgets.Microphone {
      id: microphoneWidget
      bar: test.fakeBar
    }
  }
  property Item microphone: microphoneWidget

  // The indicator's icons, in their order along the bar.
  function icons(item) {
    let out = []
    for (const child of item.children) {
      if (child.glyph !== undefined && child.visible) out.push(child)
      else out = out.concat(icons(child))
    }
    return out
  }
  function shown() {
    return indicator.visible ? icons(indicator).map(icon => [icon.glyph, icon.tip, icon.urgent]) : []
  }
  // The Microphone widget's button: lit, and what its tooltip says.
  function micLight() {
    const button = icons(microphone)[0]
    return [button.urgent, button.tip]
  }

  // A turn later: Quickshell takes Qt.quit() only once the shell is up.
  Component.onCompleted: Qt.callLater(run)

  function run() {
    const holds = Privacy.holds
    indicator = indicatorMaker.createObject(stage)
    check("the indicator holds what is in use while it is there", Privacy.holds, holds + 1)
    Privacy.entries = [
      { id: "firefox", name: "Firefox", icon: "firefox", startupClass: "", command: ["firefox"] },
      { id: "us.zoom.Zoom", name: "Zoom", icon: "Zoom", startupClass: "zoom", command: ["/usr/bin/zoom"] }
    ]
    Privacy.defaultMic = liveMic
    Privacy.groups = []
    check("nothing in use: nothing shows, and it takes no room", [indicator.visible, indicator.implicitWidth], [false, 0])
    check("  and the microphone is live, not lit", micLight(), [false, "Microphone on"])

    Privacy.groups = [link(mic, firefox)]
    check("an app records: the microphone's icon shows, urgent, naming it", shown(), [["\u{F036C}", "Microphone: Firefox", true]])
    check("  the Microphone widget lights for it, saying who", micLight(), [true, "In use now by Firefox"])

    Privacy.groups = [link(mic, firefox), link(camera, zoom), link(mic, zoom)]
    check("the camera too: the camera's icon first", shown(),
      [["\u{F0567}", "Camera: Zoom", true], ["\u{F036C}", "Microphone: Firefox and Zoom", true]])

    fakeBar.shell.registry.shown = ["nova.microphone"]
    check("with the Microphone widget on the bar and lit, the microphone is its to show", shown(), [["\u{F0567}", "Camera: Zoom", true]])
    liveMic.audio.muted = true
    check("  the default microphone muted while another records: the widget is unlit, and the indicator shows it",
      [micLight()[0], shown().length], [false, 2])
    liveMic.audio.muted = false
    zoom.audio = { muted: true }
    firefox.audio = { muted: true }
    Privacy.groups = [link(mic, firefox), link(camera, zoom), link(mic, zoom)]
    check("  every recording muted: the widget is unlit, and the indicator shows them, said muted",
      [micLight()[0], shown()[1]], [false, ["\u{F036C}", "Microphone: Firefox (muted) and Zoom (muted)", true]])
    zoom.audio = { muted: false }
    firefox.audio = { muted: false }
    Privacy.groups = [link(mic, firefox), link(camera, zoom), link(mic, zoom)]
    fakeBar.shell.registry.shown = []

    icons(indicator)[0].clicked(Qt.LeftButton)
    check("a click opens Settings → Privacy", fakeBar.ran, ["nova-settings privacy"])

    fakeBar.ran = []
    Privacy.groups = []
    Privacy.shares = [{ name: "Zoom", entry: "us.zoom.Zoom", nodes: [60] }]
    check("the screen shared: its icon names who is sent it, and says how to stop it", shown(),
      [["\u{F1483}", "Screen sharing: Zoom\nClick to stop", true]])
    icons(indicator)[0].clicked(Qt.LeftButton)
    check("  a click stops it", fakeBar.ran.map(line => line.split(" ").slice(-2).join(" ")), ["org.nova.Sharing Stop"])
    icons(indicator)[0].clicked(Qt.RightButton)
    check("  a right click opens Settings → Privacy", fakeBar.ran.slice(1), ["nova-settings privacy"])
    fakeBar.ran = []
    Privacy.shares = []
    Privacy.groups = [link(shared, zoom)]
    check("shared by another way than Nova's: nothing here can stop it", shown(), [["\u{F1483}", "Screen sharing: Zoom", true]])
    icons(indicator)[0].clicked(Qt.LeftButton)
    check("  so a click opens Settings → Privacy", fakeBar.ran, ["nova-settings privacy"])

    Privacy.groups = [link(mic, meter)]
    check("a level meter is no use: nothing shows", [indicator.visible, indicator.implicitWidth], [false, 0])
    check("  and the Microphone widget is not lit for it", micLight(), [false, "Microphone on"])

    // The default microphone muted (the bar's click, a mic-mute key): the
    // device the recording comes from, here two objects for one.
    liveMic.audio.muted = true
    mic.audio = { muted: true }
    Privacy.groups = [link(mic, firefox)]
    check("the microphone muted: the Microphone widget says so, unlit", micLight(), [false, "Microphone muted"])
    check("  the indicator still shows the app recording, said muted", shown(), [["\u{F036C}", "Microphone: Firefox (muted)", true]])
    mic.audio = { muted: false }

    Privacy.groups = []
    check("the use ended: it goes", indicator.visible, false)
    // Not left holding this test's microphone as the test ends.
    Privacy.defaultMic = null
    left.holds = holds
    indicator.destroy()
    left.start()
  }

  // Looks every 50 ms, for 5 s at most, for the indicator's hold to go.
  Timer {
    id: left
    property int holds: 0
    property int tries: 0
    interval: 50
    repeat: true
    onTriggered: {
      if (Privacy.holds !== holds && ++tries < 100) return
      stop()
      test.check("gone from the bar, it lets go", Privacy.holds, holds)
      console.log("DONE")
      Qt.quit()
    }
  }
}
