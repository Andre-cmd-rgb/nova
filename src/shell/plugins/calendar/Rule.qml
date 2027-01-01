import QtQuick
import qs.Commons
import qs.Commons as Commons

// A hairline between two parts of the calendar.
Rectangle {
  width: Style.spacing.hairline
  height: Style.spacing.hairline
  color: Qt.alpha(Commons.Color.foreground, 0.1)
}
