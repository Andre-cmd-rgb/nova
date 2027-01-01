// stub: bin/nova-theme backgrounds
// stub: bin/nova-file-picker file-picker
import QtQuick
import QtTest
import Quickshell
import Quickshell.Io
import qs.Commons as Commons
import "plugins/settings" as Settings
import "lib"

// Appearance's tiles: themes and backgrounds in full rows at any width, the
// one in use ringed, chosen by the pointer and by the keys; the theme's own
// backgrounds, all of Nova's when asked for, and the user's, to which Add
// Pictures… adds; no picture shown but a thumbnail nova-theme made; a theme on
// its wallpaper; and of thousands, a few at a time.
ShellRoot {
  id: test

  readonly property string home: Quickshell.env("HOME")
  readonly property var themes: ["adaptive", "catppuccin", "catppuccin-latte", "everforest", "flexoki-light",
    "gruvbox", "kanagawa", "miasma", "nord", "rose-pine", "tokyo-night", "white"]
  readonly property string thumbnails: (Quickshell.env("XDG_STATE_HOME") || home + "/.local/state") + "/nova/thumbnails/"
  property var ran: []

  function same(got, want, what) {
    const ok = JSON.stringify(got) === JSON.stringify(want)
    console.log((ok ? "ok   " : "FAIL ") + what + (ok ? "" : ": got " + JSON.stringify(got) + ", want " + JSON.stringify(want)))
  }

  Waiter { id: waiter; seconds: 5 }
  // What nova-theme's stub lists: three wallpapers for each theme, the
  // wordmark of the one in use, and the user's picture.
  function list(theme) {
    const line = (path, whose, file) => [path, "", whose, file].join("\t") + "\n"
    const three = name => ["", "+folds", "+rings"].map(design => line("/n/" + name + design + ".jpg", "nova", "/n/" + name + design + ".jpg")).join("")
    return themes.map(three).join("") + line("/s/" + theme + "/backgrounds/nova.svg", "nova", "/r/" + theme + "/nova.svg")
      + line("/p/sea.jpg", "user", "/p/sea.jpg")
  }

  function look(theme, background) {
    return { theme: theme, background: background, themes: themes.map(name => ({ name: name })) }
  }

  FileView { id: listed; path: test.home + "/bg-list"; blockWrites: true; printErrors: false }
  FileView { id: picked; path: test.home + "/picked"; blockWrites: true; printErrors: false }
  FileView { id: pickError; path: test.home + "/pick-error"; blockWrites: true; printErrors: false }
  FileView { id: pickStatus; path: test.home + "/pick-status"; blockWrites: true; printErrors: false }

  // One pixel, in nova-theme's folder and outside it.
  Process {
    id: drawing
    workingDirectory: test.home
    command: ["sh", "-c", "printf 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR42mP4/58BAAT/Af9jgNErAAAAAElFTkSuQmCC' | base64 -d >tile.png"
      + " && mkdir -p \"$1\" && cp tile.png \"$1/0123456789abcdef.jpg\" && cp tile.png \"$1/0123456789abcdef.tile.jpg\"", "sh", test.thumbnails]
    onExited: test.drawn()
  }

  FloatingWindow {
    implicitWidth: 800
    implicitHeight: 1200
    TestCase { id: hand; name: "hand"; when: false }
    FocusScope {
      anchors.fill: parent
      focus: true
      Loader {
        id: loader
        active: false
        sourceComponent: Settings.AppearanceView {
          width: 600
          info: test.look("nord", "/n/nord.jpg")
          run: (argv, changes) => { test.ran = test.ran.concat([argv.join(" ")]) }
        }
      }
    }
  }
  readonly property Item view: loader.item

  function all(item, match) {
    if (!item || !item.visible) return []
    let found = match(item) ? [item] : []
    for (const child of item.children) found = found.concat(all(child, match))
    return found
  }
  function grid(name) { return all(view, item => item.objectName === name)[0] }
  function files(name) { return grid(name) ? grid(name).all.map(tile => tile.modelData.file) : [] }
  function tile(name, file) { return grid(name).all.find(one => one.modelData.file === file) }
  function button(text) { return all(view, item => item.text === text && item.bordered !== undefined)[0] }
  function ringed() { return all(view, item => item.objectName === "ring").map(ring => ring.parent.name) }

  // How many tiles there are in each row of a grid.
  function rows(name) {
    const count = {}
    grid(name).forceLayout()
    for (const one of grid(name).all) count[one.y] = (count[one.y] || 0) + 1
    return Object.keys(count).map(y => count[y])
  }

  Component.onCompleted: Qt.callLater(begin)

  function begin() {
    listed.setText(list("nord"))
    loader.active = true
    waiter.when(() => files("yours").length === 1, "the backgrounds are there", laidOut)
  }

  function laidOut() {
    same(files("ours"), ["/n/nord.jpg", "/n/nord+folds.jpg", "/n/nord+rings.jpg", "/r/nord/nova.svg"], "first the theme's own")
    same(grid("novas") === undefined, true, "not all of Nova's")
    for (const [width, six, four] of [[423, 3, 4], [563, 6, 4], [720, 6, 4], [1400, 6, 4]]) {
      view.width = width
      same([rows("themes").every(n => n === six), rows("ours").every(n => n === four)], [true, true], width + " wide: full rows")
      same(all(grid("themes"), item => item.truncated === true).length, 0, "and every theme's name whole")
    }
    view.width = 600
    same(ringed(), ["Nord", "nord.jpg"], "the theme and the background in use are ringed, and no other")
    keys()
  }

  function keys() {
    grid("themes").forceActiveFocus()
    same(ringed().length, 2, "the keys start at the theme in use")
    hand.keyClick(Qt.Key_Down)
    hand.keyClick(Qt.Key_Left)
    same(ringed(), ["Miasma", "Nord", "nord.jpg"], "the arrows walk along the tiles, and stop at the last row")
    hand.keyClick(Qt.Key_Return)
    hand.mouseClick(tile("ours", "/n/nord.jpg"))
    hand.mouseClick(tile("yours", "/p/sea.jpg"))
    same(ran, ["nova-theme set miasma", "nova-theme bg set /p/sea.jpg"], "Return and a click choose one; the one in use sets nothing")
    same(ringed(), ["Nord", "nord.jpg"], "and a click takes the keys' ring away")
    button("Show All of Nova's").clicked()
    same([files("novas").length, files("novas").slice(0, 4)], [36, ["/n/adaptive.jpg", "/n/adaptive+folds.jpg", "/n/adaptive+rings.jpg", "/n/catppuccin.jpg"]],
      "all of Nova's when asked for, each theme's together")
    button("Show Fewer").clicked()
    listed.setText(list("white"))
    view.info = look("white", "/n/gruvbox.jpg")
    waiter.when(() => files("ours").indexOf("/r/white/nova.svg") >= 0, "another theme has its own", () => {
      same(files("ours").length, 5, "and the background in use is there, another theme's too")
      same(ringed(), ["White", "gruvbox.jpg"], "ringed")
      adds()
    })
  }

  function adds() {
    ran = []
    picked.setText("/home/ann/a b.jpg\n/home/ann/--c.png\n")
    button("Add Pictures…").clicked()
    waiter.when(() => button("Adding…") && !button("Adding…").enabled, "Add Pictures… waits for the picker", () => {
      pickStatus.setText("0\n")
      waiter.when(() => ran.length === 1 && button("Add Pictures…"), "and adds what was picked", () => {
        same(ran[0], "nova-theme bg add --set -- /home/ann/a b.jpg /home/ann/--c.png", "in one go, the first set")
        fails()
      })
    })
  }

  function fails() {
    pickError.setText("nova-file-picker: no window to ask on\n")
    button("Add Pictures…").clicked()
    waiter.when(() => button("Adding…"), "asked again", () => {
      pickStatus.setText("2\n")
      waiter.when(() => all(view, item => item.text === "No window to ask on.").length === 1, "a picker that does not open is said there", () => {
        same(ran.length, 1, "and nothing is added")
        drawing.running = true
      })
    })
  }

  // The sea with its thumbnail, a lake with one from elsewhere, and a theme's own.
  function drawn() {
    const own = thumbnails + "0123456789abcdef.tile.jpg"
    listed.setText(["/p/sea.jpg", thumbnails + "0123456789abcdef.jpg", "user", "/p/sea.jpg", own].join("\t") + "\n"
      + ["/p/lake.jpg", home + "/tile.png", "user", "/p/lake.jpg", home + "/tile.png"].join("\t") + "\n"
      + ["/n/nord.jpg", thumbnails + "0123456789abcdef.jpg", "nova", "/n/nord.jpg", own].join("\t") + "\n")
    Commons.Backgrounds.read()
    const picture = file => all(tile("yours", file), item => item.sourceSize !== undefined)[0]
    waiter.when(() => files("yours").length === 2 && picture("/p/sea.jpg").status === Image.Ready, "a picture shows as its thumbnail", () => {
      same([String(picture("/p/sea.jpg").source), String(picture("/p/lake.jpg").source)], ["file://" + own, ""], "nova-theme's own, and no other")
      const nord = grid("themes").all.find(one => one.modelData.name === "nord")
      same(String(all(nord, item => item.sourceSize !== undefined)[0].source), "file://" + own, "a theme is shown on its own wallpaper")
      const before = tile("yours", "/p/sea.jpg")
      const answers = Commons.Backgrounds.answers
      view.info = look("white", "/p/sea.jpg")
      waiter.when(() => Commons.Backgrounds.answers > answers, "the list is read with the state", () => {
        same(tile("yours", "/p/sea.jpg") === before, true, "and the tiles stay where nothing changed")
        thousands()
      })
    })
  }

  function thousands() {
    listed.setText(Array.from({ length: 2000 }, (_, i) => ["/p/" + i + ".jpg", "", "user", "/p/" + i + ".jpg"].join("\t")).join("\n") + "\n")
    Commons.Backgrounds.read()
    waiter.when(() => Commons.Backgrounds.rows.length === 2000, "2000 pictures are listed", () => {
      same(files("yours").length, 24, "of 2000 pictures, the first rows alone are made")
      button("Show More").clicked()
      same(files("yours").length, 48, "and more when asked for")
      console.log("DONE")
      Qt.quit()
    })
  }
}
