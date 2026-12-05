// quickshell: pixel-data-sizes.patch
// bus: session
// stub: bin/dbus-app dbus-app
// warns: Dropped a dbusmenu item png
// warns: Failed to get image from provider
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.SystemTray
import qs.Commons
import "lib"

// A tray icon's menu whose entries' icons are PNGs the app sends
// (com.canonical.dbusmenu's icon-data), on a bus of the test's own with a
// stand-in app (stubs/dbus-app). Quickshell holds them (image://qsimage),
// and Nova loads such a picture on the main thread (Util.loadsAsync), as
// the tray menu card does, so a PNG Qt decodes whole stalls the shell as
// the menu opens:
//
//   - an icon of 8192 by 8192 pixels, a few hundred KiB sent, 256 MiB
//     decoded, is not decoded at all: no picture, at once (before, the whole
//     8192 by 8192);
//   - one of 512 by 256 is decoded no larger than the 16 by 16 its Image
//     asks for, its shape kept: 16 by 8 (before, 512 by 256).
ShellRoot {
  id: test

  function check(ok, what) {
    console.log((ok ? "ok   " : "FAIL ") + what)
  }

  property bool finished: false
  function finish() {
    finished = true
    console.log("DONE")
    Qt.quit()
  }

  // The app makes its PNG of 8192 by 8192 first, a row at a time.
  Waiter {
    id: waiter
    seconds: 20
  }

  Process {
    id: app
    running: true
    command: ["dbus-app", "tray", "menu", "", "menu:8192x8192:ff0000ff", "menu:512x256:ff0000ff"]
    stderr: StdioCollector { id: appErrors }
    onExited: {
      if (test.finished) return
      test.check(false, "the app stays (" + appErrors.text.trim() + ")")
      test.finish()
    }
  }

  readonly property var item: SystemTray.items.values.find(item => item.id === "menu") ?? null

  QsMenuOpener {
    id: opener
    menu: test.item?.menu ?? null
  }
  readonly property var entries: opener.children ? opener.children.values : []

  // As the tray menu card loads an entry's icon (TrayMenu.qml).
  Image {
    id: big
    sourceSize: Qt.size(16, 16)
    asynchronous: Util.loadsAsync(source)
  }
  Image {
    id: wide
    sourceSize: Qt.size(16, 16)
    asynchronous: Util.loadsAsync(source)
  }

  property int step: 0
  readonly property var steps: [
    () => waiter.when(() => entries.length === 2 && entries.every(entry => String(entry.icon).startsWith("image://qsimage/")),
      "the app's menu has its two entries, each with an icon Quickshell holds", next),
    () => {
      const from = Date.now()
      big.source = entries[0].icon
      const took = Date.now() - from
      check(big.status !== Image.Ready && big.implicitWidth === 0,
        "an icon of 8192 by 8192 is not decoded: none (" + big.implicitWidth + " by " + big.implicitHeight + ")")
      check(took < 1000, "and the main thread is held up no longer: " + took + " ms")
      wide.source = entries[1].icon
      check(wide.status === Image.Ready && wide.implicitWidth === 16 && wide.implicitHeight === 8,
        "an icon of 512 by 256 is decoded at the 16 by 16 asked for, its shape kept: " + wide.implicitWidth + " by " + wide.implicitHeight)
      finish()
    },
  ]

  function next() {
    steps[step++]()
  }

  // A turn later: Quickshell takes Qt.quit() only once the shell is up.
  Component.onCompleted: Qt.callLater(next)
}
