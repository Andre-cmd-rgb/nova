import QtQuick
import Quickshell
import Quickshell.Wayland

// Two windows on each screen that keep Qt's animations on a clock of their
// own. Qt's threaded render loop advances every animation of the shell, and
// its timers with them while an animation runs, in the frames of its one
// window shown to the compositor when only one is shown, and with a timer of
// its own when more are (QSGThreadedRenderLoop::startOrStopAnimationTimer).
// A still window (Ui/DrawOnChange) draws no frame, so with it alone shown
// (the bar faded under a fullscreen window) every animation and timer of the
// shell stopped. These two windows count as shown and never draw: a pixel
// each, clear, in the background layer, with no input and no keyboard, their
// updates off once their first frame is on screen, so they never ask for a
// frame and never stop being shown. Two, so that even with every other
// window hidden (the background while the lock comes up, or once it drew
// with nothing on screen, as under a fullscreen window the compositor shows
// on its own) one of them is never the only one.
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
