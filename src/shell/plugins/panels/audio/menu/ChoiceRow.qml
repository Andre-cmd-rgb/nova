import QtQuick
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// One of a list to choose from in a quick menu: an icon, a name, and a tick
// on the <chosen> one; or a switch, where each is on or off on its own
// (<several>).
Stop {
  id: row

  property string icon: ""
  property string text: ""
  property string note: ""
  property bool chosen: false
  property bool several: false

  signal clicked()

  implicitHeight: Math.max(Style.spacing.popupRowHeight, name.implicitHeight + Style.space(8))
  Accessible.role: several ? Accessible.CheckBox : Accessible.RadioButton
  Accessible.name: note !== "" ? text + ", " + note : text
  Accessible.checked: chosen
  Accessible.focused: hasCursor
  Accessible.onPressAction: clicked()

  component Words: Text {
    anchors.verticalCenter: parent.verticalCenter
    textFormat: Text.PlainText
    color: row.foreground
    font { family: Style.font.family; pixelSize: Style.font.body }
  }

  Words {
    id: glyph
    x: Style.space(6)
    width: Style.space(22)
    horizontalAlignment: Text.AlignHCenter
    text: row.icon
    font.pixelSize: Style.font.title
  }

  Words {
    id: name
    anchors { left: glyph.right; leftMargin: Style.space(8); right: said.left; rightMargin: Style.space(8) }
    text: row.text
    font.bold: row.chosen && !row.several
    elide: Text.ElideRight
  }

  Words {
    id: said
    anchors { right: row.several ? knob.left : tick.left; rightMargin: text !== "" ? Style.space(8) : 0 }
    width: Math.min(implicitWidth, parent.width * 0.55)
    elide: Text.ElideRight
    text: row.note
    color: Commons.Color.quieter(row.foreground, Commons.Color.popups.background, 0.71)
    font.pixelSize: Style.font.bodySmall
  }

  // Its ink ends where a slider does: the glyph is wider than its advance.
  Words {
    id: tick
    anchors { right: parent.right; rightMargin: Style.space(8) }
    width: Style.space(16)
    horizontalAlignment: Text.AlignRight
    text: row.chosen && !row.several ? "󰄬" : ""
    font.pixelSize: Style.font.subtitle
  }

  ToggleSwitch {
    id: knob
    anchors { right: parent.right; rightMargin: Style.space(6); verticalCenter: parent.verticalCenter }
    visible: row.several
    pressable: false
    checked: row.chosen
    foreground: row.foreground
  }

  MouseArea {
    anchors.fill: parent
    cursorShape: Qt.PointingHandCursor
    onClicked: row.clicked()
  }
}
