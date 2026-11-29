import QtQuick
import Quickshell
import Quickshell.Io
import "KeysModel.js" as Model

// The microphone-mute light (nova-brightness-keyboard-mute says which one),
// lit while <audio>, the default microphone's, is muted: however it was
// muted, by its key (nova-audio-input-mute), the bar,
// Settings, an app, WirePlumber's restore as the session starts, or a
// microphone of its own state becoming the default. The kernel's own
// audio-micmute trigger follows a sound card's capture switch alone, which
// PipeWire's mute moves only where the card has one (an AMD Ryzen 7040's
// microphones, on its audio coprocessor, have none), and the first level
// written to the light takes it off the trigger for good. No microphone
// leaves the light as it is. This is the light's one writer: one
// nova-brightness-keyboard-mute at a time, and a change while it runs waits
// for it, so a run of mutes ends on the last of them.
Scope {
  id: light

  property var audio: null
  readonly property string level: Model.micLight(audio)

  // The level last asked for, the one being set or last set, and whether one
  // is being set: a flag of its own, as Process says it runs only once it
  // has started.
  property string target: ""
  property string sent: ""
  property bool busy: false

  function set(value) {
    if (value === "") return
    target = value
    if (!busy && target !== sent) start()
  }

  function start() {
    busy = true
    sent = target
    setter.command = ["nova-brightness-keyboard-mute", sent]
    setter.running = true
  }

  onLevelChanged: set(level)
  // A level asked for twice, here and by its change as the microphone is
  // bound, is set once.
  Component.onCompleted: set(level)

  Process {
    id: setter
    // Its end, as it exits or when it never starts (a helper gone), which
    // onExited is never heard for: the light would wait for good.
    onRunningChanged: {
      if (running) return
      light.busy = false
      if (light.target !== light.sent) light.start()
    }
  }
}
