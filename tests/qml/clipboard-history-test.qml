// stub: bin/wl-paste clipboard-watch
// stub: bin/nova-session-pgrep nova-session-pgrep
// stub: bin/nova-clipboard-open clipboard-open
// warns: null/shell/plugins/clipboard/capture.sh
// warns: null/shell/plugins/clipboard/prune-images.sh
import QtQuick
import Quickshell
import Quickshell.Io
import "plugins/clipboard" as Clipboard
import "plugins/clipboard/ClipboardHistory.js" as Model

// The clipboard history's rules: what an entry is, the history read from
// its file and capture.sh's lines, entries added and dropped, a copy of files,
// and what the picker shows and finds. The answers are those of the rules as
// they were before their rewrite. Then the history and its file
// (History.qml): a copy is written out once and not read back, a write
// from elsewhere is read, and Clear history has the texts Open made from it
// forgotten, once the emptied history is written (the write held a second
// behind others, so that a --forget that does not wait for it finds the
// history still in the file). The file's change does not always come back
// to its FileView after its own writes (Quickshell 0.3.2 drops a reload
// asked while a read or write is under way), so the test has it read the
// file again, until a read finds the last write, and checks that read.
ShellRoot {
  id: test
  function check(ok, what) {
    console.log((ok ? "ok   " : "FAIL ") + what)
  }

  // JSON leaves out what is undefined, and so does the test's answer.
  function same(one, other) {
    return JSON.stringify(one === undefined ? null : one) === JSON.stringify(other)
  }

  function history() {
    return [
      { type: "image", path: "/s/a.png", mime: "image/png", capturedAt: "Monday 14:05" },
      { type: "image", path: "/s/b.jpg", mime: "image/jpeg" },
      { type: "text", text: "file:///home/me/Pictures/cat%20one.JPG" },
      { type: "text", text: "file:///home/me/a.txt\r\nfile://localhost/home/me/b%zz.txt\nnot a file\nfile://relative/x\n" },
      { type: "text", text: "  Hello\n\tWorld  " },
      { type: "text", text: "file:///home/me/doc.pdf" },
      { type: "image", path: "/s/c.webp", mime: "image/webp", capturedAt: "Tuesday 09:00" }
    ]
  }

  // A turn later: Quickshell takes Qt.quit() only once the shell is up.
  Component.onCompleted: Qt.callLater(run)

  function run() {
    check(same(["text", "  ", "", { type: "text", text: " a " }, { kind: "text", text: "b" }, { type: "text", text: "  " }, { type: "text" }, { type: "text", text: 5 }, { type: "image", path: "/p.png" }, { type: "image", path: "/p.png", mime: "image/jpeg", capturedAt: "Mon" }, { type: "image", path: "/p.png", capturedAt: null }, { type: "image", path: "/p.png", capturedAt: 0 }, { type: "image", path: "/p.png", capturedAt: -5 }, { type: "image", path: "/p.png", capturedAt: "  " }, { type: "image", path: "/p.png", capturedAt: true }, { type: "image" }, { kind: "image", path: 7 }, { type: "video", path: "/v" }, null, undefined, 5, [], ["text"], { type: "text", kind: "image", text: "x" }, { type: "", kind: "text", text: "y" }].map(v => Model.entry(v)), [{"type":"text","text":"text"},null,null,{"type":"text","text":" a "},{"type":"text","text":"b"},null,null,{"type":"text","text":"5"},{"type":"image","path":"/p.png","mime":"image/png"},{"type":"image","path":"/p.png","mime":"image/jpeg","capturedAt":"Mon"},{"type":"image","path":"/p.png","mime":"image/png"},{"type":"image","path":"/p.png","mime":"image/png"},{"type":"image","path":"/p.png","mime":"image/png"},{"type":"image","path":"/p.png","mime":"image/png"},{"type":"image","path":"/p.png","mime":"image/png"},null,{"type":"image","path":"7","mime":"image/png"},null,null,null,null,null,null,{"type":"text","text":"x"},{"type":"text","text":"y"}]), "entries")
    check(same([Model.entryKey({ type: "text", text: "a" }), Model.entryKey({ type: "image", path: "/p" }), Model.entryKey({ type: "image" }), Model.entryKey({}), Model.entryKey(null), Model.entryKey({ type: "other", text: "t", path: "/p" })], ["text:a","image:/p","image:","text:","","text:t"]), "what makes two the same")
    check(same([Model.parse(JSON.stringify(["a", { type: "text", text: "b" }, null, { type: "image", path: "/x.png" }, "  ", { kind: "image", path: "/y.gif", mime: "image/gif" }])), Model.parse(""), Model.parse(null), Model.parse("garbage"), Model.parse("{}"), Model.parse("[]"), Model.parse("5"), Model.parse(" [\"x\"] ")], [[{"type":"text","text":"a"},{"type":"text","text":"b"},{"type":"image","path":"/x.png","mime":"image/png"},{"type":"image","path":"/y.gif","mime":"image/gif"}],[],[],[],[],[],[],[{"type":"text","text":"x"}]]), "the history read")
    check(same([Model.parseLine(JSON.stringify({ type: "text", text: "hi" })), Model.parseLine("  " + JSON.stringify({ type: "image", path: "/z.png" }) + "\n"), Model.parseLine(""), Model.parseLine(null), Model.parseLine("{bad"), Model.parseLine("\"just text\""), Model.parseLine("42"), Model.parseLine("   ")], [{"type":"text","text":"hi"},{"type":"image","path":"/z.png","mime":"image/png"},null,null,null,{"type":"text","text":"just text"},null,null]), "capture.sh's lines")
    check(same([Model.added([{ type: "text", text: "a" }, { type: "text", text: "b" }, { type: "text", text: "c" }], { type: "text", text: "b" }, 10), Model.added([{ type: "text", text: "a" }, { type: "text", text: "b" }, { type: "text", text: "c" }], { type: "text", text: "d" }, 2), Model.added([], { type: "image", path: "/p" }, 5), Model.added([{ type: "image", path: "/p" }], { type: "image", path: "/p" }, 1)], [[{"type":"text","text":"b"},{"type":"text","text":"a"},{"type":"text","text":"c"}],[{"type":"text","text":"d"},{"type":"text","text":"a"}],[{"type":"image","path":"/p"}],[{"type":"image","path":"/p"}]]), "an entry added")
    check(same([Model.removed(["a", "b", "c"], 1), Model.removed(["a", "b", "c"], 3), Model.removed(["a", "b", "c"], -1), Model.removed(["a", "b", "c"], "0"), Model.removed([], 0), Model.removed(["a"], undefined)], [["a","c"],["a","b","c"],["a","b","c"],["b","c"],[],["a"]]), "an entry dropped")
    check(same(["file:///a/b.txt", "file:///a/b.txt\r\nfile:///c%20d/e.png\n", "  file:///spaced  ", "file://localhost/x/y", "file://localhostx/y", "file://host/z", "file:///bad%zzpath", "file:///", "plain text", "", "FILE:///upper", "file:///a\n\nfile:///b", "file://localhost/%41%42"].map(t => Model.filePaths(t)), [["/a/b.txt"],["/a/b.txt","/c d/e.png"],["/spaced"],["/x/y"],[],[],["/bad%zzpath"],["/"],[],[],[],["/a","/b"],["/AB"]]), "a copy of files")
    check(same([Model.shownText("short"), Model.shownText("a".repeat(8192)).length, Model.shownText("a".repeat(9000)).length, Model.shownText("a".repeat(5000) + "\n" + "b".repeat(5000)).length, Model.shownText("\n" + "c".repeat(9000)).length, Model.shownText("d".repeat(8192) + "\n" + "e").length, Model.shownText("f".repeat(100) + "\n" + "g".repeat(8092) + "\n").length, Model.shownLength], ["short",8192,8192,5000,8192,8192,100,8192]), "what the picker reads of an entry")
    check(same(Model.views(history()), [{"kind":"image","whole":"","label":"Screenshot from Monday 14:05","picture":"/s/a.png","path":"/s/a.png","mime":"image/png","place":0,"search":"image screenshot image/png monday 14:05"},{"kind":"image","whole":"","label":"Image","picture":"/s/b.jpg","path":"/s/b.jpg","mime":"image/jpeg","place":1,"search":"image screenshot image/jpeg "},{"kind":"file","whole":"/home/me/Pictures/cat one.JPG","label":"cat one.JPG","picture":"/home/me/Pictures/cat one.JPG","path":"/home/me/Pictures/cat one.JPG","mime":"text/plain","place":2,"search":"file:///home/me/pictures/cat%20one.jpg cat one.jpg"},{"kind":"file","whole":"/home/me/a.txt\n/home/me/b%zz.txt","label":"2 files","picture":"","path":"","mime":"text/plain","place":3,"search":"file:///home/me/a.txt\r\nfile://localhost/home/me/b%zz.txt\nnot a file\nfile://relative/x\n 2 files"},{"kind":"text","whole":"  Hello\n\tWorld  ","label":" Hello World ","picture":"","path":"","mime":"text/plain","place":4,"search":"  hello\n\tworld   "},{"kind":"file","whole":"/home/me/doc.pdf","label":"doc.pdf","picture":"","path":"/home/me/doc.pdf","mime":"text/plain","place":5,"search":"file:///home/me/doc.pdf doc.pdf"},{"kind":"image","whole":"","label":"Image from Tuesday 09:00","picture":"/s/c.webp","path":"/s/c.webp","mime":"image/webp","place":6,"search":"image screenshot image/webp tuesday 09:00"}]), "what the picker shows")
    // A picture's time, kept in seconds, on the clock's hours; an older
    // Nova's words as they are.
    const at = new Date(2026, 0, 5, 14, 5).getTime() / 1000
    const picture = [Model.entry({ type: "image", path: "/s/d.png", capturedAt: at }), Model.entry({ type: "image", path: "/s/e.png", capturedAt: "Monday 14:05" })]
    check(same([picture[0].capturedAt === at, Model.views(picture)[0].label, Model.views(picture, true)[0].label, Model.views(picture, false).map(v => v.label), Model.views(picture, false)[0].search],
      [true, "Screenshot from Monday 14:05", "Screenshot from Monday 14:05", ["Screenshot from Monday 2:05 PM", "Screenshot from Monday 14:05"], "image screenshot image/png monday 2:05 pm"]), "a picture's time, on the clock's hours")
    // One kept with no time, as 0, says none.
    check(same(Model.views([Model.entry({ type: "image", path: "/s/f.png", capturedAt: 0 })])[0].label, "Image"), "a picture with no time says none, not \"Screenshot from 0\"")
    // An older entry() kept a 0 as "0", and a -5 as "-5": words that are
    // only a number are that number, a time where it is above 0.
    check(same(["0", "-5", " -5 ", "+0", "0.0", "-.5", " 1767359100 ", "+60", "1e9", "0x10", "5 PM", "-"].map(at => Model.entry({ type: "image", path: "/p.png", capturedAt: at }).capturedAt),
      [undefined, undefined, undefined, undefined, undefined, undefined, 1767359100, 60, "1e9", "0x10", "5 PM", "-"]), "a time kept as a number's words")
    check(same(Model.views(["0", "-5"].map(at => Model.entry({ type: "image", path: "/s/g.png", capturedAt: at }))).map(v => v.label), ["Image", "Image"]), "a picture an older Nova kept with \"0\" says none, not \"Screenshot from 0\"")
    check(same([Model.rows(Model.views(history()), "", 50).map(r => r.place), Model.rows(Model.views(history()), "  HELLO ", 50).map(r => r.place), Model.rows(Model.views(history()), "screenshot", 50).map(r => r.place), Model.rows(Model.views(history()), "image", 2).map(r => r.place), Model.rows(Model.views(history()), "2 files", 50).map(r => r.place), Model.rows(Model.views(history()), "jpeg", 50).map(r => r.place), Model.rows(Model.views(history()), null, 3).map(r => r.place), Model.rows(Model.views(history()), "nothing like it", 50).map(r => r.place), Model.rows(Model.views(history()), "", 0).map(r => r.place)], [[0,1,2,3,4,5,6],[4],[0,1,6],[0,1],[3],[1],[0,1,2],[],[]]), "and finds")

    seed.running = true
  }

  // ------------------------------------------------------------ the file

  readonly property string file: Quickshell.env("HOME") + "/.local/state/nova/clipboard-history.json"
  property int updates: 0
  property var steps: []

  // Runs the steps in turn, each once the one before has said it is done
  // (returned true), polling; a step that never is ends the test.
  function then(list) {
    steps = list
    waited = 0
    poll.start()
  }
  property int waited: 0
  Timer {
    id: poll
    interval: 50
    repeat: true
    onTriggered: {
      if (test.steps.length === 0) return stop()
      if (test.steps[0]()) {
        test.steps = test.steps.slice(1)
        test.waited = 0
      } else if (++test.waited > 100) {
        stop()
        check(false, "the history's file: a step that never came to pass")
        finish()
      }
    }
  }

  function finish() {
    console.log("DONE")
    Qt.quit()
  }

  // A history on disk before the shell starts.
  Process {
    id: seed
    command: ["sh", "-c", 'mkdir -p "${0%/*}" && printf \'[{"type":"text","text":"before"}]\\n\' >"$0"', test.file]
    onExited: {
      holder.active = true
      test.then([
        () => holder.item && holder.item.entries.length === 1 && holder.item.entries[0].text === "before",
        function () {
          check(test.updates === 1, "the history is read from its file as the shell starts")
          for (const word of ["one", "two", "three"]) holder.item.add(JSON.stringify({ type: "text", text: word }))
          check(test.updates === 4 && holder.item.entries.map(e => e.text).join(" ") === "three two one before", "each copy goes on top, at once")
          kept = holder.item.entries
          return true
        },
        // Read again at each look until a read finds the last write (one
        // asked while a read or write is under way is dropped).
        function () {
          if (!test.ownRead) holder.item.file.reload()
          return test.ownRead
        },
        function () {
          check(test.updates === 4 && holder.item.entries === kept, "the history's own writes are not read back: once a copy, not twice")
          // Nor kept twice: what it wrote and has not read back is known by
          // its md5, not held whole (a history of 150 is 200 KiB of JSON,
          // and eight copies of it were kept).
          const written = JSON.stringify(holder.item.entries) + "\n"
          check(!test.holdsText(holder.item, written), "the history keeps no copy of what it wrote, only the entries")
          disk.running = true
          return true
        },
        () => !disk.running && disk.done,
        function () {
          check(disk.text === JSON.stringify(holder.item.entries) + "\n", "the file holds the history as compact JSON, ending in a newline")
          elsewhere.running = true
          return true
        },
        () => holder.item.entries.length === 1 && holder.item.entries[0].text === "elsewhere",
        function () {
          check(test.updates === 5, "a write from elsewhere is read, once")
          back.running = true
          return true
        },
        () => holder.item.entries.length === 4 && holder.item.entries.map(e => e.text).join(" ") === "three two one before",
        function () {
          check(test.updates === 6, "an outside write matching an earlier own write is read too")
          fifo.running = true
          return true
        },
        () => !fifo.running && test.threads > 0,
        // Clear history with its write held: each of FileView's threads
        // waits on a write to a FIFO, until the releaser opens it a second
        // later, and the history's write waits behind them. A --forget that
        // does not wait for the write finds the file as it was.
        function () {
          release.running = true
          for (let i = 0; i < holds.count; i++) holds.objectAt(i).setText("x")
          test.clearing = true
          holder.item.clear()
          check(!test.forgetting().running && !test.savedCleared, "Clear history's --forget waits for the emptied history to be written")
          return true
        },
        // The stub's calls, read again at each look until --forget is there.
        function () {
          if (!calls.running) calls.running = true
          return calls.text.split("\n").indexOf("nova-clipboard-open --forget") >= 0
        },
        function () {
          check(holder.item.entries.length === 0 && test.savedCleared, "Clear history empties the history, and once that is written, the texts Open made from it are forgotten")
          disk.command = ["cat", Quickshell.env("HOME") + "/history-at-forget"]
          disk.done = false
          disk.running = true
          return true
        },
        () => !disk.running && disk.done,
        function () {
          check(disk.text === "[]\n", "--forget runs once the emptied history is in its file, not before")
          disk.command = ["cat", test.file]
          disk.done = false
          disk.running = true
          return true
        },
        () => !disk.running && disk.done && test.released === holds.count,
        function () {
          check(disk.text === "[]\n", "the history's file is empty after Clear history")
          release.running = false
          // The prune names the texts the history holds, by the md5 of
          // each as Open's file holds it, its newlines at the end dropped
          // (md5sum's, of "picked"); not an image.
          holder.item.add(JSON.stringify({ type: "text", text: "picked\n\n" }))
          holder.item.add(JSON.stringify({ type: "image", path: "/nowhere/x.png" }))
          holder.item.pruneNow(true, true)
          return true
        },
        function () {
          if (!calls.running) calls.running = true
          return calls.text.split("\n").indexOf("nova-clipboard-open --prune da0845243149a123a57f55631d22eec8") >= 0
        },
        function () {
          check(true, "the files Open made of texts the history no longer holds are pruned with its images")
          finish()
          return true
        }
      ])
    }
  }
  property var kept: null
  // A property of <object>'s, or an item of a list one holds, that is the
  // string <text>.
  function holdsText(object, text) {
    for (const name of Object.keys(object)) {
      const value = object[name]
      if (value === text) return true
      if (Array.isArray(value) && value.indexOf(text) >= 0) return true
    }
    return false
  }
  // History's --forget, found among what it holds.
  function forgetting() {
    const held = holder.item.resources
    for (let i = 0; i < held.length; i++)
      if (held[i].command && held[i].command[1] === "--forget") return held[i]
    return null
  }
  // FileView's threads, as many as the processors (Qt's ideal count), and
  // writes that hold them: two more than that, to a FIFO no one reads yet.
  readonly property string fifoPath: Quickshell.env("HOME") + "/hold"
  property int threads: 0
  property int released: 0
  Process {
    id: fifo
    command: ["sh", "-c", 'mkfifo "$0" && nproc', test.fifoPath]
    stdout: StdioCollector {
      onStreamFinished: test.threads = parseInt(text)
    }
  }
  Instantiator {
    id: holds
    model: test.threads > 0 ? test.threads + 2 : 0
    delegate: FileView {
      path: test.fifoPath
      preload: false
      atomicWrites: false
      printErrors: false
      onSaved: test.released++
    }
  }
  // Opens the FIFO a second after it starts, and holds it open: each held
  // write then goes, the history's after them. Started before the writes,
  // so that it lets them go whatever the test does.
  Process {
    id: release
    command: ["sh", "-c", 'sleep 1 && exec 3<>"$0" && exec sleep 60', test.fifoPath]
  }
  // The history's write, once Clear history has begun, said saved.
  property bool clearing: false
  property bool savedCleared: false
  // A read of the file found the history's last write. History's own
  // onLoaded has taken it, or not, by then: it was connected first.
  property bool ownRead: false
  Connections {
    target: holder.item ? holder.item.file : null
    function onLoaded() {
      if (test.kept && Qt.md5(holder.item.file.text()) === holder.item.heldSum) test.ownRead = true
    }
    function onSaved() {
      if (test.clearing) test.savedCleared = true
    }
  }

  Process {
    id: disk
    property bool done: false
    property string text: ""
    command: ["cat", test.file]
    stdout: StdioCollector {
      onStreamFinished: { disk.text = text; disk.done = true }
    }
  }

  Process {
    id: calls
    property string text: ""
    command: ["cat", Quickshell.env("HOME") + "/stub-calls"]
    stdout: StdioCollector {
      onStreamFinished: calls.text = text
    }
  }

  Process {
    id: elsewhere
    command: ["sh", "-c", 'printf \'[{"type":"text","text":"elsewhere"}]\\n\' >"$0.part" && mv "$0.part" "$0"', test.file]
  }

  Process {
    id: back
    command: ["sh", "-c", 'printf "%s" "$1" >"$0.part" && mv "$0.part" "$0"', test.file, disk.text]
  }

  Loader {
    id: holder
    active: false
    sourceComponent: Component {
      Clipboard.History { onUpdated: test.updates++ }
    }
  }
}
