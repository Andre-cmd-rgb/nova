import QtQuick
import qs.Commons
import qs.Commons as Commons

// An accent to choose: the theme's own, then the usual ones, and last the one
// in use where it is another (`nova theme accent`). One Tab stop, with the
// arrows and Return, as Ui's ButtonGroup.
Row {
  id: row

  // "theme", or "#rrggbb".
  property string value: "theme"
  property color own: Commons.Color.accent
  signal picked(string value)

  readonly property var usual: [
    { value: "theme", name: "The theme's own", color: own },
    { value: "#3584e4", name: "Blue" }, { value: "#2190a4", name: "Teal" }, { value: "#3a944a", name: "Green" }, { value: "#c88800", name: "Yellow" },
    { value: "#ed5b00", name: "Orange" }, { value: "#e62d42", name: "Red" }, { value: "#d56199", name: "Pink" }, { value: "#9141ac", name: "Purple" },
    { value: "#8c8c8c", name: "Graphite" }
  ]
  readonly property var choices: usual.some(one => one.value === value) ? usual : usual.concat([{ value: value, name: value }])
  readonly property string named: choices.find(one => one.value === value)?.name || ""
  property int at: -1
  onChoicesChanged: at = Math.min(at, choices.length - 1)

  spacing: Style.space(10)
  padding: Style.space(4)
  activeFocusOnTab: true
  Accessible.role: Accessible.Grouping
  Accessible.name: Util.nameAbove(row)
  onActiveFocusChanged: at = activeFocus ? Math.max(0, choices.findIndex(one => one.value === value)) : -1
  Keys.onLeftPressed: at = Math.max(0, at - 1)
  Keys.onRightPressed: at = Math.min(choices.length - 1, at + 1)
  Keys.onPressed: event => {
    if (event.key !== Qt.Key_Return && event.key !== Qt.Key_Enter && event.key !== Qt.Key_Space) return
    event.accepted = true
    picked(choices[at].value)
  }

  Repeater {
    model: row.choices
    delegate: Rectangle {
      id: swatch
      required property var modelData
      required property int index
      readonly property bool chosen: modelData.value === row.value
      width: Style.space(18)
      height: width
      radius: width / 2
      color: modelData.color || modelData.value
      Accessible.role: Accessible.RadioButton
      Accessible.name: modelData.name
      Accessible.checked: chosen
      Accessible.focused: index === row.at
      Accessible.onPressAction: row.picked(modelData.value)
      Rectangle {
        anchors { fill: parent; margins: -Style.space(2) - border.width }
        visible: swatch.chosen || swatch.index === row.at
        radius: width / 2
        color: "transparent"
        border { width: Style.chosenBorderWidth; color: swatch.index === row.at ? Commons.Color.foreground : swatch.color }
      }
      HoverHandler { cursorShape: Qt.PointingHandCursor }
      TapHandler { onTapped: row.picked(swatch.modelData.value) }
    }
  }
}
