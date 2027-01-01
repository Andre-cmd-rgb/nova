// warns: nova-power-lid
import QtQuick
import QtTest
import Quickshell
import "plugins/settings"
import "lib"

// Settings' Displays: a display dragged or moved by the keys lands beside
// another and is kept; what could leave one black asks, and goes back unless
// it is kept; only what `nova monitor` can do is offered; and displays listed
// over each other are read again before they are drawn.
ShellRoot {
  id: test

  property var sent: []
  property var changed: null
  property int rereads: 0

  function same(got, want, what) {
    const ok = JSON.stringify(got) === JSON.stringify(want)
    console.log((ok ? "ok   " : "FAIL ") + what + (ok ? "" : ": got " + JSON.stringify(got) + ", want " + JSON.stringify(want)))
  }

  function all(item, match) {
    let found = match(item) ? [item] : []
    for (const child of item.children) found = found.concat(all(child, match))
    return found
  }

  Waiter { id: waiter; seconds: 5 }

  FloatingWindow {
    implicitWidth: 640
    implicitHeight: 900
    Item {
      id: stage
      anchors.fill: parent
      // For its clicks and keys.
      TestCase { id: hand; name: "hand"; when: false }
      DisplaysView {
        id: view
        width: 600
        overlayParent: stage
        run: (argv, changes) => {
          if (argv[0] === "true") return test.rereads += 1
          test.sent.push(argv.slice(1).join(" "))
          if (changes) test.changed = changes
        }
      }
    }
  }

  function listing(more, dellX) {
    const modes = [{ width: 2560, height: 1440, refresh: 120, mode: "2560x1440@120.00" }, { width: 2560, height: 1440, refresh: 59.95, mode: "2560x1440@59.95" }]
    return Object.assign({
      displays: [
        { name: "eDP-1", label: "Built-in Display", internal: true, enabled: true, focused: true, x: 0, y: 0, width: 3840, height: 2400, refresh: 60, scale: 2, transform: 0,
          logicalWidth: 1920, logicalHeight: 1200, mirrorOf: "", saved: false, modes: [{ width: 3840, height: 2400, refresh: 60, mode: "3840x2400@60.00" }], scales: [1, 1.6, 2] },
        { name: "DP-2", label: "Dell Inc. DELL U2724D", internal: false, enabled: true, focused: false, x: dellX === undefined ? 1920 : dellX, y: 0, width: 2560, height: 1440, refresh: 59.95,
          scale: 1, transform: 0, logicalWidth: 2560, logicalHeight: 1440, mirrorOf: "", saved: true, modes: modes, scales: [1, 1.25] }
      ], pending: null
    }, more)
  }

  function row(label) {
    return all(view, item => item.label === label && item.settingsRow === true && item.visible)[0] || null
  }
  function control(label) {
    return all(row(label), item => item.options !== undefined && item.visible)[0]
  }
  function box(name) {
    return all(view, item => item.isHeld !== undefined && item.modelData === name)[0] || null
  }
  function button(text) {
    return all(stage, item => item.text === text && typeof item.clicked === "function" && item.visible)[0] || null
  }
  function asked() {
    return all(stage, item => item.opened === true).length > 0
  }

  Component.onCompleted: Qt.callLater(begin)

  function begin() {
    const none = all(view, item => item.text === "No displays found")[0]
    const unread = none.visible
    view.info = { displays: [] }
    same([unread, none.visible], [false, true], "no displays are found only once they are read")
    view.info = listing()
    waiter.when(() => box("DP-2") && box("DP-2").glides && box("DP-2").width > 20, "the displays are drawn", dragging)
  }

  // <name> taken by its middle and let go with its middle at <x>, <y> of the
  // arrangement, in the displays' own pixels.
  function drag(name, x, y) {
    const one = box(name)
    const desk = one.parent
    const from = Qt.point(one.x + one.width / 2, one.y + one.height / 2)
    hand.mousePress(desk, from.x, from.y)
    hand.mouseMove(desk, from.x + 10, from.y)
    // Taken, the arrangement is drawn smaller.
    const drawn = desk.view
    const to = Qt.point(drawn.x + x * drawn.scale, drawn.y + y * drawn.scale)
    hand.mouseMove(desk, to.x, to.y)
    same([one.isHeld, desk.landing !== null], [true, true], "held, it shows where it lands")
    const left = drawn.x + desk.landing.x * drawn.scale
    const top = drawn.y + desk.landing.y * drawn.scale
    same([left >= 0, top >= 0, left + one.at.w * drawn.scale <= desk.width, top + one.at.h * drawn.scale <= desk.height], [true, true, true, true], "all of it in view")
    hand.mouseRelease(desk, to.x, to.y)
    same([one.isHeld, desk.landing], [false, null], "and let go, it is there")
  }

  function dragging() {
    drag("DP-2", -600, 720)
    same(sent, ["set DP-2 position left-of eDP-1", "keep"], "dragged left of the panel, it goes there, and is kept with no question")
    same(changed, { "displays.0.x": 2560, "displays.0.y": 0, "displays.1.x": 0, "displays.1.y": 0 }, "which shows at once")
    same([control("Resolution").value, row("Variable refresh rate"), row("Use as")], ["2560x1440", null, null],
      "the one taken is the one whose settings show, and only what nova monitor can do is offered")

    sent = []
    view.info = listing({ arrange: true })
    drag("DP-2", 3200, 1320)
    // To the pixel the pointer has, which is a few of a display's.
    const placed = /^arrange eDP-1=0x0 DP-2=1920x(\d+)$/.exec(sent[0])
    same([placed !== null && Math.abs(placed[1] - 600) < 40, sent[1]], [true, "keep"], "anywhere along the edge, where nova monitor can: " + sent[0])

    sent = []
    const dell = box("DP-2")
    dell.forceActiveFocus()
    hand.keyClick(Qt.Key_Down)
    hand.keyClick(Qt.Key_Right)
    same(sent, ["arrange eDP-1=0x0 DP-2=0x1200", "keep"], "the arrow keys move it, and not to where it is")
    waiter.when(() => box("eDP-1").x < box("DP-2").x, "the boxes are where the listing has them", unplugged)
  }

  function unplugged() {
    const three = listing({ arrange: true })
    three.displays.push(Object.assign({}, three.displays[1], { name: "HDMI-A-1", label: "LG TV", x: 4480 }))
    view.info = three
    waiter.when(() => box("HDMI-A-1") && box("HDMI-A-1").glides, "a third is drawn", () => {
      const tv = box("HDMI-A-1")
      const desk = tv.parent
      const from = Qt.point(tv.x + tv.width / 2, tv.y + tv.height / 2)
      hand.mousePress(desk, from.x, from.y)
      hand.mouseMove(desk, from.x - 10, from.y)
      hand.mouseMove(desk, from.x - 40, from.y)
      same(desk.held, "HDMI-A-1", "held")
      view.info = listing({ arrange: true })
      same([desk.held, desk.still, desk.landing], ["", null, null], "one unplugged while it is held is let go, and the others are drawn as they are")
      hand.mouseRelease(desk, from.x - 40, from.y)
      waiter.when(() => box("eDP-1").x < box("DP-2").x, "they are where the listing has them", settings)
    })
  }

  function settings() {
    sent = []
    hand.mouseClick(box("eDP-1"))
    same([control("Scale").value, row("Refresh rate").detail], ["2", "60 Hz"], "a click chooses the other; one rate is said, not offered")
    hand.mouseClick(box("DP-2"))
    control("Scale").changed("1.25")
    same([sent, changed], [["set DP-2 scale 1.25", "keep"], { "displays.1.scale": 1.25 }], "a scale can always be read: kept")
    sent = []
    control("Refresh rate").changed("2560x1440@120.00")
    control("Rotation").changed("90")
    row("Use this display").clicked()
    button("Restore Defaults").clicked()
    same(sent, ["set DP-2 mode 2560x1440@120.00", "set DP-2 rotate 90", "set DP-2 off", "reset DP-2"], "a rate, a turn and off are not kept yet")

    const able = listing()
    able.displays.forEach(one => Object.assign(one, { mirror: "", vrr: "fullscreen", main: one.name === "eDP-1" }))
    view.info = able
    sent = []
    control("Use as").changed("eDP-1")
    control("Variable refresh rate").changed("on")
    control("Use as").changed("main")
    same(sent, ["set DP-2 mirror eDP-1", "set DP-2 vrr on", "set DP-2 main"], "a mirror, the variable rate and the main one, where nova monitor can")
    same(changed, { "displays.0.main": false, "displays.1.main": true }, "one is the main one")
    asking()
  }

  function asking() {
    sent = []
    same(asked(), false, "nothing is asked while nothing waits")
    view.info = listing({ pending: { until: Date.now() / 1000 + 12 } })
    same([asked(), button("Go Back").activeFocus], [true, true], "a change that waits is asked about, with the safe answer under the keys")
    same(all(stage, item => item.lineCount > 0 && /^Going back in 1[12] seconds\.$/.test(item.text)).length, 1, "with the time left")
    hand.keyClick(Qt.Key_Escape)
    button("Keep").clicked()
    same(sent, ["revert", "keep"], "Escape goes back, Keep keeps")
    view.info = listing({ pending: { until: Date.now() / 1000 - 0.5 } })
    waiter.when(() => rereads === 1, "gone back by itself: read again", () => {
      view.info = listing()
      same(asked(), false, "and the question goes")
      clash()
    })
  }

  function clash() {
    rereads = 0
    view.info = listing({}, 0)
    same([box("DP-2"), all(view, item => item.text === "Reading the displays…")[0].visible], [null, true], "one listed over the other is not drawn")
    waiter.when(() => rereads === 1, "they are read again", () => {
      view.info = listing()
      same(box("DP-2") !== null, true, "and drawn once they read right")
      view.info = listing({}, 0)
      waiter.when(() => box("DP-2") !== null, "still over each other after that, they are drawn, to be dragged apart", () => {
        same(rereads, 2, "read again once each time")
        console.log("DONE")
        Qt.quit()
      })
    })
  }
}
