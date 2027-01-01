import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.Pipewire
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "../../Commons/AudioNodes.js" as AudioNodes
import "../panels/audio/Model.js" as Audio

// Sound: where it goes and comes from, how loud, and each app's own volume.
Column {
  id: root
  spacing: Style.space(22)

  property var shell: null
  property var run: null

  // PipeWire's; a test has its own. Without an answer there is no list.
  property bool answers: Pipewire.ready
  property var nodes: Pipewire.nodes ? Pipewire.nodes.values : []
  property var selected: Pipewire.defaultAudioSink
  property var source: Pipewire.defaultAudioSource
  readonly property var media: shell ? shell.serviceFor("nova.media") : null
  readonly property var players: media ? media.players : []
  // The output whose volume matters: behind an effect that is the default
  // (EasyEffects), the speakers' own, which the keys' service looks up.
  readonly property var keysService: shell ? shell.serviceFor("nova.keys") : null
  readonly property var output: keysService ? keysService.volumeSink : selected
  readonly property bool onScreen: visible && !!QsWindow.window && QsWindow.window.visible

  // The choices and the apps, as plain snapshots: a Repeater that holds
  // PipeWire's nodes outlives the ones that go, and takes Quickshell down
  // with them.
  property var outputs: []
  property var inputs: []
  property var apps: []

  function row(node) {
    return { value: String(node.name), label: AudioNodes.name(node), id: node.id }
  }

  function sync() {
    var here = Array.from(nodes).filter(n => !!n)
    // A device is chosen by its name; an app may have none.
    var devices = here.filter(n => !!n.name)
    keep("outputs", devices.filter(n => n.isSink && !n.isStream && String(n.name).indexOf("effect_input.") !== 0
      && (n === selected || availability.plugged[String(n.name)] !== false)).map(row))
    keep("inputs", AudioNodes.inputs(devices).map(row))
    var streams = Audio.streams(here)
    keep("apps", streams.map(n => ({ id: n.id, name: Audio.streamName(n, Array.from(players), streams) })))
  }

  function keep(list, rows) {
    if (JSON.stringify(root[list]) !== JSON.stringify(rows)) root[list] = rows
  }

  function nodeOf(id) {
    return Array.from(nodes).find(n => !!n && n.id === id) || null
  }

  function choose(choices, name, preferred) {
    var chosen = choices.find(r => r.value === name)
    var node = chosen ? nodeOf(chosen.id) : null
    if (node) Pipewire[preferred] = node
  }

  Component.onCompleted: sync()
  onNodesChanged: settle.restart()
  onPlayersChanged: settle.restart()
  onSelectedChanged: sync()
  onSourceChanged: sync()

  // PipeWire can take a node away while Quickshell still announces it.
  Timer {
    id: settle
    interval: 75
    onTriggered: root.sync()
  }

  PwObjectTracker { objects: Array.from(root.nodes).filter(n => !!n && !!n.audio) }

  PluggedOutputs {
    id: availability
    watching: true
    onPluggedChanged: root.sync()
  }

  // The level coming in. A Bluetooth headset's is not watched: that would
  // turn its music into a call.
  PwNodePeakMonitor {
    id: peak
    node: Pipewire.defaultAudioSource
    enabled: root.onScreen && !!root.source && !AudioNodes.headset(root.source.name)
  }

  Process {
    id: test
    property string failure: ""
    command: ["sh", "-c", "cd /usr/share/sounds/freedesktop/stereo && pw-play audio-channel-front-left.oga && pw-play audio-channel-front-right.oga"]
    onExited: code => test.failure = code === 0 ? "" : "The test sound did not play. Choose another output, or try again."
  }

  // A node's volume: the slider and its mute.
  component Volume: ListRow {
    id: volume
    property var node: null
    property real most: 1
    readonly property var audio: node ? node.audio : null
    readonly property bool muted: !!audio && audio.muted

    detail: !audio ? "" : muted ? "Muted" : Math.round(slider.knobAt * 100) + "%"

    Row {
      spacing: Style.space(8)
      LevelSlider {
        id: slider
        anchors.verticalCenter: parent.verticalCenter
        width: Style.space(220)
        to: volume.most
        enabled: !!volume.audio
        opacity: volume.audio && !volume.muted ? 1 : 0.5
        // Dimmed as one: the line would show through the knob.
        layer.enabled: opacity < 1
        value: volume.audio ? volume.audio.volume : 0
        onDragged: at => { if (volume.audio) volume.audio.volume = at }
      }
      Button {
        anchors.verticalCenter: parent.verticalCenter
        // Square: its two icons are not as wide as each other.
        width: height
        iconText: volume.muted ? "\u{F075F}" : "\u{F057E}"
        tooltipText: volume.muted ? "Unmute" : "Mute"
        bordered: true
        tabStop: true
        selected: volume.muted
        enabled: !!volume.audio
        opacity: enabled ? 1 : 0.5
        onClicked: if (volume.audio) volume.audio.muted = !volume.audio.muted
      }
    }
  }

  Section {
    visible: !root.answers
    ListRow {
      label: "Sound is not running"
      Button {
        text: "Restart sound"
        bordered: true
        tabStop: true
        onClicked: root.run(["nova-restart-audio"], null)
      }
    }
  }

  Section {
    title: "OUTPUT"
    visible: root.answers

    ListRow {
      label: "Device"
      visible: root.outputs.length > 0
      Dropdown {
        options: root.outputs
        value: root.selected ? String(root.selected.name) : ""
        onChanged: value => root.choose(root.outputs, value, "preferredDefaultAudioSink")
      }
    }

    Volume {
      label: "Volume"
      visible: root.outputs.length > 0
      node: root.output
    }

    ListRow {
      label: "Test sound"
      detail: test.failure
      visible: !!root.output
      Button {
        text: test.running ? "Playing…" : "Play"
        bordered: true
        tabStop: true
        // Not off while it plays, which would take the keys from it.
        onClicked: test.running = true
      }
    }

    Caption {
      visible: root.outputs.length === 0
      width: parent.width
      text: "No output. Plug in or pair speakers or headphones."
    }
  }

  Section {
    title: "INPUT"
    visible: root.answers

    ListRow {
      label: "Device"
      visible: root.inputs.length > 0
      Dropdown {
        options: root.inputs
        value: root.source ? String(root.source.name) : ""
        onChanged: value => root.choose(root.inputs, value, "preferredDefaultAudioSource")
      }
    }

    Volume {
      label: "Volume"
      visible: root.inputs.length > 0
      node: root.source
    }

    ListRow {
      label: "Level"
      visible: peak.enabled
      Row {
        id: meter
        readonly property int lit: root.source && root.source.audio && root.source.audio.muted ? 0
          : Math.round(Math.min(1, Math.sqrt(Math.max(0, peak.peak))) * 20)
        spacing: Style.space(4)
        Accessible.role: Accessible.ProgressBar
        Accessible.name: "Level"
        Repeater {
          model: 20
          Rectangle {
            required property int index
            width: Style.space(7)
            height: Style.space(12)
            radius: Style.smallRadius / 2
            color: index < meter.lit ? Commons.Color.accent : Qt.alpha(Commons.Color.foreground, 0.14)
          }
        }
      }
    }

    Caption {
      visible: root.inputs.length === 0
      width: parent.width
      text: "No microphone. Plug in or pair one."
    }
  }

  Section {
    title: "APPS"
    visible: root.answers

    Repeater {
      // By the stream, so that one that comes or goes leaves the others'
      // sliders in the hand.
      model: ScriptModel { objectProp: "id"; values: root.apps }
      Volume {
        required property var modelData
        label: modelData.name
        node: root.nodeOf(modelData.id)
        most: 1.5
      }
    }

    Caption {
      visible: root.apps.length === 0
      width: parent.width
      text: "Apps that play sound show here."
    }
  }
}
