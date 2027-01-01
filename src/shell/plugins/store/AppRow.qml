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
  // What there is beside the icon; the buttons go under the words where they
  // would leave too little of it for a name.
  readonly property real room: width - words.x - icon.x
  readonly property bool under: buttons.implicitWidth > room - Style.space(160)

  implicitHeight: Math.max(Style.space(56), Style.space(16)
    + (under ? words.implicitHeight + Style.space(8) + buttons.implicitHeight : Math.max(words.implicitHeight, buttons.implicitHeight)))

  Accessible.role: Accessible.ListItem
  Accessible.name: app ? app.name : ""
  Accessible.description: line
  Accessible.onPressAction: store.show(app)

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
    x: Style.space(10)
    anchors.verticalCenter: words.verticalCenter
    app: row.app
    size: Style.space(36)
  }

  Column {
    id: words
    x: icon.x + icon.width + Style.space(12)
    y: row.under ? Style.space(8) : Math.round((row.height - height) / 2)
    width: row.room - (row.under || buttons.implicitWidth === 0 ? 0 : buttons.implicitWidth + Style.space(12))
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
      color: row.st.error ? warning() : quiet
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
    x: row.under ? words.x : row.width - icon.x - width
    y: row.under ? words.y + words.height + Style.space(8) : Math.round((row.height - height) / 2)
    spacing: Style.space(8)
  }
}
