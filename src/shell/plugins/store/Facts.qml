import QtQuick
import qs.Commons
import qs.Commons as Commons

// What one should know before getting an app, side by side: where it comes
// from, how large it is, what it may reach, on what terms.
Grid {
  id: strip

  // Model.facts'
  property var facts: []
  readonly property int across: Math.max(1, Math.min(facts.length, Math.floor(width / Style.space(150))))

  visible: facts.length > 0
  // Never three and one under them.
  columns: across === 3 && facts.length === 4 ? 2 : across
  rowSpacing: Style.space(16)

  Repeater {
    model: strip.facts
    delegate: Item {
      id: fact
      required property var modelData
      required property int index
      readonly property bool first: index % strip.columns === 0
      width: Math.floor(strip.width / strip.columns)
      height: words.implicitHeight

      Accessible.role: Accessible.StaticText
      Accessible.name: modelData.label + ": " + [modelData.value, modelData.detail].filter(Boolean).join(", ")

      Rectangle {
        visible: !fact.first
        width: 1
        height: value.y + value.height
        color: Qt.alpha(Commons.Color.foreground, 0.12)
      }
      Column {
        id: words
        anchors.left: parent.left
        anchors.leftMargin: fact.first ? 0 : Style.space(16)
        anchors.right: parent.right
        anchors.rightMargin: Style.space(12)
        spacing: Style.space(4)

        Caption {
          width: parent.width
          text: fact.modelData.label
        }
        Text {
          id: value
          width: parent.width
          text: fact.modelData.value
          color: fact.modelData.warn ? Commons.Color.urgent : Commons.Color.foreground
          font.family: Style.font.family
          font.pixelSize: Style.font.heading
          font.bold: true
          elide: Text.ElideRight
          textFormat: Text.PlainText
        }
        Caption {
          width: parent.width
          visible: text !== ""
          text: fact.modelData.detail
          maximumLineCount: 3
          elide: Text.ElideRight
        }
      }
    }
  }
}
