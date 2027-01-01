// stub: bin/gdbus record
// stub: bin/gio record
// platform: wayland
// warns: Trying to disable
import QtQuick
import Quickshell
import Quickshell.Io
import "lib"
import "plugins/preview" as Preview

// Quick Look's window, file by file in place: pictures as large as the room at
// most, from copies or from what bin/thumb makes of them (a PDF, a film, a
// song, a format the shell does not draw itself), a text, a folder; and what it
// tells nova-previewer. gdbus and gio are recorded, not run. Pictures go to
// CI's.
ShellRoot {
  id: test

  function check(ok, what) {
    console.log((ok ? "ok   " : "FAIL ") + what)
  }

  function same(got, want, what) {
    const ok = JSON.stringify(got) === JSON.stringify(want)
    check(ok, what + (ok ? "" : ": got " + JSON.stringify(got) + ", want " + JSON.stringify(want)))
  }

  Preview.Preview { id: preview }
  property var window: null
  readonly property string home: Quickshell.env("HOME")

  Waiter {
    id: waiter
    seconds: 10
  }

  Process {
    id: sh
    property var then: null
    onExited: code => {
      if (code !== 0) test.check(false, "a script of the test's ends well: " + command[2])
      then()
    }
  }
  function run(script, then) {
    sh.then = then
    sh.command = ["sh", "-euc", script, "sh", home]
    sh.running = true
  }

  // What is written and seen on the window.
  function words() {
    const found = []
    const walk = item => {
      if (!item.visible) return
      if (item.text) found.push(item.text)
      for (const child of item.children) walk(child)
    }
    walk(window.contentItem)
    return found
  }

  FileView {
    id: calls
    path: test.home + "/stub-calls"
    printErrors: false
    blockAllReads: true
  }
  function called(line) {
    calls.reload()
    return String(calls.text()).split("\n").includes(line)
  }
  readonly property string told: "gdbus call --session --dest org.gnome.NautilusPreviewer --object-path /org/gnome/NautilusPreviewer --method org.nova.Previewer."

  property int seq: 0
  function show(name, fields) {
    const path = home + "/" + name
    preview.open(JSON.stringify(Object.assign({ uri: "file://" + path, path: path, name: name, kind: "other", type: "", size: 2048, sizeText: "2.0 kB",
      items: -1, icon: [], seq: ++seq }, fields)))
  }

  // Each in turn: what is opened, until when, and what is then checked. All
  // end among CI's pictures, a moment after for the window's new size.
  property var looks: []
  function go() {
    const look = looks.shift()
    if (!look) return tell()
    const [name, fields, ready, checks] = look
    show(name, fields)
    waiter.when(ready, name + " is shown", () => {
      checks()
      run("sleep 0.4; mkdir -p /tmp/nova-shots/capture; grim \"/tmp/nova-shots/capture/preview-" + name + ".png\"", go)
    })
  }

  function size() { return [preview.picture.implicitWidth, preview.picture.implicitHeight] }
  // The window is the picture's size, to a pixel.
  function fits(what) {
    const ratio = preview.picture.implicitWidth / preview.picture.implicitHeight
    check(Math.abs(window.implicitWidth / (window.implicitHeight - preview.headerHeight) - ratio) < 0.02, what + " in a window of its proportions")
  }
  function made(what) {
    check(preview.pictureSource.startsWith("file://" + Quickshell.env("XDG_RUNTIME_DIR") + "/nova/preview/"), what)
  }

  Component.onCompleted: {
    window = Array.prototype.find.call(preview.data, item => item && item.contentItem !== undefined)
    run(`cd "$1"; printf 'first\\tline\\nsecond\\n' >notes.txt
    magick -size 4000x3000 gradient:orange-navy large.png; magick -size 300x200 gradient:teal-white small.png; magick small.png small.pbm
    magick -size 120x120 xc:red xc:blue -set delay 10 moving.gif
    magick -density 72 -size 595x842 gradient:white-lightblue page.pdf
    ffmpeg -v error -f lavfi -i testsrc=size=640x360:rate=10:duration=2 film.webm
    ffmpeg -v error -f lavfi -i sine=duration=1 -i small.png -map 0 -map 1 -c:v mjpeg -disposition:v attached_pic song.mp3
    echo broken >broken.tiff; : >empty.txt`, () => {
    looks = [
      ["notes.txt", { kind: "text", type: "Plain text" }, () => preview.head !== "", () => {
        same([window.visible, window.title], [true, "Quick Look"], "the window is there")
        same(words(), ["notes.txt", "first    line\nsecond\n"], "a text is read")
        same([window.minimumSize.width, window.maximumSize.height], [window.implicitWidth, window.implicitHeight], "the size is the file's to choose")
      }],
      ["empty.txt", { kind: "text", type: "Plain text" }, () => preview.thumbFailed, () => same(words(), ["empty.txt", "Plain text · 2.0 kB"], "an empty one by its name")],
      ["stuff", { kind: "folder", type: "Folder", items: 4 }, () => true, () => same(words(), ["stuff", "4 items"], "a folder: its name once, and how much is in it")],
      ["large.png", { kind: "image", mime: "image/png", drawn: true }, () => preview.pictured, () => {
        const cap = preview.pictureSize
        check(size()[0] <= cap.width && size()[1] <= cap.height && (size()[0] === cap.width || size()[1] === cap.height), "a large picture is read as large as the room, no larger: " + size())
        check(preview.pictureSource.includes("/nova/pictures/"), "from a copy, not the file")
        fits("and shown")
      }],
      ["small.png", { kind: "image", mime: "image/png", drawn: true }, () => preview.pictured, () => same(size(), [300, 200], "a small one as it is")],
      ["moving.gif", { kind: "image", mime: "image/gif", drawn: true }, () => preview.pictured, () => check(preview.moving && preview.picture.playing, "one that moves, moving")],
      ["small.pbm", { kind: "image", mime: "image/x-portable-bitmap" }, () => preview.pictured, () => made("another format through the sandbox")],
      ["broken.tiff", { kind: "image", mime: "image/tiff", type: "TIFF image" }, () => preview.thumbFailed, () => same(words(), ["broken.tiff", "TIFF image · 2.0 kB"], "one that is broken by its name")],
      ["page.pdf", { kind: "pdf", mime: "application/pdf" }, () => preview.pictured, () => {
        made("a PDF's first page")
        fits("a page")
      }],
      ["film.webm", { kind: "video", mime: "video/webm" }, () => preview.pictured, () => made("a film by a frame")],
      ["song.mp3", { kind: "audio", mime: "audio/mpeg" }, () => preview.pictured, () => made("a song by its cover")]
    ]
    go()
    })
  }

  function tell() {
    preview.tell("Select", 5)
    waiter.when(() => called(told + "Select 5"), "an arrow goes to nova-previewer, as GTK numbers it", () => {
      preview.openInApp()
      check(!window.visible, "Return closes the window")
      waiter.when(() => called("gio open file://" + home + "/song.mp3") && called(told + "Closed " + seq), "opens the file, and tells which one is closed", () => {
        preview.open("not json")
        check(!window.visible, "what is no file opens nothing")
        console.log("DONE")
        Qt.quit()
      })
    })
  }
}
