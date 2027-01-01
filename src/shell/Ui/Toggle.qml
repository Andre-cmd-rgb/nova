import QtQuick
import qs.Commons

// A row that turns one thing on or off. It keeps no state: the caller flips
// what <checked> is bound to on clicked().
ListRow {
  id: row

  property bool checked: false

  clickable: true

  Accessible.role: Accessible.CheckBox
  Accessible.checkable: true
  Accessible.checked: checked
  Accessible.onToggleAction: clicked()

  ToggleSwitch {
    pressable: false
    checked: row.checked
  }
}
