import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io

// The computer's keyboard layouts (the login screen's Hyprland settings name
// them), and which one the keys type now, also when a key switched it.
Scope {
  id: layouts

  readonly property var codes: (Quickshell.env("NOVA_GREETER_LAYOUTS") || "").split(",").filter(code => code !== "")
  property int at: 0
  readonly property string label: codes.length > 1 ? codes[at].toUpperCase() : ""

  function use(index) {
    if (codes.length < 2 || index < 0 || index >= codes.length) return
    at = index
    Quickshell.execDetached(["hyprctl", "switchxkblayout", "all", String(index)])
  }

  function next() { use((at + 1) % codes.length) }

  function take(answer) {
    try {
      const keyboards = JSON.parse(answer).keyboards
      const index = (keyboards.find(keyboard => keyboard.main) || keyboards[0]).active_layout_index
      if (index >= 0 && index < codes.length) at = index
    } catch (e) {
    }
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
