import QtQuick
import Quickshell.Io
import "KeysModel.js" as Model

// The microphone-mute light (nova-brightness-keyboard-mute says which one),
// lit while <audio>, the default microphone's, is muted: however it was
// muted, by its key (nova-audio-input-mute, which sets it as well), the bar,
// Settings, an app, WirePlumber's restore as the session starts, or a
// microphone of its own state becoming the default. The kernel's own
// audio-micmute trigger follows a sound card's capture switch alone, which
// PipeWire's mute moves only where the card has one (an AMD Ryzen 7040's
// microphones, on its audio coprocessor, have none), and the first level
// written to the light takes it off the trigger for good. No microphone
// leaves the light as it is. One nova-brightness-keyboard-mute at a time;
// a change while it runs waits for it, and only the last one is set.
Item {
  id: light

  property var audio: null
  readonly property string level: Model.micLight(audio)

  // The level last asked for, and whether one is being set: a flag of its
  // own, as Process says it runs only once it has started.
  property string target: ""
  property bool busy: false
  property bool queued: false

  function set(value) {
    if (value === "") return
    target = value
    if (busy) {
      queued = true
      return
    }
    busy = true
    setter.command = ["nova-brightness-keyboard-mute", value]
    setter.running = true
  }

  onLevelChanged: set(level)
  Component.onCompleted: set(level)

  Process {
    id: setter
    onExited: {
      light.busy = false
      if (!light.queued) return
      light.queued = false
      light.set(light.target)
    }
  }
}
