import QtQuick
import Quickshell
import Quickshell.Io
import "plugins/notifications/components" as Parts
import "plugins/notifications/NotificationLogic.js" as Notes

// A notification's icon name with ../ in it climbs out of the icon theme's
// folders to any file of the name with a picture's ending: here a picture in
// the sender's own folder, which the toast would show (review90). Only a
// plain name is looked up.
ShellRoot {
  id: test

  readonly property string home: Quickshell.env("HOME")
  readonly property string svg: Quickshell.env("TEST_PLUGINS") + "/../../../icons/hicolor/scalable/apps/nova-calculator.svg"
  // ../ enough to reach / from any icon folder, then the file's path
  // without its first slash and its ending, as the theme looks it up.
  readonly property string rel: "../".repeat(16) + home.slice(1) + "/sent/good"

  function check(ok, what) { console.log((ok ? "ok   " : "FAIL ") + what) }

  property QtObject service: QtObject {
    property var copies: ({})
    property var refused: ({})
    property var held: ({})
    property var shell: null
    property QtObject files: QtObject { property string images: test.home + "/state/notifications/images/" }
    function hold(stem, on) {}
    function runOut(stem) {}
  }

  Component {
    id: card
    Parts.ToastCard {
      service: test.service
      index: 0
      originalId: 3
      timestamp: 5
      app: "Mail"
      appIcon: ""
      summary: "Head"
      body: "Body"
      image: ""
      glyph: ""
      urgency: 1
      expireTimeout: 0
      buttons: ""
      progress: -1
    }
  }
  property Item stage: Item { width: 400; height: 400 }
  function photo(item) {
    for (const child of item.children) {
      if (child.status !== undefined && child.sourceSize !== undefined) return child
      const found = photo(child)
      if (found) return found
    }
    return null
  }

  // <then> once <ready> holds, looked at every 50 ms; <what> fails after 5 s.
  function when(ready, what, then) {
    waiter.ready = ready
    waiter.what = what
    waiter.then = then
    waiter.left = 100
    waiter.restart()
  }
  Timer {
    id: waiter
    property var ready: null
    property var then: null
    property string what: ""
    property int left: 0
    interval: 50
    repeat: true
    onTriggered: {
      if (ready()) {
        stop()
        then()
      } else if (--left <= 0) {
        stop()
        test.check(false, what)
        test.end()
      }
    }
  }

  Process {
    id: setup
    command: ["sh", "-c", 'mkdir -p "$1" && cp "$2" "$1/good.png" && cp "$2" "$1/good.svg"', "sh", test.home + "/sent", test.svg]
    onExited: code => test.made(code)
  }
  // A turn later: Quickshell takes Qt.quit() only once the shell is up.
  Component.onCompleted: Qt.callLater(() => { setup.running = true })

  property var toasts: []
  function made(code) {
    check(code === 0 && Quickshell.iconPath(rel, true) !== "", "a picture in the sender's folder, which the theme's lookup reaches by the name")
    const viaHint = card.createObject(stage, { image: "image://icon/" + rel })
    const viaAppIcon = card.createObject(stage, { appIcon: rel, timestamp: 6 })
    toasts = [viaHint, viaAppIcon]
    check(Notes.iconName("image://icon/" + rel) === "", "the name is no icon's name")
    check(viaHint.picture === "" && viaAppIcon.picture === "" && photo(viaHint).status === Image.Null && photo(viaAppIcon).status === Image.Null,
      "a toast shows nothing by it, sent as the image-path or as app_icon")
    end()
  }

  // Nothing to wait for: nothing was asked to load.
  function end() {
    for (const made of toasts) made.destroy()
    console.log("DONE")
    Qt.quit()
  }
}
