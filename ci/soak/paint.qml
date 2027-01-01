// The desktop in a colour nothing of Nova's has, so that a picture tells
// whether it can be seen (eye.py): a layer on every screen, and a window.
import Quickshell
import Quickshell.Wayland

ShellRoot {
  Variants {
    model: Quickshell.screens
    PanelWindow {
      required property var modelData
      screen: modelData
      color: "#ff00ff"
      anchors { top: true; right: true; bottom: true; left: true }
      exclusionMode: ExclusionMode.Ignore
      WlrLayershell.layer: WlrLayer.Bottom
      WlrLayershell.namespace: "soak-paint"
    }
  }

  FloatingWindow {
    title: "Soak"
    color: "#ff00ff"
    implicitWidth: 900
    implicitHeight: 600
  }
}
