// stub: bin/nova-settings nova-settings
// stub: bin/nova-welcome record
// stub: bin/nova-update-run record
// warns: This plugin does not support propagateSizeHints()
import QtQuick
import Quickshell
import Quickshell.Io
import "plugins/settings" as Settings
import "plugins/settings/WelcomeModel.js" as Model

// The welcome: which pages come, and when; VS Code and the browsers in its words;
// the wordmark read from its text; the window gone through with Continue and
// Back, which takes the account's marker away as it closes; and every page in
// the middle of the window, across and down, or from its top when too tall.
// There is no bus here, so no network: the Wi-Fi page is there for a card.
ShellRoot {
  id: test

  function check(ok, what) {
    console.log((ok ? "ok   " : "FAIL ") + what)
  }

  function same(got, want, what) {
    const ok = JSON.stringify(got) === JSON.stringify(want)
    check(ok, what + (ok ? "" : ": got " + JSON.stringify(got) + ", want " + JSON.stringify(want)))
  }

  // The pages one Continue after another, from the first.
  function walk(facts) {
    const out = ["welcome"]
    for (let next = Model.next("welcome", facts); next !== ""; next = Model.next(next, facts)) out.push(next)
    return out
  }

  // Waits for <done> to hold, then calls <then>; fails <what> after 5 s.
  function when(done, then, what) {
    waiter.done = done
    waiter.then = then
    waiter.what = what
    waiter.left = 50
    waiter.start()
  }

  Timer {
    id: waiter
    property var done: null
    property var then: null
    property string what: ""
    property int left: 0
    interval: 100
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

  Settings.Welcome { id: welcome }

  function window() {
    for (let i = 0; i < welcome.data.length; i++)
      if (welcome.data[i] && welcome.data[i].contentItem !== undefined) return welcome.data[i]
    return null
  }

  // The page's block: its sign, its name and its parts.
  function block() {
    function walk(item) {
      if (!item) return null
      if (item.objectName === "welcome-page") return item
      for (let i = 0; i < item.children.length; i++) {
        const found = walk(item.children[i])
        if (found) return found
      }
      return null
    }
    return walk(window().contentItem)
  }

  // Where the page's block is in the window: how far its middle is from the
  // window's, across and down, and its top.
  function placed() {
    const w = window(), b = block()
    const at = b.mapToItem(w.contentItem, 0, 0)
    return { dx: Math.round(at.x + b.width / 2 - w.width / 2), dy: Math.round(at.y + b.height / 2 - w.height / 2),
      top: Math.round(at.y), above: Math.round(b.parent.above), height: b.height, room: w.height }
  }

  // Each page in <pages> opened in turn, and its block checked by <ok>.
  function pagesPlaced(pages, ok, what, then) {
    if (pages.length === 0) {
      then()
      return
    }
    welcome.open(JSON.stringify({ page: pages[0] }))
    // A turn for the page to be made and laid out.
    when(() => block() !== null && block().height > 0, () => {
      const at = placed()
      check(ok(at), pages[0] + ": " + what + " (" + JSON.stringify(at) + ")")
      pagesPlaced(pages.slice(1), ok, what, then)
    }, pages[0] + ": the page is made")
  }

  // A turn later: Quickshell takes Qt.quit() only once the shell is up.
  Component.onCompleted: Qt.callLater(run)

  function run() {
    const code = ["google-chrome"]
    // An install over the network, on a laptop with Wi-Fi: nothing to fetch.
    same(walk({ loaded: true, wifi: true, online: true, nightlight: true, missing: [] }),
      ["welcome", "look", "nightlight", "keys"], "online, with the apps: the look, the night light and the keys")
    // From a stick with every package, and no network yet.
    same(walk({ loaded: true, wifi: true, online: false, nightlight: true, missing: code }),
      ["welcome", "wifi", "look", "nightlight", "keys"], "offline: the Wi-Fi first, and no apps to fetch without it")
    // Joined on the Wi-Fi page: the apps come after all.
    same(Model.next("nightlight", { wifi: true, online: true, nightlight: true, missing: code }), "apps", "a network joined on the way brings the apps")
    same(walk({ loaded: true, wifi: true, portal: true, nightlight: true, missing: code }),
      ["welcome", "look", "nightlight", "keys"], "a network that wants a sign-in is no Wi-Fi page, and no internet yet")
    same(walk({ loaded: true, wifi: false, online: false, nightlight: false, missing: code }),
      ["welcome", "look", "keys"], "a desktop offline with no Wi-Fi card, the night light switched off: nothing to join")
    same(walk({ loaded: true, wifi: true, laptop: true, online: true, onWifi: false, missing: [] }),
      ["welcome", "wifi", "look", "keys"], "a laptop installed on a cable, still on it: a Wi-Fi network for when it is out")
    same(walk({ loaded: true, wifi: true, laptop: true, online: true, onWifi: true, missing: [] }),
      ["welcome", "look", "keys"], "a laptop on its Wi-Fi: nothing to join")
    same(walk({ loaded: true, wifi: true, laptop: false, online: true, onWifi: false, missing: [] }),
      ["welcome", "look", "keys"], "a desktop on a cable with a Wi-Fi card: the cable is its network")
    same(walk({ online: false, installing: true, missing: [] }), ["welcome", "look", "apps", "keys"], "an install of the apps going on keeps their page")
    same(Model.next("keys", {}), "", "nothing after the keys")

    same(Model.missing({ browsers: ["chrome"], editors: ["nvim"] }), [], "Chrome there: none missing")
    same(Model.missing({ browsers: ["firefox"], editors: [] }), [], "another browser there: that one is chosen, none missing")
    same(Model.missing({ browsers: [], editors: ["code"] }), code, "no browser at all: Chrome, the default")
    same(Model.missing({ browsers: [], editors: [], browserPending: true }), [], "Chrome on its way by itself: not offered again")
    same(Model.missing({ browsers: [], editors: [], browserPending: false }), code, "none on its way: offered")
    same(Model.missing(undefined), [], "nothing known before the state is read")

    same(Model.apps("", {}, code), { detail: "Not installed", action: "install" }, "not installed: Install")
    same(Model.apps("running", { text: "Building Chrome" }, code), { detail: "Building Chrome…", action: "" }, "while it installs, what it does")
    same(Model.apps("done", {}, []), { detail: "Installed", action: "" }, "in")
    same(Model.apps("failed", { error: "not authorized to install updates" }, code),
      { detail: "Could not install: not authorized to install updates.", action: "retry" }, "refused: why, and Try Again")
    same(Model.apps("problems", { failed: ["google-chrome"] }, code), { detail: "Could not install.", action: "retry" }, "an app that did not build: Try Again")
    same(Model.apps("cancelled", {}, code), { detail: "Not installed", action: "install" }, "the password not given: Install again")

    // Two lines of half blocks: a spark right of where the bottom row ends.
    const art = Model.wordmark("   █\n██ ▀\n▀▀\n")
    same([art.columns, art.rows], [4, 5], "the wordmark's size in pixels, two rows a line, the empty last row dropped")
    same(art.runs, [
      { x: 3, y: 0, length: 1, spark: true }, { x: 3, y: 1, length: 1, spark: true },
      { x: 0, y: 2, length: 2, spark: false }, { x: 3, y: 2, length: 1, spark: true },
      { x: 0, y: 3, length: 2, spark: false }, { x: 0, y: 4, length: 2, spark: false }
    ], "its pixels in runs, the spark apart")
    same(Model.wordmark(""), { columns: 0, rows: 0, runs: [] }, "no text, no wordmark")

    // The window: a laptop with a Wi-Fi card, offline, Chrome and VS Code in.
    stateFile.setText(JSON.stringify({ radios: ["wlan"], apps: { browsers: ["chrome"], editors: ["code"] },
      appearance: { theme: "white", themes: [], backgrounds: 1 } }))
    welcome.open("")
    check(welcome.page === "welcome" && welcome.history.length === 0, "it opens on the first page")
    welcome.forward()
    when(() => welcome.page === "wifi", afterWifi, "Continue, pressed before the state was read, goes on once it is")
  }

  function afterWifi() {
    check(welcome.history.length === 1, "the Wi-Fi page next, with no network")
    welcome.back()
    check(welcome.page === "welcome" && welcome.history.length === 0, "Back goes to the first page")
    welcome.forward()
    welcome.forward()
    check(welcome.page === "look", "then the look")
    welcome.forward()
    check(welcome.page === "keys" && welcome.last, "no night light without its service, no apps without the internet: the keys, last")
    welcome.forward()
    when(() => { calls.reload(); return calls.text().indexOf("nova-welcome done") >= 0 }, () => {
      check(true, "Done closes it, and the account is done with it")
      welcome.open(JSON.stringify({ page: "keys" }))
      check(welcome.page === "keys", "opened again on the page asked for")
      pagesPlaced(["welcome", "wifi", "look", "keys"], at => Math.abs(at.dx) <= 1 && Math.abs(at.dy) <= 1,
        "in the middle of the window, across and down", tooTall)
    }, "Done closes it, and the account is done with it")
  }

  // A screen with little room: the window as tall as it leaves, and a page
  // taller than that starts at the top, to scroll, never above it. The
  // offscreen platform warns that it keeps no window size limits, which the
  // smaller room changes.
  function tooTall() {
    welcome.close()
    welcome.room = Qt.size(window().width, 300)
    pagesPlaced(["keys"], at => at.room <= 300 && at.top === at.above && Math.abs(at.dx) <= 1,
      "too tall for the window: from its top, still in the middle across", scrolledBack)
  }

  // A page scrolled down: the next one opens at its top, not as far down.
  function scrolledBack() {
    let flick = block()
    while (flick && flick.contentY === undefined) flick = flick.parent
    flick.contentY = 40
    const was = flick.contentY
    welcome.open(JSON.stringify({ page: "look" }))
    when(() => welcome.page === "look" && block() !== null && block().height > 0, () => {
      check(was > 0 && flick.contentY === 0, "a page scrolled down, the next opens at its top (" + was + ", then " + flick.contentY + ")")
      finish()
    }, "look: the page is made")
  }

  function finish() {
    console.log("DONE")
    Qt.quit()
  }
}
