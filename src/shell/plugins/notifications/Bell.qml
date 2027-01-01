import QtQuick
import qs.Commons
import qs.Ui

// The bell: a mark on it says something came that was not seen. A click
// opens the list, a right click turns Do Not Disturb on or off.
BarWidget {
  id: bell
  widgetId: "nova.notifications"

  readonly property var service: bar?.shell?.serviceFor("nova.notifications") ?? null

  visible: !!service
  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  BarIcon {
    id: button
    anchors.fill: parent
    bar: bell.bar
    slot: Style.bar.statusSlot
    glyph: !bell.service ? "" : bell.service.doNotDisturb ? "\u{F009B}" : bell.service.unread > 0 ? "\u{F116B}" : "\u{F009A}"
    tip: "Notifications"
    Accessible.role: Accessible.Button
    Accessible.name: tip

    onClicked: which => {
      if (!bell.service) return
      if (which === Qt.RightButton) bell.service.setDoNotDisturb(!bell.service.doNotDisturb)
      else bell.service.showHistory()
    }
  }
}
