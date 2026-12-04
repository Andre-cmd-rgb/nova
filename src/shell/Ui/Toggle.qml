import QtQuick
import qs.Commons
import qs.Commons as Commons

// A row that turns one thing on or off: its <label> in body type, a
// <detail> under it when there is one, and at its end a ToggleSwitch that
// only shows <checked>; before the label, an app's <icon>, or in an <app>
// row the app's initial where it has none (Ui/RowIcon.qml). It has no card
// of its own: in Settings it is a row of a Section's framed group (it reads
// `groupRows` on what holds it, and pads itself inside the frame as a Line
// does). The row takes the click,
// and Return, Enter and Space while it has the focus, and sends clicked();
// the caller flips what <checked> is bound to, whatever holds it. With the
// focus it is lit in the focus state, so the keyboard's place shows.
ControlFace {
  id: row

  property string label: ""
  property string detail: ""
  property bool checked: false
  property bool joined: false
  // An image's source before the label, where the row names an app; none
  // where it cannot be drawn.
  property string icon: ""
  // The row a search in Settings opened, lit a moment: its group hides the
  // hairlines next to it (Section.qml). Settings' search alone sets it; a
  // page that lights a row of its own says so with a `lit` of its own.
  property bool found: false
  // An app's row: where its icon is none or will not draw, the app's
  // initial on a tile in its place, so that a list's apps line up.
  property bool app: false

  readonly property bool settingsRow: true
  readonly property bool _grouped: parent ? parent.groupRows === true : false
  readonly property real _pad: _grouped ? Style.spacing.rowPaddingX : 0
  readonly property real _padY: _grouped ? Style.spacing.md : 0
  // Where its words start, past the icon, and the hairline over it
  // (Section.qml).
  readonly property real textX: _pad + picture.room

  signal clicked()

  fillState: activeFocus ? "focus" : ""
  edgeState: activeFocus ? "focus" : ""
  fade: Style.motion.quick
  radius: Style.cornerRadius
  implicitWidth: Style.space(240)
  // style-values: click target
  implicitHeight: Math.max(40, Math.max(Style.spacing.controlHeight, words.implicitHeight, onOff.implicitHeight) + 2 * _padY)

  activeFocusOnTab: true
  Keys.onPressed: event => {
    if (event.key !== Qt.Key_Return && event.key !== Qt.Key_Enter && event.key !== Qt.Key_Space) return
    event.accepted = true
    row.clicked()
  }

  RowIcon {
    id: picture
    source: row.icon
    name: row.app ? row.label : ""
    anchors.verticalCenter: parent.verticalCenter
    x: row._pad
  }

  Column {
    id: words
    anchors.verticalCenter: parent.verticalCenter
    x: row.textX
    width: onOff.x - Style.space(16) - x
    spacing: Style.space(2)

    Text {
      width: parent.width
      text: row.label
      textFormat: Text.PlainText
      elide: Text.ElideRight
      color: Commons.Color.foreground
      font.family: Style.font.family
      font.pixelSize: Style.font.body
    }

    Text {
      width: parent.width
      visible: text !== ""
      text: row.detail
      textFormat: Text.PlainText
      wrapMode: Text.WordWrap
      color: Commons.Color.quieter(Commons.Color.foreground, Commons.Color.background, 0.6)
      font.family: Style.font.family
      font.pixelSize: Style.font.bodySmall
    }
  }

  ToggleSwitch {
    id: onOff
    anchors.verticalCenter: parent.verticalCenter
    x: row.width - row._pad - width
    pressable: false
    checked: row.checked
  }

  MouseArea {
    anchors.fill: parent
    cursorShape: Qt.PointingHandCursor
    onClicked: row.clicked()
  }
}
