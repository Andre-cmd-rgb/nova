import QtQuick
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// A row of the network and the Bluetooth menu: an icon, a name, and at the
// right what is going on with it, or with nothing to say what a click does
// (<hint>), while the row is lit. At the end is a quiet <mark>, or while it is
// lit a small button (<action>, a glyph). It is as tall whatever it says, so
// that the rows below it stay where they are; what it opens (a prompt) goes
// under it.
//
// The menu's <cursor> lights it, at <stop>, and the pointer moves that here.
Column {
  id: row

  required property var cursor
  required property string stop
  property color ink: Commons.Color.popups.text

  property string icon: ""
  property string title: ""
  property string status: ""
  property string hint: ""
  property bool failed: false
  // More on a failure, a line or two under the row.
  property string detail: ""
  // In use, and drawn so; or out of reach, and drawn faint.
  property bool current: false
  property bool faint: false
  property string mark: ""
  property string action: ""
  property string actionName: ""
  // What is under it while it is <open>.
  property bool open: false
  property Component under: null

  // Where its words begin, and what is under it.
  readonly property real indent: Style.spacing.rowPaddingX + Style.font.iconLarge + Style.space(12)

  signal clicked()
  signal acted()

  readonly property bool _lit: cursor.shown && cursor.at === stop
  readonly property color _quiet: Commons.Color.quieter(ink, Commons.Color.popups.background, 0.67)

  spacing: Style.space(4)

  CursorSurface {
    width: parent.width
    implicitHeight: Style.space(32)
    hasCursor: row.cursor.on(row.stop)
    current: row.current
    foreground: row.ink

    Accessible.role: Accessible.Button
    Accessible.name: row.title
    Accessible.description: [row.status, row.hint].filter(words => words !== "").join(", ")
    Accessible.onPressAction: row.clicked()

    MouseArea {
      id: pointer
      anchors.fill: parent
      hoverEnabled: true
      cursorShape: Qt.PointingHandCursor
      onContainsMouseChanged: if (containsMouse) row.cursor.point(row.stop, false)
      onClicked: row.clicked()
    }

    CentredGlyph {
      x: Style.spacing.rowPaddingX
      width: Style.font.iconLarge
      height: parent.height
      text: row.icon
      color: row.current && !row.faint ? row.ink : row._quiet
      fontSize: Style.font.heading
    }

    Text {
      anchors {
        left: parent.left
        leftMargin: row.indent
        right: saying.left
        rightMargin: saying.text !== "" ? Style.space(12) : 0
        verticalCenter: parent.verticalCenter
      }
      textFormat: Text.PlainText
      text: row.title
      elide: Text.ElideRight
      color: row.faint ? row._quiet : row.ink
      font { family: Style.font.family; pixelSize: Style.font.body }
    }

    Text {
      id: saying
      anchors { right: tail.left; rightMargin: tail.width > 0 ? Style.space(4) : 0; verticalCenter: parent.verticalCenter }
      width: Math.min(implicitWidth, Math.round(parent.width * 0.5))
      textFormat: Text.PlainText
      text: row.status || (row._lit ? row.hint : "")
      elide: Text.ElideRight
      color: row.failed ? Commons.Color.urgent : row._quiet
      font { family: Style.font.family; pixelSize: Style.font.bodySmall }
    }

    // The mark's ink, and the button's, end where the words of a row without
    // one do.
    Item {
      id: tail
      readonly property bool used: row.mark !== "" || button.active
      anchors { right: parent.right; rightMargin: used ? Style.space(6) : Style.spacing.rowPaddingX }
      width: used ? Style.space(24) : 0
      height: parent.height

      CentredGlyph {
        anchors.fill: parent
        visible: !button.active
        text: row.mark
        color: row._quiet
        fontSize: Style.font.subtitle
      }

      // Made only when it is wanted: a menu has many rows.
      Loader {
        id: button
        anchors.centerIn: parent
        active: row.action !== "" && row._lit
        sourceComponent: PanelActionButton {
          iconText: row.action
          tooltipText: row.actionName
          foreground: row.ink
          hasCursor: row.cursor.onAside(row.stop)
          onHovered: on => {
            if (on) row.cursor.point(row.stop, true)
            else if (pointer.containsMouse) row.cursor.point(row.stop, false)
          }
          onClicked: row.acted()
          Accessible.role: Accessible.Button
          Accessible.name: row.actionName + " " + row.title
        }
      }
    }
  }

  Text {
    visible: text !== ""
    x: row.indent
    width: parent.width - x - Style.spacing.rowPaddingX
    bottomPadding: Style.space(4)
    textFormat: Text.PlainText
    wrapMode: Text.WordWrap
    text: row.detail
    color: row._quiet
    font { family: Style.font.family; pixelSize: Style.font.bodySmall }
  }

  // Out of the column while it is shut: a Loader is as tall as what it last
  // held.
  Loader {
    width: parent.width
    visible: active
    active: row.open
    sourceComponent: row.under
  }
}
