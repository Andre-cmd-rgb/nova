// platform: wayland
// stub: bin/dictation-helper dictation-helper
// stub: bin/dictation-daemon dictation-daemon
import QtQuick
import Quickshell
import Quickshell.Io
import "plugins/dictation" as DictationPlugin

// A dictation's end as nova-dictationd gives it: the words, or a reason,
// and the connection left for the shell to close. The shell closes it, so
// that Quickshell never sees the daemon close first, which it logs as a
// warning (PeerClosedError); this test lets no warning pass (tests/qml/run
// fails on any). The daemon is a stand-in outside Quickshell (stubs/
// dictation-daemon), as a Socket of Quickshell's own would warn as the
// shell closes it.
ShellRoot {
  id: test

  readonly property string home: Quickshell.env("HOME")
  readonly property string folder: Quickshell.env("XDG_RUNTIME_DIR") + "/nova"

  function check(ok, what) {
    console.info((ok ? "ok   " : "FAIL ") + what)
  }

  // The answers' mode, then the daemon, listening once its socket is there.
  Process {
    id: setup
    property string mode: "words"
    command: ["sh", "-c", 'printf %s "$1" >"$HOME/mode"; mkdir -p -m 700 "$2"', "sh", mode, test.folder]
    running: true
    onExited: {
      if (daemon.running) return
      daemon.running = true
      listening.running = true
    }
  }

  Process {
    id: daemon
    command: ["dictation-daemon", "listen", test.folder + "/dictation.sock"]
  }

  Process {
    id: listening
    command: ["sh", "-c", 'for i in $(seq 100); do [ -S "$1" ] && exit 0; sleep 0.05; done; exit 1', "sh", test.folder + "/dictation.sock"]
    onExited: next.start()
  }

  DictationPlugin.Dictation {
    id: dictation
    helper: "dictation-helper"
    dictationd: "dictation-helper"
    source: ({ audio: { muted: false } })
  }

  function read(name) {
    reader.path = home + "/" + name
    reader.reload()
    return String(reader.text() || "")
  }

  FileView {
    id: reader
    blockAllReads: true
    printErrors: false
  }

  property int step: 0
  property int tries: 0

  readonly property var steps: [
    () => dictation.readiness === "ready",
    () => {
      dictation.press()
      return true
    },
    () => dictation.phase === "listening" && dictation.reached,
    () => {
      dictation.finish()
      return true
    },
    () => dictation.phase === "done" && read("inserted") === "Hello world. \n" && read("closes") === "closed\n",
    () => {
      check(true, "the words pasted, the shell closes the connection")
      setup.mode = "busy"
      setup.running = true
      return true
    },
    () => !setup.running,
    () => {
      dictation.press()
      return true
    },
    () => dictation.phase === "message" && read("closes") === "closed\nclosed\n",
    () => {
      check(dictation.message === "Dictation is busy", "a reason said, the shell closes the connection (" + dictation.message + ")")
      daemon.running = false
      return true
    }
  ]

  Timer {
    id: next
    interval: 50
    onTriggered: {
      if (test.step >= test.steps.length) {
        console.info("DONE")
        Qt.quit()
        return
      }
      if (test.steps[test.step]()) {
        test.step++
        test.tries = 0
      } else if (++test.tries >= 100) {
        test.check(false, "step " + test.step + " timed out (phase=" + dictation.phase + " message=" + dictation.message + ")")
        daemon.running = false
        console.info("DONE")
        Qt.quit()
        return
      }
      next.restart()
    }
  }
}
