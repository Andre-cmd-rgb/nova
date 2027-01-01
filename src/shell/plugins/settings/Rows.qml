import QtQuick
import qs.Commons as Commons

// Rows of a Section that come and go as one, as those a Repeater makes: each
// stands as one of the section's own. The first alone is parted from the row
// before; the others are <joined> to it.
Column {
  property bool joined: false
  readonly property bool settingsRow: true
  readonly property bool groupRows: parent?.groupRows === true
  readonly property color groupPaper: parent?.groupPaper ?? Commons.Color.background

  width: parent ? parent.width : 0
}
