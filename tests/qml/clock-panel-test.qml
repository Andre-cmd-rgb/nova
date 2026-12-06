// platform: wayland
import QtQuick
import Quickshell
import Quickshell.Io
import "lib"
import "plugins/panels/clock" as Clock

// The clock's bar widget with its month panel, the real BarWidget.qml and
// Panel.qml on a fake bar: the label, the panel opened and closed, its keys
// turning the month, and the clicks that change the format or ask for a time
// zone. The test's clock is set `kept: false`, to walk a bar panel's card
// made as it opens and let go once it has faded out, as every screen's bar
// has a copy of the widget (Ui/Panel.qml); the clock as shipped makes its
// card at login and keeps it (Ui/CardLoader.qml's <kept>).
ShellRoot {
  id: test

  property Item stage: Item {}
  property var clock: null

  property QtObject fakeBar: QtObject {
    readonly property int thickness: 30
    readonly property string fontFamily: "monospace"
    readonly property color foreground: "white"
    readonly property color background: "black"
    readonly property color textColour: "white"
    readonly property color urgent: "red"
    readonly property bool textFades: false
    readonly property bool peek: false
    property var popup: null
    property var buttons: []
    property var summoned: []
    property var ran: []
    property QtObject tip: QtObject {
      function ask(button, text) {}
      function withdraw(button) {}
    }
    property QtObject shell: QtObject {
      function serviceFor(id) { return null }
      function summon(id, argument) { test.fakeBar.summoned = test.fakeBar.summoned.concat([id]) }
      function updateEntryInline(id, entry) {}
    }
    function listButton(button, on) {}
    function copiesOf(id) { return [] }
    function claimPopup(key, open) { popup = open ? key : null }
    function inWindow(item, window) { return false }
    function nextPanel(owner, step) { return false }
    function run(command) { ran = ran.concat([command]) }
  }

  function check(name, got, want) {
    const same = JSON.stringify(got) === JSON.stringify(want)
    console.log((same ? "ok   " : "FAIL ") + name + (same ? "" : ": got " + JSON.stringify(got) + ", want " + JSON.stringify(want)))
  }

  // The first Item under <item>, the surface's content included, for which
  // <test> holds, or null.
  function find(item, test) {
    const below = item.contentItem ? [item.contentItem] : item.children
    for (const child of below) {
      if (test(child)) return child
      const deeper = find(child, test)
      if (deeper) return deeper
    }
    return null
  }

  // <host>'s PanelSurface while it is made: from its opening until it has
  // faded out (Ui/Panel.qml).
  function surfaceOf(host) {
    return host.surfaceItem
  }

  // The panel cards made under <object>, a card in a loader with it.
  function cards(object) {
    let found = []
    for (const one of Array.from(object.data || []).concat(object.item ? [object.item] : [])) {
      if (one.wantWidth !== undefined) found.push(one)
      else found = found.concat(cards(one))
    }
    return found
  }

  Waiter { id: waiter }

  // <ready> asked again until it holds, then <then>; a failure after 3 s.
  function until(ready, what, then) {
    waiter.when(ready, what, () => {
      check(what, true, true)
      then()
    })
  }

  function headerOf(host) {
    return find(surfaceOf(host), item => item.title !== undefined && item.note !== undefined)
  }

  function finish() {
    console.log("DONE")
    Qt.quit()
  }

  Component {
    id: made
    Clock.BarWidget { bar: test.fakeBar; kept: false }
  }

  Component {
    id: shipped
    Clock.BarWidget { bar: test.fakeBar }
  }

  // The widget's own button, which the bar would click.
  function button() {
    return find(clock, item => typeof item.click === "function" && item.textWidth !== undefined)
  }

  Component.onCompleted: Qt.callLater(run)

  function run() {
    clock = made.createObject(stage)
    check("the bar shows a label", clock.label.length > 0, true)
    // The 24-hour switch of Settings → Date & Time writes the format; the
    // label follows it at once.
    clock.moveTo(new Date(2026, 11, 3, 22, 40))
    clock.settings = { id: "nova.clock", format: "dddd HH:mm" }
    check("on 24 hours", clock.label, "Thursday 22:40")
    clock.settings = { id: "nova.clock", format: "dddd h:mm AP" }
    check("on 12 hours, as the switch off writes it", clock.label, "Thursday 10:40 PM")
    // A right click walks the formats on the hours in use, and keeps them
    // through the one with no hours: it never turns the clock to 24 hours.
    let walked = []
    for (let i = 0; i < 5; i++) {
      clock.cycleFormat()
      walked.push(clock.label)
    }
    check("on 12 hours, a right click keeps to 12 hours", walked,
      ["10:40 PM", "Thu 3 Dec 10:40 PM", "3 December W49 2026", "Thursday 10:40 PM", "10:40 PM"])
    check("and the hours are kept beside the format", [clock.settings.hours, clock.twentyFour], [12, false])
    clock.settings = { id: "nova.clock", format: "dddd HH:mm" }
    walked = []
    for (let i = 0; i < 5; i++) {
      clock.cycleFormat()
      walked.push(clock.label)
    }
    check("on 24 hours, to 24 hours", walked, ["22:40", "Thu 3 Dec 22:40", "3 December W49 2026", "2026-12-03 22:40", "Thursday 22:40"])
    clock.settings = {}
    clock.moveTo(new Date())
    check("closed at first", clock.opened, false)
    check("no card is made before the panel opens", cards(clock).length, 0)
    // The card is made as the panel opens (Ui/CardLoader.qml), once the
    // widget is up: Quickshell readies its loader a turn after the widget is
    // made, as in the bar it is long before a click. From then on it is made
    // at once (below).
    clock.open()
    until(() => surfaceOf(clock) !== null, "opened: the card is made", opened)
  }

  function opened() {
    check("opened: one card, and it is up", [cards(clock).length, surfaceOf(clock).open], [1, true])
    check("opened: the bar knows it is the panel open", test.fakeBar.popup === clock, true)
    const sheet = surfaceOf(clock).keys
    check("it opens on today's month", sheet.onToday, true)
    sheet.stepped(1, 0)
    check("Right turns to the next month", [sheet.shown - sheet.todayMonth, sheet.onToday], [1, false])
    sheet.stepped(0, 1)
    check("Down turns a year on", sheet.shown - sheet.todayMonth, 13)
    sheet.activated(Qt.Key_Return)
    check("Return comes back to today", sheet.onToday, true)
    sheet.struck("]")
    sheet.struck("]")
    sheet.struck("[")
    check("] and [ turn a month a time", sheet.shown - sheet.todayMonth, 1)
    sheet.struck("t")
    check("t comes back to today", sheet.onToday, true)
    sheet.struck("c")
    check("c with no calendar leaves the panel open", clock.opened, true)
    const before = clock.weekStart
    sheet.struck("w")
    check("w switches the day weeks start on", clock.weekStart !== before, true)
    surfaceOf(clock).close()
    check("the surface's close closes the panel", clock.opened, false)
    check("the card stays while it fades out", [cards(clock).length, surfaceOf(clock).visible], [1, true])
    until(() => cards(clock).length === 0 && surfaceOf(clock) === null, "the card is let go once it has faded out", clicks)
  }

  function clicks() {
    const label = clock.label
    button().click(Qt.RightButton)
    check("a right click goes on to the next format", clock.label !== label, true)
    button().click(Qt.MiddleButton)
    check("a middle click asks for a time zone", test.fakeBar.ran, ["nova-menu-timezone"])
    button().click(Qt.LeftButton)
    check("a click opens the panel, on a card made at once, on today's month", [clock.opened, cards(clock).length, surfaceOf(clock)?.keys.onToday], [true, 1, true])
    button().click(Qt.LeftButton)
    check("a second click closes it", clock.opened, false)
    const fading = surfaceOf(clock)
    clock.open()
    check("opened again at once, one card", [cards(clock).length, surfaceOf(clock) === fading], [1, true])
    until(() => surfaceOf(clock) === fading && fading.showing && fading.visible && faceOf(fading).opacity === 1,
      "reopened while it fades out, the card shows again", handedOver)
  }

  // The PopupFace of <card>, the card drawn.
  function faceOf(card) {
    return find(card, item => item.contentShown !== undefined)
  }

  function handedOver() {
    clock.handOver()
    until(() => {
      if (cards(clock).length === 0) return true
      const card = surfaceOf(clock)
      throw new Error(card ? "a card, visible " + card.visible + ", showing " + card.showing + ", taking over " + card._takingOver : "a card, not the widget's")
    }, "handed over to another panel, the card is let go", takesOver)
  }

  // Opened while another card holds the bar's place: the card is there at
  // once, not faded in, and the other keeps the place until the card's
  // window has drawn (Ui/PanelSurface.qml), so no frame shows neither.
  function takesOver() {
    const other = { handOver() {} }
    test.fakeBar.popup = other
    clock.open()
    const card = surfaceOf(clock)
    check("opened in another's place, the card is there at once", [!!card && card._takingOver, !!card && faceOf(card).opacity], [true, 1])
    check("and the other keeps the place until the card has drawn", test.fakeBar.popup === other, true)
    until(() => test.fakeBar.popup === clock, "then the card takes the place", () => {
      clock.close()
      until(() => cards(clock).length === 0, "and is let go once it has faded out", keptAsShipped)
    })
  }

  // The clock as shipped: its card made at login, hidden, and kept through
  // an opening and a fade out.
  function keptAsShipped() {
    const kept = shipped.createObject(stage)
    until(() => cards(kept).length === 1 && !!surfaceOf(kept), "the clock as shipped makes its card at login", () => {
      const card = surfaceOf(kept)
      check("hidden while the panel is shut", card.visible, false)
      kept.open()
      until(() => card.showing && card.visible, "it opens on that card", () => {
        kept.close()
        until(() => !card.visible, "closed, the card fades out", () => {
          check("and is kept", [cards(kept).length, surfaceOf(kept) === card], [1, true])
          finish()
        })
      })
    })
  }
}
