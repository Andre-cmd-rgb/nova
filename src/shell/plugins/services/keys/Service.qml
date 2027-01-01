import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Services.Pipewire
import "KeysModel.js" as Model

// The volume, brightness, microphone and keyboard light keys. Hyprland hands
// them over as global shortcuts (data/hypr/keys/media.lua), and the shell does
// the rest: a press starts no process but the one that sets a light. The
// sound and display menus and Settings go through here too, and the commands
// (nova-audio-output-volume and the like) over the IPC target below.
Item {
  id: root

  property var shell: null

  function osd(fields) {
    if (shell) shell.summon("nova.osd", JSON.stringify(fields))
  }

  // A press takes a step now; held, it goes on after the repeat delay, a step
  // every 50 ms, until it is let go or <step> says there is no further to go.
  // Ten seconds of it at most, for a release that never arrives.
  function hold(step) {
    held.stop()
    if (!step()) return
    held.step = step
    held.steps = 0
    held.interval = 250
    held.start()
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

  // ------------------------------------------------------------- sound

  readonly property var sink: Pipewire.defaultAudioSink
  readonly property var source: Pipewire.defaultAudioSource
  readonly property var links: Pipewire.linkGroups ? Pipewire.linkGroups.values : []

  // The output whose volume is the loudness (KeysModel.loudSink). A program
  // in front of it has no links while nothing plays: the output it had then,
  // else the first there is.
  readonly property var found: Model.loudSink(sink, links)
  property var lastFound: null
  onFoundChanged: if (found) lastFound = found
  property var volumeSink: found || lastFound || outputs.nodes.find(Model.isHardware) || sink

  PwObjectTracker { objects: [root.sink, root.volumeSink, root.source].filter(node => !!node) }

  MicLight { audio: root.source ? root.source.audio : null }

  // A step unmutes. Held, each step follows the last one set rather than
  // PipeWire's answer to it. An output that comes in the place of another, as
  // headphones are pulled out, goes on from its own volume, once that is known.
  function pressVolume(delta) {
    var percent = -1
    var last = null
    hold(function () {
      const output = root.volumeSink
      const audio = output ? output.audio : null
      if (!audio) return false
      if (last && output !== last && !output.ready) return true
      percent = Model.volumeStep(output !== last ? audio.volume : percent / 100, delta)
      last = output
      audio.muted = false
      audio.volume = percent / 100
      root.osd({ icon: Model.volumeIcon(false), value: percent })
      return Model.volumeMore(percent, delta)
    })
  }

  // One step, as the wheel over the bar's speaker takes.
  function stepVolume(delta) {
    pressVolume(delta)
    held.stop()
  }

  // A key that bounces sends two presses, which are one: <within> ms of the
  // last, and not before it, as where the clock was set back since.
  property var lastPress: ({})

  function again(key, within) {
    const now = Date.now()
    const soon = Math.abs(now - (lastPress[key] || 0)) < within
    if (!soon) lastPress[key] = now
    return soon
  }

  function toggleMute() {
    const audio = volumeSink ? volumeSink.audio : null
    if (!audio || again("mute", 250)) return
    audio.muted = !audio.muted
    const percent = Math.round(audio.volume * 100)
    osd({ icon: Model.volumeIcon(audio.muted), value: percent })
  }

  function toggleMicrophone() {
    if (again("microphone", 250)) return
    const audio = source ? source.audio : null
    if (audio) audio.muted = !audio.muted
    const muted = !audio || audio.muted
    osd({ icon: muted ? "microphone-muted" : "microphone", message: !audio ? "No microphone" : muted ? "Microphone muted" : "Microphone on" })
  }

  Outputs {
    id: outputs
    onMoved: label => root.osd(label !== "" ? { icon: "volume-high", message: label } : { icon: "volume-muted", message: "No sound output" })
  }

  function nextOutput() {
    outputs.step()
  }

  // -------------------------------------------------------- brightness

  // The light of the display called <name>: the laptop's own panel's, or a
  // monitor's, made as it is first asked for. Null for a panel without one.
  property var monitors: ({})

  function light(name) {
    if (name === "") return null
    if (Model.isInternal(name)) return backlight.device !== "" ? backlight : null
    if (!monitors[name]) {
      const made = monitor.createObject(root, { monitor: name })
      made.shown.connect(showBrightness)
      made.unavailable.connect(() => root.osd({ icon: "brightness", message: "Use the display's own buttons" }))
      monitors[name] = made
    }
    return monitors[name]
  }

  Component {
    id: monitor
    DdcDisplay {}
  }

  Backlight {
    id: backlight
    onShown: percent => root.showBrightness(percent)
  }

  function showBrightness(percent) {
    osd({ icon: "brightness", value: percent })
  }

  Process {
    command: ["brightnessctl", "-lm", "-c", "backlight"]
    running: true
    stdout: StdioCollector {
      onStreamFinished: {
        const found = Model.backlight(text)
        if (!found) return
        backlight.max = found.max
        backlight.device = found.device
      }
    }
  }

  // The display the keys act on: the focused one. One Quickshell has lost
  // track of is asked for again.
  function target() {
    const focused = Hyprland.focusedMonitor ? Hyprland.focusedMonitor.name : ""
    const names = Quickshell.screens.map(screen => screen.name)
    const name = Model.brightnessTarget(focused, names)
    if (name !== focused && names.length > 0) Hyprland.refreshMonitors()
    return name
  }

  // Two graphics cards' firmware can each send the press, some milliseconds
  // apart; a held key's own repeats come slower than that.
  function pressBrightness(key) {
    if (again("brightness", 40)) return
    const lit = light(target())
    if (lit) hold(() => lit.press(key))
  }

  // One step, as the wheel over the bar's display icon takes.
  function stepBrightness(key) {
    const lit = light(target())
    if (lit) lit.press(key)
  }

  // Another monitor on the same connector has its own bus, range and level.
  Connections {
    target: Hyprland
    function onRawEvent(event) {
      const name = String(event.name)
      if (name !== "monitoradded" && name !== "monitorremoved") return
      const was = root.monitors[event.data]
      if (was) {
        delete root.monitors[event.data]
        was.destroy()
      }
      if (name === "monitoradded") outputs.monitorAdded()
    }
  }

  // ---------------------------------------------------- keyboard light

  // Where the lights are; a test's own folder.
  property string leds: "/sys/class/leds"

  Process {
    command: ["nova-brightness-keyboard", "device"]
    running: true
    stdout: StdioCollector { onStreamFinished: keyboard.device = text.trim() }
  }

  Setter { id: keyboard }

  FileView {
    id: keyboardLevel
    path: keyboard.device !== "" ? root.leds + "/" + keyboard.device + "/brightness" : ""
    blockAllReads: true
  }

  FileView {
    id: keyboardMax
    path: keyboard.device !== "" ? root.leds + "/" + keyboard.device + "/max_brightness" : ""
    blockAllReads: true
  }

  // Many laptops step the light themselves, as Fn and Space on a ThinkPad,
  // and send no key: the kernel then touches this file, and for nothing else.
  FileView {
    path: keyboard.device !== "" ? root.leds + "/" + keyboard.device + "/brightness_hw_changed" : ""
    preload: false
    watchChanges: true
    onFileChanged: root.showKeyboard()
  }

  function showKeyboard() {
    if (keyboard.busy()) return
    keyboardLevel.reload()
    const level = parseInt(keyboardLevel.text(), 10), max = parseInt(keyboardMax.text(), 10)
    if (max > 0 && !isNaN(level)) osd({ icon: "keyboard", value: Math.round(level * 100 / max) })
  }

  function pressKeyboard(key) {
    if (keyboard.device === "") return
    const max = parseInt(keyboardMax.text(), 10)
    if (!keyboard.busy()) keyboardLevel.reload()
    var level = keyboard.busy() ? keyboard.target : parseInt(keyboardLevel.text(), 10)
    if (!(max > 0) || isNaN(level)) return
    hold(function () {
      level = Model.keyboardStep(level, max, key)
      keyboard.set(level)
      root.osd({ icon: "keyboard", value: Math.round(level * 100 / max) })
      return Model.keyboardMore(level, max, key)
    })
  }

  // -------------------------------------------------- the ways in

  component Key: GlobalShortcut {
    appid: "nova"
    onReleased: held.stop()
  }

  Key { name: "volume-up"; description: "Volume up"; onPressed: root.pressVolume(5) }
  Key { name: "volume-down"; description: "Volume down"; onPressed: root.pressVolume(-5) }
  Key { name: "volume-up-fine"; description: "Volume up a little"; onPressed: root.pressVolume(1) }
  Key { name: "volume-down-fine"; description: "Volume down a little"; onPressed: root.pressVolume(-1) }
  Key { name: "volume-mute"; description: "Mute"; onPressed: root.toggleMute() }
  Key { name: "microphone-mute"; description: "Mute the microphone"; onPressed: root.toggleMicrophone() }
  Key { name: "next-output"; description: "Next sound output"; onPressed: root.nextOutput() }
  Key { name: "brightness-up"; description: "Brightness up"; onPressed: root.pressBrightness("up") }
  Key { name: "brightness-down"; description: "Brightness down"; onPressed: root.pressBrightness("down") }
  Key { name: "brightness-up-fine"; description: "Brightness up a little"; onPressed: root.pressBrightness("up-fine") }
  Key { name: "brightness-down-fine"; description: "Brightness down a little"; onPressed: root.pressBrightness("down-fine") }
  Key { name: "brightness-max"; description: "Full brightness"; onPressed: root.pressBrightness("max") }
  Key { name: "brightness-min"; description: "Lowest brightness"; onPressed: root.pressBrightness("min") }
  Key { name: "keyboard-up"; description: "Keyboard light brighter"; onPressed: root.pressKeyboard("up") }
  Key { name: "keyboard-down"; description: "Keyboard light dimmer"; onPressed: root.pressKeyboard("down") }
  Key { name: "keyboard-cycle"; description: "Keyboard light level"; onPressed: root.pressKeyboard("cycle") }

  // The same from a terminal, one step a call; each answers "ok", or what is
  // in the way.
  IpcHandler {
    target: "keys"

    function volume(step: string): string {
      if (!root.volumeSink) return "No sound output."
      root.stepVolume(parseInt(step, 10) || 0)
      return "ok"
    }

    function mute(): string {
      if (!root.volumeSink) return "No sound output."
      root.toggleMute()
      return "ok"
    }

    function microphone(): string {
      root.toggleMicrophone()
      return root.source ? "ok" : "No microphone."
    }

    function nextOutput(): string {
      root.nextOutput()
      return "ok"
    }

    // <key>: up, down, max, min, or a percent.
    function brightness(key: string): string {
      const lit = root.light(root.target())
      if (!lit) return "This display's brightness is set with its own buttons."
      const percent = parseInt(key, 10)
      if (isNaN(percent)) lit.press(key)
      else lit.set(Math.max(1, Math.min(100, percent)))
      return "ok"
    }
  }
}
