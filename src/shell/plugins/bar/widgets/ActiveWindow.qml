import QtQuick
import Quickshell.Wayland
import qs.Commons
import qs.Ui

// The focused window's title, or its app's id when it has none, cut short
// past the entry's maxWidth (280 px when it names none) or the room there
// is, and then whole in the tooltip. A click brings the window forward, a
// middle click closes it.
BarWidget {
  id: widget
  widgetId: "nova.active-window"

  property var window: ToplevelManager.activeToplevel
  // On one line, whatever the app puts in it.
  readonly property string title: String(window?.title || window?.appId || "").slice(0, 400).replace(/\s+/g, " ").trim()
  readonly property real leastWidth: Style.space(64)
  readonly property int inset: Style.space(8)

  visible: title !== ""
  implicitWidth: Math.min(Number(setting("maxWidth", 280)) || 280, words.implicitWidth) + 2 * inset
  implicitHeight: thickness

  BarButton {
    id: button
    anchors.fill: parent
    bar: widget.bar
    hasContent: widget.title !== ""
    tip: words.truncated ? widget.title : ""

    Accessible.name: widget.title

    onClicked: which => {
      if (which === Qt.LeftButton) widget.window?.activate()
      else if (which === Qt.MiddleButton) widget.window?.close()
    }

    Text {
      id: words
      x: widget.inset
      width: button.width - 2 * x
      anchors.verticalCenter: parent.verticalCenter
      text: widget.title
      textFormat: Text.PlainText
      renderType: Text.NativeRendering
      elide: Text.ElideRight
      maximumLineCount: 1
      color: button.ink
      font { family: button.fontFamily; pixelSize: button.fontSize }
    }
  }
}
