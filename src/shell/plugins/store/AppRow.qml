import QtQuick
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// An app in a list one below the other: its icon, its name, a line about it
// or how far its job is, and its buttons.
Item {
  id: row

  property var app: null
  property var store: null
  property var st: null
  property string line: ""
  default property alias controls: buttons.data

  implicitHeight: Math.max(Style.space(56), words.implicitHeight + Style.space(16), buttons.implicitHeight + Style.space(16))

  CursorSurface {
    anchors.fill: parent
    anchors.topMargin: Style.space(1)
    anchors.bottomMargin: Style.space(1)
    hasCursor: hover.hovered || row.activeFocus
  }
  HoverHandler {
    id: hover
    enabled: row.app !== null
    cursorShape: Qt.PointingHandCursor
  }
  Keys.onReturnPressed: store.show(app)
  Keys.onEnterPressed: store.show(app)
  TapHandler { onTapped: if (row.app) row.store.show(row.app) }

  AppIcon {
    id: icon
    anchors.left: parent.left
    anchors.leftMargin: Style.space(10)
    anchors.verticalCenter: parent.verticalCenter
    app: row.app
    size: Style.space(36)
  }

  Column {
    id: words
    anchors.left: icon.right
    anchors.leftMargin: Style.space(12)
    anchors.right: buttons.left
    anchors.rightMargin: Style.space(12)
    anchors.verticalCenter: parent.verticalCenter
    spacing: Style.space(4)

    Text {
      width: parent.width
      text: row.app ? row.app.name : ""
      color: Commons.Color.foreground
      font.family: Style.font.family
      font.pixelSize: Style.font.body
      font.bold: true
      elide: Text.ElideRight
      textFormat: Text.PlainText
    }
    Caption {
      width: parent.width
      visible: row.st.action !== "busy"
      text: row.st.error || row.line
      color: row.st.error ? Commons.Color.urgent : quiet
      wrapMode: row.st.error ? Text.WordWrap : Text.NoWrap
      elide: Text.ElideRight
      maximumLineCount: 2
    }
    ProgressLine {
      visible: row.st.action === "busy"
      width: Math.min(parent.width, Style.space(240))
      fraction: row.st.progress
    }
  }

  Row {
    id: buttons
    anchors.right: parent.right
    anchors.rightMargin: Style.space(10)
    anchors.verticalCenter: parent.verticalCenter
    spacing: Style.space(8)
  }
}
