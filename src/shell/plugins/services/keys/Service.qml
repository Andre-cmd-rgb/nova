import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Services.Pipewire
import "KeysModel.js" as Model

// The volume, brightness and keyboard backlight keys, in the shell, and the
// microphone's mute light. Hyprland
// hands them over as global shortcuts (data/hypr/keys/media.lua), and the
// shell does the rest: the volume over its own PipeWire connection, a
// backlight with one brightnessctl, an external display's brightness over
// DDC/CI (DdcDisplay.qml), the OSD in place. Run as commands, a press
// started ten or a dozen processes for some 130 ms of CPU, and a held key
// asked for forty a second. `nova-audio-output-volume`,
// `nova-brightness-display` and `nova-brightness-keyboard` do the same from a
// terminal.
Item {
  id: root

  property var shell: null

  function showOsd(icon, percent) {
    if (root.shell) root.shell.summon("nova.osd", JSON.stringify({ icon: icon, value: percent }))
  }

  // A press takes a step now; held, it goes on after Hyprland's repeat delay
  // (data/hypr/input.lua), a step every 50 ms, until it is let go or <step>
  // says there is no further to go. Ten seconds of it at most: further than
  // any key goes, for a release that never arrives.
  function hold(step) {
    held.stop()
    if (!step()) return
    held.step = step
    held.steps = 0
    held.interval = 250
    held.start()
  }

  function release() {
    held.stop()
  }

  Timer {
    id: held
    property var step: null
    property int steps: 0
    repeat: true
    onTriggered: {
      interval = 50
      if (++steps > 200 || !step()) stop()
    }
  }

  // One brightnessctl at a time for a device; a value asked for while one
  // runs waits for it, and only the last of them is set. Until it is, the
  // device's file still has the value before: <target> is the last asked
  // for, in <unit>, and busy() says it is not set yet. A backlight's files
  // are root's, so brightnessctl goes through logind.
  component Setter: Process {
    property string device: ""
    property string unit: ""
    property int target: -1
    property bool queued: false

    // A function, not a binding: Process says it runs only once it has
    // started, and a press can come before that.
    function busy() {
      return running || queued
    }

    function set(value) {
      target = value
      if (running) {
        queued = true
        return
      }
      command = ["brightnessctl", "-q", "-d", device, "set", value + unit]
      running = true
    }

    onExited: {
      if (!queued) return
      queued = false
      set(target)
    }
  }

  // ------------------------------------------------------------ volume

  readonly property var sink: Pipewire.defaultAudioSink
  readonly property var nodes: Pipewire.nodes ? Pipewire.nodes.values : []

  // The physical sink under any DSP sink in front of it (a speaker tuning,
  // EasyEffects): where loudness lives, as nova-audio-output-sink resolves it.
  // The bar's sound menu and Settings take it from here. The default output
  // until it answers.
  property string volumeSinkName: ""
  readonly property var volumeSink: {
    if (volumeSinkName === "" || !sink) return sink
    if (volumeSinkName === String(sink.name)) return sink
    for (var i = 0; i < nodes.length; i++) {
      var n = nodes[i]
      if (n && n.isSink && !n.isStream && String(n.name) === volumeSinkName && n.audio)
        return n
    }
    return sink
  }

  PwObjectTracker { objects: [root.sink, root.volumeSink].filter(function (n) { return !!n }) }

  readonly property string sinkName: sink ? String(sink.name || "") : ""

  onSinkNameChanged: resolveVolumeSink()
  // A DSP sink's output appears and goes with the nodes, a tuning applied or
  // EasyEffects started under the same default: ask again once they settle.
  onNodesChanged: if (Model.sinkFronts(sinkName)) volumeSinkSettle.restart()

  // A change while a lookup runs asks again once it ends: that lookup may
  // have read the old output, and its answer is dropped.
  property bool volumeSinkStale: false

  function resolveVolumeSink() {
    if (volumeSinkProc.running) {
      volumeSinkStale = true
      return
    }
    var name = sink ? String(sink.name || "") : ""
    if (Model.sinkFronts(name)) volumeSinkProc.running = true
    else volumeSinkName = name
  }

  Timer {
    id: volumeSinkSettle
    interval: 500
    onTriggered: root.resolveVolumeSink()
  }

  Process {
    id: volumeSinkProc
    command: ["nova-audio-output-sink"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: if (!root.volumeSinkStale) root.volumeSinkName = String(text).trim()
    }
    onExited: {
      if (!root.volumeSinkStale) return
      root.volumeSinkStale = false
      Qt.callLater(root.resolveVolumeSink)
    }
  }

  Component.onCompleted: resolveVolumeSink()

  // A step unmutes. Held, each step follows the last one set rather than
  // PipeWire's answer to it. Behind a DSP sink, each press looks the sink up
  // again for the next, for a move the nodes do not show.
  function pressVolume(delta) {
    resolveVolumeSink()
    var percent = -1
    hold(function () {
      var node = root.volumeSink
      if (!node || !node.audio) return false
      percent = Model.volumeStep(percent < 0 ? node.audio.volume : percent / 100, delta)
      node.audio.muted = false
      node.audio.volume = percent / 100
      root.showOsd(Model.volumeIcon(percent, false), percent)
      return Model.volumeMore(percent, delta)
    })
  }

  // A key that bounces sends two presses: the second, within 250 ms, is not
  // a second toggle.
  property real lastMute: 0

  function toggleMute() {
    var now = Date.now()
    if (now - lastMute < 250) return
    lastMute = now
    resolveVolumeSink()
    var node = root.volumeSink
    if (!node || !node.audio) return
    var muted = !node.audio.muted
    var percent = Math.round(node.audio.volume * 100)
    node.audio.muted = muted
    showOsd(Model.volumeIcon(percent, muted), percent)
  }

  // ------------------------------------------- the microphone's light

  // Lit while the default microphone is muted, from wherever it was muted
  // (MicLight.qml).
  readonly property var source: Pipewire.defaultAudioSource

  PwObjectTracker { objects: root.source ? [root.source] : [] }

  MicLight { audio: root.source ? root.source.audio : null }

  // -------------------------------------------------------- brightness

  // The display under the pointer (KeysModel.brightnessTarget): a laptop
  // panel's backlight, any other display's over DDC/CI (DdcDisplay.qml).
  readonly property string focusedMonitor: Hyprland.focusedMonitor ? String(Hyprland.focusedMonitor.name) : ""

  function screenNames() {
    var names = []
    for (var i = 0; i < Quickshell.screens.length; i++) names.push(String(Quickshell.screens[i].name))
    return names
  }

  function brightnessTarget() {
    var names = screenNames()
    var target = Model.brightnessTarget(root.focusedMonitor, names)
    // A focused display Quickshell has lost track of is asked for again.
    if (target !== root.focusedMonitor && names.length > 0) Hyprland.refreshMonitors()
    return target
  }

  // The backlight, as nova-hw-display picks it.
  property string backlight: ""

  Process {
    id: backlightProc
    command: ["nova-hw-display"]
    running: true
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: root.backlight = String(text).trim()
    }
  }

  // Read afresh at each reload(): with blockLoading, it reads on in the
  // background, and text() answers with what was there before.
  FileView {
    id: backlightValue
    path: root.backlight !== "" ? "/sys/class/backlight/" + root.backlight + "/brightness" : ""
    blockAllReads: true
  }

  FileView {
    id: backlightMax
    path: root.backlight !== "" ? "/sys/class/backlight/" + root.backlight + "/max_brightness" : ""
    blockLoading: true
  }

  // The backlight's percent, or the one last asked for while brightnessctl
  // has yet to set it: a press the firmware repeats can come before it does.
  function backlightNow() {
    if (backlightSetter.busy()) return backlightSetter.target
    backlightValue.reload()
    return Model.backlightPercent(backlightValue.text(), backlightMax.text())
  }

  Setter {
    id: backlightSetter
    device: root.backlight
    unit: "%"
  }

  // Each external display's DdcDisplay, by its name, made at its first key.
  property var ddcDisplays: ({})

  Component {
    id: ddcDisplay
    DdcDisplay {}
  }

  function ddcFor(name) {
    var display = ddcDisplays[name]
    if (display) return display
    display = ddcDisplay.createObject(root, { monitor: name })
    display.shown.connect(function (percent) { root.showOsd("brightness", percent) })
    display.unavailable.connect(function () {
      if (root.shell) root.shell.summon("nova.osd", JSON.stringify({ icon: "brightness", message: "Set on the display itself" }))
    })
    ddcDisplays[name] = display
    return display
  }

  // A display that comes or goes may be another one on the same connector,
  // and its bus another: what was known of it is forgotten, here and in
  // nova-brightness-display-ddc's keep, so the next key finds it afresh.
  Connections {
    target: Hyprland
    function onRawEvent(event) {
      var name = String(event.name)
      if (name !== "monitoradded" && name !== "monitorremoved") return
      var monitor = String(event.data)
      if (root.ddcDisplays[monitor]) root.ddcDisplays[monitor].forget()
      if (!Model.isInternal(monitor)) Quickshell.execDetached(["nova-brightness-display-ddc", "--forget", monitor])
    }
  }

  // The panel's brightness keys can come twice, once from each GPU's ACPI
  // video device, a few milliseconds apart: a second press that soon is the
  // same press, and taking it too steps twice and shows both. A held one is
  // pressed and let go again and again by the firmware, which the window is
  // short enough to let through.
  property real lastBrightness: 0

  function pressBrightness(key) {
    var now = Date.now()
    if (now - lastBrightness < 40) return
    lastBrightness = now
    var target = brightnessTarget()
    if (target !== "" && !Model.isInternal(target)) {
      var display = ddcFor(target)
      hold(function () { return display.press(key) })
      return
    }
    var percent = -1
    hold(function () {
      if (root.backlight === "") return false
      var from = percent < 0 ? root.backlightNow() : percent
      if (from < 0) return false
      percent = Model.brightnessStep(from, key)
      backlightSetter.set(percent)
      root.showOsd("brightness", percent)
      return Model.brightnessMore(percent, key)
    })
  }

  // ------------------------------------------------ keyboard backlight

  property string keyboard: ""

  Process {
    id: keyboardProc
    command: ["nova-brightness-keyboard", "device"]
    running: true
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: root.keyboard = String(text).trim()
    }
  }

  FileView {
    id: keyboardValue
    path: root.keyboard !== "" ? "/sys/class/leds/" + root.keyboard + "/brightness" : ""
    blockAllReads: true
  }

  FileView {
    id: keyboardMax
    path: root.keyboard !== "" ? "/sys/class/leds/" + root.keyboard + "/max_brightness" : ""
    blockLoading: true
  }

  Setter {
    id: keyboardSetter
    device: root.keyboard
  }

  // The keyboard light's level, as backlightNow() has the backlight's.
  function keyboardNow() {
    if (keyboardSetter.busy()) return keyboardSetter.target
    keyboardValue.reload()
    return parseInt(keyboardValue.text(), 10)
  }

  function pressKeyboard(key) {
    var level = -1
    hold(function () {
      if (root.keyboard === "") return false
      var max = parseInt(keyboardMax.text(), 10)
      if (level < 0) level = root.keyboardNow()
      if (isNaN(level) || isNaN(max) || max <= 0) return false
      level = Model.keyboardStep(level, max, key)
      keyboardSetter.set(level)
      root.showOsd("keyboard", Math.floor(level * 100 / max))
      return Model.keyboardMore(level, max, key)
    })
  }

  // --------------------------------------------------------- shortcuts

  GlobalShortcut {
    appid: "nova"
    name: "volume-up"
    description: "Volume up"
    onPressed: root.pressVolume(5)
    onReleased: root.release()
  }

  GlobalShortcut {
    appid: "nova"
    name: "volume-down"
    description: "Volume down"
    onPressed: root.pressVolume(-5)
    onReleased: root.release()
  }

  GlobalShortcut {
    appid: "nova"
    name: "volume-up-fine"
    description: "Volume up precise"
    onPressed: root.pressVolume(1)
    onReleased: root.release()
  }

  GlobalShortcut {
    appid: "nova"
    name: "volume-down-fine"
    description: "Volume down precise"
    onPressed: root.pressVolume(-1)
    onReleased: root.release()
  }

  GlobalShortcut {
    appid: "nova"
    name: "volume-mute"
    description: "Mute"
    onPressed: root.toggleMute()
  }

  GlobalShortcut {
    appid: "nova"
    name: "brightness-up"
    description: "Brightness up"
    onPressed: root.pressBrightness("up")
    onReleased: root.release()
  }

  GlobalShortcut {
    appid: "nova"
    name: "brightness-down"
    description: "Brightness down"
    onPressed: root.pressBrightness("down")
    onReleased: root.release()
  }

  GlobalShortcut {
    appid: "nova"
    name: "brightness-up-fine"
    description: "Brightness up precise"
    onPressed: root.pressBrightness("up-fine")
    onReleased: root.release()
  }

  GlobalShortcut {
    appid: "nova"
    name: "brightness-down-fine"
    description: "Brightness down precise"
    onPressed: root.pressBrightness("down-fine")
    onReleased: root.release()
  }

  GlobalShortcut {
    appid: "nova"
    name: "brightness-max"
    description: "Brightness maximum"
    onPressed: root.pressBrightness("max")
  }

  GlobalShortcut {
    appid: "nova"
    name: "brightness-min"
    description: "Brightness minimum"
    onPressed: root.pressBrightness("min")
  }

  GlobalShortcut {
    appid: "nova"
    name: "keyboard-up"
    description: "Keyboard brightness up"
    onPressed: root.pressKeyboard("up")
    onReleased: root.release()
  }

  GlobalShortcut {
    appid: "nova"
    name: "keyboard-down"
    description: "Keyboard brightness down"
    onPressed: root.pressKeyboard("down")
    onReleased: root.release()
  }

  GlobalShortcut {
    appid: "nova"
    name: "keyboard-cycle"
    description: "Keyboard backlight cycle"
    onPressed: root.pressKeyboard("cycle")
  }
}
