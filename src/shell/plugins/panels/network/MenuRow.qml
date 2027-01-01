import QtQuick
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// A row of the network and the Bluetooth menu: an icon, a name, at the right
// what is going on with it, and at the end a small button (<action>, a
// glyph) while the row is lit, or a quiet <mark> in its place. It is as tall
// whatever it says, so that the rows below it stay where they are; what it
// opens (a prompt) goes under it.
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
  property bool failed: false
  // More on a failure, a line or two under the row.
  property string detail: ""
  // In use, and drawn so; or out of reach, and drawn faint.
  property bool current: false
  property bool faint: false
  property string mark: ""
  property string action: ""
  property string actionName: ""
  // What a click does, said under the pointer.
  property string hint: ""
  // What is under it while it is <open>.
  property bool open: false
  property Component under: null

  signal clicked(int button)
  signal acted()

  readonly property bool _lit: cursor.on(stop) || cursor.onAside(stop)
  readonly property color _quiet: Commons.Color.quieter(ink, Commons.Color.popups.background, 0.67)

  spacing: Style.space(4)

  CursorSurface {
    id: face
    width: parent.width
    implicitHeight: Style.space(32)
    hasCursor: row.cursor.on(row.stop)
    current: row.current
    foreground: row.ink

    Accessible.role: Accessible.Button
    Accessible.name: row.title
    Accessible.description: [row.status, row.hint].filter(words => words !== "").join(", ")
    Accessible.onPressAction: row.clicked(Qt.LeftButton)

    MouseArea {
      id: pointer
      anchors.fill: parent
      hoverEnabled: true
      acceptedButtons: Qt.LeftButton | Qt.RightButton
      cursorShape: Qt.PointingHandCursor
      onContainsMouseChanged: if (containsMouse) row.cursor.point(row.stop, false)
      onClicked: mouse => row.clicked(mouse.button)
    }

    // Made only when they are wanted, here and the button: a menu has many
    // rows.
    Loader {
      anchors.fill: parent
      active: row.hint !== "" && pointer.containsMouse
      sourceComponent: Item {
        PanelToolTip {
          visible: pointer.containsMouse
          text: row.hint
        }
      }
    }

    Text {
      id: glyph
      anchors { left: parent.left; leftMargin: Style.space(8); verticalCenter: parent.verticalCenter }
      width: Style.space(20)
      horizontalAlignment: Text.AlignHCenter
      textFormat: Text.PlainText
      text: row.icon
      color: row.faint || !row.current ? row._quiet : row.ink
      font { family: Style.font.family; pixelSize: Style.font.heading }
    }

    Text {
      anchors {
        left: glyph.right
        leftMargin: Style.space(8)
        right: saying.visible ? saying.left : tail.left
        rightMargin: Style.space(8)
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
      visible: text !== ""
      textFormat: Text.PlainText
      text: row.status
      elide: Text.ElideRight
      color: row.failed ? Commons.Color.urgent : row._quiet
      font { family: Style.font.family; pixelSize: Style.font.bodySmall }
    }

    // As wide whether it shows the mark, the button or neither.
    Item {
      id: tail
      anchors { right: parent.right; rightMargin: Style.space(4); verticalCenter: parent.verticalCenter }
      width: row.mark !== "" || row.action !== "" ? Style.space(24) : Style.space(4)
      height: parent.height

      Text {
        anchors.centerIn: parent
        visible: !button.active
        textFormat: Text.PlainText
        text: row.mark
        color: row._quiet
        font { family: Style.font.family; pixelSize: Style.font.subtitle }
      }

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
    visible: row.detail !== ""
    x: Style.space(36)
    width: parent.width - 2 * x
    bottomPadding: Style.space(4)
    textFormat: Text.PlainText
    wrapMode: Text.WordWrap
    text: row.detail
    color: row._quiet
    font { family: Style.font.family; pixelSize: Style.font.bodySmall }
  }

  Loader {
    width: parent.width
    active: row.open
    sourceComponent: row.under
  }
}
