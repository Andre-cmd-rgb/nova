import QtQuick
import qs.Commons
import qs.Ui

// The keyboard's layout as a short code (US, DE), while it has more than one
// to go round; a click moves on to the next.
BarWidget {
  id: widget
  widgetId: "nova.keyboard-layout"
  sharedId: "nova.keyboard-layout"

  visible: shared?.several === true
  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  BarButton {
    id: button
    anchors.fill: parent
    bar: widget.bar
    text: widget.shared?.code ?? ""
    tip: widget.shared?.keymap ?? ""
    fontSize: Style.font.caption
    margin: 6

    Accessible.role: Accessible.Button
    Accessible.name: "Keyboard layout: " + tip

    onClicked: widget.shared.next()
  }
}
