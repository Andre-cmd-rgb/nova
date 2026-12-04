// warns: Cannot open: file:///nonexistent/x.svg
import QtQuick
import Quickshell
import qs.Commons
import qs.Ui
import "plugins/settings" as Settings

// The icon before a row's label (Ui/RowIcon.qml), in a Line and a Toggle,
// in a Section's group and alone. A row's words start at its textX, past
// its icon, and the hairline above it starts there too. An app's row (app:
// true) shows the app's initial on a tile where its icon is none or will
// not draw, so the names in a list of apps start in one column, with an
// icon or without; another row shows no icon in its place. A control under
// a row's words keeps the icon inside the row's padding. Any binding loop
// would warn, and fail the run.
ShellRoot {
  id: test

  readonly property string svg: "file://" + Quickshell.env("TEST_PLUGINS") + "/../../../icons/hicolor/scalable/apps/nova-calculator.svg"
  readonly property string missing: "file:///nonexistent/x.svg"
  readonly property real pad: Style.spacing.rowPaddingX
  readonly property real room: Style.font.iconLarge + Style.space(10)

  function same(got, want, what) {
    const ok = JSON.stringify(got) === JSON.stringify(want)
    console.log((ok ? "ok   " : "FAIL ") + what + (ok ? "" : ": got " + JSON.stringify(got) + ", want " + JSON.stringify(want)))
  }
  function near(a, b) { return Math.abs(a - b) < 0.5 }

  function all(item, t) {
    let found = []
    for (const child of item.children) {
      if (t(child)) found.push(child)
      found = found.concat(all(child, t))
    }
    return found
  }
  function nameX(row) {
    const label = all(row, i => i.text === row.label && i.font !== undefined)[0]
    return label ? label.mapToItem(row, 0, 0).x : -1
  }
  function hairlineAbove(section, row) {
    return all(section, i => i.visible && i.foreground !== undefined && i.height === 1
      && near(i.mapToItem(row, 0, 0).y, 0))[0] || null
  }
  function drawn(row) { return all(row, i => i.status === Image.Ready && i.visible && i.width > 0).length > 0 }
  function failed(row) { return all(row, i => i.status === Image.Error).length > 0 }
  // The initial on a tile, shown: the letter it draws.
  function initial(row) {
    const tile = all(row, i => i.name === row.label && i.source === undefined && i.visible && i.width > 0)[0]
    const letter = tile ? all(tile, i => i.text !== undefined && i.font !== undefined)[0] : null
    return letter ? letter.text : ""
  }

  FloatingWindow {
    implicitWidth: 600
    implicitHeight: 900
    color: "black"
    Column {
      width: 600
      spacing: 20
      Settings.Section {
        id: group
        title: "ROWS"
        Settings.Line { id: lineBare; label: "Line bare" }
        Settings.Line { id: lineIcon; label: "Line icon"; icon: test.svg; detail: "With a detail" }
        Toggle { id: toggleBare; width: parent.width; label: "Toggle bare" }
        Toggle { id: toggleIcon; width: parent.width; label: "Toggle icon"; icon: test.svg }
        Settings.Line { id: lineMissing; label: "Line missing"; icon: test.missing }
        Toggle { id: toggleMissing; width: parent.width; label: "Toggle missing"; icon: test.missing }
      }
      Settings.Section {
        id: apps
        title: "APPS"
        Settings.Line { id: appIcon; label: "Calculator"; app: true; icon: test.svg }
        Settings.Line { id: appNone; label: "mail"; app: true }
        Toggle { id: appMissing; width: parent.width; label: "Camera"; app: true; icon: test.missing }
        Toggle { id: appToggle; width: parent.width; label: "Maps"; app: true; icon: test.svg }
        Settings.Line { id: notApp; label: "Not in use" }
      }
      Item {
        width: 260
        height: 200
        Settings.Section {
          id: narrow
          width: 260
          Settings.Line {
            id: lineUnder
            label: "A label that wants its room"
            icon: test.svg
            Rectangle { width: 200; height: 28; color: "grey" }
          }
          Settings.Line { id: lineAfter; label: "After" }
        }
      }
      Settings.Line { id: lineAlone; width: 300; label: "Alone"; icon: test.svg }
      Toggle { id: toggleAlone; width: 300; label: "Alone toggle"; icon: test.svg }
    }
  }

  property int tries: 0
  Timer {
    interval: 50
    repeat: true
    running: true
    onTriggered: {
      const ready = [lineIcon, toggleIcon, lineUnder, lineAlone, toggleAlone, appIcon, appToggle].every(test.drawn)
        && [lineMissing, toggleMissing, appMissing].every(test.failed)
      if (!ready && ++test.tries < 100) return
      stop()
      test.same(ready, true, "the icons load, and the missing ones fail")
      for (const row of [lineBare, toggleBare, lineMissing, toggleMissing])
        test.same([row.textX, test.near(test.nameX(row), row.textX)], [test.pad, true], row.label + ": textX is the pad, the words there")
      for (const row of [lineIcon, toggleIcon])
        test.same([test.near(row.textX, test.pad + test.room), test.near(test.nameX(row), row.textX)], [true, true], row.label + ": textX past the icon, the words there")
      for (const row of [lineIcon, toggleBare, toggleIcon, lineMissing, toggleMissing]) {
        const cut = test.hairlineAbove(group, row)
        test.same(!!cut && test.near(cut.mapToItem(row, 0, 0).x, row.textX), true, row.label + ": the hairline above starts at textX")
      }

      test.same([appIcon, appNone, appMissing, appToggle].map(row => [row.label, test.near(row.textX, test.pad + test.room), test.near(test.nameX(row), row.textX)]),
        [["Calculator", true, true], ["mail", true, true], ["Camera", true, true], ["Maps", true, true]],
        "an app's row, with an icon or without: its name past the icon's room, in one column")
      test.same([test.initial(appIcon), test.initial(appNone), test.initial(appMissing), test.initial(appToggle)], ["", "M", "C", ""],
        "  the app's initial on a tile where the icon is none or will not draw, and only there")
      test.same([test.near(notApp.textX, test.pad), test.initial(notApp), test.initial(lineMissing)], [true, "", ""],
        "a row that is no app's keeps the plain column, with no tile")
      for (const row of [appNone, appMissing, notApp]) {
        const cut = test.hairlineAbove(apps, row)
        test.same(!!cut && test.near(cut.mapToItem(row, 0, 0).x, row.textX), true, row.label + ": the hairline above starts at its name")
      }

      test.same([lineUnder._under, test.near(lineUnder.textX, test.pad + test.room), test.near(test.nameX(lineUnder), lineUnder.textX)], [true, true, true],
        "a control under the words, with an icon: textX past the icon")
      const cut = test.hairlineAbove(narrow, lineAfter)
      test.same(!!cut && test.near(cut.mapToItem(lineAfter, 0, 0).x, test.pad), true, "  the row after it: its hairline at its own text")
      const icon = test.all(lineUnder, i => i.status === Image.Ready)[0]
      test.same(icon.mapToItem(lineUnder, 0, 0).y >= lineUnder._padY - 0.5, true, "  its icon inside the row's padding")
      test.same([test.near(lineAlone.textX, test.room), test.near(toggleAlone.textX, test.room)], [true, true], "out of a group: textX is the icon's room alone")
      console.log("DONE")
      Qt.quit()
    }
  }
}
