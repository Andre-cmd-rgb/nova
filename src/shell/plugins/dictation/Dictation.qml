import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// Dictation: Super+D held while speaking, or tapped to start and again to
// stop (src/dictation/hypr.lua). Each one is a nova-dictate of its own
// (src/dictation), which records, hears and pastes: this starts it, tells it
// of the let-go, and draws the pill from what it says (session.rs). The
// speech model's download is here too, so that it outlives Settings' page.
Item {
  id: root

  property var shell: null

  property var program: ["/usr/lib/nova/nova-dictate"]
  property var helper: [decodeURIComponent(String(Qt.resolvedUrl("bin/dictation")).replace(/^file:\/\//, ""))]
  readonly property string modelSize: "660 MB"
  // A press let go sooner is a tap.
  readonly property int tapMs: 350

  // idle, listening, transcribing (the last words are being heard), done (the
  // check), message, offer (the model's download) or downloading.
  property string phase: "idle"
  // The last that was not idle, which the pill shows while it fades out.
  property string look: "idle"
  property bool handsFree: false
  property real pressedAt: 0
  // A dictation asked for while the last one's program still ends.
  property bool again: false
  // The headset that is not awake yet, or "".
  property string waiting: ""
  // How loud the voice is, 0 to 1.
  property real loud: 0
  property string messageIcon: ""
  property string message: ""
  property string hint: ""

  readonly property bool downloading: setup.running
  property int progress: 0
  property bool verifying: false
  // The last download ended without the model, and nobody stopped it; for
  // want of room, if so.
  property bool downloadFailed: false
  property bool noRoom: false

  readonly property bool busy: phase === "listening" || phase === "transcribing"
  // Whether a dictation's program is there still: its words are kept by its end.
  readonly property bool running: dictation.running
  readonly property bool shown: phase !== "idle"
  // A message or the volume may take the bottom of the screen for a moment.
  readonly property bool seen: shown && Bottom.holder === "dictation"
  property var lock: shell ? shell.serviceFor("nova.lock") : null
  readonly property bool locked: !!lock && lock.locked === true

  onPhaseChanged: if (phase !== "idle") look = phase
  onShownChanged: shown ? Bottom.claim("dictation", 0) : Bottom.release("dictation")
  Component.onDestruction: Bottom.release("dictation")
  // Words said before the lock are not pasted into it.
  onLockedChanged: if (locked) cancel()

  // ------------------------------------------------------------ the key

  function press() {
    if (phase === "listening") finish()
    else if (phase === "offer" || downloading) download()
    else if (!busy) start()
    return phase
  }

  function release() {
    if (phase !== "listening" || handsFree) return phase
    if (Date.now() - pressedAt < tapMs) handsFree = true
    else finish()
    return phase
  }

  function toggle() {
    press()
    handsFree = true
    return phase
  }

  function start() {
    if (locked) return
    leave.stop()
    handsFree = false
    pressedAt = Date.now()
    waiting = ""
    loud = 0
    phase = "listening"
    again = dictation.running
    dictation.running = !again
  }

  function finish() {
    phase = "transcribing"
    dictation.write("finish\n")
  }

  // While it listens, what was said is forgotten; once let go, the words are
  // kept for `nova dictation last`. A download goes on, out of sight.
  function cancel() {
    if (phase === "transcribing") dictation.write("keep\n")
    else dictation.running = false
    again = false
    leave.stop()
    phase = "idle"
  }

  // ------------------------------------------------------ what it says

  function hear(line) {
    if (!busy || again) return
    const at = line.indexOf(" ")
    const rest = at < 0 ? "" : line.slice(at + 1)
    switch (at < 0 ? line : line.slice(0, at)) {
    case "waiting": waiting = rest; break
    case "listening": waiting = ""; break
    // Up with the voice at once, and down slowly as it stops.
    case "level": loud = Math.max(Number(rest) / 100, loud * 0.88); break
    case "working": phase = "transcribing"; break
    case "done": show("done", 650); break
    case "nothing": say("󰍬", "Nothing heard"); break
    case "elsewhere": say("󰅍", "Another window came up", "Super+V pastes the words"); break
    case "error": failed(rest); break
    }
  }

  function failed(what) {
    if (what === "no-model") offer("Dictation needs a " + modelSize + " speech model", "Super+D downloads it")
    else if (what === "no-microphone") say("󰍭", "No microphone", "Connect one, and press Super+D again")
    else if (what === "stopped") say("󰍭", "The microphone stopped")
    else if (what.startsWith("muted ")) say("󰍭", what.slice(6) + " is muted", "Unmute it in Settings → Sound")
    else say("󰀦", "Dictation did not work", "Super+D tries again")
  }

  function ended() {
    if (dictation.running) return
    if (again) {
      again = false
      dictation.running = true
    } else if (busy) {
      failed("")
    }
  }

  function show(what, ms) {
    phase = what
    leave.interval = ms
    leave.restart()
  }

  function say(icon, text, more) {
    messageIcon = icon
    message = text
    hint = more || ""
    show("message", hint ? 4000 : 2600)
  }

  // A second press downloads: one by mistake should not.
  function offer(text, more) {
    messageIcon = "󰇚"
    message = text
    hint = more
    show("offer", 9000)
  }

  Timer {
    id: leave
    onTriggered: root.phase = "idle"
  }

  Process {
    id: dictation
    command: root.program
    stdinEnabled: true
    stdout: SplitParser { onRead: line => root.hear(line) }
    stderr: SplitParser { onRead: line => console.warn(line) }
    // Let go already, while the last one ended.
    onStarted: if (root.phase === "transcribing") write("finish\n")
    // Its last lines are read first.
    onRunningChanged: if (!running) Qt.callLater(root.ended)
  }

  // ------------------------------------------------------- the download

  function download() {
    if (busy) return
    leave.stop()
    phase = "downloading"
    if (downloading) return
    progress = 0
    verifying = false
    downloadFailed = false
    noRoom = false
    setup.running = true
  }

  // What is there is kept, and the next one carries on from it.
  function stopDownload() {
    setup.stopped = true
    setup.running = false
    if (phase === "downloading") phase = "idle"
  }

  Process {
    id: setup
    property bool stopped: false
    command: root.helper.concat("setup")
    stdout: SplitParser {
      onRead: line => {
        if (line === "Checking") root.verifying = true
        else root.progress = parseInt(line) || 0
      }
    }
    stderr: SplitParser { onRead: line => console.warn(line) }
    onStarted: stopped = false
    onExited: code => {
      if (stopped) return
      root.downloadFailed = code !== 0
      root.noRoom = code === 3
      if (code === 0) root.say("󰄬", "Dictation is ready", "Hold Super+D and speak")
      else if (root.noRoom) root.offer("The speech model needs " + root.modelSize + " of free space", "Super+D tries again")
      else root.offer("The download stopped", "Super+D carries on")
    }
  }

  // ----------------------------------------------------- from elsewhere

  // Only in the shell: a test has no compositor to take them from.
  LazyLoader {
    active: root.shell !== null

    Scope {
      GlobalShortcut {
        appid: "nova"
        name: "dictation"
        description: "Dictation"
        onPressed: root.press()
        onReleased: root.release()
      }
      GlobalShortcut {
        appid: "nova"
        name: "dictation-cancel"
        description: "Cancel dictation"
        onPressed: root.cancel()
      }
    }
  }

  IpcHandler {
    target: "dictation"
    function press(): string { return root.press() }
    function release(): string { return root.release() }
    function toggle(): string { return root.toggle() }
    function cancel(): string { root.cancel(); return root.phase }
  }

  // ----------------------------------------------------------- the pill

  readonly property Pill card: window.pill
  readonly property int barCount: 18
  readonly property int barWidth: Math.max(2, Style.space(3))
  readonly property bool inWords: look === "message" || look === "offer" || look === "downloading" || look === "listening" && waiting !== ""
  readonly property string words: look === "listening" ? "Getting " + waiting + " ready…"
    : look !== "downloading" ? message
    : verifying ? "Checking the speech model" : "Downloading the speech model"
  property real wave: 0
  property bool waving: busy && seen && Style.motion.reduced !== true

  NumberAnimation on wave {
    from: 0
    to: 2 * Math.PI
    // style-values: the wave's own pace, one swing through the bars
    duration: 1100
    loops: Animation.Infinite
    running: root.waving
  }

  PillWindow {
    id: window
    name: "nova-dictation"
    shown: root.seen
    pops: true
    rowWidth: row.implicitWidth

    Row {
      id: row
      anchors.centerIn: parent
      height: root.card.rowHeight
      spacing: root.card.gap

      // As high as the voice while it listens, on its own after: at its
      // highest the pill's inkHeight, as every icon is.
      Row {
        visible: !root.inWords && root.look !== "done"
        height: parent.height
        spacing: root.barWidth

        Repeater {
          model: root.barCount

          Rectangle {
            required property int index
            readonly property real swing: root.look === "listening" ? 0.2 + 0.65 * root.loud : 0.45
            readonly property real value: 0.15 + swing * (0.5 + 0.5 * Math.sin(root.wave - index * 0.55))
            // To the whole pixel, or its ends blur.
            y: Math.round((parent.height - height) / 2)
            width: root.barWidth
            height: Math.max(width, Math.round(value * root.card.inkHeight))
            radius: width / 2
            color: Commons.Color.accent

            Behavior on height { NumberAnimation { duration: Style.motion.follow; easing.type: Easing.OutQuad } }
          }
        }
      }

      Words {
        visible: root.inWords || root.look === "done"
        text: root.look === "done" ? "󰄬" : root.look === "listening" ? "󰋋" : root.look === "downloading" ? "󰇚" : root.messageIcon
        font.pixelSize: root.card.glyphSize
        color: Commons.Color.accent
      }

      Words {
        visible: root.inWords
        width: Math.min(implicitWidth, root.card.wordsMax)
        text: root.words
        elide: Text.ElideRight
      }

      ProgressLine {
        visible: root.look === "downloading" && !root.verifying
        width: root.card.barLength
        anchors.verticalCenter: parent.verticalCenter
        ink: Commons.Color.popups.text
        fraction: root.progress / 100
      }

      Words {
        visible: text !== "" && root.look !== "listening" && root.inWords
        text: root.look !== "downloading" ? root.hint : root.verifying ? "" : root.progress + "%"
        color: Commons.Color.quieter(Commons.Color.popups.text, Commons.Color.popups.background, 0.6)
      }
    }
  }

  component Words: Text {
    anchors.verticalCenter: parent.verticalCenter
    textFormat: Text.PlainText
    font.family: Style.font.family
    font.pixelSize: Style.font.body
    color: Commons.Color.popups.text
  }
}
