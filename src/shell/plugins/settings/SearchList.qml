import QtQuick
import qs.Commons
import qs.Commons as Commons

// What Settings' search found, in the sidebar under the field: each page
// with something on it, drawn as the sidebar draws a page, and under it
// what was found there, a line each, with a quieter line under one that
// needs it (which of two of one name; the option that matched). The
// cursor's row is lit as the page shown is in the sidebar; a click picks a
// row. With nothing found, one line says so.
ListView {
  id: list

  // SettingsSearch.find()'s rows, and the one the cursor is on.
  property var rows: []
  property int cursor: -1

  signal picked(int index)

  model: rows
  currentIndex: cursor
  boundsBehavior: Flickable.StopAtBounds
  clip: true
  spacing: Style.space(2)
  onCursorChanged: if (cursor >= 0 && cursor < count) positionViewAtIndex(cursor, ListView.Contain)

  delegate: Item {
    id: row

    required property var modelData
    required property int index
    readonly property bool page: modelData.kind === "page"
    readonly property bool lit: index === list.cursor
    // A page after the first starts a group, as in the sidebar.
    readonly property real gap: page && index > 0 ? Style.space(14) : 0

    width: ListView.view.width
    height: gap + face.height

    Rectangle {
      id: face
      anchors.left: parent.left
      anchors.right: parent.right
      anchors.bottom: parent.bottom
      height: Math.max(Style.space(row.page ? 32 : 28), words.implicitHeight + Style.space(8))
      radius: Style.cornerRadius
      color: row.lit ? Style.selectedFill : (hover.hovered ? Style.hoverFill : "transparent")

      HoverHandler { id: hover }
      TapHandler { onTapped: list.picked(row.index) }

      Text {
        anchors.left: parent.left
        anchors.leftMargin: Style.space(10)
        anchors.verticalCenter: parent.verticalCenter
        width: Style.space(18)
        visible: row.page
        textFormat: Text.PlainText
        text: row.modelData.icon
        color: row.lit ? Commons.Color.accent : Commons.Color.foreground
        font.family: Style.font.family
        font.pixelSize: Style.font.icon
        horizontalAlignment: Text.AlignHCenter
      }

      Column {
        id: words
        anchors.left: parent.left
        anchors.leftMargin: Style.space(38)
        anchors.right: parent.right
        anchors.rightMargin: Style.space(8)
        anchors.verticalCenter: parent.verticalCenter
        spacing: Style.space(1)

        // A long label takes two lines rather than lose its end.
        Text {
          width: parent.width
          textFormat: Text.PlainText
          text: row.modelData.label
          wrapMode: Text.Wrap
          maximumLineCount: 2
          elide: Text.ElideRight
          color: Commons.Color.foreground
          font.family: Style.font.family
          font.pixelSize: Style.font.body
          font.bold: row.page && row.lit
        }

        Caption {
          width: parent.width
          visible: text !== ""
          text: row.modelData.hint
          wrapMode: Text.NoWrap
          elide: Text.ElideRight
        }
      }
    }
  }

  Text {
    x: Style.space(10)
    y: Style.space(6)
    width: list.width - Style.space(20)
    visible: list.count === 0
    text: "No results"
    textFormat: Text.PlainText
    wrapMode: Text.WordWrap
    color: Commons.Color.quieter(Commons.Color.foreground, Commons.Color.background, 0.6)
    font.family: Style.font.family
    font.pixelSize: Style.font.body
  }
}
