import QtQuick
import Quickshell.Services.Mpris
import Quickshell.Services.Pipewire
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "../../../Commons/AudioNodes.js" as AudioNodes
import "menu"
import "Model.js" as Model

// The sound on the bar: the speaker's icon, by its volume. The wheel over it
// sets the volume, and a right click mutes everything or brings it back. A
// click opens the menu: a switch for all of it, the output's volume and the
// outputs to choose from, the microphone's with the level coming in, and each
// application playing, at a volume of its own.
Panel {
  id: sound
  widgetId: "nova.audio"

  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  // What there is to hear and to hear with; a test gives its own.
  property var sink: Pipewire.defaultAudioSink
  property var source: Pipewire.defaultAudioSource
  property var nodes: Pipewire.nodes ? Pipewire.nodes.values : []
  property var players: Mpris.players ? Mpris.players.values : []

  function service(id) {
    return bar && bar.shell ? bar.shell.serviceFor(id) : null
  }

  // The output whose volume is the loudness: behind EasyEffects, the hardware
  // it plays into (the keys' service finds it).
  readonly property var volumeSink: service("nova.keys")?.volumeSink || sink

  Channel { id: speaker; node: sound.volumeSink }
  Channel { id: mic; node: sound.source }

  // A device or a stream, as the menu moves its volume and its mute.
  component Channel: QtObject {
    property var node: null
    readonly property bool present: !!(node && node.audio)
    readonly property real volume: present && node.audio ? node.audio.volume : 0
    readonly property bool muted: present && node.audio ? node.audio.muted : false

    function setVolume(level, most) {
      if (node && node.audio) node.audio.volume = Math.max(0, Math.min(most || 1, level))
    }

    function setMuted(on) {
      if (node && node.audio) node.audio.muted = on
    }
  }

  function percent(level) {
    return Math.round(level * 100) + "%"
  }

  // The switch is on while there is sound to hear; with no output, while the
  // microphone hears.
  readonly property bool audible: speaker.present ? !speaker.muted : mic.present && !mic.muted
  readonly property string glyph: Model.speakerIcon(sink, speaker.muted, speaker.volume)

  // Off, it mutes the microphone too, and brings it back with the sound, but
  // not one that was muted already: that one was muted for a reason.
  function toggleAll() {
    if (audible) {
      hushed = hushed || mic.present && !mic.muted
      speaker.setMuted(true)
      mic.setMuted(true)
    } else {
      speaker.setMuted(false)
      if (hushed || !speaker.present) mic.setMuted(false)
      hushed = false
    }
  }

  // The switch muted the microphone, and it has been muted since.
  property bool hushed: false
  readonly property bool micMuted: mic.muted
  onMicMutedChanged: if (!micMuted) hushed = false

  // Touchpad scrolling of less than a notch, kept for the next event.
  property real wheelLeft: 0

  function wheeled(delta) {
    if (!speaker.present) return
    const turn = Util.wheelSteps(wheelLeft, delta)
    wheelLeft = turn.remainder
    if (turn.steps === 0) return
    speaker.setVolume(speaker.volume + turn.steps * 0.05)
    bar.shell?.summon("nova.osd", JSON.stringify({ icon: glyph, value: Math.round(speaker.volume * 100) }))
  }

  // -------------------------------------------------------------- the lists

  readonly property var allOutputs: Model.sinks(nodes)
  readonly property var allInputs: AudioNodes.inputs(nodes)
  readonly property var allStreams: Model.streams(nodes)

  PwObjectTracker { objects: [].concat(sound.allOutputs, sound.allInputs, sound.allStreams) }

  // Which outputs have something in their jack, read while the menu is open.
  PluggedOutputs {
    id: jacks
    watching: sound.opened
    onPluggedChanged: sound.listsMoved()
  }

  // The rows are made from copies of the lists, taken a moment after they
  // change and only while the menu is open: PipeWire can take a node away
  // while Quickshell is still announcing it, and a Repeater rebuilt then has
  // crashed it. Single devices need no list: there is nothing to choose.
  property var outputs: []
  property var inputs: []
  property var streams: []

  function listsMoved() {
    if (opened) settle.restart()
  }

  onAllOutputsChanged: listsMoved()
  onAllInputsChanged: listsMoved()
  onAllStreamsChanged: listsMoved()

  Timer {
    id: settle
    interval: 75
    onTriggered: sound.takeLists()
  }

  function takeLists() {
    const choice = list => list.length > 1 ? list : []
    outputs = opened ? choice(Model.withDefault(allOutputs.filter(node => jacks.plugged[node.name] !== false), sink)) : []
    inputs = opened ? choice(Model.withDefault(allInputs, source)) : []
    streams = opened ? allStreams.slice() : []
  }

  onOpenedChanged: {
    settle.stop()
    takeLists()
    if (opened) cursor.start("output")
  }

  // ------------------------------------------------------------- the cursor

  MenuCursor {
    id: cursor
    stops: [].concat(speaker.present || mic.present ? "all" : [], speaker.present ? "output" : [], sound.outputs.map((node, i) => "output " + i),
      mic.present ? "input" : [], sound.inputs.map((node, i) => "input " + i), sound.streams.map((node, i) => "stream " + i))
  }

  // What the cursor is on: a kind of stop, and the channel or the device there.
  function here() {
    const [kind, index] = cursor.at.split(" ")
    if (index === undefined) return { kind: kind, channel: kind === "output" ? speaker : kind === "input" ? mic : null }
    if (kind === "stream") return { kind: kind, channel: apps.itemAt(Number(index))?.channel || null }
    return { kind: kind, device: (kind === "output" ? outputs : inputs)[index] }
  }

  function choose(kind, node) {
    if (!node) return
    if (kind === "output") Pipewire.preferredDefaultAudioSink = node
    else Pipewire.preferredDefaultAudioSource = node
  }

  // ---------------------------------------------------------------- the bar

  BarIcon {
    id: button
    anchors.fill: parent
    bar: sound.bar
    glyph: sound.glyph
    onClicked: which => which === Qt.RightButton ? sound.toggleAll() : sound.toggle()
    onScrolled: delta => sound.wheeled(delta)
  }

  // --------------------------------------------------------------- the menu

  // Left and right move a volume, Return mutes it or chooses a device, and m
  // mutes wherever the cursor is.
  QuickMenu {
    id: card
    widget: button
    host: sound
    cursor: cursor
    onMoved: dx => {
      const { kind, channel } = sound.here()
      if (channel) channel.setVolume(channel.volume + dx * 0.05, kind === "stream" ? 1.5 : 1)
    }
    onPressed: {
      const { kind, channel, device } = sound.here()
      if (kind === "all") sound.toggleAll()
      else if (device) sound.choose(kind, device)
      else if (channel) channel.setMuted(!channel.muted)
    }
    onStruck: letter => {
      const channel = sound.here().channel || speaker
      if (letter === "m" && cursor.shown) channel.setMuted(!channel.muted)
    }

    PanelHeader {
      glyph: sound.glyph
      dimmed: speaker.muted
      title: "Sound"
      note: !sound.sink ? "No output" : speaker.muted ? "Muted" : AudioNodes.name(sound.sink)
      ink: sound.ink

      end: ToggleSwitch {
        id: all
        visible: speaker.present || mic.present
        checked: sound.audible
        hasCursor: cursor.on("all")
        foreground: sound.ink
        onHovered: on => { if (on) cursor.point("all") }
        onToggled: sound.toggleAll()

        Accessible.role: Accessible.CheckBox
        Accessible.name: "Sound and microphone"
        Accessible.checked: checked

        PanelToolTip {
          visible: all.containsMouse
          text: sound.audible ? "Mute everything" : "Unmute"
        }
      }
    }

    Text {
      visible: !sound.sink
      width: parent.width
      wrapMode: Text.WordWrap
      textFormat: Text.PlainText
      text: "Plug in headphones or a screen with speakers, or connect a Bluetooth headset."
      color: Commons.Color.quieter(sound.ink, Commons.Color.popups.background, 0.71)
      font { family: Style.font.family; pixelSize: Style.font.bodySmall }
    }

    MenuSection {
      visible: speaker.present
      title: "OUTPUT"
      reading: sound.percent(outputRow.held ? outputRow.knobAt : speaker.volume)
      quiet: speaker.muted

      SliderRow {
        id: outputRow
        menu: card
        place: "output"
        label: "Output volume"
        value: speaker.volume
        quiet: speaker.muted
        onDragged: level => speaker.setVolume(level)
        onRightClicked: speaker.setMuted(!speaker.muted)
      }

      Repeater {
        model: sound.outputs

        ChoiceRow {
          required property var modelData
          required property int index
          menu: card
          place: "output " + index
          icon: Model.sinkIcon(modelData)
          text: AudioNodes.name(modelData)
          chosen: modelData === sound.sink
          onClicked: sound.choose("output", modelData)
        }
      }
    }

    MenuSection {
      visible: mic.present
      title: "MICROPHONE"
      reading: mic.muted ? "Muted" : sound.percent(inputRow.held ? inputRow.knobAt : mic.volume)
      quiet: mic.muted

      SliderRow {
        id: inputRow
        menu: card
        place: "input"
        label: "Microphone volume"
        value: mic.volume
        quiet: mic.muted
        onDragged: level => mic.setVolume(level)
        onRightClicked: mic.setMuted(!mic.muted)
      }

      // The level coming in, clear of the first device below it.
      Item {
        width: parent.width
        height: Style.space(sound.inputs.length > 0 ? 12 : 4)

        Rectangle {
          x: Style.space(6)
          width: parent.width - 2 * x
          height: Style.space(4)
          radius: height / 2
          color: Util.alpha(sound.ink, 0.18)
          opacity: mic.muted ? 0.35 : 1

          Rectangle {
            width: parent.width * Math.max(0, Math.min(1, peak.peak))
            height: parent.height
            radius: parent.radius
            color: sound.ink
            Behavior on width { NumberAnimation { duration: Style.motion.follow } }
          }
        }

        PwNodePeakMonitor {
          id: peak
          node: Pipewire.defaultAudioSource
          enabled: sound.opened && mic.present && !mic.muted
        }
      }

      Repeater {
        model: sound.inputs

        ChoiceRow {
          required property var modelData
          required property int index
          menu: card
          place: "input " + index
          icon: Model.sourceIcon(modelData)
          text: AudioNodes.name(modelData)
          chosen: modelData === sound.source
          onClicked: sound.choose("input", modelData)
        }
      }
    }

    MenuSection {
      visible: sound.streams.length > 0
      title: "APPS"

      Repeater {
        id: apps
        model: sound.streams

        // An application playing: its name over its volume, up to 150%, as
        // PipeWire allows.
        Column {
          id: app
          required property var modelData
          required property int index
          readonly property Channel channel: Channel { node: app.modelData }
          readonly property string name: Model.streamName(modelData, sound.players, sound.streams)

          width: parent.width

          Item {
            width: parent.width
            height: title.implicitHeight

            Text {
              id: title
              anchors { left: parent.left; right: level.left; leftMargin: Style.space(6); rightMargin: Style.space(8) }
              textFormat: Text.PlainText
              text: app.name
              color: sound.ink
              font { family: Style.font.family; pixelSize: Style.font.body }
              elide: Text.ElideRight
            }

            Text {
              id: level
              anchors { right: parent.right; rightMargin: Style.space(6); baseline: title.baseline }
              textFormat: Text.PlainText
              text: app.channel.muted ? "Muted" : sound.percent(row.held ? row.knobAt : app.channel.volume)
              color: Commons.Color.quieter(sound.ink, Commons.Color.popups.background, 0.71)
              font { family: Style.font.family; pixelSize: Style.font.caption; bold: true }
            }
          }

          SliderRow {
            id: row
            menu: card
            place: "stream " + app.index
            label: app.name + " volume"
            to: 1.5
            value: app.channel.volume
            quiet: app.channel.muted
            onDragged: at => app.channel.setVolume(at, 1.5)
            onRightClicked: app.channel.setMuted(!app.channel.muted)
          }
        }
      }
    }
  }
}
