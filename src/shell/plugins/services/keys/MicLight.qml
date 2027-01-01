import QtQuick
import Quickshell.Io
import "KeysModel.js" as Model

// The microphone key's light, lit while <audio>, the default microphone's, is
// muted, whatever muted it. The kernel lights it by the sound card's own
// switch, which a microphone muted in PipeWire does not always move. One
// command at a time, so that a run of mutes ends on the last of them.
Process {
  id: light

  property var audio: null
  readonly property string level: Model.micLight(audio)
  // The level asked for, and the one set or being set.
  property string target: ""
  property string sent: ""
  property bool busy: false

  function follow() {
    if (level !== "") target = level
    if (busy || target === sent) return
    busy = true
    sent = target
    command = ["nova-brightness-keyboard-mute", sent]
    running = true
  }

  onLevelChanged: follow()
  Component.onCompleted: follow()
  // Its end, and a helper that never started, which onExited does not hear of.
  onRunningChanged: {
    if (running) return
    busy = false
    follow()
  }
}
