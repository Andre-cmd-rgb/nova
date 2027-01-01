import QtQuick
import QtQuick.Controls
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "MenuEntries.js" as MenuEntries
import "../../../../Commons/TrayKey.js" as TrayKey

// The tray's card: an icon's menu, or with no <item> the icons the bar has
// no room for, <rest>. Drawn by the shell, as Qt's own menus need a
// QApplication, which Nova's shell is not.
//
// A submenu takes the place of the rows it opens from, under its name, which
// leads back. The first level ends with Quit, which ends the app for good,
// where nova-tray-quit can. A menu taller than the screen scrolls, with a
// sign at each end that has more, which scrolls on while it is pointed at.
// The arrows, Return and Escape work it; Right opens a submenu, and the menu
// of an icon the bar has no room for.
//
// It opens while the tray wants it (<wanted>) and there is something to show:
// some apps fill their menus late. One still empty after <patience>, or
// waiting while another card opens, is given up (<unwanted>).
PanelSurface {
  id: root

  property var item: null
  property var rest: []
  // Whether it shows <rest>: an <item> that is null may be an app's that ended.
  property bool overflow: false
  property bool wanted: false
  property int patience: 1500
  property string face: Style.font.family
  readonly property color ink: Commons.Color.popups.text

  signal chosen()
  signal unwanted()

  // The row with the cursor, and the width the rows ask for.
  property Item current: null
  property real widest: 0

  function widen(width) {
    widest = Math.max(widest, width)
  }

  // ------------------------------------------------------- the levels

  // The app's menu over the bus, and what lists a submenu's entries; the
  // tests have their own. An entry belongs to its level's lister, so each
  // level gone into keeps one: { lister, title }, outermost first.
  readonly property QsMenuOpener firstLevel: QsMenuOpener { menu: root.item?.menu ?? null }
  property var entries: overflow ? rest : firstLevel.children
  property Component listerKind: Component { QsMenuOpener {} }
  property var trail: []
  readonly property var here: trail[trail.length - 1] ?? null

  readonly property var levelModel: here ? here.lister.children : entries
  readonly property var level: Array.from((Array.isArray(levelModel) ? levelModel : levelModel?.values) ?? [])
  readonly property var leftOut: MenuEntries.leftOut(level, here === null, String(item?.title || item?.id || ""))
  readonly property bool marked: here !== null || level.some(entry => entry.buttonType !== QsMenuButtonType.None)
  readonly property bool pictured: level.some(entry => String(entry.icon || entry.owner || "") !== "")
  readonly property bool empty: here === null && !canQuit && level.every((entry, i) => entry.isSeparator || leftOut[i])

  // A new level is drawn at once under a pointer that may be on its second
  // click: clicks wait a moment.
  readonly property bool steadying: steady.running
  readonly property Timer steady: Timer { interval: 250 }

  // The menu of <source>, or for null the rest of the icons.
  function load(source) {
    rewind()
    if (item !== source) widest = 0
    item = source
    overflow = source === null
    soon.restart()
    askQuit()
  }

  function descend(entry, title) {
    rows.contentY = 0
    trail = trail.concat([{ lister: listerKind.createObject(root, { menu: entry }), title: title }])
    steady.restart()
  }

  function ascend() {
    if (!here) return
    rows.contentY = 0
    const left = here
    trail = trail.slice(0, -1)
    left.lister.destroy()
    steady.restart()
  }

  // Back to the first level: the innermost lister goes first, as its entry
  // is its parent's.
  function rewind() {
    const gone = trail
    trail = []
    rows.contentY = 0
    current = null
    gone.reverse().forEach(level => level.lister.destroy())
  }

  function choose(entry, button) {
    if (entry.hasChildren) return descend(entry, entry.text)
    chosen()
    if (entry.act) entry.act(button)
    else entry.triggered()
  }

  // ------------------------------------------------------------- Quit

  // Asked each time the menu opens, as the app may have gone or come back.
  property bool canQuit: false
  property string quitName: ""
  // From the question on: a Process says it runs only once it has started.
  property bool asking: false

  function askQuit() {
    canQuit = false
    asking = item !== null
    if (!asking) return
    quitAsker.again = quitAsker.running
    quitAsker.running = true
  }

  // nova-tray-quit finds the app again by itself, so a click on an icon whose
  // app went meanwhile ends nothing.
  function quit() {
    Quickshell.execDetached(["nova-tray-quit", "quit", TrayKey.idOf(item), TrayKey.titleOf(item)])
    chosen()
  }

  readonly property Process quitAsker: Process {
    id: asker
    // Asked while it ran, about another icon: it runs once more after.
    property bool again: false
    command: ["nova-tray-quit", "check", TrayKey.idOf(root.item), TrayKey.titleOf(root.item)]
    stdout: StdioCollector { id: quitSaid }
    onExited: code => {
      if (root.item && !asker.again) {
        root.quitName = quitSaid.text.split("\n")[0].trim()
        root.canQuit = code === 0
      }
    }
    onRunningChanged: {
      if (running) return
      if (again) again = false
      else root.asking = false
    }
  }

  // ----------------------------------------------------- opening, size

  // It waits a moment to be known whole, the app's entries and Quit: a card
  // that grows as it opens looks broken.
  readonly property bool whole: !asking && !(item?.menu && level.length === 0)
  readonly property Timer soon: Timer { interval: 200 }

  keys: hands
  open: wanted && !empty && (whole || !soon.running)
  padding: Style.space(6)
  // style-values: as wide as an app's own rows ask for
  wantWidth: Math.max(Style.space(200), Math.min(Style.space(380), widest)) + 2 * padding
  wantHeight: heading.height + list.implicitHeight + footer.height
  onVisibleChanged: if (!visible) rewind()

  readonly property Timer givingUp: Timer {
    interval: root.patience
    running: root.wanted && root.empty
    onTriggered: root.unwanted()
  }

  readonly property Connections barsPlace: Connections {
    target: root.bar
    function onPopupChanged() {
      if (root.wanted && !root.open && root.bar.popup !== null && root.bar.popup !== root.host) root.unwanted()
    }
  }

  // ---------------------------------------------------------- the keys

  function step(by) {
    const all = [back].concat(Array.from(list.children), [quitter]).filter(row => row.usable === true && row.visible)
    if (all.length === 0) return
    const at = all.indexOf(current)
    current = all[at === -1 ? (by > 0 ? 0 : all.length - 1) : (at + by + all.length) % all.length]
    if (current.parent === list)
      rows.contentY = Math.max(current.y + current.height + more.height - rows.height, Math.min(rows.contentY, current.y - more.height), 0)
    if (rows.contentY > rows.contentHeight - rows.height) rows.contentY = Math.max(0, rows.contentHeight - rows.height)
  }

  PanelKeys {
    id: hands
    anchors.fill: parent
    panel: root.host
    onStepped: (dx, dy) => {
      if (dy !== 0) root.step(dy)
      else if (dx < 0) root.ascend()
      else if (root.overflow) root.current?.choose(Qt.RightButton)
      else if (root.current?.arrow) root.current.choose(Qt.LeftButton)
    }
    onActivated: root.current?.choose(Qt.LeftButton)

    // ------------------------------------------------------- the rows

    Column {
      id: heading
      width: parent.width
      visible: root.here !== null
      height: visible ? implicitHeight : 0

      MenuRow {
        id: back
        card: root
        mark: "‹"
        words: root.here?.title ?? ""
        onChosen: root.ascend()
      }

      MenuRow { card: root; line: true }
    }

    Flickable {
      id: rows
      anchors.top: heading.bottom
      width: parent.width
      height: parent.height - heading.height - footer.height
      contentHeight: list.implicitHeight
      clip: true
      boundsBehavior: Flickable.StopAtBounds
      interactive: contentHeight > height
      ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

      TouchpadScroll { flickable: rows }

      Column {
        id: list
        width: rows.width

        Repeater {
          model: root.levelModel

          MenuRow {
            required property var modelData
            required property int index

            card: root
            visible: root.leftOut[index] !== true
            line: modelData.isSeparator
            usable: !line && modelData.enabled
            words: String(modelData.text || "")
            mark: modelData.checkState === Qt.Checked ? "\uf00c" : ""
            icon: String(modelData.icon || "")
            owner: String(modelData.owner || "")
            arrow: modelData.hasChildren
            onChosen: button => root.choose(modelData, button)
          }
        }
      }
    }

    More {
      id: more
      anchors.top: rows.top
      shown: rows.contentY > 0.5
      glyph: "\uf077"
      toward: 0
    }

    More {
      anchors.bottom: rows.bottom
      shown: rows.contentY + rows.height < rows.contentHeight - 0.5
      glyph: "\uf078"
      toward: Math.max(0, rows.contentHeight - rows.height)
    }

    Column {
      id: footer
      anchors.bottom: parent.bottom
      width: parent.width
      visible: root.here === null && root.canQuit
      height: visible ? implicitHeight : 0

      MenuRow {
        card: root
        line: true
        visible: list.implicitHeight > 0
      }

      MenuRow {
        id: quitter
        card: root
        words: ("Quit " + root.quitName).trim()
        onChosen: root.quit()
      }
    }
  }

  // A chevron over the row that would be cut. Pointed at, the rows glide on
  // to <toward>.
  component More: Rectangle {
    id: sign

    property bool shown: false
    property string glyph
    property real toward: 0

    width: parent.width
    height: Style.space(20)
    visible: shown
    color: Commons.Color.popups.background

    Text {
      anchors.centerIn: parent
      text: sign.glyph
      textFormat: Text.PlainText
      color: root.ink
      font { family: root.face; pixelSize: Style.font.caption }
    }

    MouseArea {
      id: hand
      anchors.fill: parent
      hoverEnabled: true
    }

    NumberAnimation {
      target: rows
      property: "contentY"
      to: sign.toward
      duration: Math.max(1, Math.abs(sign.toward - rows.contentY) / Style.space(400) * 1000)
      running: sign.shown && hand.containsMouse
    }
  }
}
