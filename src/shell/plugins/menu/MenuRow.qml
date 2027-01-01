import QtQuick
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// A row of the menu's list, and of the clipboard's: its glyph, its app's icon
// or its picture, its label with the line under it, and at its end a › where it
// opens a menu, a ✓ where it is the one chosen, a switch, or a <note>. The
// pointer moving onto it takes the cursor.
BorderSurface {
  id: row

  // One line of text, where it would be in the menu's font: the letters of
  // another, as Arabic has, may be far taller, and would push the rest about.
  component Line: Item {
    id: line
    property string text
    property color color
    property int size
    property int weight: Font.Normal

    width: parent.width
    height: Math.ceil(measures.height)

    FontMetrics {
      id: measures
      font: words.font
    }

    Text {
      id: words
      width: parent.width
      y: Math.round(measures.ascent - baselineOffset)
      textFormat: Text.PlainText
      text: line.text
      color: line.color
      font.family: row.look.font
      font.pixelSize: line.size
      font.weight: line.weight
      elide: row.kind === "file" ? Text.ElideMiddle : Text.ElideRight
    }
  }

  required property var menu
  required property var look
  required property int index
  required property string kind
  required property string glyph
  // An app's icon by its name, or the URL of a picture copied.
  required property string appIcon
  required property string label
  required property string line
  required property string mark
  property string note: ""

  readonly property bool lit: index === menu.cursor
  readonly property color inkNow: lit ? look.cursorInk : look.ink
  readonly property color quietInk: Commons.Color.quieter(inkNow, lit ? look.cursorPaper : look.paper, 0.6)
  readonly property bool app: kind === "app" || kind === "window" && appIcon !== ""
  readonly property bool pictured: glyph !== "" || app

  width: ListView.view ? ListView.view.width : 0
  height: line ? look.tallRowHeight : look.rowHeight
  radius: look.radius
  color: lit ? look.cursorPaper : "transparent"
  frame: lit ? look.cursorFrame : Border.none()

  Accessible.role: Accessible.ListItem
  Accessible.name: label
  Accessible.description: mark === "on" ? "On" : mark === "off" ? "Off" : mark === "check" ? "Chosen" : note || line
  Accessible.focusable: true
  Accessible.focused: lit
  Accessible.onPressAction: menu.take(index)

  Item {
    id: picture
    visible: row.pictured
    x: row.look.inset
    anchors.verticalCenter: parent.verticalCenter
    width: row.look.glyphSize
    height: width

    CentredGlyph {
      anchors.fill: parent
      visible: !row.app && icon.status !== Image.Ready
      text: row.glyph
      color: row.inkNow
      fontFamily: row.look.font
      fontSize: Style.font.iconLarge
    }

    Image {
      id: icon
      anchors.fill: parent
      visible: status === Image.Ready
      fillMode: row.app ? Image.PreserveAspectFit : Image.PreserveAspectCrop
      // Decoded at the screen's pixels: smaller is blurred on a HiDPI screen.
      sourceSize.width: width * Screen.devicePixelRatio
      sourceSize.height: height * Screen.devicePixelRatio
      // picture-paths: an app's icon by its desktop entry (MenuApps), which
      // a package, Flatpak (which checks the name) or the user's own programs
      // wrote: one that can write it runs as the user already
      source: !row.appIcon ? "" : !row.app ? Pictures.safe(row.appIcon, "", { thumb: width * 2 * Screen.devicePixelRatio }) : row.menu.apps ? row.menu.apps.iconSource(row.appIcon) : ""
      asynchronous: Util.loadsAsync(source)
    }

    // An app without an icon, as the App Center shows it; not while the icon
    // loads, or a row would flash the tile as it scrolls in.
    InitialTile {
      anchors.fill: parent
      visible: row.app && icon.status !== Image.Ready && icon.status !== Image.Loading
      name: row.label
    }
  }

  Column {
    anchors.left: parent.left
    anchors.leftMargin: row.look.inset + (row.pictured ? row.look.glyphSize + row.look.glyphGap : 0)
    anchors.right: end.left
    anchors.rightMargin: end.width > 0 ? row.look.glyphGap : 0
    anchors.verticalCenter: parent.verticalCenter
    spacing: row.look.lineGap

    Line {
      text: row.label
      color: row.inkNow
      size: Style.font.heading
      weight: Font.Medium
    }

    Line {
      visible: row.line !== ""
      text: row.line
      color: row.quietInk
      size: Style.font.body
    }
  }

  Item {
    id: end
    anchors.right: parent.right
    anchors.rightMargin: row.look.inset
    anchors.verticalCenter: parent.verticalCenter
    width: row.note ? words.implicitWidth : row.mark === "" ? 0 : toggle.active ? toggle.width : row.look.glyphSize
    height: row.look.glyphSize

    CentredGlyph {
      id: sign
      anchors.fill: parent
      visible: row.mark === "more" || row.mark === "check"
      text: row.mark === "check" ? "\u{F012C}" : "\u{F0142}"
      color: row.mark === "check" ? row.inkNow : row.quietInk
      fontFamily: row.look.font
      fontSize: Style.font.iconLarge
    }

    Text {
      id: words
      anchors.verticalCenter: parent.verticalCenter
      textFormat: Text.PlainText
      text: row.note
      color: row.quietInk
      font.family: row.look.font
      font.pixelSize: Style.font.body
    }

    Loader {
      id: toggle
      anchors.verticalCenter: parent.verticalCenter
      active: row.mark === "on" || row.mark === "off"
      sourceComponent: ToggleSwitch {
        checked: row.mark === "on"
        pressable: false
        size: Style.space(20)
        foreground: row.inkNow
      }
    }
  }

  MouseArea {
    id: pointer
    anchors.fill: parent
    hoverEnabled: true
    cursorShape: Qt.PointingHandCursor
    onEntered: row.menu.pointAt(row.index, row, { x: pointer.mouseX, y: pointer.mouseY })
    onPositionChanged: mouse => row.menu.pointAt(row.index, row, mouse)
    onClicked: {
      row.menu.cursor = row.index
      row.menu.take(row.index, true)
    }
  }
}
