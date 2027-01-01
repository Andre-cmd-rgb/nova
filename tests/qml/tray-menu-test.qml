// platform: wayland
// stub: bin/nova-tray-quit nova-tray-quit
// warns: XDG_CURRENT_DESKTOP sucks
import QtQuick
import QtTest
import Quickshell
import Quickshell.Io
import "lib"
import "plugins/bar/widgets/tray" as Tray

// The tray's card with an app's menu in it, a stand-in's as Steam has one:
// every entry is whole inside the card, or the card scrolls and has a sign
// where there is more; what it leaves out; submenus; the keys; Quit; and a
// menu that an app fills late or never.
ShellRoot {
  id: test

  function check(ok, what) {
    console.log((ok ? "ok   " : "FAIL ") + what)
  }

  function same(got, want, what) {
    const ok = JSON.stringify(got) === JSON.stringify(want)
    check(ok, what + (ok ? "" : ": got " + JSON.stringify(got) + ", want " + JSON.stringify(want)))
  }

  Waiter {
    id: waiter
    seconds: 8
  }

  TestCase {
    id: input
    name: "input"
    when: false
  }

  FileView {
    id: quitAnswer
    path: Quickshell.env("HOME") + "/tray-quit"
    printErrors: false
    blockWrites: true
  }

  FileView {
    id: calls
    path: Quickshell.env("HOME") + "/stub-calls"
    printErrors: false
    blockAllReads: true
  }

  // --------------------------------------------- the bar and the card

  PanelWindow {
    id: barWindow
    anchors { top: true; left: true; right: true }
    implicitHeight: 30
    Item {
      id: spot
      x: 400
      width: 30
      height: 30
    }
  }

  property QtObject otherCard: QtObject {}
  property QtObject fakeBar: QtObject {
    readonly property int thickness: 30
    property var popup: null
    function claimPopup(key, open) { popup = open ? key : null }
  }
  property Item host: Item {
    property var bar: test.fakeBar
    function close() { menu.wanted = false }
    function switchPanel(by) { menu.step(by) }
  }

  Tray.TrayMenu {
    id: menu
    widget: spot
    host: test.host
    patience: 300
    onChosen: wanted = false
    onUnwanted: wanted = false
    listerKind: Component {
      QtObject {
        property var menu: null
        readonly property var children: menu ? menu.subEntries : []
      }
    }
  }

  // --------------------------------------------------- the app's menu

  property var chosen: []

  function entry(text, more) {
    return Object.assign({ text: text, isSeparator: false, enabled: true, hasChildren: false, buttonType: QsMenuButtonType.None,
      checkState: Qt.Unchecked, icon: "", subEntries: [], triggered: () => { chosen = chosen.concat([text]) } }, more || {})
  }

  readonly property var line: entry("", { isSeparator: true })

  function steam() {
    return [entry("Steam", { hasChildren: true }), line, entry("Assetto Corsa"), entry("skate."), line, entry("Store"), entry("Library"), line, line,
      entry("Big Picture"), entry("Offline", { enabled: false }), line, entry("Exit Steam"), line]
  }

  function many(count, name) {
    return Array.from({ length: count }, (_, i) => entry(name + " " + (i + 1)))
  }

  // --------------------------------------------------- what it shows

  function all(item, keep) {
    let out = []
    for (const child of item.contentItem ? [item.contentItem] : item.children) {
      if (keep(child)) out.push(child)
      out = out.concat(all(child, keep))
    }
    return out
  }

  function view() {
    return all(menu, item => item.flickableDirection !== undefined)[0]
  }

  // Every row in sight or scrolled out of it, from the top: its words, or a
  // dash for a line.
  function rows(under) {
    return all(under || menu, item => item.words !== undefined && item.visible)
  }

  function words() {
    return rows().map(row => row.line ? "—" : row.words)
  }

  function row(name) {
    return rows().find(row => row.words === name)
  }

  function signs() {
    return all(menu, item => item.shown === true && item.toward !== undefined).map(sign => sign.glyph === "\uf078" ? "below" : "above")
  }

  // The entries that are not whole in the card, at its top and its bottom.
  function cut() {
    const tops = rows(view()).map(row => ({ top: row.mapToItem(view(), 0, 0).y, height: row.height }))
    return [tops.filter(at => at.top < -0.5).length > 0, tops.filter(at => at.top + at.height > view().height + 0.5).length > 0]
  }

  // The card filled with <entries>, for an app <title>, and <then> once it
  // is as it stays: no question out, no fade, no row moving.
  function show(title, entries, then) {
    menu.wanted = false
    settled(() => {
      menu.load({ id: title.toLowerCase(), title: title, menu: null })
      menu.entries = entries
      menu.wanted = true
      settled(then)
    })
  }

  function settled(then) {
    const face = all(menu, item => item.shown !== undefined && item.verticalInset !== undefined)[0]
    let drawn = null
    waiter.when(() => {
      if (menu.asking || menu.steadying || view().moving || face.opacity !== (menu.open ? 1 : 0)) return false
      if (!menu.visible) return true
      // A frame after that lays out what changed.
      if (drawn === null) drawn = !face.grabToImage(() => { drawn = true })
      return drawn
    }, "the card settles", then)
  }

  function key(code) {
    input.keyClick(code)
  }

  // ------------------------------------------------------- the steps

  Component.onCompleted: {
    quitAnswer.setText("Steam\n")
    waiter.when(() => barWindow.visible && barWindow.screen !== null, "the bar is up", whole)
  }

  function whole() {
    menu.load({ id: "steam", title: "Steam", menu: null })
    menu.entries = [entry("Store")]
    menu.wanted = true
    check(menu.asking && !menu.open, "the card waits a moment for Quit, rather than grow as it opens")
    waiter.when(() => menu.open, "and opens", () => {
      same([menu.canQuit, menu.asking], [true, false], "and opens with it")
      entries()
    })
  }

  function entries() {
    show("Steam", steam(), () => {
      same(words(), ["Assetto Corsa", "skate.", "—", "Store", "Library", "—", "Big Picture", "Offline", "—", "Exit Steam", "—", "Quit Steam"],
        "every entry, but for one that repeats the app's name, and lines with nothing between them")
      same([cut(), signs(), view().interactive], [[false, false], [], false], "whole inside the card")
      calls.reload()
      check(calls.text().includes("nova-tray-quit check steam Steam"), "and Quit by the name nova-tray-quit gives the app")
      check(!row("Offline").usable && row("Store").usable, "one the app greys out cannot be chosen")
      const full = menu._cardHeight
      menu.entries = [entry("Store")]
      settled(() => {
        check(menu._cardHeight < full && words().length === 3, "the card follows a menu the app changes")
        tall()
      })
    })
  }

  function tall() {
    show("Steam", [entry("Sign\nin")], () => {
      const one = row("Sign\nin")
      check(one.Accessible.name === "Sign in" && all(one, item => item.text === "Sign in").length === 1, "an entry is on one line, whatever the app puts in it")
      show("Steam", many(60, "Entry"), () => scrolls())
    })
  }

  function scrolls() {
    settled(() => {
      check(menu._cardHeight <= barWindow.screen.height - barWindow.height, "a menu taller than the screen is held to it")
      same([cut(), signs()], [[false, true], ["below"]], "and says there is more below")
      const at = view()
      input.mouseWheel(at, at.width / 2, at.height - 5, 0, -120)
      settled(() => {
        same([view().contentY > 0, signs().sort()], [true, ["above", "below"]], "the wheel scrolls it, over the sign too")
        view().contentY = view().contentHeight - view().height
        settled(() => {
          same([cut(), signs()], [[true, false], ["above"]], "and at its end there is more above")
          submenu()
        })
      })
    })
  }

  function submenu() {
    const games = entry("Games", { hasChildren: true, subEntries: many(40, "Game") })
    show("Steam", [entry("Store"), games], () => {
      row("Games").choose(Qt.LeftButton)
      check(menu.steadying, "a submenu that opens under the pointer waits before it takes a click")
      settled(() => {
        same([words()[0], words()[2], words().includes("Quit Steam"), chosen], ["Games", "Game 1", false, []], "it takes the menu's place, under its name")
        same(cut(), [false, true], "  and scrolls as the menu does")
        row("Games").choose(Qt.LeftButton)
        settled(() => {
          same(words(), ["Store", "Games", "—", "Quit Steam"], "its name leads back")
          row("Store").choose(Qt.LeftButton)
          same([chosen, menu.wanted], [["Store"], false], "an entry is the app's, and closes the card")
          keys()
        })
      })
    })
  }

  function keys() {
    chosen = []
    const games = entry("Games", { hasChildren: true, subEntries: many(40, "Game") })
    show("Steam", [entry("Store"), entry("Offline", { enabled: false }), games], () => waiter.when(() => menu.keys.activeFocus, "the card has the keys at once", () => {
      input.parent = menu.contentItem
      const walk = (...names) => names.every(name => { key(Qt.Key_Down); return menu.current?.words === name })
      check(walk("Store", "Games", "Quit Steam", "Store"), "Down goes from row to row, past one that cannot be chosen, and round")
      key(Qt.Key_Up)
      key(Qt.Key_Up)
      key(Qt.Key_Right)
      settled(() => {
        for (let i = 0; i < 31; i++) key(Qt.Key_Down)
        const at = menu.current.mapToItem(view(), 0, 0).y
        check(menu.current.words === "Game 30" && at >= 0 && at + menu.current.height <= view().height, "the rows scroll with it")
        key(Qt.Key_Left)
        settled(() => {
          check(menu.here === null && menu.wanted, "Left leads back")
          quits()
        })
      })
    }))
  }

  function quits() {
    row("Quit Steam").choose(Qt.LeftButton)
    check(!menu.open, "Quit closes the card")
    waiter.when(() => { calls.reload(); return calls.text().includes("nova-tray-quit quit steam Steam") }, "Quit ends the app by nova-tray-quit", () => {
      check(true, "and ends the app by nova-tray-quit")
      quitAnswer.setText("!\n")
      show("Network", [entry("Connect")], () => {
        same(words(), ["Connect"], "an icon that is no app's has no Quit")
        late()
      })
    })
  }

  function late() {
    show("Network", [line], () => {
      check(menu.wanted && !menu.visible, "a menu with nothing in it yet opens no card")
      menu.entries = [entry("Connect")]
      settled(() => {
        check(menu.visible, "  until the app fills it")
        show("Network", [], () => waiter.when(() => !menu.wanted, "one that stays empty is given up", () => {
          check(!menu.visible, "one that stays empty is given up")
          menu.patience = 100000
          show("Network", [], () => {
            fakeBar.popup = otherCard
            check(!menu.wanted, "  and at once as another card opens")
            console.log("DONE")
            Qt.quit()
          })
        }))
      })
    })
  }
}
