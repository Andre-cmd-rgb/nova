import QtQuick
import qs.Commons
import qs.Commons as Commons
import "Options.js" as Options

// A row of buttons, one of them chosen: a display's scale. <options> as
// Options.js reads them; <value> is the caller's to set, on changed().
//
// The row is one Tab stop: Left and Right, or h and l, walk along it, and
// Return, Enter or Space takes the one walked to.
Row {
  id: group

  property var options: []
  property string value: ""
  property string name: Util.nameAbove(group)
  property color foreground: Commons.Color.foreground
  property color accent: Commons.Color.accent
  property string fontFamily: Style.font.family
  property real fontSize: Style.font.body
  property bool tabStop: true

  // Where the keys have walked; -1 without the focus.
  property int _at: -1

  signal changed(string value)

  function _walk(step) {
    _at = Math.min(options.length - 1, Math.max(0, _at + step))
  }

  spacing: Style.spacing.xs
  activeFocusOnTab: tabStop
  onActiveFocusChanged: _at = activeFocus ? Math.max(0, Options.find(options, value)) : -1
  opacity: enabled ? 1 : Style.disabledOpacity

  Accessible.role: Accessible.Grouping
  Accessible.name: name
  Accessible.focusable: tabStop

  Keys.priority: Keys.BeforeItem
  Keys.onPressed: event => {
    if (event.key === Qt.Key_Left || event.text === "h") _walk(-1)
    else if (event.key === Qt.Key_Right || event.text === "l") _walk(1)
    else if ([Qt.Key_Return, Qt.Key_Enter, Qt.Key_Space].includes(event.key)) {
      if (!event.isAutoRepeat && _at >= 0 && _at < options.length) changed(Options.valueOf(options[_at]))
    } else return
    event.accepted = true
  }

  Repeater {
    model: group.options

    Button {
      required property var modelData
      required property int index

      text: Options.labelOf(modelData)
      selected: Options.valueOf(modelData) === group.value
      edgeState: index === group._at ? "focus" : _pointer.containsMouse ? "hover-cursor" : selected ? "" : "normal"
      opacity: 1
      foreground: group.foreground
      accent: group.accent
      fontFamily: group.fontFamily
      fontSize: group.fontSize
      _role: Accessible.RadioButton
      Accessible.focused: index === group._at

      onClicked: group.changed(Options.valueOf(modelData))
    }
  }
}
