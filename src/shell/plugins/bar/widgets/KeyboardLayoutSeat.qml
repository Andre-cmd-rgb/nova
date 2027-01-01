import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import qs.Ui

// The layout of the keyboard typed on, for every screen's KeyboardLayout:
// read from Hyprland as it starts, and when Hyprland says that a keyboard
// changed its layout (one plugged in does) or that its config was reloaded.
BarWidgetService {
  id: seat

  // As `hyprctl -j devices` has it, null while there is none.
  property var keyboard: null
  readonly property var layouts: keyboard ? String(keyboard.layout).split(",") : []
  readonly property int at: keyboard?.active_layout_index ?? 0
  readonly property bool several: layouts.length > 1
  // One that another shares ("us" and "us" with accents) has its number too.
  readonly property string code: {
    const codes = layouts.map(layout => layout.trim().slice(0, 3).toUpperCase())
    const own = codes[at] ?? ""
    const alike = codes.filter(code => code === own).length
    return alike > 1 ? own + codes.slice(0, at + 1).filter(code => code === own).length : own
  }
  // Hyprland's own words for it, "English (US)".
  readonly property string keymap: keyboard?.active_keymap ?? ""

  // The keyboard the last switch named.
  property string named: ""

  // Hyprland's list has buttons and the input method's keyboard in it too.
  // The one typed on is the one that switched last, or before any switch the
  // one furthest along its layouts: a button stays at the first.
  function take(answer) {
    let all
    try {
      all = JSON.parse(answer).keyboards.filter(one => one.active_keymap && !one.name.startsWith("hl-virtual-keyboard"))
    } catch (e) {
      return
    }
    keyboard = all.find(one => one.name === named)
      ?? all.reduce((best, one) => !best || one.active_layout_index > best.active_layout_index ? one : best, null)
  }

  // Every keyboard at once, so that they stay together.
  function next() {
    Quickshell.execDetached(["hyprctl", "switchxkblayout", "all", String((at + 1) % layouts.length)])
  }

  Connections {
    target: Quickshell.env("HYPRLAND_INSTANCE_SIGNATURE") ? Hyprland : null
    enabled: seat.wanted

    function onRawEvent(event) {
      if (event.name !== "activelayout" && event.name !== "configreloaded") return
      if (event.name === "activelayout") seat.named = event.parse(2)[0]
      devices.running = true
    }
  }

  onWantedChanged: if (wanted) devices.running = true

  // Asked for while it runs, it runs once more after.
  Process {
    id: devices
    command: ["hyprctl", "-j", "devices"]
    stdout: StdioCollector {
      onStreamFinished: seat.take(text)
    }
  }
}
