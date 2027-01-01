import QtQuick
import Quickshell
import Quickshell.Wayland

// Two clear pixels on each screen that keep Qt's animations and timers running.
// With one window shown, Qt's threaded render loop advances them in that
// window's frames, and a still window (Ui/DrawOnChange) draws none. These count
// as shown and never draw. Two, so that with every other window hidden neither
// is the only one.
Scope {
  id: clock

  component Tick: PanelWindow {
    id: tick

    implicitWidth: 1
    implicitHeight: 1
    anchors { top: true; left: true }
    color: "transparent"
    mask: Region { }
    exclusionMode: ExclusionMode.Ignore
    WlrLayershell.layer: WlrLayer.Background
    WlrLayershell.namespace: "nova-animation-clock"
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

    Item {
      id: inside
      readonly property var backing: Window.window
      onBackingChanged: tick.updatesEnabled = true
    }

    Connections {
      target: inside.backing
      function onFrameSwapped() { tick.updatesEnabled = false }
    }
  }

  Variants {
    model: Quickshell.screens

    Scope {
      id: pair
      required property ShellScreen modelData

      Tick { screen: pair.modelData }
      Tick { screen: pair.modelData }
    }
  }
}
