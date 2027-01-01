import QtQuick
import Quickshell.Io

// What a command can ask of the widgets on the bar. A call reaches one copy
// of the widget (Bar.reached), as what it switches is shared by them all;
// its panel opens with `nova-shell shell toggle <id>`.
Item {
  id: ipc

  required property var bar

  function ask(id, method, args) {
    const widget = bar.reached(id)
    return typeof widget?.[method] === "function" ? widget[method].apply(widget, args || []) : ""
  }

  component Target: IpcHandler {
    enabled: ipc.bar.copiesOf(target).length > 0
  }

  Target {
    target: "nova.bluetooth"
    function toggleBluetooth(): void { ipc.ask(target, "toggleBluetooth") }
  }

  Target {
    target: "nova.network"
    function toggleNetwork(): void { ipc.ask(target, "toggleNetwork") }
  }

  Target {
    target: "nova.power"
    function togglePercentage(): void { ipc.ask(target, "togglePercentage") }
  }

  Target {
    target: "nova.monitor"
    function brightness(percent: string): string { return ipc.ask(target, "brightnessIpc", [percent]) }
    function state(): string { return ipc.ask(target, "stateIpc") }
  }

  // The time zone changed: each copy has a clock of its own.
  Target {
    target: "nova.clock"
    function refresh(): void { ipc.bar.copiesOf(target).forEach(clock => clock.refresh()) }
  }
}
