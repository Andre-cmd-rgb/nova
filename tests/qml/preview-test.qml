// stub: bin/gdbus record
// stub: bin/gio record
// platform: wayland
// warns: Trying to disable
import QtQuick
import Quickshell
import Quickshell.Io
import "plugins/preview" as Preview

// Quick Look's window: a text read as its first part, a folder with its
// count, another file shown in place with a size of its own, a large
// picture decoded at the room's size and a small one at its own, each from
// a copy (Commons/Pictures.qml; tests/qml/picker-pictures-test.qml), the calls
// it makes to nova-previewer for a selection and for being closed, and
// Return, which opens the file and closes the window. gdbus and gio are
// recorded, not run.
ShellRoot {
  id: test

  function check(ok, what) {
    console.log((ok ? "ok   " : "FAIL ") + what)
  }

  Preview.Preview { id: preview }

  function window() {
    for (var i = 0; i < preview.data.length; i++)
      if (preview.data[i] && preview.data[i].contentItem !== undefined) return preview.data[i]
    return null
  }

  function all(ok) {
    var found = []
    function walk(item) {
      if (!item) return
      if (ok(item)) found.push(item)
      for (var i = 0; i < item.children.length; i++) walk(item.children[i])
    }
    walk(window().contentItem)
    return found
  }

  function shown(item) {
    for (var i = item; i; i = i.parent)
      if (!i.visible) return false
    return true
  }

  function note(text) {
    return all(function (i) { return i.text === text && shown(i) }).length > 0
  }

  FileView {
    id: calls
    path: Quickshell.env("HOME") + "/stub-calls"
    printErrors: false
    blockAllReads: true
  }

  function called(line) {
    calls.reload()
    return String(calls.text()).split("\n").indexOf(line) >= 0
  }

  function request(fields) {
    return JSON.stringify(Object.assign({ uri: "file:///x", path: "", name: "x", mime: "", kind: "other", type: "", size: -1, sizeText: "", items: -1, icon: [], seq: 1 }, fields))
  }

  Process {
    id: make
    // Two PNGs, 4000 by 3000 and 300 by 200, all white, and a bitmap the
    // shell does not decode itself (PBM).
    command: ["sh", "-c", "printf 'first\\tline\\nsecond\\n' >\"$HOME/notes.txt\" && "
      + "python3 -I -c '" + test.png + "' 4000 3000 >\"$HOME/large.png\" && "
      + "python3 -I -c '" + test.png + "' 300 200 >\"$HOME/small.png\" && "
      + "{ printf 'P4\\n300 200\\n'; head -c 7600 /dev/zero; } >\"$HOME/small.pbm\""]
  }

  // A white PNG of <1> by <2>, one bit a pixel.
  readonly property string png: "import struct, sys, zlib\n"
    + "w, h = int(sys.argv[1]), int(sys.argv[2])\n"
    + "def chunk(kind, data): return struct.pack(\">I\", len(data)) + kind + data + struct.pack(\">I\", zlib.crc32(kind + data))\n"
    + "rows = (b\"\\0\" + b\"\\xff\" * ((w + 7) // 8)) * h\n"
    + "sys.stdout.buffer.write(b\"\\x89PNG\\r\\n\\x1a\\n\" + chunk(b\"IHDR\", struct.pack(\">IIBBBBB\", w, h, 1, 0, 0, 0, 0)) + chunk(b\"IDAT\", zlib.compress(rows)) + chunk(b\"IEND\", b\"\"))"
  readonly property string copies: "file://" + Quickshell.env("XDG_RUNTIME_DIR") + "/nova/pictures/"

  property var steps: []
  property int tries: 0

  Timer {
    id: next
    interval: 50
    onTriggered: {
      if (test.steps.length === 0) {
        console.log("DONE")
        Qt.quit()
        return
      }
      if (test.steps[0]() === false && test.tries < 100) {
        test.tries++
      } else {
        if (test.tries >= 100) check(false, "a step that never came true (" + test.steps.length + " left)")
        test.tries = 0
        test.steps.shift()
      }
      next.restart()
    }
  }

  Component.onCompleted: {
    make.running = true
    var textSize
    steps = [
      function () { return !make.running },
      function () {
        var home = Quickshell.env("HOME")
        preview.open(request({ uri: "file://" + home + "/notes.txt", path: home + "/notes.txt", name: "notes.txt", kind: "text", type: "Plain text", size: 17, sizeText: "17 bytes", seq: 1 }))
      },
      function () { return preview.head !== "" },
      function () {
        check(window().visible && window().title === "Quick Look", "the window opens, titled Quick Look")
        check(preview.head === "first    line\nsecond\n", "a text's first part is read")
        check(note("notes.txt"), "its name is on the window")
        check(note("first    line\nsecond\n"), "and its text")
        textSize = Qt.size(window().implicitWidth, window().implicitHeight)
        check(window().minimumSize.width === textSize.width && window().maximumSize.height === textSize.height, "the window's size is fixed to the file's")
        preview.open(request({ uri: "file:///stuff", path: "/stuff", name: "stuff", kind: "folder", type: "Folder", items: 4, seq: 2 }))
      },
      function () {
        check(window().visible, "another file is shown in the same window")
        check(note("stuff") && note("4 items"), "a folder: its name, and how many items")
        check(preview.head === "", "the text of the file before is gone")
        check(window().implicitWidth < textSize.width, "and the window is the size of the folder's page, not the text's")
        var home = Quickshell.env("HOME")
        preview.open(request({ uri: "file://" + home + "/large.png", path: home + "/large.png", name: "large.png", mime: "image/png", kind: "image", drawn: true, seq: 3 }))
      },
      function () { return preview.pictured },
      function () {
        var cap = preview.picture.sourceSize
        var w = preview.picture.implicitWidth
        var h = preview.picture.implicitHeight
        check(w <= cap.width && h <= cap.height && (w === cap.width || h === cap.height),
          "a large picture is decoded as large as the room in the screen's pixels, no larger (" + w + "x" + h + ")")
        check(Math.abs(w / h - 4 / 3) < 0.01, "and keeps its proportions")
        check(Math.abs(preview.picture.width / preview.picture.height - 4 / 3) < 0.01, "and is drawn at them")
        check(preview.pictureSource.indexOf(test.copies) === 0, "and is shown from its copy, not the file")
        var home = Quickshell.env("HOME")
        preview.open(request({ uri: "file://" + home + "/small.png", path: home + "/small.png", name: "small.png", mime: "image/png", kind: "image", drawn: true, seq: 4 }))
      },
      function () { return preview.pictured && preview.info.name === "small.png" },
      function () {
        check(preview.picture.implicitWidth === 300 && preview.picture.implicitHeight === 200, "a small picture is decoded at its own size, never more")
        // The same file, as nova-previewer says of a format the shell does
        // not decode itself.
        var home = Quickshell.env("HOME")
        preview.open(request({ uri: "file://" + home + "/other.pbm", path: home + "/small.pbm", name: "other.pbm", mime: "image/x-portable-bitmap", kind: "image", seq: 5 }))
        check(preview.converted && preview.pictureSource !== "file://" + home + "/small.pbm" && !preview.moving,
          "a picture the shell does not decode itself is never handed to Qt: bin/thumb makes it a PNG in a sandbox")
        preview.open(request({ uri: "file:///stuff", path: "/stuff", name: "stuff", kind: "folder", type: "Folder", items: 4, seq: 2 }))
      },
      function () { return !preview.pictured },
      function () {
        preview.select(5)
      },
      function () { return called("gdbus call --session --dest org.gnome.NautilusPreviewer --object-path /org/gnome/NautilusPreviewer --method org.nova.Previewer.Select 5") },
      function () {
        check(true, "an arrow is sent to nova-previewer as the direction GTK numbers it")
        preview.openInApp()
      },
      function () { return called("gio open file:///stuff") },
      function () {
        check(!window().visible, "Return opens the file in its app, and closes the window")
      },
      function () { return called("gdbus call --session --dest org.gnome.NautilusPreviewer --object-path /org/gnome/NautilusPreviewer --method org.nova.Previewer.Closed 2") },
      function () {
        check(true, "nova-previewer is told which file's window closed")
        preview.open("not json")
        check(!window().visible, "a request that is not one opens nothing")
      }
    ]
    next.start()
  }
}
