import QtQuick
import Quickshell
import "plugins/settings"
import "lib"

// Settings → Displays never draws two displays on over each other as if it
// were their arrangement (Andre's L27h-4A and panel, 12-05): it says it is
// reading the displays, asks for them again once, a second later, and
// draws them when they read right. Still over each other in the read after,
// or with no read after for long, it says so in words. Mirrored displays
// are not over each other, and an overlap gone before the second is read
// for nothing.
ShellRoot {
  id: test

  property Item stage: Item { width: 700; height: 900 }
  property int rereads: 0
  property real shownAt: 0
  property real rereadAt: 0

  function same(got, want, what) {
    const ok = JSON.stringify(got) === JSON.stringify(want)
    console.log((ok ? "ok   " : "FAIL ") + what + (ok ? "" : ": got " + JSON.stringify(got) + ", want " + JSON.stringify(want)))
  }

  function finish() {
    console.log("DONE")
    Qt.quit()
  }

  function all(item, test) {
    let found = test(item) ? [item] : []
    for (let i = 0; i < item.children.length; i++) found = found.concat(all(item.children[i], test))
    return found
  }

  Waiter { id: waiter }

  Component {
    id: page
    DisplaysView {}
  }

  // Andre's: the L27h-4A at 0,0 and the panel at 2560,0 at 1.6; or both at
  // one place, as Settings drew them. <mirrorOf>: the id Hyprland gives the
  // display the panel shows the picture of, as nova monitor lists it.
  function listing(panelX, mirrorOf) {
    return {
      displays: [
        { name: "DP-5", label: "Lenovo Group Limited L27h-4A", enabled: true, focused: true, x: 0, y: 0, width: 2560, height: 1440,
          logicalWidth: 2560, logicalHeight: 1440, mirrorOf: "", saved: false, modes: [], scales: [1] },
        { name: "eDP-1", label: "Built-in Display", internal: true, enabled: true, focused: false, x: panelX, y: 0, width: 3840, height: 2400,
          logicalWidth: 2400, logicalHeight: 1500, mirrorOf: mirrorOf || "", saved: false, modes: [], scales: [1.6] }
      ],
      pending: null
    }
  }

  property var view: null

  function note() { return all(view, item => item.objectName === "arrangementNote")[0] }
  function boxes() { return all(view, item => item.objectName === "arrangementBoxes")[0].count }

  function begin() {
    view = page.createObject(stage, { width: 600, listing: listing(0) })
    view.reread.connect(() => {
      test.rereads += 1
      test.rereadAt = Date.now()
    })
    shownAt = Date.now()
    same(boxes(), 0, "two displays over each other are not drawn")
    same(note().visible, true, "a note is shown in their place")
    same(note().text, "Reading the displays…", "saying they are being read")
    waiter.when(() => rereads === 1, "the displays are read again", () => {
      same(rereadAt - shownAt >= 950, true, "a second later: " + (rereadAt - shownAt) + " ms")
      // The read again has them over each other still.
      view.listing = listing(0)
      same(boxes(), 0, "still over each other once read again: not drawn")
      same(note().text, "The arrangement can't be shown: Lenovo Group Limited L27h-4A and Built-in Display are reported on top of each other. "
        + "Choose where one goes with Position below.", "said in plain words")
      waiter.stays(() => rereads === 1, "read again once, not again and again", readRight)
    })
  }

  function readRight() {
    view.listing = listing(2560)
    same(boxes(), 2, "once they read right, side by side, both are drawn")
    same(note().visible, false, "and the note goes")
    waiter.stays(() => rereads === 1 && !view.recheck.running, "nothing more is read", overdue)
  }

  // The read again never comes back: said all the same, a while after.
  function overdue() {
    view.listing = listing(0)
    waiter.when(() => rereads === 2, "over each other again: read again", () => {
      same(note().text, "Reading the displays…", "while the read is awaited, it says it is reading")
      waiter.seconds = 5
      waiter.when(() => note().text.startsWith("The arrangement can't be shown"), "with no read back, it is said in words", gone)
    })
  }

  // Gone before the second: no read for it. Mirrored: never over each other.
  function gone() {
    waiter.seconds = 3
    view.listing = listing(2560)
    view.listing = listing(0)
    same(view.recheck.running, true, "over each other: the read again is waited for")
    view.listing = listing(2560)
    same(view.recheck.running, false, "gone before the second: no read for it")
    view.listing = listing(0, "1")
    same(boxes(), 1, "a display showing another's picture is drawn as that one")
    same(note().visible, false, "and is not taken for one over the other")
    waiter.stays(() => rereads === 2, "nothing read for either", finish)
  }

  // A turn later: Quickshell takes Qt.quit() only once the shell is up.
  Component.onCompleted: Qt.callLater(begin)
}
