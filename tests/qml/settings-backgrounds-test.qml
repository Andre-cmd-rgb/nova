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
// and a picker that cannot open is said. The backgrounds are kept
// (Commons/Backgrounds.qml): a page made again shows them at once, each
// tile its tile's thumbnail (the thumbnail, from a nova-theme that sends
// none), and an answer the same as the last leaves the tiles as they are.
// A thumbnail or a tile that is not a file in nova-theme's thumbnails
// folder, by its name, is never shown: a row with a column too many (a tab
// in a path) shows the tile's name.
ShellRoot {
  id: test

  readonly property string home: Quickshell.env("HOME")
  readonly property string thumbnails: (Quickshell.env("XDG_STATE_HOME") || home + "/.local/state") + "/nova/thumbnails/"
  readonly property string thumb: thumbnails + "0123456789abcdef.jpg"
  readonly property string tileFile: thumbnails + "0123456789abcdef.tile.jpg"
  property var commands: []
  property var failures: []

  function check(ok, what) { console.log((ok ? "ok   " : "FAIL ") + what) }

  // Which writing of the list this is: the first, the one with thumbnails,
  // then the shorter.
  property int writing: 0
  FileView { id: listFile; path: test.home + "/bg-list"; printErrors: false; onSaved: [test.listed, test.relisted, test.shortened][test.writing]() }
  // A picture for the thumbnails and the tiles, in nova-theme's thumbnails
  // folder, and one elsewhere.
  Process {
    id: making
    workingDirectory: test.home
    command: ["sh", "-c", "printf 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR42mP4/58BAAT/Af9jgNErAAAAAElFTkSuQmCC' | base64 -d >tile.png"
      + " && mkdir -p \"$1\" && cp tile.png \"$1/0123456789abcdef.jpg\" && cp tile.png \"$1/0123456789abcdef.tile.jpg\"", "sh", test.thumbnails]
    onExited: code => test.made(code)
  }
  FileView { id: picked; path: test.home + "/picked"; blockWrites: true; printErrors: false }
  FileView { id: pickError; path: test.home + "/pick-error"; blockWrites: true; printErrors: false }
  FileView { id: pickStatus; path: test.home + "/pick-status"; blockWrites: true; printErrors: false }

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
        loader.active = false
        making.running = true
      }, "the failure is said")
    }, "Add… opens the picker a third time")
  }

  // Nord and white with their tiles; the sea from a nova-theme that sends
  // none; the lake's file with a tab in its path, which makes a column of
  // a picture elsewhere, and the pond's thumbnail elsewhere.
  function made(code) {
    check(code === 0, "a picture for the thumbnails")
    writing = 1
    listFile.setText("/n/nord.jpg\t" + thumb + "\tnova\t/n/nord.jpg\t" + tileFile + "\n"
      + "/n/white.jpg\t" + thumb + "\tnova\t/n/white.jpg\t" + tileFile + "\n"
      + home + "/Pictures/Wallpapers/sea.jpg\t" + thumb + "\tuser\t/p/sea.jpg\n"
      + "/p/lake.jpg\t\tuser\t/p/a\t" + home + "/tile.png\t" + tileFile + "\n"
      + "/p/pond.jpg\t" + home + "/tile.png\tuser\t/p/pond.jpg\t" + home + "/tile.png\n")
  }

  function picture(t) {
    for (let i = 0; i < t.children.length; i++)
      if (t.children[i].fillMode !== undefined && t.children[i].sourceSize !== undefined) return t.children[i]
    return null
  }

  function shows(file) {
    const t = tile(file)
    return t && t.shown && picture(t).status === Image.Ready
  }

  function relisted() {
    loader.active = true
    check(tiles().length === 3 && tiles().every(t => !t.shown), "a page made again shows the backgrounds kept, at once")
    when(() => tiles().length === 5 && ["/n/nord.jpg", "/n/white.jpg", "/p/sea.jpg"].every(shows), () => {
      check(String(picture(tile("/n/nord.jpg")).source) === "file://" + tileFile
        && String(picture(tile("/n/white.jpg")).source) === "file://" + tileFile,
        "a tile shows its tile's thumbnail, not the picker's")
      check(String(picture(tile("/p/sea.jpg")).source) === "file://" + thumb,
        "a tile with none shows the thumbnail")
      const lake = tiles().find(t => t.modelData.path === "/p/lake.jpg")
      const pond = tile("/p/pond.jpg")
      check(lake && !lake.shown && String(picture(lake).source) === "" && pond && !pond.shown && String(picture(pond).source) === "",
        "a tile or a thumbnail not in nova-theme's thumbnails folder is never shown: "
        + (lake ? String(picture(lake).source) : "no lake") + ", " + (pond ? String(picture(pond).source) : "no pond"))
      const kept = tiles()
      const answers = Commons.Backgrounds.answers
      Commons.Backgrounds.read()
      when(() => Commons.Backgrounds.answers > answers, () => {
        check(tiles().length === 5 && tiles().every((t, i) => t === kept[i]),
          "an answer the same as the last leaves the tiles as they are")
        writing = 2
        listFile.setText("/n/nord.jpg\t" + thumb + "\tnova\t/n/nord.jpg\t" + tileFile + "\n")
      }, "the backgrounds read again")
    }, "the tiles show their thumbnails once read again")
  }

  function shortened() {
    Commons.Backgrounds.read()
    when(() => tiles().length === 1, finish, "a new answer is shown")
  }
}
