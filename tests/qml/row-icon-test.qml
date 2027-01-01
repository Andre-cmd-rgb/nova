// warns: Cannot open: file:///nonexistent/x.svg
import QtQuick
import Quickshell
import qs.Commons
import qs.Ui
import "lib"

// A row's icon (RowIcon) in a ListRow and a Toggle, in a Section and alone:
// the words start at textX, past the icon, and the hairline above the row
// starts there too. An app's row without an icon, or with one that will not
// draw, shows the app's initial, so that a list of apps lines up; another row
// shows nothing in its place. Where the row is too narrow its control goes
// under the words. A section a search opened is lit.
ShellRoot {
  id: test

  readonly property string svg: "file://" + Quickshell.env("TEST_PLUGINS") + "/../../../icons/hicolor/scalable/apps/nova-calculator.svg"
  readonly property string missing: "file:///nonexistent/x.svg"
  readonly property real pad: Style.spacing.rowPaddingX
  readonly property real room: Style.font.iconLarge + Style.spacing.lg

  function same(got, want, what) {
    const ok = JSON.stringify(got) === JSON.stringify(want)
    console.log((ok ? "ok   " : "FAIL ") + what + (ok ? "" : ": got " + JSON.stringify(got) + ", want " + JSON.stringify(want)))
  }

  function all(item, t) {
    let found = []
    for (const child of Array.from(item.children)) {
      if (t(child)) found.push(child)
      found = found.concat(all(child, t))
    }
    return found
  }

  // Where the row's words are, and the hairline above it.
  function wordsX(row) { return all(row, i => i.text === row.label && i.font !== undefined)[0].mapToItem(row, 0, 0).x }
  function hairlineX(section, row) {
    const cut = all(section, i => i.visible && i.start !== undefined && Math.abs(i.mapToItem(row, 0, 0).y) < 1)[0]
    return cut ? cut.mapToItem(row, 0, 0).x : -1
  }
  function drawn(row) { return all(row, i => i.status === Image.Ready && i.visible && i.width > 0).length > 0 }
  function failed(row) { return all(row, i => i.status === Image.Error).length > 0 }
  function initial(row) {
    const tile = all(row, i => i.name === row.label && i.source === undefined && i.visible && i.width > 0)[0]
    return tile ? all(tile, i => i.text !== undefined && i.font !== undefined)[0].text : ""
  }

  FloatingWindow {
    implicitWidth: 600
    implicitHeight: 900
    color: "black"
    Column {
      width: 600
      spacing: 20
      Section {
        id: group
        title: "Rows"
        ListRow { id: bare; label: "Bare" }
        ListRow { id: pictured; label: "Pictured"; icon: test.svg; detail: "With a detail" }
        Toggle { id: switched; label: "Switched"; icon: test.svg }
        ListRow { id: lost; label: "Lost"; icon: test.missing }
      }
      Section {
        id: apps
        title: "Apps"
        ListRow { id: calculator; label: "Calculator"; app: true; icon: test.svg }
        ListRow { id: mail; label: "mail"; app: true }
        ListRow { id: photos; label: "📷 Photos"; app: true }
        ListRow { id: arabic; label: "شبكة المنزل"; detail: "متصل"; app: true }
        Toggle { id: camera; label: "Camera"; app: true; icon: test.missing }
      }
      Section {
        id: hebrew
        title: "מדפסת הסלון"
        width: 260
        ListRow {
          id: narrow
          label: "A label that wants its room"
          icon: test.svg
          Rectangle { id: control; width: 200; height: 28; color: "grey" }
        }
      }
      ListRow { id: alone; width: 300; label: "Alone"; icon: test.svg }
    }
  }

  Waiter { id: waiter; seconds: 5 }
  Component.onCompleted: waiter.when(() => [pictured, switched, calculator, narrow, alone].every(drawn) && [lost, camera].every(failed),
    "the icons load, and the missing ones fail", run)

  function run() {
    for (const [row, at, section] of [[bare, pad, null], [pictured, pad + room, group], [switched, pad + room, group], [lost, pad, group],
      [calculator, pad + room, null], [mail, pad + room, apps], [camera, pad + room, apps], [alone, room, null]])
      same([row.textX, wordsX(row), section ? hairlineX(section, row) : at], [at, at, at], row.label + ": its words, and the hairline above, past the icon's room")
    const sides = (item, words) => all(item, i => i.effectiveHorizontalAlignment !== undefined && words.includes(i.text)).map(i => i.effectiveHorizontalAlignment)
    same(sides(arabic, [arabic.label, arabic.detail]), [Text.AlignLeft, Text.AlignLeft], "a name in Arabic stands beside its icon too")
    same(sides(hebrew, [hebrew.title]), [Text.AlignLeft], "and a title in Hebrew over its rows")
    same([calculator, mail, photos, camera, lost].map(initial), ["", "M", "📷", "C", ""], "the initial stands in for an app's icon, and only there")
    const words = all(narrow, i => i.text === narrow.label && i.font !== undefined)[0]
    const wordsEnd = words.mapToItem(narrow, 0, words.height).y, top = control.mapToItem(narrow, 0, 0).y
    same([narrow._under, top > wordsEnd, narrow.height > top + control.height], [true, true, true], "a control too wide for the row goes under its words")
    const fills = [group, apps].map(section => Array.from(section.children).find(child => child.fillState !== undefined))
    apps.found = true
    same(fills.map(face => face.fillState), ["normal", "selected"], "a section a search opened is lit, and only that one")
    console.log("DONE")
    Qt.quit()
  }
}
