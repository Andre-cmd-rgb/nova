// stub: bin/nova-settings nova-settings
// stub: bin/nova-shortcuts nova-shortcuts
// stub: bin/nova-theme record
// stub: bin/nova-welcome record
// warns: This plugin does not support propagateSizeHints()
import QtQuick
import Quickshell
import Quickshell.Io
import "plugins/settings" as Settings
import "plugins/settings/WelcomeModel.js" as Model

// The welcome: gone through with the keyboard and left at any page; a look
// picked is set on the desktop, and arrows passing over several set only the
// last; the keys it teaches are the ones bound now, each marked as it is
// used; and every page is whole in any window.
ShellRoot {
  id: test

  function check(ok, what) {
    console.log((ok ? "ok   " : "FAIL ") + what)
  }

  function same(got, want, what) {
    const ok = JSON.stringify(got) === JSON.stringify(want)
    check(ok, what + (ok ? "" : ": got " + JSON.stringify(got) + ", want " + JSON.stringify(want)))
  }

  // Waits for <done> to hold, then calls <then>; fails <what> after 5 s.
  function when(done, then, what) {
    waiter.done = done
    waiter.then = then
    waiter.what = what
    waiter.left = 100
    waiter.start()
  }

  Timer {
    id: waiter
    property var done: null
    property var then: null
    property string what: ""
    property int left: 0
    interval: 50
    repeat: true
    onTriggered: {
      if (done()) {
        stop()
        then()
      } else if (--left <= 0) {
        stop()
        test.check(false, what)
        test.finish()
      }
    }
  }

  FileView {
    id: stateFile
    path: Quickshell.env("HOME") + "/settings-state.json"
    printErrors: false
    blockWrites: true
  }

  FileView {
    id: calls
    path: Quickshell.env("HOME") + "/stub-calls"
    printErrors: false
    blockAllReads: true
  }

  // The themes set so far, in order.
  function themesSet() {
    calls.reload()
    return calls.text().split("\n").filter(line => line.startsWith("nova-theme set ")).map(line => line.slice(15))
  }

  QtObject {
    id: hyprland
    signal rawEvent(var event)
  }

  QtObject {
    id: lockService
    property bool locked: false
  }

  // The shell as the welcome has it: what it hides and summons.
  QtObject {
    id: theShell
    property var asked: []
    function serviceFor(id) { return id === "nova.lock" ? lockService : null }
    function hide(id) {
      asked = asked.concat(["hide " + id])
      welcome.close()
    }
    function summon(id) { asked = asked.concat(["summon " + id]) }
  }

  Settings.Welcome {
    id: welcome
    shell: theShell
    events: hyprland
  }

  function window() {
    for (let i = 0; i < welcome.data.length; i++)
      if (welcome.data[i] && welcome.data[i].contentItem !== undefined) return welcome.data[i]
    return null
  }

  // Every item in the window for which <wanted> holds, those out of sight left out.
  function all(wanted) {
    const found = []
    function walk(item) {
      if (!item || !item.visible) return
      if (wanted(item)) found.push(item)
      for (let i = 0; i < item.children.length; i++) walk(item.children[i])
    }
    walk(window().contentItem)
    return found
  }

  function named(name) { return all(item => item.objectName === name) }

  // The words on the page that stand out of the window's sides, or are cut.
  function wordsLost() {
    const width = window().contentItem.width
    return all(item => item.textFormat !== undefined && item.text !== "" && item.text !== undefined).filter(item => {
      const at = item.mapToItem(window().contentItem, 0, 0)
      return at.x < 0 || at.x + item.width > width + 1 || item.truncated === true
    }).map(item => item.text)
  }

  // A turn later: Quickshell takes Qt.quit() only once the shell is up.
  Component.onCompleted: Qt.callLater(run)

  function run() {
    same(Model.tried("openlayer", "nova-menu"), "nova-menu", "the menu on screen is its key's work")
    same(Model.tried("openlayer", "nova-bar"), "", "another layer is not")
    same(Model.tried("openwindow", "55a,1,foot,~"), "terminal", "a terminal's window is its key's")
    same(Model.tried("openwindow", "55a,1,org.quickshell,Settings, a foot"), "", "another app's window is not, whatever its title")
    same(Model.tried("workspace", "2"), "", "nor is anything else that happens")
    same([Model.listed([]), Model.listed(["KDE Plasma"]), Model.listed(["GNOME", "KDE Plasma", "Sway"])],
      ["", "KDE Plasma", "GNOME, KDE Plasma and Sway"], "other desktops, as a sentence names them")
    same(["catppuccin-latte", "rose-pine"].map(Model.title), ["Catppuccin Latte", "Rosé Pine"], "a look's name, as people write it")
    same([null, { name: "HDMI-A-1" }, { name: "gone" }].map(monitor => Model.screen([{ name: "eDP-1" }, { name: "HDMI-A-1" }], monitor).name),
      ["eDP-1", "HDMI-A-1", "eDP-1"], "the screen it is sized for: the focused one, or the first while none is said to be")
    same(Model.caps("not json"), Model.usual, "no answer: the keys as they come")
    same([616, 500, 300, 100].map(width => Model.across(width, 120, 16, 12)), [4, 3, 2, 1], "the looks fill their rows at any width")
    same(Model.picture([{ nova: true, path: "/w/nord+wave.jpg", tile: "wave" }, { nova: false, path: "/home/x/nord.jpg", tile: "mine" },
      { nova: true, path: "/w/nord.jpg", tile: "own" }], "nord"), "own", "a look's picture is the theme's own wallpaper")

    // Two lines of half blocks: a spark right of where the bottom row ends.
    const art = Model.wordmark("   █\n██ ▀\n▀▀\n")
    same([art.columns, art.rows], [4, 5], "the wordmark's size in pixels")
    same(art.runs.filter(run => run.spark).map(run => [run.x, run.y]), [[3, 0], [3, 1], [3, 2]], "and its spark")

    const names = ["adaptive", "catppuccin", "catppuccin-latte", "nord"]
    stateFile.setText(JSON.stringify({ appearance: { theme: "catppuccin",
      themes: names.map(name => ({ name: name, background: "#1e1e2e", foreground: "#cdd6f4", accent: "#cba6f7" })) } }))
    welcome.open("")
    when(() => named("look").length === names.length && named("looks")[0].activeFocus, looks, "the looks are there, and the keyboard is on them")
  }

  function looks() {
    check(named("ring").length > 0 && named("look").filter(look => look.chosen).length === 1, "the look in use is marked")
    named("looks")[0].move(1)
    named("looks")[0].move(1)
    same(welcome.theme, "nord", "the arrows go along the looks")
    when(() => themesSet().length > 0, () => {
      same(themesSet(), ["nord"], "and set the one they stop at, none on the way")
      welcome.pick("adaptive", true)
      welcome.pick("catppuccin", true)
      when(() => themesSet().slice(-1)[0] === "catppuccin", () => {
        check(true, "one picked while another is being set follows it")
        welcome.go(1)
        when(() => named("key").length === 5, keys, "then the keys")
      }, "one picked while another is being set follows it")
    }, "an arrow's look is set")
  }

  function keys() {
    when(() => welcome.caps["close-window"].join("+") === "Super+Q", () => {
      check(true, "the keys are the ones bound now")
      same(welcome.nextKey, "nova-menu", "the first is pointed at")
      hyprland.rawEvent({ name: "openlayer", data: "nova-menu" })
      hyprland.rawEvent({ name: "openwindow", data: "55a,1,foot,~" })
      same([Object.keys(welcome.tried), welcome.nextKey], [["nova-menu", "terminal"], "float-or-tile"], "each is marked as it is used, and the next pointed at")
      hyprland.rawEvent({ name: "changefloatingmode", data: "55a,1" })
      hyprland.rawEvent({ name: "closewindow", data: "55a" })
      lockService.locked = true
      same(welcome.nextKey, "", "the lock too: all five")
      welcome.go(1)
      when(() => welcome.page === "done" && named("elsewhere").length === 0, done, "then the last page")
    }, "the keys are the ones bound now")
  }

  function done() {
    check(welcome.last, "the last page, with no line about other desktops where there are none")
    welcome.elsewhere = "KDE Plasma"
    same(named("elsewhere").map(line => line.label), ["Back to KDE Plasma"], "and how to get back where there is one")
    welcome.go(-1)
    same(welcome.page, "keys", "Back goes back")
    welcome.go(1)
    welcome.go(1)
    same([theShell.asked, window().visible], [["hide nova.welcome"], false], "Done closes it")
    welcome.open(JSON.stringify({ page: "done" }))
    same([welcome.page, Object.keys(welcome.tried)], ["done", []], "opened again on the page asked for, from the start")
    welcome.goTo("nova.settings")
    same(theShell.asked.slice(1), ["hide nova.welcome", "summon nova.settings"], "Settings takes its place")
    welcome.open(JSON.stringify({ page: "keys" }))
    window().visible = false
    when(() => window().visible && named("key").length === 5, () => {
      same([Object.keys(welcome.tried), theShell.asked.length], [["close-window"], 3],
        "the key that closes a window, tried on the welcome, is marked, and the other keys stay in sight")
      window().visible = false
      same(theShell.asked.slice(3), ["hide nova.welcome"], "and pressed again closes it")
      sizes([[720, 640], [480, 400]], Model.pages)
    }, "the welcome comes back when its keys page is closed by the key it teaches")
  }

  // Each page in windows of these sizes: every word in sight across, and the
  // page in the middle, or from the top, to scroll, where it is taller.
  function sizes(left, pages) {
    if (left.length === 0) return finish()
    if (pages.length === 0) return sizes(left.slice(1), Model.pages)
    welcome.close()
    welcome.room = Qt.size(left[0][0], left[0][1])
    welcome.open(JSON.stringify({ page: pages[0] }))
    welcome.elsewhere = "KDE Plasma"
    let settled = 0
    when(() => named("welcome-page").length === 1 && named("welcome-page")[0].opacity === 1 && named("welcome-page")[0].height > 100 && ++settled > 2, () => {
      const page = named("welcome-page")[0], view = page.parent.parent
      const at = pages[0] + " at " + left[0].join("x")
      same(wordsLost(), [], at + ": no word cut or out of the window")
      const above = page.y - view.contentY, below = view.contentHeight - page.y - page.height
      check(view.contentY === 0 && Math.abs(above - below) <= 1 && above >= 20,
        at + ": in the middle, or whole to scroll (" + [above, below, page.height, view.height].join(", ") + ")")
      sizes(left, pages.slice(1))
    }, pages[0] + ": the page is made")
  }

  function finish() {
    console.log("DONE")
    Qt.quit()
  }
}
