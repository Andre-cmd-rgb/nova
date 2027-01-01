import QtQuick
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "../audio/menu"
import "Rows.js" as Rows

// A row of the network and the Bluetooth menu: an icon, a name, and at the
// right what is going on with it, or with nothing to say what a click does
// (<hint>), while the row is lit. At the end is a quiet <mark>, or while it is
// lit a small button (<action>, a glyph). It is as tall whatever it says, so
// that the rows below it stay where they are; what it opens (a prompt) goes
// under it.
//
// The <menu>'s cursor, a RowCursor, lights it, at <place>, or its button while
// that is <aside>. The keys scroll it into view.
Column {
  id: row

  required property QuickMenu menu
  required property string place

  property string icon: ""
  property string title: ""
  readonly property string label: Rows.line(title)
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
  readonly property real indent: Style.space(36)
  readonly property var cursor: menu.cursor
  readonly property bool lit: cursor.on(place)
  readonly property color _ink: Commons.Color.popups.text
  readonly property color _quiet: Commons.Color.quieter(_ink, Commons.Color.popups.background, 0.71)

  signal clicked()
  signal acted()

  function _show() {
    menu.reveal(row)
  }

  onLitChanged: if (lit && !cursor.led) _show()
  onHeightChanged: if (open || detail !== "") Qt.callLater(_show)

  width: parent ? parent.width : implicitWidth
  spacing: Style.space(4)

  component Words: Text {
    anchors.verticalCenter: parent.verticalCenter
    textFormat: Text.PlainText
    elide: Text.ElideRight
    font { family: Style.font.family; pixelSize: Style.font.body }
  }

  CursorSurface {
    id: surface
    width: parent.width
    // By the font and not the name, which another script's letters make taller.
    implicitHeight: Math.max(Style.spacing.popupRowHeight, Math.ceil(line.height) + Style.space(8))
    hasCursor: row.lit && !(button.active && row.cursor.aside)
    foreground: row._ink

    Accessible.role: Accessible.Button
    Accessible.name: row.label
    Accessible.focused: hasCursor
    Accessible.description: [row.status, row.hint].filter(words => words !== "").join(", ")
    Accessible.onPressAction: row.clicked()

    FontMetrics {
      id: line
      font: name.font
    }

    HoverHandler {
      id: hand
      onPointChanged: if (hovered) row.cursor.follow(row.place, surface, point.position, row.action !== "" && point.position.x >= tail.x)
    }

    MouseArea {
      anchors.fill: parent
      cursorShape: Qt.PointingHandCursor
      onClicked: row.clicked()
    }

    CentredGlyph {
      x: Style.space(6)
      width: Style.space(22)
      height: parent.height
      text: row.icon
      color: row.faint ? row._quiet : row._ink
      fontSize: Style.font.title
    }

    Words {
      id: name
      anchors { left: parent.left; leftMargin: row.indent; right: saying.left; rightMargin: Style.space(8) }
      // A Hebrew or an Arabic name begins where the others do.
      horizontalAlignment: Text.AlignLeft
      text: row.label
      color: row.faint ? row._quiet : row._ink
      font.bold: row.current
    }

    Words {
      id: saying
      anchors { right: tail.left; rightMargin: text !== "" ? Style.space(8) : 0 }
      width: Math.min(implicitWidth, Math.round(parent.width * 0.5))
      text: row.status || (row.lit ? row.hint : "")
      color: row.failed ? Commons.Color.urgent : row._quiet
      font.pixelSize: Style.font.bodySmall
    }

    Item {
      id: tail
      anchors { right: parent.right; rightMargin: Style.space(6) }
      width: Style.space(16)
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
        active: row.action !== "" && row.lit
        sourceComponent: PanelActionButton {
          iconText: row.action
          tooltipText: row.actionName
          foreground: row._ink
          hasCursor: row.cursor.aside
          onClicked: row.acted()
          Accessible.role: Accessible.Button
          Accessible.name: row.actionName + " " + row.label
        }
      }
    }
  }

  Text {
    visible: text !== ""
    x: row.indent
    width: parent.width - x - Style.space(6)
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
