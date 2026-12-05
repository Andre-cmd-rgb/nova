// stub: bin/nova-theme backgrounds
// stub: bin/nova-file-picker file-picker
import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import "plugins/settings" as Settings

// Settings → Appearance's background tiles against stubs of nova-theme and
// the file picker: Nova's wallpapers, then "Your pictures"; the one in use
// outlined in the accent, and only that one, the outline following a new
// pick; a tile chosen sets its picture. Add… opens the picker on its own,
// not among Settings' commands, which run one at a time, and only then asks
// for the pictures chosen to be added, the first set; a cancel adds nothing,
// and a picker that cannot open is said.
ShellRoot {
  id: test

  readonly property string home: Quickshell.env("HOME")
  property var commands: []
  property var failures: []

  function check(ok, what) { console.log((ok ? "ok   " : "FAIL ") + what) }

  FileView { id: listFile; path: test.home + "/bg-list"; printErrors: false; onSaved: test.listed() }
  FileView { id: picked; path: test.home + "/picked"; printErrors: false; blockWrites: true }
  FileView { id: pickError; path: test.home + "/pick-error"; printErrors: false; blockWrites: true }
  FileView { id: pickStatus; path: test.home + "/pick-status"; printErrors: false; blockWrites: true }

  readonly property var view: loader.item
  Loader {
    id: loader
    active: false
    sourceComponent: Settings.ThemeView {
      width: 700
      appearance: ({ theme: "nord", background: "/n/nord.jpg", themes: [{ name: "nord" }] })
      onCommand: function (argv, changes) { test.commands = test.commands.concat([argv.join(" ")]) }
      onFailed: function (message) { test.failures = test.failures.concat([message]) }
    }
  }

  function all(item, name, found) {
    found = found || []
    if (!item) return found
    if (item.objectName === name) found.push(item)
    const kids = item.children || []
    for (let i = 0; i < kids.length; i++) all(kids[i], name, found)
    return found
  }
  function tiles() { return all(view, "background-tile") }
  function tile(file) { return tiles().find(t => t.modelData.file === file) }
  function outline(t) { return all(t, "outline")[0] }
  function outlined(t) {
    const o = outline(t)
    return o.border.width === Style.chosenBorderWidth && Qt.colorEqual(o.border.color, Commons.Color.accent)
  }

  // <next> once <ready> holds, looked at every 50 ms for up to 5 s.
  function when(ready, next, what) {
    waiter.ready = ready
    waiter.next = next
    waiter.what = what
    waiter.tries = 0
    waiter.restart()
  }

  Timer {
    id: waiter
    property var ready: null
    property var next: null
    property string what: ""
    property int tries: 0
    interval: 50
    repeat: true
    onTriggered: {
      if (ready()) {
        stop()
        next()
      } else if (++tries > 100) {
        stop()
        test.check(false, what)
        test.finish()
      }
    }
  }

  function finish() {
    console.log("DONE")
    Qt.quit()
  }

  Component.onCompleted: listFile.setText(
    // No thumbnails (nova-theme could make none): each tile says its name.
    "/n/nord.jpg\t\tnova\t/n/nord.jpg\n"
    + "/n/white.jpg\t\tnova\t/n/white.jpg\n"
    + test.home + "/Pictures/Wallpapers/sea.jpg\t\tuser\t/p/sea.jpg\n")

  function listed() {
    loader.active = true
    when(() => tiles().length === 3, shown, "the three backgrounds are tiles")
  }

  function shown() {
    check(all(view, "yours")[0].text === "Your pictures", "the user's pictures are captioned \"Your pictures\"")
    check(outlined(tile("/n/nord.jpg")) && !outlined(tile("/n/white.jpg")) && !outlined(tile("/p/sea.jpg")),
      "the background in use is outlined in the accent, and no other")
    check(outline(tile("/n/white.jpg")).border.width === 1, "the others have a hairline")
    tile("/n/nord.jpg").choose()
    tile("/p/sea.jpg").choose()
    check(commands.length === 1 && commands[0] === "nova-theme bg set " + test.home + "/Pictures/Wallpapers/sea.jpg",
      "a tile chosen sets its picture; the one in use sets nothing: " + JSON.stringify(commands))
    view.appearance = ({ theme: "nord", background: "/p/sea.jpg", themes: [{ name: "nord" }] })
    check(outlined(tile("/p/sea.jpg")) && !outlined(tile("/n/nord.jpg")), "the outline follows the new pick")
    commands = []
    picked.setText("/home/ann/a b.jpg\n/home/ann/--c.png\n")
    const add = all(view, "add")[0]
    add.clicked()
    when(() => add.text === "Adding…" && !add.enabled, picking, "Add… waits for the picker, and says so")
  }

  function picking() {
    check(commands.length === 0, "nothing is asked of Settings while the picker is open")
    pickStatus.setText("0\n")
    when(() => commands.length === 1, added, "the pictures chosen are added")
  }

  function added() {
    check(commands[0] === "nova-theme bg add --set -- /home/ann/a b.jpg /home/ann/--c.png",
      "the pictures chosen are added as one command, the first set: " + commands[0])
    const add = all(view, "add")[0]
    when(() => add.enabled && add.text === "Add…", () => {
      picked.setText("")
      add.clicked()
      when(() => !add.enabled, () => {
        pickStatus.setText("1\n")
        when(() => add.enabled, cancelled, "a cancel ends the wait")
      }, "Add… opens the picker again")
    }, "Add… is there again")
  }

  function cancelled() {
    check(commands.length === 1 && failures.length === 0, "a cancel adds nothing, and is no failure")
    const add = all(view, "add")[0]
    pickError.setText("nova-file-picker: no window to ask on\n")
    add.clicked()
    when(() => !add.enabled, () => {
      pickStatus.setText("2\n")
      when(() => failures.length === 1, () => {
        check(failures[0] === "No window to ask on.", "a picker that cannot open is said: " + failures[0])
        check(commands.length === 1, "and nothing is added")
        finish()
      }, "the failure is said")
    }, "Add… opens the picker a third time")
  }
}
