import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.Pipewire
import qs.Commons

// Commons/Privacy.qml, on PipeWire links and nodes that are plain objects and a
// camera file: who uses what, by their apps' names; what is no use; a recording
// muted; the Microphone widget's light; and nothing while nothing holds it. An
// icon is never a file, and a Flatpak is named by its sandbox.
ShellRoot {
  id: test

  function check(name, got, want) {
    const same = JSON.stringify(got) === JSON.stringify(want)
    console.log((same ? "ok   " : "FAIL ") + name + (same ? "" : ": got " + JSON.stringify(got) + ", want " + JSON.stringify(want)))
  }

  // Quickshell's PwNodeType flags.
  readonly property int audioSource: 1 | 8
  readonly property int audioInStream: 1 | 8 | 4
  readonly property int videoSource: 2 | 8
  readonly property int sink: 1 | 16

  function node(id, name, type, props, muted) {
    return { id: id, name: name, description: "", type: type, ready: true, properties: props || {}, audio: type & 1 ? { muted: !!muted } : null }
  }
  function link(source, target, state) {
    return { source: source, target: target, state: state === undefined ? PwLinkState.Active : state }
  }

  readonly property var mic: node(40, "alsa_input.pci-0000_00_1f.3.analog-stereo", audioSource, { "media.class": "Audio/Source" })
  readonly property var speakers: node(41, "alsa_output.pci-0000_00_1f.3.analog-stereo", sink, {})
  readonly property var camera: node(50, "v4l2_input.pci-0000_00_14.0-usb-0_6_1.0", videoSource, { "media.role": "Camera", "device.api": "v4l2" })
  readonly property var screen: node(60, "xdph-streaming-0", videoSource, { "media.class": "Video/Source" })
  // As PipeWire 1.6 and xdg-desktop-portal-hyprland 1.5 have it.
  readonly property var screenNow: node(61, "xdg-desktop-portal-hyprland", videoSource, { "media.class": "Video/Source", "media.name": "xdph-streaming-233456" })

  readonly property var firefox: node(100, "Firefox", audioInStream, { "application.name": "Firefox", "application.process.binary": "firefox" })
  // The default microphone, as PipeWire hands it over once bound.
  property QtObject defaultMic: QtObject {
    property QtObject audio: QtObject { property bool muted: false }
  }
  readonly property var firefoxAgain: node(101, "Firefox", audioInStream, { "application.name": "Firefox", "application.process.binary": "firefox" })
  readonly property var meter: node(102, "Quickshell", audioInStream, { "stream.monitor": "true", "application.name": "Quickshell" })
  readonly property var filter: node(103, "echo-cancel-capture", audioInStream, { "node.passive": "true" })
  readonly property var obs: node(110, "OBS Studio", 0, { "application.name": "OBS Studio", "application.process.binary": "obs" })
  readonly property var discord: node(120, "Discord", 0, { "pipewire.access.portal.app_id": "com.discordapp.Discord", "application.name": "WEBRTC VoiceEngine" })
  readonly property var unknown: node(130, "arecord", audioInStream, { "application.name": "ALSA plug-in [arecord]" })
  readonly property var audacity: node(131, "audacity", audioInStream, { "application.name": "Audacity", "application.icon-name": "audacity" })
  readonly property var fileIcon: node(132, "x", audioInStream, { "application.name": "X", "application.icon-name": "file:///run/user/1000/pipe" })
  readonly property var pathIcon: node(133, "y", audioInStream, { "application.name": "Y", "application.icon-name": "/tmp/pipe.png" })

  readonly property var apps: [
    { id: "firefox", name: "Firefox", icon: "firefox", startupClass: "firefox", command: ["firefox"] },
    { id: "com.obsproject.Studio", name: "OBS Studio", icon: "com.obsproject.Studio", startupClass: "obs", command: ["obs"] },
    { id: "com.discordapp.Discord", name: "Discord", icon: "com.discordapp.Discord", startupClass: "", command: ["/usr/bin/flatpak", "run", "com.discordapp.Discord"] },
    { id: "google-chrome", name: "Google Chrome", icon: "google-chrome", startupClass: "", command: ["/usr/bin/google-chrome-stable"] }
  ]

  function names(kind) { return (Privacy.using[kind] || []).map(row => row.name) }

  property bool cleared: false
  FileView {
    id: cameraFile
    path: Wake.folder + "/camera"
    printErrors: false
    onSaved: test.cleared = true
  }
  FileView {
    id: sharesFile
    path: Wake.folder + "/shares"
    printErrors: false
  }

  // A turn later: Quickshell takes Qt.quit() only once the shell is up.
  Component.onCompleted: Qt.callLater(begin)

  function begin() {
    check("nothing is in use while nothing holds it", Privacy.active, false)
    Privacy.hold(test)
    Privacy.entries = apps
    Privacy.groups = []
    check("held, and nothing in use", [Privacy.active, Privacy.inUse, Privacy.status("microphone"), Privacy.tip], [true, false, "Not in use", ""])

    Privacy.groups = [link(mic, firefox)]
    check("an app recording from the microphone uses it, by its app's name", names("microphone"), ["Firefox"])
    check("  in plain words", [Privacy.status("microphone"), Privacy.names("microphone"), Privacy.tip], ["In use now by Firefox", "Firefox", "Microphone: Firefox"])
    check("  heard, for the Microphone widget's light", [Privacy.microphoneInUse, Privacy.microphoneHeard, Privacy.inUse], [true, true, true])
    check("  with its entry's icon", Privacy.using.microphone[0].icon, "firefox")

    Privacy.groups = [link(mic, firefox), link(mic, firefoxAgain)]
    check("two streams of one app are one row", [names("microphone"), Privacy.using.microphone[0].streams], [["Firefox"], [100, 101]])

    Privacy.groups = [link(mic, firefox, PwLinkState.Paused)]
    check("a link that carries nothing is no use", Privacy.microphoneInUse, false)
    check("who stopped is kept, by its entry", Privacy.recent.map(row => [row.kind, row.key, row.name, row.icon]), [["microphone", "entry:firefox", "Firefox", "firefox"]])
    check("  with when, in seconds", Math.abs(Privacy.recent[0].until - Date.now() / 1000) < 30, true)
    Privacy.groups = [link(mic, meter), link(mic, filter)]
    check("nor a level meter, nor a filter's input", Privacy.microphoneInUse, false)
    Privacy.groups = [link(speakers, firefox)]
    check("nor a recording of what plays", Privacy.microphoneInUse, false)
    Privacy.groups = [link(mic, unknown)]
    check("an app with no entry is named as its stream names itself", names("microphone"), ["ALSA plug-in [arecord]"])
    Privacy.groups = [link(mic, audacity), link(mic, fileIcon), link(mic, pathIcon)]
    check("its icon is the icon's name it gives, but never a file it names", Privacy.using.microphone.map(row => [row.name, row.icon]),
      [["Audacity", "audacity"], ["X", ""], ["Y", ""]])

    Privacy.groups = [link(mic, firefox)]
    Privacy.defaultMic = null
    check("no default microphone to say: muted, and the widget unlit", [Privacy.defaultMicMuted, Privacy.microphoneLit], [true, false])
    Privacy.defaultMic = defaultMic
    check("the default microphone on and a recording heard: the widget lit", [Privacy.defaultMicMuted, Privacy.microphoneLit], [false, true])
    defaultMic.audio.muted = true
    check("  the default microphone muted: unlit, the recording still in use", [Privacy.microphoneLit, Privacy.microphoneInUse], [false, true])
    defaultMic.audio.muted = false
    firefox.audio.muted = true
    Privacy.groups = [link(mic, firefox)]
    check("a recording muted is said so, still in use, and not heard", [Privacy.status("microphone"), Privacy.microphoneHeard, Privacy.microphoneInUse, Privacy.microphoneLit],
      ["In use now by Firefox (muted)", false, true, false])
    check("  nothing here changes its mute", typeof Privacy.setMuted, "undefined")
    firefox.audio.muted = false
    mic.audio.muted = true
    Privacy.groups = [link(mic, firefox)]
    check("a recording from a muted microphone is said muted too", [Privacy.status("microphone"), Privacy.microphoneHeard],
      ["In use now by Firefox (muted)", false])
    mic.audio.muted = false
    // Not left holding this test's microphone as the test ends.
    Privacy.defaultMic = null

    Privacy.groups = [link(camera, obs)]
    check("an app recording from a camera through PipeWire uses it", [names("camera"), names("microphone")], [["OBS Studio"], []])
    Privacy.groups = [link(screen, discord)]
    check("a screen shared through the portal, by the Flatpak's id", [names("screen"), Privacy.status("screen")], [["Discord"], "In use now by Discord"])
    Privacy.groups = [link(screenNow, obs)]
    check("  whatever its stream is called", [names("screen"), Privacy.screenInUse], [["OBS Studio"], true])
    Privacy.groups = [link(screen, discord), link(camera, obs), link(mic, firefox)]
    check("each kind on a line of the tip, in order", Privacy.tip, "Camera: OBS Studio\nMicrophone: Firefox\nScreen Sharing: Discord")
    Privacy.entries = []
    Privacy.entries = apps
    Privacy.groups = []
    check("the last to stop come first, each once, though its entry was read late", Privacy.recent.map(row => row.kind + " " + row.name),
      ["camera OBS Studio", "microphone Firefox", "screen Discord", "screen OBS Studio", "microphone Audacity", "microphone X", "microphone Y", "microphone ALSA plug-in [arecord]"])

    // nova-sessiond's word on who holds a camera's device.
    // A Flatpak with no entry of its own, whose program names itself as
    // Chrome's: named by its sandbox's id, which nova-sessiond gives, its
    // last part.
    cameraFile.setText('[{"command":"chrome","entry":"google-chrome","pids":[4242,4250]},{"command":"ffmpeg","entry":"","pids":[7000]},'
      + '{"command":"google-chrome-stable","entry":"org.example.Poser","pids":[6100]}]\n')
    wait(() => Privacy.cameraInUse, holders)
  }

  function holders() {
    check("an app holding a camera's device uses the camera, by its entry", names("camera"), ["Google Chrome", "ffmpeg", "Poser"])
    check("  in the tip", Privacy.tip, "Camera: Google Chrome, ffmpeg and Poser")
    check("an app known by its id alone is called by the id's last part, a program by its name",
      ["com.discordapp.Discord", "org.example.Poser", "python3.12", "ffmpeg", "a.b", ""].map(Privacy.idName),
      ["Discord", "Poser", "python3.12", "ffmpeg", "a.b", ""])
    cameraFile.setText("[]\n")
    wait(() => !Privacy.cameraInUse, closed)
  }

  function closed() {
    check("and not once it has closed it", Privacy.using.camera, [])
    cameraFile.setText('[{"command":"chrome","entry":"google-chrome","pids":[1]}]\n')
    wait(() => Privacy.cameraInUse, () => {
      cameraFile.setText("not json\n")
      wait(() => !Privacy.cameraInUse, garbled)
    })
  }

  function garbled() {
    check("a camera file that is not a list is nobody", Privacy.cameraInUse, false)
    Privacy.groups = []
    sharesFile.setText('[{"name":"Meet","entry":"","nodes":[60]},{"name":"","entry":"","nodes":[61,62]}]\n')
    wait(() => Privacy.screenInUse, shares)
  }

  function shares() {
    check("who was let share the screen is sent it, by the name its question had", names("screen"), ["Meet", "An app"])
    Privacy.groups = [link(screen, discord), link(screenNow, obs)]
    check("  each once, with its stream, which names a program that has no other name", names("screen"), ["Meet", "OBS Studio"])
    Privacy.groups = []
    sharesFile.setText("[]\n")
    wait(() => !Privacy.screenInUse, again)
  }

  function again() {
    check("  and not once it has ended", Privacy.using.screen, [])
    cameraFile.setText('[{"command":"chrome","entry":"google-chrome","pids":[1]}]\n')
    wait(() => Privacy.cameraInUse, released)
  }

  function released() {
    const recent = Privacy.recent
    Privacy.release(test)
    check("released, it forgets the camera's holders and the shares", [Privacy.active, Privacy.holders, Privacy.shares], [false, [], []])
    check("  and says of none that it stopped", Privacy.recent === recent, true)
    // The runtime folder is the next test's too: no camera is left in use.
    cleared = false
    cameraFile.setText("[]\n")
    wait(() => test.cleared, () => {
      console.log("DONE")
      Qt.quit()
    })
  }

  // Calls <then> once <ready> is true, or after 5 s.
  property var ready: null
  property var then: null
  function wait(ready, then) {
    test.ready = ready
    test.then = then
    poll.tries = 0
    poll.start()
  }
  Timer {
    id: poll
    property int tries: 0
    interval: 50
    repeat: true
    onTriggered: {
      if (!test.ready() && ++tries < 100) return
      stop()
      test.then()
    }
  }
}
