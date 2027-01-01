import QtQuick
import qs.Commons
import qs.Ui

// A user's widget showing what a command prints (CommandRun): a line of
// text, or of JSON as Waybar takes it, {"text", "tooltip", "class"}, a class
// of "active" in the bar's urgent colour. A click runs onClick, onMiddleClick
// or onRightClick.
BarWidget {
  id: widget

  readonly property string line: bar?.printed[widgetKey] ?? ""
  property string widgetKey: ""
  readonly property var said: {
    const json = Util.parseModuleJson(line)
    return json !== null && typeof json === "object" ? json : { text: line.trim() }
  }

  implicitWidth: button.visible ? button.implicitWidth : 0
  implicitHeight: thickness
  visible: button.text !== ""

  BarButton {
    id: button
    anchors.fill: parent
    bar: widget.bar
    text: String(widget.said.text ?? "")
    tip: String(widget.said.tooltip ?? widget.setting("tooltip", ""))
    urgent: [].concat(widget.said.class ?? []).includes("active")
    onClicked: which => widget.bar.run(widget.setting(
      which === Qt.RightButton ? "onRightClick" : which === Qt.MiddleButton ? "onMiddleClick" : "onClick", ""))
  }
}
