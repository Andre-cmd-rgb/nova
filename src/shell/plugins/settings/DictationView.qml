import QtQuick
import Quickshell.Io
import Quickshell.Services.Pipewire
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "../../Commons/AudioNodes.js" as AudioNodes
import "MicrophoneModel.js" as Mic

// Dictation's page in Settings: the speech model, downloaded or not (Super+D
// offers it too), the microphone it records from (Automatic: not Bluetooth
// headphones' while they play music) and Unmute where it is muted, whether
// nova-dictationd has it in memory now, the last dictation's words, and the
// user's own spellings (vocab.toml). It asks `nova dictation` and systemd, never
// nova-dictationd's socket: a look at this page does not start it. The
// download is the dictation plugin's (Dictation.qml), asked for through
// `nova-shell dictation`: it goes on, with the pill's progress bar, once
// Settings is closed, and this page shows it again when opened.
Column {
  id: root
  spacing: Style.space(22)

  readonly property string modelSize: "669 MB"
  // `nova dictation check`: ready, no-engine, "no-engine other" (installed,
  // but of a release dictation was not made for), no-model or "no-model
  // metered".
  property string readiness: ""
  property int progress: 0
  property bool verifying: false
  property string failure: ""
  // A second press removes the model: it is a long download back.
  property bool confirmRemove: false
  // nova-dictationd as systemd has it: running, and its memory in bytes.
  property bool running: false
  property real memory: 0
  property string last: ""
  // The microphones, as plain snapshots (a list holding PipeWire's nodes
  // outlives the ones that go, and takes Quickshell down with them), and
  // `nova dictation microphone --shell`: the one chosen, and Automatic's.
  readonly property var pipewireNodes: Pipewire.nodes ? Pipewire.nodes.values : []
  property var microphones: []
  property var microphone: Mic.read("")
  // Why the last choice of a microphone did not stick, or "".
  property string microphoneFailure: ""
  // The microphone dictation records from now and, unless it is one chosen
  // and connected, the default input (Automatic stands in for it; the
  // microphone key mutes that one, and dictation then does not start):
  // either muted, dictation says so, and Unmute here unmutes them. Bindings
  // on the nodes, which let a gone one go.
  readonly property var inUseNode: Array.from(pipewireNodes).find(n => !!n && String(n.name) === microphone.inUse) || null
  readonly property var defaultNode: microphone.chosen !== "" && Mic.connected(microphones, microphone) ? null
    : Pipewire.defaultAudioSource
  readonly property var mutedNodes: [inUseNode, defaultNode].filter(n => !!n && !!n.audio && n.audio.muted)
  onPipewireNodesChanged: {
    syncMicrophones()
    // A microphone come or gone, or headphones gone from music to a call
    // and back: Automatic's may be another.
    microphoneLater.restart()
  }

  function unmute() {
    var nodes = mutedNodes
    for (var i = 0; i < nodes.length; i++) nodes[i].audio.muted = false
  }

  function syncMicrophones() {
    var list = Mic.inputs(pipewireNodes)
    if (JSON.stringify(list) !== JSON.stringify(microphones)) microphones = list
  }

  readonly property bool engine: readiness !== "" && readiness.indexOf("no-engine") !== 0
  readonly property bool ready: readiness === "ready"
  // The plugin's downloadState(): "downloading <percent>", "checking",
  // "failed" or "idle". Shown at once as asked, before the plugin answers.
  property string download: "idle"
  readonly property bool downloading: download.indexOf("downloading") === 0 || download === "checking"

  function readDownload(text) {
    var was = downloading
    var state = String(text || "").trim()
    // Anything else ("busy", "ok", or nothing from a shell not running) is
    // left to the next look.
    if (!/^(downloading \d{1,3}|checking|failed|idle)$/.test(state)) return
    download = state
    var m = /^downloading (\d{1,3})$/.exec(state)
    if (m) progress = Math.min(100, parseInt(m[1], 10))
    verifying = state === "checking"
    if (state === "failed") failure = "The download stopped; Download carries on from where it was."
    else if (downloading) failure = ""
    // Finished, or stopped: the model is there or it is not.
    if (was && !downloading) refresh()
  }

  // A look begun before a press answers for before it, and is not read.
  property int asked: 0
  property int lookAsked: 0

  function lookDownload() {
    if (stateProc.running || actionProc.running) return
    lookAsked = asked
    stateProc.running = true
  }

  function askDownload(method) {
    asked++
    actionProc.command = ["nova-shell", "dictation", method]
    actionProc.running = true
  }

  function refresh() {
    if (!checkProc.running) checkProc.running = true
    look()
    lookMicrophone()
  }

  function lookMicrophone() {
    if (microphoneProc.running) microphoneProc.again = true
    else microphoneProc.running = true
  }

  // "" is Automatic. Shown chosen at once; one chosen while the last is
  // still being kept follows it.
  function chooseMicrophone(value) {
    var label = Mic.labelIn(microphones, value)
    microphone = Object.assign({}, microphone, { chosen: value, chosenLabel: label || value, inUse: "" })
    if (chooser.running) {
      chooser.next = value
      return
    }
    chooser.command = value === "" ? ["nova-dictation", "microphone", "automatic"]
      : ["nova-dictation", "microphone", value, label || value]
    chooser.running = true
  }

  function look() {
    if (!unitProc.running) unitProc.running = true
    if (!lastProc.running) lastProc.running = true
  }

  // systemctl show's lines: ActiveState=active, MemoryCurrent=<bytes> (or
  // [not set] when it is not running).
  function readUnit(text) {
    var state = String(text || "").match(/^ActiveState=(.*)$/m)
    var bytes = String(text || "").match(/^MemoryCurrent=(\d+)$/m)
    running = !!state && (state[1] === "active" || state[1] === "deactivating")
    memory = running && bytes ? Number(bytes[1]) : 0
  }

  Component.onCompleted: {
    syncMicrophones()
    refresh()
    lookDownload()
  }

  // The download's progress, while the page is open.
  Timer {
    interval: 500
    repeat: true
    running: root.visible && root.engine && !root.ready
    onTriggered: root.lookDownload()
  }

  Timer {
    interval: 3000
    repeat: true
    running: root.visible && root.engine
    onTriggered: root.look()
  }

  Timer {
    interval: 4000
    running: root.confirmRemove
    onTriggered: root.confirmRemove = false
  }

  Timer {
    id: microphoneLater
    interval: 500
    onTriggered: if (root.visible) root.lookMicrophone()
  }

  Connections {
    target: Pipewire
    function onDefaultAudioSourceChanged() { microphoneLater.restart() }
  }

  PwObjectTracker {
    objects: [root.inUseNode, root.defaultNode].filter(n => !!n)
  }

  Process {
    id: microphoneProc
    property bool again: false
    command: ["nova-dictation", "microphone", "--shell"]
    stdout: StdioCollector {
      waitForEnd: true
      // One chosen meanwhile is shown until it is kept.
      onStreamFinished: if (!chooser.running) root.microphone = Mic.read(text)
    }
    onExited: {
      if (!again) return
      again = false
      running = true
    }
  }

  Process {
    id: chooser
    property var next: null
    stderr: StdioCollector {
      id: chooserErrors
      waitForEnd: true
    }
    onExited: function (code) {
      root.microphoneFailure = code === 0 ? "" : Util.failureText(chooserErrors.text, "Could not choose that microphone.")
      if (next !== null) {
        var value = next
        next = null
        root.chooseMicrophone(value)
      } else {
        root.lookMicrophone()
      }
    }
  }

  Process {
    id: checkProc
    command: ["nova-dictation", "check"]
    stdout: StdioCollector {
      onStreamFinished: root.readiness = String(text).trim()
    }
  }

  Process {
    id: unitProc
    command: ["systemctl", "--user", "show", "--property=ActiveState,MemoryCurrent", "nova-dictationd.service"]
    stdout: StdioCollector {
      onStreamFinished: root.readUnit(text)
    }
  }

  Process {
    id: lastProc
    command: ["nova-dictation", "last"]
    stdout: StdioCollector {
      onStreamFinished: root.last = String(text).trim()
    }
  }

  Process {
    id: stateProc
    command: ["nova-shell", "dictation", "downloadState"]
    stdout: StdioCollector {
      onStreamFinished: if (root.lookAsked === root.asked) root.readDownload(text)
    }
  }

  // `nova-shell dictation download` or `stopDownload`.
  Process {
    id: actionProc
    stdout: StdioCollector {
      onStreamFinished: root.readDownload(text)
    }
  }

  Process {
    id: removal
    command: ["nova-dictation", "remove"]
    onExited: root.refresh()
  }

  Section {
    Line {
      label: "Speech model"
      detail: root.readiness === "" ? ""
        : !root.engine ? (root.readiness === "no-engine" ? "This computer has no speech engine (whisper-cpp)"
          : "The speech engine here (whisper-cpp) is not the version dictation was made for")
        : root.downloading ? (root.verifying ? "Checking the download" : "Downloading, " + root.progress + "%")
        : root.ready ? "Parakeet, " + root.modelSize + ", on this computer"
        : root.failure !== "" ? root.failure
        : root.readiness.indexOf("metered") > 0 ? "Not downloaded (" + root.modelSize + "); this connection is metered"
        : "Not downloaded (" + root.modelSize + ")"

      // In a Row, which lays out only the button shown: the Line's slot is
      // as wide as all it holds, hidden or not.
      Row {
        spacing: Style.space(8)

        Button {
          visible: root.engine && !root.ready
          text: root.downloading ? "Stop" : "Download"
          bordered: true
          onClicked: {
            if (root.downloading) {
              root.download = "idle"
              root.askDownload("stopDownload")
              return
            }
            root.progress = 0
            root.verifying = false
            root.failure = ""
            root.download = "downloading 0"
            root.askDownload("download")
          }
        }

        Button {
          visible: root.ready
          text: root.confirmRemove ? "Remove " + root.modelSize : "Remove"
          bordered: true
          enabled: !removal.running
          onClicked: {
            if (!root.confirmRemove) {
              root.confirmRemove = true
              return
            }
            root.confirmRemove = false
            removal.running = true
          }
        }
      }
    }

    Block {
      joined: true
      visible: root.downloading
      ProgressLine {
        width: parent.width
        fraction: (root.verifying ? 100 : root.progress) / 100
      }
    }

    // The bindings are data/hypr/keys/dictation.lua's; the tap's length is
    // DictationModel.js's tapMs.
    Line {
      visible: root.ready
      label: "Hold Super+D and speak"
      detail: "The words are pasted when you let go. A tap listens until the next press; Esc cancels."
    }

    // nova-dictationd records from it (src/dictation/src/mic.rs).
    Line {
      visible: root.engine
      label: "Microphone"
      detail: root.microphoneFailure
        || Mic.detail(root.microphones, root.microphone, root.mutedNodes.length > 0 ? AudioNodes.name(root.mutedNodes[0]) : "")

      Row {
        spacing: Style.space(8)

        // What the pill's "is muted" sends the user here for.
        Button {
          visible: root.mutedNodes.length > 0
          anchors.verticalCenter: parent.verticalCenter
          text: "Unmute"
          bordered: true
          onClicked: root.unmute()
        }

        Dropdown {
          anchors.verticalCenter: parent.verticalCenter
          options: Mic.choices(root.microphones, root.microphone)
          value: root.microphone.chosen
          onChanged: function (value) { root.chooseMicrophone(value) }
        }
      }
    }

    Line {
      visible: root.ready
      label: "In memory"
      detail: root.running
        ? (root.memory > 0 ? Math.round(root.memory / 1e6) + " MB, " : "") + "while you dictate"
        : "No; it loads as the next dictation starts"
    }
  }

  Section {
    title: "LAST DICTATION"
    visible: root.last !== ""

    Block {
      Text {
        width: parent.width
        text: root.last
        color: Commons.Color.foreground
        font.family: Style.font.family
        font.pixelSize: Style.font.body
        wrapMode: Text.WordWrap
        maximumLineCount: 4
        elide: Text.ElideRight
        textFormat: Text.PlainText
      }
    }

    Line {
      label: "Kept until you log out"
      detail: "nova dictation last prints it too"

      Button {
        text: "Copy"
        bordered: true
        onClicked: Util.execArgv(["bash", "-c", "nova-dictation last | wl-copy"])
      }
    }
  }

  Section {
    title: "YOUR SPELLINGS"
    visible: root.engine

    Line {
      label: "Words dictation writes another way"
      detail: "~/.config/nova/dictation/vocab.toml"

      Button {
        text: "Edit"
        bordered: true
        onClicked: Util.execArgv(["nova-dictation", "vocab"])
      }
    }
  }
}
