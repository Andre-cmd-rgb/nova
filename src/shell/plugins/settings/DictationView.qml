import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.Pipewire
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "../../Commons/AudioNodes.js" as AudioNodes

// Dictation's page in Settings: the speech model, the microphone, the last
// dictation's words and the user's own spellings. The download is the
// dictation service's (plugins/dictation), and goes on with Settings closed.
Column {
  id: root
  spacing: Style.spacing.huge

  property var shell: null

  readonly property var service: shell ? shell.serviceFor("nova.dictation") : null
  readonly property string modelSize: "660 MB"
  readonly property bool downloading: !!service && service.downloading
  // Whether the model is there, once looked.
  property bool looked: false
  property bool ready: false
  // A second press removes the model: it is a long download back.
  property bool sure: false

  readonly property string home: Quickshell.env("HOME")
  readonly property string stateHome: Quickshell.env("XDG_STATE_HOME") || home + "/.local/state"
  readonly property string configHome: Quickshell.env("XDG_CONFIG_HOME") || home + "/.config"

  // The microphones, as plain values: a list that holds PipeWire's nodes
  // outlives the ones that go, and takes Quickshell down with them.
  readonly property var nodes: Pipewire.nodes ? Pipewire.nodes.values : []
  property var microphones: []
  // The one chosen and its name, or "" for Automatic.
  property string chosen: ""
  property string chosenName: ""
  // Automatic does not turn headphones playing music to a call (mic.rs).
  readonly property bool besideHeadset: microphones.length > 1 && !!Pipewire.defaultAudioSource
    && AudioNodes.headset(Pipewire.defaultAudioSource.name)
  readonly property bool connected: microphones.some(m => m.value === chosen)

  property string lastWords: ""

  function look() {
    const list = AudioNodes.inputs(nodes).map(n => ({ value: String(n.name), label: AudioNodes.name(n) }))
    if (JSON.stringify(list) !== JSON.stringify(microphones)) microphones = list
  }

  function choices() {
    const list = [{ value: "", label: "Automatic" }].concat(microphones)
    return chosen === "" || connected ? list : list.concat([{ value: chosen, label: chosenName + " (not connected)" }])
  }

  function choose(value) {
    const found = microphones.find(m => m.value === value)
    Quickshell.execDetached(["sh", "-c", 'mkdir -p "${1%/*}" && printf %s "$2" >"$1"', "sh", microphoneFile.path, found ? found.value + "\n" + found.label + "\n" : ""])
    read(found ? [found.value, found.label] : [])
  }

  function read(lines) {
    chosen = lines[0] || ""
    chosenName = lines[1] || chosen
  }

  onNodesChanged: look()
  onDownloadingChanged: if (!downloading) model.reload()
  Component.onCompleted: look()

  FileView {
    id: microphoneFile
    path: root.configHome + "/nova/dictation/microphone"
    printErrors: false
    onLoaded: root.read(text().split("\n"))
  }

  // The smallest word of the model being there: it is put in place whole.
  FileView {
    id: model
    path: root.stateHome + "/nova/dictation/model/vocab.txt"
    printErrors: false
    onLoaded: {
      root.looked = true
      root.ready = true
    }
    onLoadFailed: {
      root.looked = true
      root.ready = false
    }
  }

  FileView {
    id: last
    path: Quickshell.env("XDG_RUNTIME_DIR") + "/nova/dictation/last"
    printErrors: false
    onLoaded: root.lastWords = text().trim()
  }

  Connections {
    target: root.service
    ignoreUnknownSignals: true
    function onRunningChanged() { if (!root.service.running) last.reload() }
  }

  Timer {
    interval: 4000
    running: root.sure
    onTriggered: root.sure = false
  }

  Process {
    id: removal
    command: ["nova-dictation", "remove"]
    onExited: model.reload()
  }

  Section {
    ListRow {
      label: "Speech model"
      detail: root.downloading ? (root.service.verifying ? "Checking the download" : "Downloading, " + root.service.progress + "%")
        : !root.looked ? ""
        : root.ready ? "Parakeet, " + root.modelSize + ", on this computer"
        : root.service && root.service.noRoom ? "Needs " + root.modelSize + " of free space"
        : root.service && root.service.downloadFailed ? "The download stopped, and carries on from there"
        : root.modelSize + " to download, once. What you say never leaves this computer."

      Button {
        visible: root.downloading && !root.service.verifying
        text: "Stop"
        bordered: true
        tabStop: true
        onClicked: root.service.stopDownload()
      }

      Button {
        visible: root.looked && !root.ready && !root.downloading && !!root.service
        text: "Download"
        bordered: true
        tabStop: true
        onClicked: root.service.download()
      }

      Button {
        visible: root.ready
        danger: root.sure
        text: root.sure ? "Remove " + root.modelSize : "Remove"
        bordered: true
        tabStop: true
        enabled: !removal.running
        onClicked: {
          if (root.sure) removal.running = true
          root.sure = !root.sure
        }
      }
    }

    Block {
      joined: true
      visible: root.downloading
      ProgressLine {
        width: parent.width
        fraction: !root.downloading || root.service.verifying ? 1 : root.service.progress / 100
      }
    }

    ListRow {
      visible: root.ready
      label: "Hold Super+D and speak"
      detail: "The words are pasted when you let go. A tap listens until the next one, and Esc cancels."
    }

    ListRow {
      label: "Microphone"
      detail: root.chosen === "" ? (root.besideHeadset ? "Your headphones keep playing while another microphone listens" : "")
        : !root.connected ? "Automatic is used until it is connected"
        : AudioNodes.headset(root.chosen) ? "Its music stops while you dictate"
        : ""

      Dropdown {
        options: root.choices()
        value: root.chosen
        onChanged: value => root.choose(value)
      }
    }
  }

  Section {
    title: "LAST DICTATION"
    visible: root.lastWords !== ""

    Block {
      Text {
        width: parent.width
        text: root.lastWords
        color: Commons.Color.foreground
        font.family: Style.font.family
        font.pixelSize: Style.font.body
        wrapMode: Text.WordWrap
        maximumLineCount: 4
        elide: Text.ElideRight
        textFormat: Text.PlainText
      }
    }

    ListRow {
      label: "Kept until you log out"

      Button {
        text: "Copy"
        bordered: true
        tabStop: true
        onClicked: Quickshell.execDetached(["sh", "-c", "nova-dictation last | wl-copy"])
      }
    }
  }

  Section {
    title: "YOUR SPELLINGS"

    ListRow {
      label: "Names and words to write your way"

      Button {
        text: "Edit"
        bordered: true
        tabStop: true
        onClicked: Quickshell.execDetached(["nova-dictation", "vocab"])
      }
    }
  }
}
