import QtQuick
import Quickshell
import "plugins/bar/BarModel.js" as Model
import "plugins/bar/widgets/tray/TrayList.js" as Tray

// The bar's rules, apart from its windows: what a layout says, how the
// sections are fitted, the copy a key reaches, where a drag lands, and which
// tray icons show.
ShellRoot {
  function same(got, want, what) {
    const ok = JSON.stringify(got) === JSON.stringify(want)
    console.log((ok ? "ok   " : "FAIL ") + what + (ok ? "" : ": got " + JSON.stringify(got) + ", want " + JSON.stringify(want)))
  }

  // A turn later: Quickshell takes Qt.quit() only once the shell is up.
  Component.onCompleted: Qt.callLater(run)

  // Widgets of these widths, [width, least] for one that can do with less,
  // { vital: width } for one that goes last.
  function wide(name, sizes) {
    return sizes.map((size, i) => {
      const room = [].concat(size.vital ?? size)
      return { key: name + i, width: room[0], least: room[room.length - 1], vital: size.vital !== undefined }
    })
  }

  // Fitted into <length>, with 10 at the ends: the centre's start, then the
  // widths of each section.
  function fitted(length, left, center, right, anchor) {
    const fit = Model.fit(length, 10, wide("l", left), wide("c", center), wide("r", right), anchor)
    const widths = (name, sizes) => sizes.map((size, i) => fit.widths[name + i])
    return [fit.x, widths("l", left), widths("c", center), widths("r", right)]
  }

  function run() {
    const layout = { left: [{ id: "a" }, { id: "b" }], center: [{ id: "a", size: 2 }], right: [{ id: "x", exec: "df", interval: 9 }] }
    const keyed = Model.keyed(layout)
    same([keyed.left.map(item => item.key), keyed.center[0].key], [["a#1", "b#1"], "a#2"], "each entry has a key of its own, an id twice on the bar too")
    same(Model.byKey(keyed)["a#2"], { id: "a", size: 2 }, "by which it is found")
    same(Model.settingsOf({ id: "a", size: 2 }), { size: 2 }, "its settings are all but its id")
    same(Model.commands(keyed), ['["x#1","df",9]'], "the commands to run")
    same(Model.userFile("~/w/x.qml", "/home/u") + Model.userFile("/opt/x.qml", "/home/u"), "/home/u/w/x.qml/opt/x.qml", "a user's file, ~/ the home folder")

    const center = Model.keyed({ left: [], center: [{ id: "nova.indicators" }, { id: "nova.clock" }, { id: "nova.weather" }], right: [] }).center
    same([Model.anchorOf("nova.weather", center), Model.anchorOf("gone", center), Model.anchorOf(undefined, center), Model.anchorOf("gone", []), Model.anchorOf("", center)],
      ["nova.weather", "nova.clock", "nova.clock", "", ""], "the centre's anchor: the one named, else the clock, or none")

    same(fitted(1000, [100], [30, 100, 50], [200], 1), [420, [100], [30, 100, 50], [200]], "the anchor is in the exact middle, whatever is beside it")
    same(fitted(1000, [100], [30, 100, 50], [200], -1), [410, [100], [30, 100, 50], [200]], "with no anchor, the centre as a whole is")
    same(fitted(400, [60, [90, 20]], [[40, 10], 100, 20], [100], 1), [140, [60, 70], [10, 100, 20], [100]],
      "short of room, widgets give what they can, the centre's own first")
    same(fitted(400, [150], [[40, 10], 100, 10], [50], 1), [160, [150], [10, 100, 10], [50]], "  then the middle moves over")
    same(fitted(400, [150], [30, 100, 10], [[200, 60]], 1), [160, [150], [30, 100, 10], [90]], "  for which the other side gives too")
    same(fitted(300, [110], [30, 20, 100, 10], [50], 2), [130, [110], [0, 0, 100, 10], [50]], "and then the centre's widgets go, from the outermost in")
    same(fitted(300, [60, 90], [100], [50], 0), [140, [60, 0], [100], [50]], "  and those beside it: nothing is ever drawn over another")

    same(fitted(300, [60, { vital: 90 }], [100], [50], 0), [140, [0, 90], [100], [50]], "  a light that says an app looks or listens the last of them")
    same(fitted(400, [150], [[200, 60]], [150], -1), [160, [150], [80], [150]], "  and none as long as the middle can do with less")
    same([12.2, 0, -4, NaN, Infinity, undefined].map(Model.pixels), [13, 0, 0, 0, 0, 0], "a width that is none takes no room, and costs no other widget its own")

    same(fitted(400, [[300, 50]], [], [60], -1), [330, [300], [], [60]], "with nothing in the centre, the sides share the whole bar")
    same(fitted(400, [[350, 50]], [], [60], -1), [330, [320], [], [60]], "  as far as it goes")

    const slot = (name, screen, open, drawn) => ({ name: name, screenName: screen, drawn: drawn !== false, widget: { opened: open === true } })
    const picked = (slots, focused) => Model.reached(slots, focused)?.name ?? null
    same([
      picked([slot("one", "A"), slot("two", "B")], "B"), picked([slot("one", "A", true), slot("two", "B")], "B"),
      picked([slot("one", "A"), slot("two", "B")], "C"), picked([slot("hidden", "A", false, false), slot("two", "B")], ""), picked([], "A")
    ], ["two", "one", "one", "two", null], "a key reaches the copy on the focused screen, but an open one wherever it is, and else one that is drawn")

    const places = [{ slot: "a", x: 0, width: 40 }, { slot: "b", x: 50, width: 40 }]
    same([3, 44, 200].map(x => Model.dropPlace(places, x)), [{ slot: "a", after: false }, { slot: "a", after: true }, { slot: "b", after: true }],
      "a widget lands beside the nearest edge")
    same(Model.dropPlace([], 1), null, "and nowhere with no widget there")

    const saved = { left: ["a", { id: "b", off: true }, { id: "a", size: 2 }], center: [], right: [{ id: "c" }, { id: "a" }] }
    same(["a#1", "a#2", "a#3", "b#1", "c#1", "d#1"].map(key => Model.placeIn(saved, key)),
      [{ section: "left", index: 0 }, { section: "left", index: 2 }, { section: "right", index: 1 }, null, { section: "right", index: 0 }, null],
      "a widget's place in shell.json, an id twice on the bar or some switched off")
    same([Model.moved(saved, "a#1", "a#2", true), Model.moved(saved, "a#3", "a#1", false), Model.moved(saved, "c#1", "a#2", false), Model.moved(saved, "gone#1", "a#1", false)],
      [{ fromSection: "left", fromIndex: 0, section: "left", index: 2 }, { fromSection: "right", fromIndex: 1, section: "left", index: 0 },
        { fromSection: "right", fromIndex: 0, section: "left", index: 2 }, null], "  by which it is the one dragged that moves, and beside the one it was let go at")

    const icons = [{ id: "telegram", title: "Telegram" }, { id: "blueman", title: "B" }, { id: "blueman", title: "A" }, { id: "nm-applet" }]
    same(Tray.shown(icons, []).map(item => item.title), ["A", "B", null, "Telegram"], "the tray's icons are by id, then by title")
    same(Tray.shown(icons, ["telegram", "blueman\tA"]).map(item => item.id), ["blueman", "nm-applet"], "those hidden are left out, by Id or by Id and title")
    same([Tray.nameOf({ id: "x", title: "X", tooltipTitle: "X: 3 new" }), Tray.nameOf({ id: "x" }), Tray.nameOf({ id: "chrome_status_icon_1" })],
      ["X: 3 new", "x", "An app"], "an icon is called by its tooltip, its title or its id, never by Chromium's counter")
    same([Tray.nameOf({ id: "x", title: "Chat\n\n\u0007 3\tnew" }), Tray.nameOf({ id: "x", title: " \n" }), Tray.nameOf({ id: "x", title: "y".repeat(1e6) }).length],
      ["Chat 3 new", "x", 300], "  on one line, and a short one, whatever it says")

    console.log("DONE")
    Qt.quit()
  }
}
