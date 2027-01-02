import QtQuick
import Quickshell
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "lib"
import "plugins/settings"

// A Settings section (Ui/Section.qml) is one framed group when
// it holds a row: its rows share the one frame, in the controls' normal fill
// and border, each parted from the one before by a hairline, and a switch
// draws no card of its own. One that holds no row (a choice of buttons, a
// few words) is bare, and a list that empties out leaves its words bare.
// Every title, a framed section's or a bare one's, stands in the rows'
// text's column, and so do a bare section's pieces and a note under a group;
// a footer's button ends at the group's edge. A row with an icon (a
// printer's) has its hairline start at its text, there still once its text
// moves (an app's icon that loads late), and of two controls that stand in
// for each other the one shown stands at the right. A control too
// wide for a narrow row goes under its words, and a slider's knob is ringed
// in the group's fill; a touchpad's swipe over it counts as a wheel's does.
// Rows a list makes (Rows.qml) stand as the section's own beside them.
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
  // Every hairline made, shown or hidden, from the top.
  function cutsOf(section) {
    return group(section).children.filter(c => c.foreground !== undefined && c.height === 1).sort((a, b) => a.y - b.y)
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
    implicitHeight: 1500
    color: "black"

    Column {
      width: 500

      Section {
        id: grouped
        title: "Touchpad"
        ListRow { id: speed; label: "Speed"; Rectangle { width: 100; height: 20 } }
        Toggle { id: natural; width: parent.width; label: "Natural scrolling" }
        ListRow { id: hidden; visible: false; label: "Hidden" }
        Toggle { id: tap; width: parent.width; label: "Tap to click"; detail: "A light touch clicks" }
        footer: [
          Rectangle { id: add; anchors.right: parent.right; width: 80; height: 24 },
          Caption { id: note; width: parent.width; text: "Set for every touchpad" }
        ]
      }

      Section {
        id: bare
        title: "Power mode"
        ButtonGroup { id: modes; options: ["Quiet", "Balanced"]; value: "Quiet" }
        Caption { id: bareWords; width: parent.width; text: "Changes as the battery runs down" }
      }

      Section {
        id: emptied
        title: "My devices"
        ListRow { id: device; label: "Headphones" }
        Caption { id: none; width: parent.width; visible: !device.visible; text: "No devices" }
      }

      Section {
        id: sliding
        ListRow { label: "Delay until repeat"; LevelSlider { id: slider; width: 200; value: 0.5 } }
      }

      Section {
        id: listing
        ListRow { id: own; label: "Firmware"; detail: "1.59" }
        Rows {
          id: made
          ListRow { id: dock; label: "Dock"; detail: "3 → 4" }
          Block { joined: true; Rectangle { id: progress; width: parent.width; height: 4 } }
        }
      }

      // A list with an icon in each row, as Printers' is, and a row whose
      // control is one of two that stand in for each other.
      Section {
        id: listed
        Item { readonly property bool settingsRow: true; width: parent.width; height: 56 }
        Item { id: printer; readonly property bool settingsRow: true; property real textX: 40; property bool lit: false; property bool found: false; width: parent.width; height: 56 }
        ListRow {
          id: byDefault
          label: "Default printer"
          Rectangle { visible: false; width: 120; height: 28 }
          Text { id: yes; text: "Yes" }
        }
        Item { readonly property bool settingsRow: true; width: parent.width; height: 56 }
      }
    }

    Section {
      id: narrow
      y: 1200
      width: 320
      ListRow { id: scale; label: "Scale"; detail: "Looks like 2400 × 1500"; Rectangle { id: scales; width: 250; height: 28 } }
      ListRow { id: rotation; label: "Rotation"; Rectangle { id: turns; width: 120; height: 28 } }
    }
  }

  Waiter { id: waiter }

  // The x of <item>'s left edge, and of its right, in <section>'s terms.
  function leftIn(section, item) { return item.mapToItem(section, 0, 0).x }
  function rightIn(section, item) { return item.mapToItem(section, item.width, 0).x }

  // A turn later: Quickshell takes Qt.quit() only once the shell is up.
  Component.onCompleted: Qt.callLater(start)

  function start() {
    waiter.when(() => grouped.framed && hairlines(grouped).length === 2 && !bare.framed, "the sections are laid out", laidOut)
  }

  function laidOut() {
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
    const column = header(grouped).mapToItem(grouped, header(grouped).leftPadding, 0).x
    check(Math.abs(header(bare).mapToItem(bare, header(bare).leftPadding, 0).x - column) < 0.5,
      "a bare section's title stands in the same column as a framed one's")
    check(Math.abs(leftIn(bare, modes) - column) < 0.5 && Math.abs(leftIn(bare, bareWords) - column) < 0.5
      && Math.abs(rightIn(bare, bareWords) - (bare.width - (grouped.width - rightIn(grouped, rowsOf(grouped)) + Style.spacing.rowPaddingX))) < 0.5,
      "and its pieces, inset as a framed row's text at both ends")
    check(Math.abs(leftIn(grouped, note) - column) < 0.5, "a note under a group starts in that column")
    const listCuts = hairlines(listed).sort((a, b) => a.y - b.y)
    check(listCuts.length === 3 && listCuts[0].x === rowsOf(listed).x + 40 && listCuts[1].x === rowsOf(listed).x + Style.spacing.rowPaddingX
      && listCuts[0].x + listCuts[0].width === rowsOf(listed).x + rowsOf(listed).width - Style.spacing.rowPaddingX,
      "a row with an icon has its hairline start at its text")
    const wordsX = (row, words) => textIn(row, words).mapToItem(row, 0, 0).x
    check(speed.textX === wordsX(speed, "Speed") && tap.textX === wordsX(tap, "Tap to click") && speed.textX === Style.spacing.rowPaddingX,
      "a ListRow and a Toggle say where their words start")
    check(Math.abs(rightIn(byDefault, yes) - (byDefault.width - Style.spacing.rowPaddingX)) < 0.5,
      "of two controls that stand in for each other, the one shown stands at the right")
    check(listing.framed && dock.height === own.height && leftIn(listing, textIn(dock, "Dock")) === leftIn(listing, textIn(own, "Firmware")),
      "a row a list makes is as high, and as far in, as one beside it")
    check(hairlines(listing).length === 1 && hairlines(listing)[0].y === rowsOf(listing).y + made.y, "with one hairline before all that belongs to it")
    check(leftIn(listing, progress) === leftIn(listing, textIn(dock, "Dock")) && progress.mapToItem(made, 0, 0).y === dock.height, "how far it is right under it")
    device.visible = false
    waiter.when(() => !emptied.framed, "emptied, a section stands bare", emptiedOut)
  }

  function emptiedOut() {
    check(!emptied.framed && none.visible && group(emptied).edge.left === 0, "emptied, its words stand bare")
    check(Qt.colorEqual(slider._paper, rowsOf(sliding).groupPaper) && !Qt.colorEqual(slider._paper, Commons.Color.background),
      "a slider's knob is ringed in the group's fill")
    for (let i = 0; i < 12; i++) slider._turn(10)
    const swiped = slider.knobAt
    slider._turn(0)
    check(Math.abs(swiped - 0.55) < 0.001 && slider.knobAt === swiped, "a swipe as long as one wheel notch moves a slider one step")
    check(scales.mapToItem(scale, 0, 0).y >= textIn(scale, "Looks like 2400 × 1500").mapToItem(scale, 0, 0).y
      + textIn(scale, "Looks like 2400 × 1500").height && textIn(scale, "Looks like 2400 × 1500").lineCount === 1,
      "a control too wide for a narrow row goes under its words, kept on one line")
    check(Math.abs(scales.mapToItem(scale, 0, 0).x + scales.width - (scale.width - Style.spacing.rowPaddingX)) < 0.5,
      "at the right")
    check(Math.abs(turns.mapToItem(rotation, 0, 0).y + turns.height / 2 - rotation.height / 2) < 1,
      "one that fits stays beside them")
    // An app's icon that loads late moves a row's words along.
    printer.textX = 56
    const cut = () => hairlines(listed).sort((a, b) => a.y - b.y)
    waiter.when(() => cut()[0].x === rowsOf(listed).x + 56, "a hairline follows its row's words as they move", lighting)
  }

  function lighting() {
    const moved = hairlines(listed).sort((a, b) => a.y - b.y)[0]
    check(moved.x + moved.width === rowsOf(listed).x + rowsOf(listed).width - Style.spacing.rowPaddingX,
      "a hairline follows its row's words as they move, and still ends at the text's right")
    printer.lit = true
    const cut = () => cutsOf(listed)
    waiter.when(() => !cut()[0].visible && !cut()[1].visible, "a row lit hides the hairlines next to it", () => {
      check(true, "a row lit hides the hairlines next to it")
      check(cut()[2].visible, "and no other")
      printer.lit = false
      waiter.when(() => cut().every(h => h.visible), "unlit, they are back", found)
    })
  }

  // The row a search opened (its found) hides them as a row lit does.
  function found() {
    check(true, "unlit, they are back")
    byDefault.found = true
    const cut = () => cutsOf(listed)
    waiter.when(() => !cut()[1].visible && !cut()[2].visible, "a row a search opened is lit, without the hairlines next to it", () => {
      check(byDefault.fillState !== "" && cut()[0].visible, "it alone")
      byDefault.found = false
      waiter.when(() => cut().every(h => h.visible) && byDefault.fillState === "", "and they are back after", () => {
        const plain = group(listed).fillState
        listed.found = true
        check(group(listed).fillState !== plain, "a section a search opened is lit")
        console.log("DONE")
        Qt.quit()
      })
    })
  }
}
