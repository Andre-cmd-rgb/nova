// stub: bin/nova-theme backgrounds
// stub: bin/nova-file-picker file-picker
import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import "plugins/settings" as Settings

// Settings → Appearance's backgrounds against stubs of nova-theme and the
// file picker, with Nova's twelve themes, in even grids whose rows are full
// at any width: the themes six across; BACKGROUND the current theme's own
// four (the wordmark, then its three wallpapers); NOVA all 36 of Nova's
// wallpapers, six rows of six, each theme's three together in the order of
// the themes, which a change of theme leaves as it is; then YOUR PICTURES,
// six across. As many columns at every width Settings and the welcome give
// the page, the tiles smaller on a narrower one and a theme's name with
// them; half as many only on a page narrower than the welcome's. The theme
// and the background in use
// have the accent's ring, and no other tile has, the ring following a new
// pick; a tile chosen sets its picture. Add Pictures… opens the picker on
// its own, not among Settings' commands, which run one at a time, and only
// then asks for the pictures chosen to be added, the first set; a cancel
// adds nothing, and a picker that cannot open is said. The backgrounds are
// kept (Commons/Backgrounds.qml): a page made again shows them at once, each
// tile its tile's thumbnail (the thumbnail, from a nova-theme that sends
// none), and an answer the same as the last leaves the tiles as they are.
// A thumbnail or a tile that is not a file in nova-theme's thumbnails
// folder, by its name, is never shown: a row with a column too many (a tab
// in a path) shows the tile's name.
ShellRoot {
  id: test

  readonly property string home: Quickshell.env("HOME")
  readonly property var themeNames: ["adaptive", "catppuccin", "catppuccin-latte", "everforest", "flexoki-light",
    "gruvbox", "kanagawa", "miasma", "nord", "rose-pine", "tokyo-night", "white"]
  readonly property var designs: ["", "+wave", "+depth"]
  // All of Nova's wallpapers in the order NOVA shows them, whichever theme.
  readonly property var novaOrder: {
    var files = []
    themeNames.forEach(t => { files = files.concat(designs.map(d => "/n/" + t + d + ".jpg")) })
    return files
  }
  readonly property string thumbnails: (Quickshell.env("XDG_STATE_HOME") || home + "/.local/state") + "/nova/thumbnails/"
  readonly property string thumb: thumbnails + "0123456789abcdef.jpg"
  readonly property string tileFile: thumbnails + "0123456789abcdef.tile.jpg"
  property var commands: []
  property var failures: []
  property var saved: null

  function check(ok, what) { console.log((ok ? "ok   " : "FAIL ") + what) }

  // nova-theme's list for <theme>, in its order: the theme's three
  // wallpapers, its wordmark, the other themes' three each, then the user's
  // picture. No thumbnails (nova-theme could make none): each tile says its
  // name.
  function listFor(theme) {
    const row = (path, kind, file) => path + "\t\t" + kind + "\t" + file + "\n"
    const three = t => designs.map(d => row("/n/" + t + d + ".jpg", "nova", "/n/" + t + d + ".jpg")).join("")
    return three(theme)
      + row("/s/" + theme + "/backgrounds/nova.svg", "nova", "/r/" + theme + "/nova.svg")
      + themeNames.filter(t => t !== theme).map(three).join("")
      + row(test.home + "/Pictures/Wallpapers/sea.jpg", "user", "/p/sea.jpg")
  }
  function appearance(theme, background) {
    return { theme: theme, background: background, themes: themeNames.map(name => ({ name: name })) }
  }
  // <next> once nova-theme's stub answers with <text>.
  function write(text, next) {
    saved = next
    listFile.setText(text)
  }
  // <next> once nova-theme's stub answers with <theme>'s list.
  function list(theme, next) {
    write(listFor(theme), next)
  }

  FileView {
    id: listFile
    path: test.home + "/bg-list"
    printErrors: false
    onSaved: { const next = test.saved; test.saved = null; if (next) next() }
  }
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
      width: 780
      appearance: test.appearance("nord", "/n/nord.jpg")
      onCommand: function (argv, changes) { test.commands = test.commands.concat([argv.join(" ")]) }
      onFailed: function (message) { test.failures = test.failures.concat([message]) }
    }
  }

  function all(item, ok, found) {
    found = found || []
    if (!item) return found
    if (ok(item)) found.push(item)
    const kids = item.children || []
    for (let i = 0; i < kids.length; i++) all(kids[i], ok, found)
    return found
  }
  function named(item, name) { return all(item, i => i.objectName === name) }
  function grid(name) { return named(view, name)[0] }
  function tiles(name) { return named(grid(name), "background-tile") }
  function allTiles() { return named(view, "background-tile") }
  function files(name) { return tiles(name).map(t => t.modelData.file) }
  function tile(name, file) { return tiles(name).find(t => t.modelData.file === file) }
  function ringed(item) { return named(item, "ring").filter(r => r.visible && r.parent === item).length === 1 }
  function ringedFiles() {
    return named(view, "background-tile").filter(ringed).map(t => t.modelData.file)
  }
  function themeTiles() { return named(grid("themes"), "theme-tile") }
  // A theme's name is in its tile, under the bar, whole words to a line.
  function nameFits(t) {
    const name = named(t, "name")[0]
    const bar = named(t, "accent")[0]
    return !name.truncated && name.lineCount <= name.text.split(" ").length
      && name.y >= bar.y + bar.height && name.y + name.height <= t.height
  }
  function ringedThemes() {
    return named(view, "theme-tile").filter(ringed).map(t => t.modelData.name)
  }
  // How many tiles each row of a grid has, top to bottom.
  function rows(g) {
    g.forceLayout()
    const count = {}
    for (let i = 0; i < g.children.length; i++) {
      const c = g.children[i]
      if (c.visible && c.width > 0) count[c.y] = (count[c.y] || 0) + 1
    }
    return Object.keys(count).map(Number).sort((a, b) => a - b).map(y => count[y])
  }
  function full(g, columns, n) {
    const r = rows(g)
    return g.columns === columns && r.length === n / columns && r.every(k => k === columns)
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

  Component.onCompleted: list("nord", () => {
    loader.active = true
    when(() => named(view, "background-tile").length === 4 + 36 + 1, shown, "the backgrounds are tiles")
  })

  // Settings reads its state again after a command, a new appearance with
  // the same theme and background: the tiles it has stay (looked at a moment
  // later, when tiles made anew would have taken the old ones' place).
  function shown() {
    const first = tiles("nova-backgrounds")[0]
    view.appearance = Object.assign(appearance("nord", "/n/nord.jpg"), { font: "Noto Sans Mono" })
    when(() => true, () => {
      check(tiles("nova-backgrounds").length === 36 && tiles("nova-backgrounds")[0] === first,
        "Settings reading its state again, with the same theme and background, keeps the tiles it has")
      laidOut()
    }, "")
  }

  function laidOut() {
    check(full(grid("themes"), 6, 12), "the twelve themes are two full rows of six")
    check(JSON.stringify(files("theme-backgrounds")) === JSON.stringify(["/r/nord/nova.svg", "/n/nord.jpg", "/n/nord+wave.jpg", "/n/nord+depth.jpg"])
      && full(grid("theme-backgrounds"), 4, 4),
      "BACKGROUND is the current theme's wordmark and its three wallpapers, in a row: " + files("theme-backgrounds"))
    check(full(grid("nova-backgrounds"), 6, 36), "NOVA is all 36 of Nova's wallpapers, six full rows of six: " + rows(grid("nova-backgrounds")))
    check(JSON.stringify(files("nova-backgrounds")) === JSON.stringify(novaOrder),
      "NOVA has each theme's three together, in the order of the themes, so a row is two whole themes")
    check(JSON.stringify(files("your-backgrounds")) === JSON.stringify(["/p/sea.jpg"])
      && all(view, i => i.text === "YOUR PICTURES" && i.visible).length === 1,
      "the user's pictures are under YOUR PICTURES")

    // As many columns at every width the page gives the view, the tiles
    // smaller on a narrower one: the welcome's 502; Settings' 563 as it
    // opens on a screen up to 1600 wide, 645 on a 1920x1080 or 1920x1200
    // one, 715 on a 2560x1440 one with type a sixth larger, 768 with the
    // type as it is; and a window made wider. The grids are a section's
    // insets narrower (474 to 740). THEME, NOVA and YOUR PICTURES' tiles as
    // large, BACKGROUND's larger. In Settings made as small as it goes
    // (423), narrower than the welcome's, half as many.
    const widths = [[423, 3, 2], [502, 6, 4], [563, 6, 4], [645, 6, 4], [715, 6, 4], [768, 6, 4], [1400, 6, 4], [2600, 6, 4]]
    widths.forEach(([width, six, four]) => {
      view.width = width
      const size = name => tiles(name)[0].width
      check(full(grid("themes"), six, 12) && full(grid("nova-backgrounds"), six, 36)
        && full(grid("theme-backgrounds"), four, 4) && grid("your-backgrounds").columns === six,
        width + " wide: THEME, NOVA and YOUR PICTURES " + six + " across, BACKGROUND " + four + ", every row full: "
        + [grid("themes").columns, grid("theme-backgrounds").columns, grid("nova-backgrounds").columns, grid("your-backgrounds").columns])
      check(themeTiles()[0].width === size("nova-backgrounds") && size("your-backgrounds") === size("nova-backgrounds")
        && size("theme-backgrounds") > size("nova-backgrounds"),
        width + " wide: the themes', NOVA's and the user's tiles as large, BACKGROUND's larger")
      check(themeTiles().every(nameFits),
        width + " wide: each theme's name in its tile, under its bar, whole words to a line: "
        + themeTiles().filter(t => !nameFits(t)).map(t => t.modelData.name))
    })
    view.width = 780
    const nova = tiles("nova-backgrounds")
    check(nova.every(t => t.width === nova[0].width && t.height === nova[0].height && Math.abs(t.width / t.height - 1.6) < 0.02),
      "every tile of a grid is as large, 16:10")

    check(JSON.stringify(ringedFiles()) === JSON.stringify(["/n/nord.jpg", "/n/nord.jpg"]),
      "the background in use is ringed in the accent (in BACKGROUND and NOVA), and no other: " + ringedFiles())
    const ring = named(tile("nova-backgrounds", "/n/nord.jpg"), "ring")[0]
    check(Qt.colorEqual(ring.border.color, Commons.Color.accent) && ring.border.width === Style.chosenBorderWidth
      && ring.x < -ring.border.width && ring.width > tile("nova-backgrounds", "/n/nord.jpg").width + 2 * ring.border.width,
      "the ring is the accent's, a gap out from the tile")
    check(JSON.stringify(ringedThemes()) === JSON.stringify(["nord"]), "the theme in use is ringed, and no other: " + ringedThemes())
    check(named(view, "outline").every(o => o.border.width === 1), "every tile has a hairline")

    tile("nova-backgrounds", "/n/nord.jpg").choose()
    tile("your-backgrounds", "/p/sea.jpg").choose()
    check(commands.length === 1 && commands[0] === "nova-theme bg set " + test.home + "/Pictures/Wallpapers/sea.jpg",
      "a tile chosen sets its picture; the one in use sets nothing: " + JSON.stringify(commands))
    view.appearance = appearance("nord", "/p/sea.jpg")
    check(JSON.stringify(ringedFiles()) === JSON.stringify(["/p/sea.jpg"]), "the ring follows the new pick: " + ringedFiles())

    // Another theme: its own in BACKGROUND, NOVA as it was.
    list("white", () => {
      view.appearance = appearance("white", "/p/sea.jpg")
      when(() => files("theme-backgrounds")[0] === "/r/white/nova.svg" && named(view, "background-tile").length === 41, () => {
        check(JSON.stringify(files("theme-backgrounds")) === JSON.stringify(["/r/white/nova.svg", "/n/white.jpg", "/n/white+wave.jpg", "/n/white+depth.jpg"]),
          "BACKGROUND follows the theme: " + files("theme-backgrounds"))
        check(JSON.stringify(files("nova-backgrounds")) === JSON.stringify(novaOrder) && full(grid("nova-backgrounds"), 6, 36),
          "NOVA stays in the same order, six rows of six, when the theme changes")
        check(JSON.stringify(ringedThemes()) === JSON.stringify(["white"]) && JSON.stringify(ringedFiles()) === JSON.stringify(["/p/sea.jpg"]),
          "the rings mark the new theme and the background still in use")
        addPictures()
      }, "the list is read again for the new theme")
    })
  }

  function addPictures() {
    commands = []
    picked.setText("/home/ann/a b.jpg\n/home/ann/--c.png\n")
    const add = named(view, "add")[0]
    check(add.text === "Add Pictures…", "Add Pictures… is under the user's pictures")
    add.clicked()
    when(() => add.text === "Adding…" && !add.enabled, picking, "Add Pictures… waits for the picker, and says so")
  }

  function picking() {
    check(commands.length === 0, "nothing is asked of Settings while the picker is open")
    pickStatus.setText("0\n")
    when(() => commands.length === 1, added, "the pictures chosen are added")
  }

  function added() {
    check(commands[0] === "nova-theme bg add --set -- /home/ann/a b.jpg /home/ann/--c.png",
      "the pictures chosen are added as one command, the first set: " + commands[0])
    const add = named(view, "add")[0]
    when(() => add.enabled && add.text === "Add Pictures…", () => {
      picked.setText("")
      add.clicked()
      when(() => !add.enabled, () => {
        pickStatus.setText("1\n")
        when(() => add.enabled, cancelled, "a cancel ends the wait")
      }, "Add Pictures… opens the picker again")
    }, "Add Pictures… is there again")
  }

  function cancelled() {
    check(commands.length === 1 && failures.length === 0, "a cancel adds nothing, and is no failure")
    const add = named(view, "add")[0]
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
    }, "Add Pictures… opens the picker a third time")
  }

  // Nord and white with their tiles; the sea from a nova-theme that sends
  // none; the lake's file with a tab in its path, which makes a column of
  // a picture elsewhere, and the pond's thumbnail elsewhere.
  function made(code) {
    check(code === 0, "a picture for the thumbnails")
    write("/n/nord.jpg\t" + thumb + "\tnova\t/n/nord.jpg\t" + tileFile + "\n"
      + "/n/white.jpg\t" + thumb + "\tnova\t/n/white.jpg\t" + tileFile + "\n"
      + home + "/Pictures/Wallpapers/sea.jpg\t" + thumb + "\tuser\t/p/sea.jpg\n"
      + "/p/lake.jpg\t\tuser\t/p/a\t" + home + "/tile.png\t" + tileFile + "\n"
      + "/p/pond.jpg\t" + home + "/tile.png\tuser\t/p/pond.jpg\t" + home + "/tile.png\n", relisted)
  }

  function picture(t) {
    for (let i = 0; i < t.children.length; i++)
      if (t.children[i].fillMode !== undefined && t.children[i].sourceSize !== undefined) return t.children[i]
    return null
  }

  function shows(t) {
    return t && t.shown && picture(t).status === Image.Ready
  }

  // The page made again, for nord: at once the 41 tiles of the list kept
  // (white's, with no thumbnails), then the new answer's six, nord in
  // BACKGROUND and NOVA, white in NOVA, and the user's three.
  function relisted() {
    loader.active = true
    check(allTiles().length === 41 && allTiles().every(t => !t.shown), "a page made again shows the backgrounds kept, at once")
    const withTiles = () => [tile("theme-backgrounds", "/n/nord.jpg"), tile("nova-backgrounds", "/n/nord.jpg"), tile("nova-backgrounds", "/n/white.jpg")]
    when(() => allTiles().length === 6 && withTiles().concat([tile("your-backgrounds", "/p/sea.jpg")]).every(shows), () => {
      check(withTiles().every(t => String(picture(t).source) === "file://" + tileFile),
        "a tile shows its tile's thumbnail, not the picker's")
      check(String(picture(tile("your-backgrounds", "/p/sea.jpg")).source) === "file://" + thumb,
        "a tile with none shows the thumbnail")
      const lake = tiles("your-backgrounds").find(t => t.modelData.path === "/p/lake.jpg")
      const pond = tile("your-backgrounds", "/p/pond.jpg")
      check(lake && !lake.shown && String(picture(lake).source) === "" && pond && !pond.shown && String(picture(pond).source) === "",
        "a tile or a thumbnail not in nova-theme's thumbnails folder is never shown: "
        + (lake ? String(picture(lake).source) : "no lake") + ", " + (pond ? String(picture(pond).source) : "no pond"))
      const kept = allTiles()
      const answers = Commons.Backgrounds.answers
      Commons.Backgrounds.read()
      when(() => Commons.Backgrounds.answers > answers, () => {
        check(allTiles().length === 6 && allTiles().every((t, i) => t === kept[i]),
          "an answer the same as the last leaves the tiles as they are")
        write("/n/nord.jpg\t" + thumb + "\tnova\t/n/nord.jpg\t" + tileFile + "\n", shortened)
      }, "the backgrounds read again")
    }, "the tiles show their thumbnails once read again")
  }

  // Nord alone: in BACKGROUND and NOVA.
  function shortened() {
    Commons.Backgrounds.read()
    when(() => allTiles().length === 2 && files("theme-backgrounds")[0] === "/n/nord.jpg"
      && files("nova-backgrounds")[0] === "/n/nord.jpg", finish, "a new answer is shown")
  }
}
