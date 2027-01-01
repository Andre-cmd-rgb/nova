import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.Pipewire
import "KeysModel.js" as Model

// Which output the sound comes out of: the key that steps through them, and
// the move to a monitor or a headset as it is first plugged in, which
// WirePlumber leaves on the speakers once an output was ever chosen. Made by
// the shell, so other desktops' sound keeps its own ways.
QtObject {
  id: outputs

  readonly property var nodes: Pipewire.nodes ? Pipewire.nodes.values.filter(n => n && n.isSink && !n.isStream) : []
  readonly property string names: nodes.map(n => n.name).sort().join("\n")

  // The sound now comes out of the output called <label>; "" for none there.
  signal moved(string label)

  // The outputs at the last look, and the names of those met before, kept
  // over logins: one is moved to once, and then it is for its owner to choose.
  property var before: null
  property var met: null
  property bool stepping: false

  // What is in a jack only PulseAudio's side of PipeWire says.
  function look() {
    if (list.running) list.again = true
    else list.running = true
  }

  function step() {
    stepping = true
    look()
  }

  function play(output) {
    const node = nodes.find(n => n.name === output.name)
    if (!node) return
    Pipewire.preferredDefaultAudioSink = node
    moved(output.label)
  }

  function take(now) {
    const current = Pipewire.defaultAudioSink ? Pipewire.defaultAudioSink.name : ""
    if (stepping) {
      stepping = false
      const next = Model.nextOutput(now || [], current)
      if (next) play(next)
      else moved("")
    } else if (now && before !== null && met !== null) {
      const arrived = Model.arrivals(now, before, met)
      const to = Model.moveTo(arrived, now, current)
      if (to) play(to)
      if (arrived.length > 0) {
        met = met.concat(arrived.map(o => o.name))
        metFile.setText(met.join("\n") + "\n")
      }
    }
    // With no answer the outputs are not gone, and have not come as it returns.
    if (now) before = now
  }

  // A card's outputs come a few at a time, and a monitor's sound a few
  // seconds after its picture.
  onNamesChanged: settle.again(800, 0)

  function monitorAdded() {
    settle.again(1500, 1)
  }

  property Timer settle: Timer {
    property int more: 0
    function again(wait, looks) {
      interval = wait
      more = Math.max(more, looks)
      restart()
    }
    onTriggered: {
      outputs.look()
      if (more <= 0) return
      more--
      again(3500, 0)
    }
  }

  property Process list: Process {
    property bool again: false
    command: ["env", "LC_ALL=C.UTF-8", "timeout", "3", "pactl", "-f", "json", "list", "sinks"]
    stdout: StdioCollector { onStreamFinished: outputs.take(Model.outputs(text)) }
    onExited: {
      if (!again) return
      again = false
      Qt.callLater(outputs.look)
    }
  }

  property FileView metFile: FileView {
    path: (Quickshell.env("XDG_STATE_HOME") || Quickshell.env("HOME") + "/.local/state") + "/nova/sound-outputs"
    printErrors: false
    onLoaded: if (outputs.met === null) outputs.met = text().split("\n").filter(name => name !== "")
    onLoadFailed: if (outputs.met === null) outputs.met = []
  }
}
