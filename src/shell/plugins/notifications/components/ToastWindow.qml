import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Wayland
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "../NotificationLogic.js" as Notes

// One screen's toasts, newest at the top, in its top right corner below the
// bar. The window covers the screen and keeps its size, so the
// compositor never stretches an old frame as toasts come and go; it takes no
// keys, and the pointer only over the toasts.
//
// The toasts the service shows show (its shown, shownAtOnce at most); the
// others wait under them as a count ("3 more notifications"), and each is
// made and its picture loaded only once it shows, as a toast above it goes.
// An app may send any number, critical ones too, which never run out; the
// service counts every toast's time, and keeps waitingAtMost waiting.
PanelWindow {
  id: window

  required property var service

  readonly property var shell: service.shell
  // The bar's room at the top, and the gap: its size as shown, or as set
  // while it is hidden or not there.
  readonly property int barRoom: (shell && shell.bar && !shell.bar.tucked ? Math.max(0, shell.bar.thickness)
    : Style.bar.sizeHorizontal) + Style.gapsOut
  // The toasts waiting below those shown.
  readonly property int waiting: Math.max(0, service.toasts.count - service.shownCount)

  visible: service.toasts.count > 0
  WlrLayershell.namespace: "nova-notifications"
  WlrLayershell.layer: WlrLayer.Overlay
  WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
  exclusionMode: ExclusionMode.Ignore
  color: "transparent"
  anchors { top: true; bottom: true; left: true; right: true }
  mask: Region { item: stack }

  ColumnLayout {
    id: stack
    anchors.right: parent.right
    anchors.top: parent.top
    anchors.topMargin: window.barRoom
    anchors.rightMargin: Style.gapsOut
    spacing: Style.space(8)

    Repeater {
      model: window.service.toasts

      // A toast's place: its card, made while it is among those shown. The
      // roles are the place's own, as the card's were: a row taken out
      // leaves them as they were, not undefined, until the place goes.
      Loader {
        id: slot

        required property int index
        required property int originalId
        required property double timestamp
        required property string app
        required property string appIcon
        required property string summary
        required property string body
        required property string image
        required property string glyph
        required property int urgency
        required property double expireTimeout
        required property string buttons
        required property int progress

        Layout.alignment: Qt.AlignRight
        active: window.service.shown[Notes.stem(slot)] === true
        visible: active

        sourceComponent: ToastCard {
          service: window.service
          index: slot.index
          originalId: slot.originalId
          timestamp: slot.timestamp
          app: slot.app
          appIcon: slot.appIcon
          summary: slot.summary
          body: slot.body
          image: slot.image
          glyph: slot.glyph
          urgency: slot.urgency
          expireTimeout: slot.expireTimeout
          buttons: slot.buttons
          progress: slot.progress
        }
      }
    }

    // How many wait.
    BorderSurface {
      id: more
      Layout.alignment: Qt.AlignRight
      visible: window.waiting > 0
      implicitWidth: count.implicitWidth + padX * 2 + edge.left + edge.right
      implicitHeight: count.implicitHeight + padY * 2 + edge.top + edge.bottom
      padX: Style.space(12)
      padY: Style.space(6)
      radius: Style.cornerRadius
      color: Commons.Color.notifications.background
      frame: Border.surfaceSpec("notifications", "border", Commons.Color.notifications.border, Style.surfaceBorderWidth)

      Text {
        id: count
        anchors.centerIn: parent
        textFormat: Text.PlainText
        text: window.waiting + (window.waiting === 1 ? " more notification" : " more notifications")
        color: Commons.Color.quieter(Commons.Color.notifications.text, Commons.Color.notifications.background, 0.87)
        font.family: Style.font.family
        font.pixelSize: Style.font.body
      }
    }
  }
}
