import QtQuick
import qs.Commons as Commons

// Why something asked for here did not work; nothing while <text> is "".
Caption {
  width: parent ? parent.width : 0
  visible: text !== ""
  color: Commons.Color.urgent
  Accessible.role: Accessible.AlertMessage
  Accessible.name: text
}
