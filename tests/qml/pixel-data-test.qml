// guarded
// bus: session
// stub: bin/dbus-app dbus-app
// warns once: Unable to create pixmap for tray icon
// warns: rowstride is incorrect
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.Notifications
import Quickshell.Services.SystemTray
import "lib"

// Raw pixels from an app, a tray icon's IconPixmap and a notification's
// image-data: Quickshell reads as many as the size beside them says, past
// their end, and aborts on a hint of another type. The library the shell
// runs with (src/shell/alloc, bus.rs) keeps such a picture from it. A crash
// or a hang ends the run before DONE, which fails it.
ShellRoot {
  id: test

  readonly property string home: Quickshell.env("HOME")

  function check(ok, what) {
    console.log((ok ? "ok   " : "FAIL ") + what)
  }

  function same(got, want, what) {
    const ok = JSON.stringify(got) === JSON.stringify(want)
    check(ok, what + (ok ? "" : ": got " + JSON.stringify(got) + ", want " + JSON.stringify(want)))
  }

  property bool finished: false
  function finish() {
    finished = true
    console.log("DONE")
    Qt.quit()
  }

  // The app's start and a notification's way through gdbus take a moment
  // more on a busy machine than the default 3 s.
  Waiter {
    id: waiter
    seconds: 10
  }

  // <count> bytes of <pixel> over and over.
  function fill(count, pixel) {
    const bytes = []
    for (let i = 0; i < count; i++) bytes.push(pixel[i % pixel.length])
    return bytes
  }

  // A picture's bytes: each row its pixels, then zeros up to <stride>, but
  // the last, which ends with its pixels, as libnotify sends it.
  function rows(stride, ...pixelRows) {
    let bytes = []
    pixelRows.forEach((pixels, y) => {
      const row = [].concat(...pixels)
      bytes = bytes.concat(row, y === pixelRows.length - 1 ? [] : fill(stride - row.length, [0]))
    })
    return bytes
  }

  // ----- the notifications -----

  // What the server got, by summary.
  property var notes: ({})

  NotificationServer {
    imageSupported: true
    onNotification: note => {
      note.tracked = true
      test.notes[note.summary] = note
    }
  }

  // An image-data hint: width, height, bytes a row, alpha, channels and the
  // bytes, at 8 bits a sample or <bits>.
  function picture(w, h, stride, alpha, channels, bytes, bits = 8) {
    return "{'image-data': <(int32 " + w + ", int32 " + h + ", int32 " + stride + ", " + alpha
      + ", int32 " + bits + ", int32 " + channels + ", [byte " + bytes.join(", ") + "])>}"
  }

  readonly property var red: [255, 0, 0, 255]
  readonly property var yellow: [255, 255, 0, 255]
  readonly property var green: [0, 255, 0]
  readonly property var blue: [0, 0, 255]
  readonly property var white: [255, 255, 255]
  readonly property var cyan: [0, 255, 255]

  // Each notification: its summary, and its hints.
  readonly property var sent: [
    ["short", picture(4000, 4000, 16000, true, 4, fill(16, [7]))],
    ["huge", picture(65535, 65535, 262140, true, 4, fill(4, [7]))],
    // Whole, and larger than any place for it.
    ["wide", picture(4097, 1, 16388, true, 4, fill(16388, red))],
    ["narrow rows", picture(4, 4, 8, true, 4, fill(64, [7]))],
    ["channels", picture(4, 4, 16, true, 3, fill(64, [7]))],
    // As many bytes as it says at 16 bits a sample, which Quickshell would
    // read as 8.
    ["bits", picture(4, 4, 32, true, 4, fill(128, [7]), 16)],
    ["type struct", "{'image-data': <(int32 4,)>}"],
    ["type array", "{'image-data': <[int32 4, 4]>}"],
    ["type map", "{'image_data': <@a{sv} {}>}"],
    ["type icon_data", "{'icon_data': <(int32 4, int32 4, int32 16)>}"],
    // 4 bytes past each row.
    ["rgba rows", picture(4, 2, 20, true, 4, rows(20, fill(4, [red]), fill(4, [yellow])))],
    // No padding, where Quickshell expects 3 bytes.
    ["rgb rows", picture(3, 2, 9, false, 3, rows(9, fill(3, [green]), [blue, white, blue]))],
    // libnotify's GdkPixbuf: rows padded to 4 bytes, the last not.
    ["gdk rows", picture(3, 2, 12, false, 3, rows(12, fill(3, [green]), fill(3, [cyan])))],
  ]
  readonly property var dropped: ["short", "huge", "narrow rows", "channels", "bits",
    "type struct", "type array", "type map", "type icon_data"]

  function notify(note) {
    const [summary, hints] = note
    return ["gdbus", "call", "--session", "--dest", "org.freedesktop.Notifications",
      "--object-path", "/org/freedesktop/Notifications", "--method", "org.freedesktop.Notifications.Notify",
      "Test", "0", "", summary, "", "[]", hints, "0"]
  }

  property int sending: 0
  Process {
    id: send
    stderr: StdioCollector { id: sendErrors }
    onExited: code => {
      if (code !== 0) {
        test.check(false, "gdbus sends " + test.sent[test.sending][0] + " (" + sendErrors.text.trim() + ")")
        test.finish()
      } else if (++test.sending < test.sent.length) {
        send.exec(test.notify(test.sent[test.sending]))
      }
    }
  }

  // ----- the tray -----

  // The app's icons: a good picture of 8 pixels in blue beside a short one
  // that says it is larger; a short one alone; a short one and a name; and a
  // red pixel beside a picture over 1024 pixels wide, and beside one whose
  // size times 4 overflows to what 4 bytes hold.
  readonly property string redPixel: "1x1:4:ffff0000"
  Process {
    id: app
    running: true
    command: ["dbus-app", "tray", "pair", "", "8x8:256:ff0000ff", "1024x1024:16",
      "--", "short", "", "65535x65535:4",
      "--", "named", "nova-calculator", "65535x65535:4",
      "--", "wide", "", test.redPixel, "1025x1:4100:ff00ff00",
      "--", "giant", "", test.redPixel, "2147483647x2147483647:4"]
    stderr: StdioCollector { id: appErrors }
    onExited: {
      if (test.finished) return
      test.check(false, "the app stays (" + appErrors.text.trim() + ")")
      test.finish()
    }
  }

  function trayItem(id) {
    return SystemTray.items.values.find(item => item.id === id) ?? null
  }

  // ----- where the pictures show -----

  FloatingWindow {
    implicitWidth: 136
    implicitHeight: 20
    color: "black"

    Row {
      id: cells

      Image { id: pairIcon; width: 16; height: 16; sourceSize: Qt.size(16, 16) }
      Image { id: shortIcon; width: 16; height: 16; sourceSize: Qt.size(16, 16) }
      Image { id: wideIcon; width: 16; height: 16; sourceSize: Qt.size(16, 16) }
      Image { id: giantIcon; width: 16; height: 16; sourceSize: Qt.size(16, 16) }
      // Each pixel of a notification's picture as a block, for its rows.
      Image { id: rgbaPicture; width: 16; height: 16; smooth: false }
      Image { id: rgbPicture; width: 16; height: 16; smooth: false }
      Image { id: gdkPicture; width: 16; height: 16; smooth: false }
      Image { id: widePicture; width: 16; height: 16; smooth: false }
    }
  }

  FileView {
    id: grabbed
    blockLoading: true
    printErrors: false
  }

  // The colour drawn at each point, as [r, g, b]: the tray icons' at their
  // middle, but for the stand-in, whose top right quarter is purple (and
  // its top left black); the notifications' at the first pixel of each row.
  readonly property var points: [[8, 8], [28, 4], [40, 8], [56, 8], [66, 4], [66, 12], [82, 4], [82, 12], [98, 4], [98, 12], [120, 8]]
  property var colours: null
  function grab() {
    cells.grabToImage(result => {
      const path = test.home + "/cells.ppm"
      if (!result.saveToFile(path)) {
        test.colours = []
        return
      }
      grabbed.path = path
      const bytes = new Uint8Array(grabbed.data())
      let at = 0
      const field = () => {
        while (bytes[at] === 10 || bytes[at] === 32) at++
        let word = ""
        while (bytes[at] !== 10 && bytes[at] !== 32) word += String.fromCharCode(bytes[at++])
        return word
      }
      field()
      const width = Number(field()), height = Number(field())
      field()
      at++
      const colours = []
      for (const [px, py] of test.points) {
        const x = Math.floor(px * width / cells.width), y = Math.floor(py * height / cells.height)
        const i = at + (y * width + x) * 3
        colours.push([bytes[i], bytes[i + 1], bytes[i + 2]])
      }
      test.colours = colours
    })
  }

  function looks(colour, want) {
    return colour !== undefined && colour.every((v, i) => Math.abs(v - want[i]) < 40)
  }

  function shows(at, want, what) {
    check(looks(colours[at], want), what + ": " + JSON.stringify(colours[at]))
  }

  // ---------------------------------------------------------------- steps

  property int step: 0
  readonly property var steps: [
    () => waiter.when(() => ["pair", "short", "named", "wide", "giant"].every(id => trayItem(id)?.icon), "the app's tray icons are there", next),
    () => {
      same(trayItem("named").icon.startsWith("image://icon/nova-calculator"), true, "a tray icon with a name and a short picture shows the name")
      // One at a time, so that a crash says which.
      pairIcon.source = trayItem("pair").icon
      loads([pairIcon], "a tray icon with a good picture and a short one loads")
    },
    () => {
      shortIcon.source = trayItem("short").icon
      loads([shortIcon], "a tray icon with a short picture alone loads")
    },
    () => {
      wideIcon.source = trayItem("wide").icon
      loads([wideIcon], "a tray icon with a picture over 1024 pixels a side loads")
    },
    () => {
      giantIcon.source = trayItem("giant").icon
      loads([giantIcon], "a tray icon with a picture of 2147483647 by 2147483647 in 4 bytes loads")
    },
    () => {
      send.exec(notify(sent[0]))
      waiter.when(() => sent.every(([summary]) => notes[summary]), "the server has every notification", next)
    },
    () => {
      for (const summary of dropped)
        same(notes[summary].image, "", "a notification's picture that does not hold what it says is none: " + summary)
      for (const summary of ["rgba rows", "rgb rows", "gdk rows", "wide"])
        check(notes[summary].image !== "", "a notification's good picture is one: " + summary)
      rgbaPicture.source = notes["rgba rows"].image
      rgbPicture.source = notes["rgb rows"].image
      gdkPicture.source = notes["gdk rows"].image
      widePicture.source = notes["wide"].image
      waiter.when(() => [rgbaPicture, rgbPicture, gdkPicture, widePicture].every(image => image.status === Image.Ready), "the notifications' good pictures load", next)
    },
    () => {
      grab()
      waiter.when(() => colours !== null, "the pictures are drawn", next)
    },
    () => {
      shows(0, [0, 0, 255], "a tray icon's good picture shows, in blue, beside a short one")
      shows(1, [217, 0, 216], "a tray icon with a short picture alone draws Quickshell's stand-in for none")
      shows(2, [255, 0, 0], "a tray icon's picture of 1025 by 1, in green, is dropped: its other, in red, shows")
      shows(3, [255, 0, 0], "a tray icon's picture of 2147483647 by 2147483647 in 4 bytes is dropped: its other, in red, shows")
      shows(4, [255, 0, 0], "a picture of four channels, 4 bytes past each row, shows its first row in red")
      shows(5, [255, 255, 0], "and its second in yellow, from where the sender put it")
      shows(6, [0, 255, 0], "a picture of three channels, no bytes past a row, shows its first row in green")
      shows(7, [0, 0, 255], "and its second in blue, from where the sender put it")
      shows(8, [0, 255, 0], "libnotify's picture of three channels, rows padded but the last, shows its first row in green")
      shows(9, [0, 255, 255], "and its second in cyan")
      shows(10, [255, 0, 0], "a picture of 4097 pixels shows")
      check(widePicture.implicitWidth <= 1024, "and is kept no larger than it can be drawn: " + widePicture.implicitWidth)
      finish()
    },
  ]

  function next() {
    steps[step++]()
  }

  // The next step once <images> have loaded, said as a check: a crash as
  // one loads ends the run with the one before it the last said.
  function loads(images, what) {
    waiter.when(() => images.every(image => image.status === Image.Ready), what, () => {
      check(true, what)
      next()
    })
  }

  Component.onCompleted: next()
}
