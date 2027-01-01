import QtQuick
import qs.Commons
import qs.Ui

// The kit's switch as a stop for Tab, with a name for a screen reader.
ToggleSwitch {
  id: control

  property string name: ""

  opacity: enabled ? 1 : 0.5
  activeFocusOnTab: true
  hasCursor: activeFocus

  Accessible.role: Accessible.CheckBox
  Accessible.name: name
  Accessible.checkable: true
  Accessible.checked: checked
  Accessible.onToggleAction: toggled()

  Keys.onSpacePressed: toggled()
}
