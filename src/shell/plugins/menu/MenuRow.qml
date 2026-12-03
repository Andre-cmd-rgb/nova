import QtQuick
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// A row of the menu's list: its glyph or app icon, its label with the line
// under it, and a › on one that opens a menu. The pointer moving onto it
// takes the cursor; a click does what it is for.
BorderSurface {
  id: row

  required property var menu
  required property var look
  required property int index
  required property string kind
  required property string glyph
  required property string appIcon
  required property string label
  required property string line

  readonly property bool lit: index === menu.cursor
  readonly property color inkNow: lit ? look.cursorInk : look.ink
  readonly property color paperNow: lit ? look.cursorPaper : look.paper
  // The glyph, the icon and the › stand on the middle of the label's line.
  readonly property real labelMiddle: lines.y + name.y + name.height / 2

  width: ListView.view.width
  height: line ? look.tallRowHeight : look.rowHeight
  radius: look.radius
  color: lit ? look.cursorPaper : "transparent"
  frame: lit ? look.cursorFrame : Border.none()

  Text {
    id: glyph
    visible: row.glyph !== "" && row.kind !== "app"
    x: row.look.cursorLeft + row.look.glyphInset
    y: row.labelMiddle - height / 2
    width: row.look.glyphColumn
    textFormat: Text.PlainText
    text: row.glyph
    color: row.inkNow
    font.family: row.look.font
    font.pixelSize: Style.font.iconLarge
    horizontalAlignment: Text.AlignHCenter
    verticalAlignment: Text.AlignVCenter
  }

  Image {
    id: appIcon
    visible: row.kind === "app" && status === Image.Ready
    x: glyph.x + (row.look.glyphColumn - width) / 2
    y: row.labelMiddle - height / 2
    width: Style.font.iconLarge
    height: width
    fillMode: Image.PreserveAspectFit
    // Decoded at the screen's pixels: one decoded at the logical size is
    // blurred when scaled up on a HiDPI screen.
    sourceSize.width: width * Screen.devicePixelRatio
    sourceSize.height: height * Screen.devicePixelRatio
    source: row.kind === "app" && row.menu.apps ? row.menu.apps.iconSource(row.appIcon) : ""
    asynchronous: true
  }

  // An app with no icon, or one that will not draw: its initial on a tile,
  // as the App Center shows it (store/AppIcon.qml). Not while the icon is
  // still loading, so that a row does not flash the tile as it scrolls in.
  Rectangle {
    visible: row.kind === "app" && appIcon.status !== Image.Ready && appIcon.status !== Image.Loading
    x: appIcon.x + appIcon.width * 0.06
    y: appIcon.y + appIcon.height * 0.06
    width: appIcon.width * 0.88
    height: width
    radius: width * 0.22
    color: Qt.alpha(Commons.Color.foreground, 0.08)

    Text {
      anchors.centerIn: parent
      text: row.label.charAt(0).toUpperCase()
      color: Commons.Color.quieter(Commons.Color.foreground, Commons.Color.background, 0.7)
      font.family: Style.font.family
      font.pixelSize: Math.round(appIcon.width * 0.42)
      font.bold: true
      textFormat: Text.PlainText
    }
  }

  Column {
    id: lines
    readonly property bool afterGlyph: row.glyph !== "" || row.kind === "app"
    anchors.left: parent.left
    anchors.leftMargin: afterGlyph ? glyph.x + row.look.glyphColumn + row.look.glyphGap : row.look.cursorLeft + row.look.bareInset
    anchors.right: chevron.left
    anchors.rightMargin: row.look.glyphGap
    anchors.verticalCenter: parent.verticalCenter
    spacing: row.look.lineGap

    Text {
      id: name
      width: parent.width
      textFormat: Text.PlainText
      text: row.label
      color: row.inkNow
      font.family: row.look.font
      font.pixelSize: Style.font.heading
      font.weight: Font.Medium
      elide: Text.ElideRight
    }

    Text {
      width: parent.width
      visible: row.line !== ""
      textFormat: Text.PlainText
      text: row.line
      color: Commons.Color.quieter(row.look.ink, row.paperNow, 0.52)
      font.family: row.look.font
      font.pixelSize: Style.font.bodySmall
      elide: Text.ElideRight
    }
  }

  Text {
    id: chevron
    visible: row.kind === "menu"
    anchors.right: parent.right
    anchors.rightMargin: row.look.cursorRight + row.look.glyphInset
    y: row.labelMiddle - height / 2
    width: row.look.chevronWidth
    textFormat: Text.PlainText
    text: "›"
    color: Commons.Color.quieter(row.inkNow, row.paperNow, 0.36)
    font.family: row.look.font
    font.pixelSize: Style.font.heading
  }

  MouseArea {
    id: pointer
    anchors.fill: parent
    hoverEnabled: true
    cursorShape: Qt.PointingHandCursor
    onEntered: row.menu.pointAt(row.index, row, { x: pointer.mouseX, y: pointer.mouseY })
    onPositionChanged: function(mouse) { row.menu.pointAt(row.index, row, mouse) }
    onClicked: {
      row.menu.cursor = row.index
      row.menu.take(row.index, true)
    }
  }
}
