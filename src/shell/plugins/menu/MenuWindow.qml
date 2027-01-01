import QtQuick
import Quickshell
import Quickshell.Wayland
import qs.Commons
import qs.Ui
import "MenuModel.js" as MenuModel

// The menu's window, a layer over every other with the keys to itself: the
// screen shaded, and on it a card with the search over its rows. A click on
// the shade closes the menu.
PanelWindow {
  id: window

  required property var menu
  readonly property MenuLook look: MenuLook {}
  readonly property alias card: card
  readonly property alias question: question
  readonly property alias list: list

  visible: menu.opened && menu.ready
  anchors { top: true; bottom: true; left: true; right: true }
  color: "transparent"
  WlrLayershell.namespace: "nova-menu"
  WlrLayershell.layer: WlrLayer.Overlay
  WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive
  exclusionMode: ExclusionMode.Ignore

  // The card opens centred. The first key typed, or a menu walked into, pins
  // its top where it is: from then on it grows and shrinks downward, to no
  // more than the height it opened with, or the usual one where that is more.
  property int pinnedTop: -1
  property int rowsCap: -1
  readonly property int top: pinnedTop >= 0 ? pinnedTop : Math.max(Style.gapsOut, Math.round((height - cardHeight) / 2))
  // Eight rows, as the menu at its top has.
  readonly property int usual: look.rowHeight * 8 + look.rowGap * 7

  function pin() {
    if (!visible || pinnedTop >= 0) return
    const most = Math.max(rowsHeight, menu.choosing ? 0 : usual)
    pinnedTop = Math.min(top, Math.max(Style.gapsOut, height - Style.gapsOut - around - most))
    rowsCap = most
  }

  function unpin() {
    pinnedTop = -1
    rowsCap = -1
  }

  readonly property int cardWidth: Math.min(menu.choosing && menu.chooser.width > 0 ? Style.space(menu.chooser.width) : look.width, width - Style.gapsOut * 2)
  // What the card has besides its rows.
  readonly property int around: look.padding * 2 + look.headerHeight + look.headerGap
  readonly property int rowsHeight: MenuModel.listHeight(menu.rows, roomForRows(), look.rows)
  readonly property int cardHeight: around + rowsHeight

  // The room the rows have before the card runs off the screen or past 70% of
  // it, where it reads as a page; a chooser may ask for less. Not from <top>:
  // the centred top comes from the card's height, which this decides.
  function roomForRows() {
    let room = Math.min(height - (pinnedTop >= 0 ? pinnedTop : Style.gapsOut) - Style.gapsOut - around, Math.round(height * 0.7))
    if (rowsCap >= 0) room = Math.min(room, rowsCap)
    if (menu.choosing && menu.chooser.maxHeight > 0) room = Math.min(room, Style.space(menu.chooser.maxHeight))
    return room
  }

  // The list takes <rows> from its top. It is changed, not made again: a row
  // listed before, by its key, keeps its delegate, moved to its place and its
  // text changed where that changed. The model alone is never reset, as rows
  // put back into a scrolled list are laid out from where it was scrolled to.
  function show(rows) {
    const wanted = new Set(rows.map(row => row.key))
    for (let i = shown.count - 1; i >= 0; i--) {
      if (wanted.has(shownKeys[i])) continue
      shown.remove(i)
      shownKeys.splice(i, 1)
    }
    rows.forEach((row, at) => {
      const from = shownKeys.indexOf(row.key, at)
      if (from < 0) {
        const roles = {}
        for (const role of MenuModel.ROLES) roles[role] = row[role]
        shown.insert(at, roles)
        shownKeys.splice(at, 0, row.key)
        return
      }
      if (from !== at) {
        shown.move(from, at, 1)
        shownKeys.splice(at, 0, shownKeys.splice(from, 1)[0])
      }
      const old = shown.get(at)
      for (const role of MenuModel.ROLES) if (old[role] !== row[role]) shown.setProperty(at, role, row[role])
    })
    list.contentY = list.originY
  }

  // Scrolls the cursor's row into view with the next row's peek past it: a row
  // flush with the edge would hide that there is more.
  function reveal() {
    const at = menu.cursor
    if (shown.count === 0) return
    list.positionViewAtIndex(at, ListView.Contain)
    const lit = list.itemAtIndex(at)
    if (!lit) return
    const margin = look.peek + look.rowGap
    const lowest = Math.max(list.originY, list.originY + list.contentHeight - list.height)
    const pastBottom = lit.y + lit.height + margin - (list.contentY + list.height)
    if (at < shown.count - 1 && pastBottom > 0) list.contentY = Math.min(list.contentY + pastBottom, lowest)
    const pastTop = list.contentY - (lit.y - margin)
    if (at > 0 && pastTop > 0) list.contentY = Math.max(list.contentY - pastTop, list.originY)
  }

  function takeKeys() {
    card.forceActiveFocus()
  }

  ListModel { id: shown }
  // The rows' keys, as <shown> has them.
  property var shownKeys: []

  Rectangle {
    anchors.fill: parent
    color: window.look.shade
  }

  MouseArea {
    anchors.fill: parent
    onClicked: window.menu.close()
  }

  BorderSurface {
    id: card
    width: window.cardWidth
    height: window.cardHeight
    radius: window.look.radius
    anchors.horizontalCenter: parent.horizontalCenter
    y: window.top
    color: window.look.paper
    frame: window.look.frame
    focus: true
    Keys.onPressed: event => { if (window.menu.press(event)) event.accepted = true }

    Accessible.role: Accessible.EditableText
    Accessible.name: window.menu.title
    Accessible.description: window.menu.typed

    // A click on the card is not one on the shade.
    MouseArea { anchors.fill: parent }

    Column {
      anchors.fill: parent
      anchors.margins: window.look.padding
      spacing: window.look.headerGap

      SearchHeader {
        width: parent.width
        look: window.look
        title: window.menu.title
        typed: window.menu.typed
        inMenu: window.menu.here !== "root"
        onBack: window.menu.back()
      }

      Item {
        width: parent.width
        height: window.rowsHeight

        ListView {
          id: list
          // How far the rows go on past each edge.
          readonly property real pastTop: contentHeight > height ? contentY - originY : 0
          readonly property real pastBottom: contentHeight > height ? originY + contentHeight - height - contentY : 0
          anchors.fill: parent
          model: shown
          clip: true
          spacing: window.look.rowGap
          boundsBehavior: Flickable.StopAtBounds
          Accessible.role: Accessible.List
          Accessible.name: window.menu.title

          // The files of a search, under a line.
          section.property: "section"
          section.criteria: ViewSection.FullString
          section.delegate: Item {
            required property string section
            width: ListView.view.width
            height: section ? window.look.dividerHeight : 0
            visible: section !== ""

            Rectangle {
              x: window.look.inset
              anchors.verticalCenter: parent.verticalCenter
              width: parent.width - x * 2
              height: Style.spacing.hairline
              color: Util.alpha(window.look.ink, 0.15)
            }
          }

          delegate: MenuRow {
            menu: window.menu
            look: window.look
          }
        }

        // The touchpad scrolls the list as GTK does.
        TouchpadScroll {
          anchors.fill: list
          flickable: list
        }

        EdgeFade { past: list.pastTop; atTop: true }
        EdgeFade { past: list.pastBottom; atTop: false }

        Text {
          anchors.fill: parent
          visible: shown.count === 0 && !window.menu.waiting
          textFormat: Text.PlainText
          text: window.menu.typed ? "No matches for “" + window.menu.typed + "”" : "Nothing here yet"
          color: window.look.quiet
          font.family: window.look.font
          font.pixelSize: Style.font.title
          horizontalAlignment: Text.AlignHCenter
          verticalAlignment: Text.AlignVCenter
          elide: Text.ElideRight
        }
      }
    }

    // Delete on an app asks this; while it is up it has the keys.
    ConfirmDialog {
      id: question
      anchors.fill: parent
      asking: window.menu.asking !== null
      question: "Uninstall " + (window.menu.asking ? window.menu.asking.label : "") + "?"
      yes: "Uninstall"
      onKept: window.menu.keep()
      onConfirmed: window.menu.uninstall()
    }
  }

  // A fade at an edge the list has rows hidden past, as strong as how far they
  // go on, up to its own height.
  component EdgeFade: Rectangle {
    id: fade
    required property real past
    required property bool atTop
    readonly property color paper: window.look.paper
    width: parent.width
    height: Math.min(Style.space(28), parent.height / 2)
    y: atTop ? 0 : parent.height - height
    opacity: Math.max(0, Math.min(1, past / height))
    visible: opacity > 0
    gradient: Gradient {
      GradientStop { position: 0; color: Util.alpha(fade.paper, fade.atTop ? 1 : 0) }
      GradientStop { position: 1; color: Util.alpha(fade.paper, fade.atTop ? 0 : 1) }
    }
  }
}
