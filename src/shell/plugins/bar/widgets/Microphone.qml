import QtQuick
import qs.Commons
import qs.Ui

// The default microphone, crossed out while muted and in the urgent colour
// while an app records from it (Commons/Privacy.qml says so, to the privacy
// indicator and Settings too). A click mutes it, a middle click opens the
// audio panel, and the wheel moves its volume, 5% a notch.
BarWidget {
  id: widget
  widgetId: "nova.microphone"

  // Bound by Privacy while this holds it.
  readonly property var audio: Privacy.defaultMic?.audio ?? null
  readonly property bool muted: Privacy.defaultMicMuted
  readonly property bool heard: Privacy.microphoneLit
  // Lit, it is what says so (PrivacyIndicator).
  readonly property bool vital: heard

  ServiceHold {
    service: Privacy
    holder: widget
  }

  visible: Privacy.defaultMic !== null
  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  BarIcon {
    id: button
    anchors.fill: parent
    bar: widget.bar
    urgent: widget.heard
    glyph: widget.muted ? "\u{F036D}" : "\u{F036C}"
    tip: widget.muted ? "Microphone muted" : widget.heard ? Privacy.status("microphone") : "Microphone on"

    Accessible.role: Accessible.Button
    Accessible.name: tip

    onClicked: which => {
      if (which === Qt.MiddleButton) widget.bar.openPanel("nova.audio")
      else if (widget.audio) widget.audio.muted = !widget.muted
    }
    onScrolled: delta => {
      if (widget.audio) widget.audio.volume = Math.max(0, Math.min(1, widget.audio.volume + delta / 120 * 0.05))
    }
  }
}
