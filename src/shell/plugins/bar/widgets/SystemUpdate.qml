import QtQuick
import qs.Commons
import qs.Ui

// How many updates wait, and nothing while none does. A click opens
// Settings on Software update.
BarWidget {
  id: widget
  widgetId: "nova.system-update"
  sharedId: "nova.system-update"

  readonly property int count: shared?.count ?? 0
  readonly property int gap: Style.space(3)

  visible: count > 0
  implicitWidth: glyph.width + gap + number.implicitWidth + 2 * Style.space(6)
  implicitHeight: thickness

  BarButton {
    id: button
    anchors.fill: parent
    bar: widget.bar
    hasContent: widget.count > 0
    tip: widget.shared?.words ?? ""

    Accessible.role: Accessible.Button
    Accessible.name: tip

    onClicked: widget.bar.run("nova-settings updates")

    Row {
      anchors.centerIn: parent
      spacing: widget.gap

      CentredGlyph {
        id: glyph
        width: Style.font.body
        height: number.height
        text: "\uf021"
        fontFamily: button.fontFamily
        fontSize: Style.font.caption
        color: button.ink
      }

      Text {
        id: number
        text: String(widget.count)
        textFormat: Text.PlainText
        renderType: Text.NativeRendering
        color: button.ink
        font { family: button.fontFamily; pixelSize: button.fontSize }
      }
    }
  }
}
