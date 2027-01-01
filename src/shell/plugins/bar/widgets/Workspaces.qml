import QtQuick
import Quickshell
import Quickshell.Hyprland
import qs.Commons
import qs.Ui

// Hyprland's workspaces 1 to 10: 1 to 5 always, the others while they
// exist, 10 as 0, as its key is. The one this screen shows is a dot, one with
// no windows is faint, and one that asks for attention is in the urgent
// colour. A click goes to it.
BarWidget {
  id: widget
  widgetId: "nova.workspaces"

  // A test hands its own.
  property var hyprland: Hyprland
  readonly property string screenName: QsWindow.window?.screen?.name ?? ""
  readonly property var shown: hyprland.monitors.values.find(monitor => monitor.name === screenName)?.activeWorkspace
    ?? hyprland.focusedWorkspace

  // Room after the last one, before the next widget.
  implicitWidth: buttons.implicitWidth + Style.space(4)
  implicitHeight: thickness

  Row {
    id: buttons

    Repeater {
      model: 10

      BarButton {
        required property int index
        readonly property int number: index + 1
        readonly property var workspace: widget.hyprland.workspaces.values.find(workspace => workspace.id === number) ?? null
        readonly property bool current: widget.shown?.id === number

        bar: widget.bar
        visible: number <= 5 || workspace !== null
        text: current ? "\u{F14FB}" : String(number % 10)
        urgent: !current && workspace?.urgent === true
        opacity: current || urgent || workspace?.toplevels.values.length > 0 ? 1 : Style.disabledOpacity
        implicitWidth: Style.space(21)

        Accessible.role: Accessible.Button
        Accessible.name: "Workspace " + number + (current ? ", shown" : "")

        onClicked: widget.hyprland.dispatch("hl.dsp.focus({ workspace = \"" + number + "\" })")
      }
    }
  }
}
