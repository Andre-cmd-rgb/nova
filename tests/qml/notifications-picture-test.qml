import QtQuick
import Quickshell
import Quickshell.Io
import "plugins/notifications/components" as Parts
import "plugins/notifications/NotificationLogic.js" as Notes

// A picture a notification's sender names as a file is shown from the
// toast's own copy of it, once made, and never read from where the sender
// put it: the file may be a pipe, which would stall every picture the shell
// loads, and its quit (a run that never ends fails). files.sh copies a
// regular file and nothing else, so a pipe gets no copy, and says so: the
// toast keeps the picture's room while the copy is made, and shows the
// app's icon in place of a picture refused. One of the toasts' own copies
// (a toast brought back) shows as it is, and a picture changed in place
// loads anew, the one shown kept till then. An icon's name that climbs out
// of the theme to the pipe (../../) is not looked up.
ShellRoot {
  id: test

  readonly property string home: Quickshell.env("HOME")
  readonly property string images: home + "/state/notifications/images/"
  readonly property string pipe: home + "/sent/pipe.png"
  readonly property string sent: home + "/sent/photo.svg"
  readonly property string svg: Quickshell.env("TEST_PLUGINS") + "/../../../icons/hicolor/scalable/apps/nova-calculator.svg"

  function check(ok, what) { console.log((ok ? "ok   " : "FAIL ") + what) }
  function same(one, other) { return JSON.stringify(one) === JSON.stringify(other) }

  // The service as a toast sees it: the copies made of each toast's
  // pictures, by its stem, those refused, and the folder they are in.
  property QtObject service: QtObject {
    property var copies: ({})
    property var refused: ({})
    property var held: ({})
    property var shell: null
    property QtObject files: QtObject { property string images: test.images }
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
  property var toasts: []
  function toast(more) {
    const made = card.createObject(stage, more)
    toasts.push(made)
    return made
  }
  function photo(item) {
    for (const child of item.children) {
      if (child.status !== undefined && child.sourceSize !== undefined) return child
      const found = photo(child)
      if (found) return found
    }
    return null
  }

  // A pipe and a picture where a sender would put them, and files.sh asked
  // to copy both, as the service asks it for a toast's file.
  Process {
    id: setup
    command: ["sh", "-c", 'mkdir -p "$1" "$2" && mkfifo "$3" && cp "$4" "$5"', "sh",
      test.home + "/sent", test.images, test.pipe, test.svg, test.sent]
    onExited: code => test.made(code)
  }
  // For toast 5-3, the pipe as its app's icon and the picture as its own;
  // for 6-3, the other way round.
  Process {
    id: copier
    command: ["bash", Quickshell.env("TEST_PLUGINS") + "/notifications/files.sh", "show",
      test.home + "/state/notifications/", test.images, "5-3.json", "{}",
      test.pipe, test.images + "5-3-appIcon", test.sent, test.images + "5-3-image",
      test.pipe, test.images + "6-3-image", test.sent, test.images + "6-3-appIcon"]
    stdout: StdioCollector {
      id: said
      waitForEnd: true
    }
    onExited: code => test.copied(code)
  }
  FileView { id: probe; blockAllReads: true; printErrors: false }
  function exists(path) {
    probe.path = path
    probe.reload()
    return String(probe.text() || "") !== ""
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

  // A turn later: Quickshell takes Qt.quit() only once the shell is up.
  Component.onCompleted: Qt.callLater(() => { setup.running = true })

  property var piped: null
  property var photographed: null

  function made(code) {
    check(code === 0, "a pipe and a picture where a sender put them")
    piped = toast({ appIcon: pipe })
    photographed = toast({ image: "file://" + sent })
    check(piped.picture === "" && photographed.picture === "", "a sender's files are not shown before their copies are made")
    check(piped.waiting && photographed.waiting && photo(piped).parent.visible && photo(photographed).parent.visible,
      "  and each keeps its picture's room meanwhile")
    const climbing = "../".repeat(16) + pipe.slice(1, -".png".length)
    check(toast({ appIcon: climbing }).picture === "" && toast({ image: "image://icon/" + climbing }).picture === "",
      "an icon's name that climbs out of the theme to a pipe is not looked up")
    copier.running = true
  }

  function copied(code) {
    check(code === 0 && !exists(images + "5-3-appIcon") && exists(images + "5-3-image"),
      "files.sh copies the picture and not the pipe, and does not wait on it")
    const later = { originalId: 3, timestamp: 6 }
    check(String(said.text) === ["no", "ok", "no", "ok"].map((word, i) => word + " " + images + ["5-3-appIcon", "5-3-image", "6-3-image", "6-3-appIcon"][i] + "\n").join(""),
      "  and says which it copied")
    service.refused = { "5-3": Notes.refusedCopies(said.text, piped, images), "6-3": Notes.refusedCopies(said.text, later, images) }
    service.copies = { "5-3": 1, "6-3": 1 }
    check(same(service.refused, { "5-3": { appIcon: true, image: false }, "6-3": { image: true, appIcon: false } })
      && same(Notes.refusedCopies("", later, images, { image: true }), { image: true }),
      "  which the service keeps, by toast, a picture not copied again keeping its word")
    const copy = "file://" + images + "5-3-image?1"
    check(photographed.picture === copy && !photographed.waiting, "once copied, a picture is shown from its copy, never from the sender's file")
    check(piped.picture === "" && !piped.waiting && !photo(piped).parent.visible, "a pipe, its copy refused, shows nothing and keeps no room")
    const fallback = toast(Object.assign({ image: "file://" + pipe, appIcon: "file://" + sent }, later))
    check(fallback.picture === "file://" + images + "6-3-appIcon?1", "a picture whose copy was refused gives way to the app's icon")
    when(() => photo(photographed).status === Image.Ready, "the copy loads", loaded)
  }

  function loaded() {
    check(photo(piped).status !== Image.Ready, "  and a pipe's, never made, shows nothing")
    const back = toast({ image: "file://" + images + "5-3-image" })
    const outside = toast({ image: "file://" + images + "../../sent/photo.svg" })
    check(back.picture === "file://" + images + "5-3-image" && outside.picture !== "file://" + images + "../../sent/photo.svg",
      "a toast brought back shows its own copy as it is, but not a file reached from it")
    service.copies = { "5-3": 2, "6-3": 1 }
    check(photographed.picture === "file://" + images + "5-3-image?2" && photo(photographed).retainWhileLoading,
      "a picture changed in place is loaded anew, the one shown kept till then")
    end()
  }

  // A pipe opened would hold the quit, and the run would never end.
  function end() {
    for (const made of toasts) made.destroy()
    console.log("DONE")
    Qt.quit()
  }
}
