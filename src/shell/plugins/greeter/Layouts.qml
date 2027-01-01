import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io

// The keyboard layouts of who logs in, or the computer's (the login screen's
// Hyprland settings name them) for who has none of their own, and which one the
// keys type now, also when a key switched it.
Scope {
  id: layouts

  readonly property var computers: ({
    layout: Quickshell.env("NOVA_GREETER_LAYOUTS") || "",
    variant: Quickshell.env("NOVA_GREETER_VARIANTS") || "",
    options: Quickshell.env("NOVA_GREETER_OPTIONS") || ""
  })
  property var keyboard: computers
  readonly property var codes: keyboard.layout.split(",").filter(code => code !== "")
  property int at: 0
  readonly property string label: codes.length > 1 ? codes[at].toUpperCase() : ""

  function pick(theirs, index) {
    at = 0
    keyboard = theirs || computers
    if (index > 0 && index < codes.length) at = index
    tell()
  }

  function next() {
    at = (at + 1) % codes.length
    tell()
  }

  // What Hyprland has: its settings, and which of the layouts is in use.
  property string told: words(computers, 0)

  function words(its, index) {
    return JSON.stringify([`hl.config({ input = { kb_layout = "${its.layout}", kb_variant = "${its.variant}", kb_options = "${its.options}" } })`, String(index)])
  }

  // One change after the other, so that of two quick ones the last stays.
  function tell() {
    const now = words(keyboard, at)
    if (hyprland.running || now === told) return
    told = now
    hyprland.command = ["sh", "-c", 'hyprctl eval "$1"; hyprctl switchxkblayout all "$2"', "sh"].concat(JSON.parse(now))
    hyprland.running = true
  }

  function take(answer) {
    if (hyprland.running) return
    try {
      const keyboards = JSON.parse(answer).keyboards
      const index = (keyboards.find(keyboard => keyboard.main) || keyboards[0]).active_layout_index
      if (index < 0 || index >= codes.length) return
      at = index
      told = words(keyboard, at)
    } catch (e) {
    }
  }

  Process {
    id: hyprland
    onExited: layouts.tell()
  }

  Connections {
    target: Hyprland
    enabled: layouts.codes.length > 1
    function onRawEvent(event) {
      if (event.name === "activelayout") devices.running = true
    }
  }

  Process {
    id: devices
    command: ["hyprctl", "-j", "devices"]
    stdout: StdioCollector {
      onStreamFinished: layouts.take(text)
    }
  }
}
