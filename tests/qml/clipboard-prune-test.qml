// stub: bin/wl-paste clipboard-watch
// stub: bin/nova-session-pgrep nova-session-pgrep
// stub: bin/nova-clipboard-open clipboard-open
// stub: bin/prune-images clipboard-open
// warns: null/shell/plugins/clipboard/capture.sh
import QtQuick
import Quickshell
import Quickshell.Io
import "plugins/clipboard" as Clipboard

// What the clipboard history leaves behind goes when an entry leaves it, and
// not at every copy: the images no entry names (prune-images.sh, here a stub
// that says it ran), when an image entry left, and the files Open made of
// texts no entry holds (nova-clipboard-open --prune), when a text entry
// left; each once more a little later, as both spare a file written in the
// last minute. A full history (300 entries) drops its oldest at a copy; a
// copy already in the history moves to the top and drops nothing, nor does
// any copy before the history is full. Reading the history, as the shell
// starts, prunes both.
ShellRoot {
  id: test

  function check(ok, what) {
    console.log((ok ? "ok   " : "FAIL ") + what)
  }

  readonly property string home: Quickshell.env("HOME")
  readonly property string file: home + "/.local/state/nova/clipboard-history.json"

  // The history before the shell starts: 299 texts, an image the oldest.
  readonly property var seeded: {
    const list = []
    for (let i = 0; i < 299; i++) list.push({ type: "text", text: "text " + i })
    list.push({ type: "image", path: "/s/old.png", mime: "image/png" })
    return list
  }

  Process {
    running: true
    command: ["sh", "-c", 'mkdir -p "${0%/*}" && printf "%s\\n" "$1" >"$0"', test.file, JSON.stringify(test.seeded)]
    onExited: {
      holder.active = true
      test.steps = test.plan()
      test.next()
    }
  }

  Loader {
    id: holder
    active: false
    sourceComponent: Component {
      Clipboard.History {
        pruneDelay: 100
        lateDelay: 400
        imagesPruner: "prune-images"
      }
    }
  }

  // The stubs' calls since the last step, each as its program and its
  // words' count ("prune-images 0", "nova-clipboard-open --prune 299"),
  // sorted: the two prunes start together, in no order.
  property int seen: 0
  property int all: 0
  property var calls: []
  Process {
    id: reader
    command: ["cat", test.home + "/stub-calls"]
    stdout: StdioCollector {
      onStreamFinished: {
        const lines = text.split("\n").filter(line => line !== "" && !line.startsWith("nova-session-pgrep "))
        test.all = lines.length
        test.calls = lines.map(line => {
          const words = line.split(" ")
          return words[0] === "prune-images" ? "prune-images " + (words.length - 1)
            : words.slice(0, 2).join(" ") + (words[1] === "--prune" ? " " + (words.length - 2) : "")
        }).slice(test.seen).sort()
      }
    }
  }

  // Each step acts, then waits for the calls it expects to have arrived (the
  // last of them the late prune), looking every 50 ms, a failure after 10 s,
  // and checks them exactly: a call too many is there with the rest, as the
  // late prune is the last thing a step starts. A step that expects nothing
  // has nothing to wait for, so what it ran is checked with the calls of the
  // next step that expects some (a call it ran would be one too many there).
  property var steps: []
  property var want: []
  property string what: ""
  property string carried: ""
  property int left: 0
  function next() {
    if (steps.length === 0) {
      console.log("DONE")
      Qt.quit()
      return
    }
    const step = steps[0]
    steps = steps.slice(1)
    step.act()
    what = carried === "" ? step.what : carried + ", then " + step.what
    if (step.calls.length === 0) {
      carried = what
      next()
      return
    }
    carried = ""
    want = step.calls
    calls = []
    left = 200
    look.start()
  }
  Timer {
    id: look
    interval: 50
    repeat: true
    onTriggered: {
      if (reader.running) return
      if (test.calls.length < test.want.length && --test.left > 0) {
        reader.running = true
        return
      }
      stop()
      test.check(JSON.stringify(test.calls) === JSON.stringify(test.want.slice().sort()), test.what + " (ran: " + JSON.stringify(test.calls) + ")")
      test.seen = test.all
      test.next()
    }
  }

  function add(text) {
    holder.item.add(JSON.stringify({ type: "text", text: text }))
  }

  function plan() {
    return [
      { what: "the history read as the shell starts prunes the images and Open's files, and once more after", act: () => {},
        calls: ["prune-images 1", "nova-clipboard-open --prune 299", "prune-images 1", "nova-clipboard-open --prune 299"] },
      { what: "a copy that drops the oldest entry, an image, prunes the images alone", act: () => add("new 1"),
        calls: ["prune-images 0", "prune-images 0"] },
      { what: "a copy that drops the oldest entry, a text, prunes Open's files alone", act: () => add("new 2"),
        calls: ["nova-clipboard-open --prune 300", "nova-clipboard-open --prune 300"] },
      { what: "a copy already in the history moves it to the top and prunes nothing", act: () => add("text 5"),
        calls: [] },
      { what: "a text deleted prunes Open's files", act: () => holder.item.drop(0),
        calls: ["nova-clipboard-open --prune 299", "nova-clipboard-open --prune 299"] },
      { what: "a copy to a history that is not full prunes nothing", act: () => add("new 3"),
        calls: [] },
      { what: "copies close together, each dropping a text, prune once, and once more after", act: () => {
          holder.item.add(JSON.stringify({ type: "image", path: "/s/a.png", mime: "image/png" }))
          add("new 4")
          add("new 5")
        },
        calls: ["nova-clipboard-open --prune 299", "nova-clipboard-open --prune 299"] },
      { what: "Clear history prunes what its entries left, and has Open's files forgotten", act: () => holder.item.clear(),
        calls: ["prune-images 0", "nova-clipboard-open --prune 0", "nova-clipboard-open --forget", "prune-images 0", "nova-clipboard-open --prune 0"] }
    ]
  }
}
