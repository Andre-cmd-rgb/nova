import QtQuick
import Quickshell
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "plugins/settings"

// A Settings section (plugins/settings/Section.qml) is one framed group when
// it holds a row: its rows share the one frame, in the controls' normal fill
// and border, each parted from the one before by a hairline, and a switch
// draws no card of its own. One that holds no row (a choice of buttons, a
// few words) is bare, and a list that empties out leaves its words bare.
// The title lines up with the rows' text, a footer sits under the group, a
// control too wide for a narrow row goes under its words, and a slider's
// knob is ringed in the group's fill.
ShellRoot {
  id: test

  function check(ok, what) {
    console.log((ok ? "ok   " : "FAIL ") + what)
  }

  // The parts of a section: its title, its group, what is under it.
  function header(section) { return section.children[0] }
  function group(section) { return section.children[1] }
  function under(section) { return section.children[2] }
  function rowsOf(section) { return group(section).children.find(c => c.groupRows !== undefined) }
  function hairlines(section) {
    return group(section).children.filter(c => c.visible && c.foreground !== undefined && c.height === 1)
  }
  function textIn(item, words) {
    for (let i = 0; i < item.children.length; i++) {
      const c = item.children[i]
      if (c.text === words && c.font !== undefined) return c
      const found = textIn(c, words)
      if (found) return found
    }
    return null
  }

  // In a window: a Column lays its items out again only in one.
  FloatingWindow {
    implicitWidth: 600
    implicitHeight: 1200
    color: "black"

    Column {
      width: 500

      Section {
        id: grouped
        title: "TOUCHPAD"
        Line { id: speed; label: "Speed"; Rectangle { width: 100; height: 20 } }
        Toggle { id: natural; width: parent.width; label: "Natural scrolling" }
        Line { id: hidden; visible: false; label: "Hidden" }
        Toggle { id: tap; width: parent.width; label: "Tap to click"; detail: "A light touch clicks" }
        footer: Rectangle { id: add; anchors.right: parent.right; width: 80; height: 24 }
      }

      Section {
        id: bare
        title: "POWER MODE"
        ButtonGroup { options: ["Quiet", "Balanced"]; value: "Quiet" }
        Caption { width: parent.width; text: "Changes as the battery runs down" }
      }

      Section {
        id: emptied
        title: "MY DEVICES"
        Line { id: device; label: "Headphones" }
        Caption { id: none; width: parent.width; visible: !device.visible; text: "No devices" }
      }

      Section {
        id: sliding
        Line { label: "Delay until repeat"; LevelSlider { id: slider; width: 200; value: 0.5 } }
      }
    }

    Section {
      id: narrow
      y: 900
      width: 320
      Line { id: scale; label: "Scale"; detail: "Looks like 2400 × 1500"; Rectangle { id: scales; width: 250; height: 28 } }
      Line { id: rotation; label: "Rotation"; Rectangle { id: turns; width: 120; height: 28 } }
    }
  }

  property int step: 0

  Timer {
    interval: 300
    repeat: true
    running: true
    onTriggered: test.next()
  }

  function next() {
    switch (step++) {
    case 0: {
      const frame = group(grouped)
      check(grouped.framed && Qt.colorEqual(frame.color, Style.normalFillFor(Commons.Color.foreground, Commons.Color.accent))
        && frame.edge.left === Style.normalBorderWidth && frame.radius === Style.cornerRadius,
        "a section of rows is one group: the normal fill and border, the theme's corner")
      check([speed, natural, tap].every(r => r.parent === rowsOf(grouped)) && rowsOf(grouped).parent === frame,
        "its rows, switches as well, share the one frame")
      const cuts = hairlines(grouped).map(h => h.y - rowsOf(grouped).y).sort((a, b) => a - b)
      check(cuts.length === 2 && cuts[0] === natural.y && cuts[1] === tap.y,
        "a hairline before each row but the first, none for a hidden one")
      check(hairlines(grouped).every(h => h.x === rowsOf(grouped).x + Style.spacing.rowPaddingX
        && h.x + h.width === rowsOf(grouped).x + rowsOf(grouped).width - Style.spacing.rowPaddingX),
        "inset to the text at both ends")
      check([speed, natural, tap].every(r => r.height >= 40), "every row at least 40 px high")
      const words = textIn(natural, "Natural scrolling")
      check(natural.fillState === "" && natural.edgeState === "" && natural.edge.left === 0
        && words && !words.font.bold && words.font.pixelSize === Style.font.body,
        "a switch has no card of its own, and its words are plain body type")
      const title = header(grouped)
      const label = textIn(speed, "Speed")
      check(Math.abs(title.mapToItem(grouped, title.leftPadding, 0).x - label.mapToItem(grouped, 0, 0).x) < 0.5,
        "the title lines up with the rows' text")
      const foot = add.mapToItem(grouped, 0, 0)
      check(foot.y >= frame.y + frame.height && Math.abs(foot.x + add.width - grouped.width) < 0.5,
        "the footer sits under the group, at the right")

      check(!bare.framed && group(bare).color.a === 0 && group(bare).edge.left === 0 && hairlines(bare).length === 0,
        "a section of a choice of buttons and words is bare")
      check(emptied.framed && !none.visible, "a list with a row is framed")
      device.visible = false
      break
    }
    case 1:
      check(!emptied.framed && none.visible && group(emptied).edge.left === 0, "emptied, its words stand bare")
      check(Qt.colorEqual(slider._paper, rowsOf(sliding).groupPaper) && !Qt.colorEqual(slider._paper, Commons.Color.background),
        "a slider's knob is ringed in the group's fill")
      check(scales.mapToItem(scale, 0, 0).y >= textIn(scale, "Looks like 2400 × 1500").mapToItem(scale, 0, 0).y
        + textIn(scale, "Looks like 2400 × 1500").height && textIn(scale, "Looks like 2400 × 1500").lineCount === 1,
        "a control too wide for a narrow row goes under its words, kept on one line")
      check(Math.abs(scales.mapToItem(scale, 0, 0).x + scales.width - (scale.width - Style.spacing.rowPaddingX)) < 0.5,
        "at the right")
      check(Math.abs(turns.mapToItem(rotation, 0, 0).y + turns.height / 2 - rotation.height / 2) < 1,
        "one that fits stays beside them")
      console.log("DONE")
      Qt.quit()
      break
    }
  }
}
