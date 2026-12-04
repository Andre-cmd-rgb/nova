// platform: wayland
// stub: bin/dictation-helper dictation-helper
// warns: PeerClosedError
// warns: ServerNotFoundError
import QtQuick
import Quickshell
import Quickshell.Io
import "plugins/dictation" as DictationPlugin

// The shell's side of the dictation protocol (Dictation.qml) against a
// stand-in Unix socket: start, listening, finish and words pasted; finish
// queued before the connection opens; cancel flushed before closing; the
// daemon closing mid-dictation (while listening and while transcribing);
// "busy"; empty words ("Nothing heard"); the microphone worked out ahead
// named in the start, and a muted one said by its name, by the shell or by
// the daemon; one gone since not named; the words said till the microphone
// stopped pasted; a Bluetooth headset's microphone got ready until its
// first sound; the microphone asked for only once the model is there; and
// an unreachable socket.
ShellRoot {
  id: test

  readonly property string folder: Quickshell.env("XDG_RUNTIME_DIR") + "/nova"
  readonly property string socketPath: folder + "/dictation.sock"
  readonly property string insertedPath: Quickshell.env("HOME") + "/inserted"

  function check(ok, what) {
    console.log((ok ? "ok   " : "FAIL ") + what)
  }

  // Stand-in nova-dictationd on the exact path Dictation.qml connects to.
  property var currentClient: null
  property var received: []
  property int closes: 0
  property var onLine: null

  Process {
    id: mkdir
    command: ["mkdir", "-p", "-m", "700", test.folder]
    running: true
    onExited: {
      server.active = true
      next.start()
    }
  }

  // nova-dictationd's choice ahead, as the stand-in helper answers it.
  Process {
    id: writeMic
    property bool done: false
    command: ["sh", "-c", "printf 'desk.mic\\tDesk Mic\\t\\n' >\"$HOME/microphone-now\""]
    onExited: done = true
  }

  Process {
    id: unlinkSock
    property bool done: false
    command: ["rm", "-f", test.socketPath]
    onExited: done = true
  }

  SocketServer {
    id: server
    active: false
    path: test.socketPath

    handler: Socket {
      id: client
      parser: SplitParser {
        onRead: function (line) {
          test.received = test.received.concat([line])
          if (test.onLine) test.onLine(client, line)
        }
      }
      onConnectedChanged: {
        if (connected) test.currentClient = client
        else {
          if (test.currentClient === client) test.currentClient = null
          test.closes++
        }
      }
    }
  }

  function reply(client, obj) {
    client.write(JSON.stringify(obj) + "\n")
    client.flush()
  }

  function closeClient(client) {
    client.flush()
    client.connected = false
  }

  DictationPlugin.Dictation {
    id: dictation
    helper: "dictation-helper"
    source: ({ audio: { muted: false } })
  }

  FileView {
    id: insertedFile
    path: test.insertedPath
    blockAllReads: true
    printErrors: false
  }

  function inserted() {
    insertedFile.reload()
    return String(insertedFile.text() || "")
  }

  property int step: 0
  property int tries: 0
  property int closesBefore: 0

  readonly property var steps: [
    // Wait for initial readiness check ("ready").
    () => dictation.readiness === "ready",

    // 1. Start -> listening -> finish -> words pasted.
    () => {
      received = []
      onLine = (c, line) => {
        if (line === "start") reply(c, { type: "listening" })
        else if (line === "finish") {
          reply(c, { type: "text", text: "Hello world. " })
          closeClient(c)
        }
      }
      dictation.press()
      return true
    },
    () => received.length === 1 && received[0] === "start" && dictation.phase === "listening",
    () => {
      check(dictation.reached && dictation.phase === "listening", "start opens the socket and stays listening")
      dictation.finish()
      return true
    },
    () => dictation.phase === "done" && currentClient === null && inserted() === "Hello world. \n",
    () => {
      check(received.join(",") === "start,finish", "finish sends finish after start (" + received.join(",") + ")")
      check(dictation.phase === "done" && inserted() === "Hello world. \n", "words answer delivers text to helper and marks done")
      return true
    },

    // 2. Finish right after press: start and finish arrive in order, words paste.
    () => {
      received = []
      onLine = (c, line) => {
        if (line === "start") reply(c, { type: "listening" })
        else if (line === "finish") {
          reply(c, { type: "text", text: "Quick. " })
          closeClient(c)
        }
      }
      dictation.press()
      dictation.finish()
      return true
    },
    () => dictation.phase === "done" && currentClient === null && inserted() === "Hello world. \nQuick. \n",
    () => {
      check(received.join(",") === "start,finish", "immediate finish after press arrives after start (" + received.join(",") + ")")
      return true
    },

    // 3. Cancel while listening flushes "cancel" and closes the connection.
    () => {
      received = []
      closesBefore = closes
      onLine = (c, line) => {
        if (line === "start") reply(c, { type: "listening" })
      }
      dictation.press()
      return true
    },
    () => received.length === 1 && received[0] === "start" && dictation.reached,
    () => {
      dictation.cancel()
      return true
    },
    () => closes > closesBefore && currentClient === null,
    () => {
      check(dictation.phase === "idle", "cancel returns the pill to idle")
      check(received.join(",") === "start,cancel", "cancel is flushed to the daemon before closing (" + received.join(",") + ")")
      return true
    },

    // 4. Daemon closes mid-dictation while listening -> "Dictation stopped".
    () => {
      received = []
      onLine = (c, line) => {
        if (line === "start") {
          reply(c, { type: "listening" })
          closeClient(c)
        }
      }
      dictation.press()
      return true
    },
    () => dictation.phase === "message" && currentClient === null,
    () => {
      check(dictation.message === "Dictation stopped", "daemon gone while listening says Dictation stopped (" + dictation.message + ")")
      return true
    },

    // 5. Daemon closes mid-dictation while transcribing -> "Could not transcribe".
    () => {
      received = []
      onLine = (c, line) => {
        if (line === "start") reply(c, { type: "listening" })
        else if (line === "finish") closeClient(c)
      }
      dictation.press()
      return true
    },
    () => received.length === 1 && received[0] === "start" && dictation.reached,
    () => {
      dictation.finish()
      return true
    },
    () => dictation.phase === "message" && currentClient === null,
    () => {
      check(dictation.message === "Could not transcribe", "daemon gone while transcribing says Could not transcribe (" + dictation.message + ")")
      return true
    },

    // 6. "busy" error -> "Dictation is busy".
    () => {
      received = []
      onLine = (c, line) => {
        if (line === "start") {
          reply(c, { type: "error", error: "busy" })
          closeClient(c)
        }
      }
      dictation.press()
      return true
    },
    () => dictation.phase === "message" && currentClient === null,
    () => {
      check(dictation.message === "Dictation is busy", "busy error says Dictation is busy (" + dictation.message + ")")
      return true
    },

    // 7. Empty text -> "Nothing heard", nothing pasted.
    () => {
      received = []
      onLine = (c, line) => {
        if (line === "start") reply(c, { type: "listening" })
        else if (line === "finish") {
          reply(c, { type: "text", text: "" })
          closeClient(c)
        }
      }
      dictation.press()
      return true
    },
    () => received.length === 1 && received[0] === "start" && dictation.reached,
    () => {
      dictation.finish()
      return true
    },
    () => dictation.phase === "message" && currentClient === null,
    () => {
      check(dictation.message === "Nothing heard", "empty words say Nothing heard (" + dictation.message + ")")
      check(inserted() === "Hello world. \nQuick. \n", "cancel, errors and empty words paste nothing (" + JSON.stringify(inserted()) + ")")
      return true
    },

    // 8. The microphone worked out ahead is named in the start.
    () => {
      writeMic.running = true
      return true
    },
    () => writeMic.done,
    () => {
      dictation.pipewireNodes = [{ name: "desk.mic", audio: { muted: false } }]
      dictation.lookMicrophone()
      return true
    },
    () => !!dictation.nextMicrophone && dictation.nextMicrophone.node === "desk.mic",
    () => {
      received = []
      onLine = (c, line) => {
        if (line.indexOf("start") === 0) reply(c, { type: "listening", microphone: "desk.mic" })
      }
      dictation.press()
      return true
    },
    () => received.length === 1 && dictation.reached,
    () => {
      check(received[0] === "start desk.mic", "the start names the microphone worked out ahead (" + received[0] + ")")
      check(dictation.microphone === "desk.mic", "and the wave follows the one the daemon names")
      check(dictation.readying === "", "and listens at once, as it is no headset's")
      dictation.cancel()
      return true
    },
    () => currentClient === null && dictation.microphone === null,

    // 9. A muted microphone is said by its name, and nothing is asked.
    () => {
      received = []
      dictation.pipewireNodes = [{ name: "desk.mic", audio: { muted: true } }]
      dictation.press()
      return true
    },
    () => dictation.phase === "message",
    () => {
      check(dictation.message === "Desk Mic is muted" && received.length === 0,
        "a muted microphone is said by its name (" + dictation.message + "), and not opened")
      check(dictation.hint === "Unmute it in Settings → Dictation", "and where to unmute it (" + dictation.hint + ")")
      return true
    },

    // 10. The daemon's word that it is muted, by its name.
    () => {
      received = []
      dictation.pipewireNodes = [{ name: "desk.mic", audio: { muted: false } }]
      onLine = (c, line) => {
        if (line.indexOf("start") === 0) {
          reply(c, { type: "error", error: "muted", microphone: "Desk Mic" })
          closeClient(c)
        }
      }
      dictation.press()
      return true
    },
    () => dictation.phase === "message" && currentClient === null,
    () => {
      check(dictation.message === "Desk Mic is muted", "the daemon's muted says the microphone's name (" + dictation.message + ")")
      return true
    },

    // 11. One worked out ahead and gone since is not named: the daemon
    // chooses.
    () => {
      received = []
      dictation.pipewireNodes = []
      onLine = (c, line) => {
        if (line.indexOf("start") === 0) reply(c, { type: "listening" })
      }
      dictation.press()
      return true
    },
    () => received.length === 1 && dictation.reached,
    () => {
      check(!!dictation.nextMicrophone && dictation.nextMicrophone.node === "desk.mic" && received[0] === "start",
        "a microphone gone since it was worked out is not named (" + received[0] + ")")
      dictation.cancel()
      return true
    },
    () => currentClient === null,

    // 12. The microphone stopped before the let-go: the words said till
    // then are pasted, and it says so.
    () => {
      received = []
      dictation.pipewireNodes = [{ name: "desk.mic", audio: { muted: false } }]
      onLine = (c, line) => {
        if (line.indexOf("start") === 0) {
          reply(c, { type: "listening", microphone: "desk.mic" })
          reply(c, { type: "text", text: "Said so far. ", stopped: true })
          closeClient(c)
        }
      }
      dictation.press()
      return true
    },
    () => dictation.phase === "message" && currentClient === null && inserted().endsWith("Said so far. \n"),
    () => {
      check(dictation.message === "The microphone stopped",
        "the words said till the microphone stopped are pasted, and it says so (" + dictation.message + ")")
      return true
    },

    // 13. A Bluetooth headset's microphone gives silence until its call is
    // up: the pill gets it ready until its first sound.
    () => {
      received = []
      dictation.pipewireNodes = [{ name: "bluez_input.00:1B:66:00:00:01", description: "HD 450SE", audio: { muted: false } }]
      onLine = (c, line) => {
        if (line.indexOf("start") === 0) reply(c, { type: "listening", microphone: "bluez_input.00:1B:66:00:00:01" })
      }
      dictation.peak = 0
      dictation.press()
      return true
    },
    () => dictation.microphone === "bluez_input.00:1B:66:00:00:01",
    () => {
      check(dictation.readying === "HD 450SE", "a headset's microphone is got ready until it sounds (" + dictation.readying + ")")
      dictation.peak = 0.0003
      return true
    },
    () => dictation.readying === "",
    () => {
      check(dictation.sounded && dictation.phase === "listening", "and it listens from its first sound")
      dictation.cancel()
      return true
    },
    () => currentClient === null,

    // 14. Without the model, PipeWire is not asked for the microphone.
    () => {
      if (dictation.microphoneProc.running) return false
      dictation.readiness = "no-model"
      dictation.lookMicrophone()
      var asked = dictation.microphoneProc.running
      dictation.readiness = "ready"
      check(!asked && dictation.microphoneProc.running, "the microphone is asked for only once the model is there")
      return true
    },

    // 15. Unreachable socket -> "Dictation could not start".
    () => {
      server.active = false
      unlinkSock.done = false
      unlinkSock.running = true
      return true
    },
    () => unlinkSock.done,
    () => {
      dictation.press()
      return true
    },
    () => dictation.phase === "message",
    () => {
      check(dictation.message === "Dictation could not start", "unreachable socket says Dictation could not start (" + dictation.message + ")")
      return true
    }
  ]

  Timer {
    id: next
    interval: 50
    onTriggered: {
      if (test.step >= test.steps.length) {
        console.log("DONE")
        Qt.quit()
        return
      }
      if (test.steps[test.step]()) {
        test.step++
        test.tries = 0
      } else if (++test.tries >= 80) {
        test.check(false, "step " + test.step + " timed out (phase=" + dictation.phase + " msg=" + dictation.message + " received=" + test.received.join(",") + ")")
        console.log("DONE")
        Qt.quit()
        return
      }
      next.restart()
    }
  }
}
