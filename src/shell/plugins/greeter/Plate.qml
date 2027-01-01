import QtQuick
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// What lies around the password's card: the same background, no border, so
// that words read on any wallpaper. It fits the row it holds.
BorderSurface {
  id: plate

  default property alias content: row.data

  radius: Style.cornerRadius
  color: Commons.Color.lock.background
  padding: Style.spacing.sm
  implicitWidth: row.implicitWidth + inset.left + inset.right
  implicitHeight: row.implicitHeight + inset.top + inset.bottom

  Row {
    id: row
    x: plate.inset.left
    y: plate.inset.top
    spacing: Style.spacing.sm
  }
}
