import QtQuick
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// One app in a list: a click, or Return with the cursor on it, opens its
// page.
Item {
  id: tile

  property var app: null
  property var store: null
  // The keyboard is at it.
  property bool hasCursor: false
  property string note: ""
  readonly property var st: store && app ? store.statusOf(app) : ({ action: "get", progress: -1, text: "", error: "" })

  implicitHeight: Math.max(Style.space(68), words.implicitHeight + Style.space(20))

  Accessible.role: Accessible.Button
  Accessible.name: app ? app.name : ""
  Accessible.description: app ? app.summary || "" : ""
  Accessible.focused: hasCursor
  Accessible.onPressAction: store.show(app)

  CursorSurface {
    anchors.fill: parent
    anchors.margins: Style.space(2)
    hasCursor: tile.hasCursor || hover.hovered
  }

  HoverHandler {
    id: hover
    cursorShape: Qt.PointingHandCursor
  }
  TapHandler { onTapped: tile.store.show(tile.app) }

  AppIcon {
    id: icon
    anchors.left: parent.left
    anchors.leftMargin: Style.space(10)
    anchors.verticalCenter: parent.verticalCenter
    app: tile.app
    size: Style.space(44)
  }

  Column {
    id: words
    anchors.left: icon.right
    anchors.leftMargin: Style.space(12)
    anchors.right: action.left
    anchors.rightMargin: Style.space(12)
    anchors.verticalCenter: parent.verticalCenter
    spacing: Style.space(4)

    Text {
      width: parent.width
      text: tile.app ? tile.app.name : ""
      color: Commons.Color.foreground
      font.family: Style.font.family
      font.pixelSize: Style.font.body
      font.bold: true
      elide: Text.ElideRight
      textFormat: Text.PlainText
    }
    Caption {
      width: parent.width
      visible: tile.st.action !== "busy"
      text: tile.st.error || tile.note || (tile.app ? tile.app.summary || "" : "")
      color: tile.st.error ? warning() : quiet
      // Why an install failed ends with what to do about it.
      wrapMode: tile.st.error ? Text.WordWrap : Text.NoWrap
      elide: Text.ElideRight
      maximumLineCount: 2
    }
    ProgressLine {
      visible: tile.st.action === "busy"
      width: parent.width
      fraction: tile.st.progress
    }
  }

  AppAction {
    id: action
    anchors.right: parent.right
    anchors.rightMargin: Style.space(10)
    anchors.verticalCenter: parent.verticalCenter
    app: tile.app
    store: tile.store
  }
}
