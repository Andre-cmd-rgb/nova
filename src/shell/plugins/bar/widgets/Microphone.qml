import QtQuick
import qs.Commons
import qs.Ui

// The default microphone, crossed out while muted and lit while an app
// records from a microphone, as Commons/Privacy.qml says, which the bar's
// privacy indicator and Settings → Privacy go by too (a level meter, a
// recording of what plays and a muted one do not light it). A click mutes
// or unmutes it, a middle click opens the audio panel, and the wheel moves
// its volume 5% a notch.
BarWidget {
  id: widget
  widgetId: "nova.microphone"

  // The default microphone, which Commons/Privacy.qml binds while this holds
  // it; its audio once bound.
  readonly property var mic: Privacy.defaultMic
  readonly property var audio: mic?.audio ?? null
  readonly property bool muted: Privacy.defaultMicMuted
  readonly property bool heard: Privacy.microphoneLit

  ServiceHold {
    service: Privacy
    holder: widget
  }

  // The volume moved by <step>, within 0 and 1.
  function nudge(step) {
    if (audio) audio.volume = Math.max(0, Math.min(1, audio.volume + step))
  }

  visible: mic !== null
  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight


  BarIcon {
    id: button
    anchors.fill: parent
    bar: widget.bar
    urgent: widget.heard
    glyph: widget.muted ? "\u{F036D}" : "\u{F036C}"
    tip: widget.muted ? "Microphone muted" : widget.heard ? Privacy.status("microphone") : "Microphone live"

    onClicked: mouseButton => {
      if (mouseButton === Qt.MiddleButton) widget.bar.run("nova-shell shell toggle nova.audio")
      else if (widget.audio) widget.audio.muted = !widget.muted
    }
    onScrolled: delta => widget.nudge(delta > 0 ? 0.05 : -0.05)
  }
}
