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
  readonly property alias search: search

  visible: menu.opened && menu.ready
  anchors { top: true; bottom: true; left: true; right: true }
  color: "transparent"
  WlrLayershell.namespace: "nova-menu"
  WlrLayershell.layer: WlrLayer.Overlay
  WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive
  exclusionMode: ExclusionMode.Ignore
  // By the compositor, as its screen went.
  onClosed: menu.close()

  readonly property size area: look.sizeOf(window)

  // The card opens centred. The first key typed, or a menu walked into, pins
  // its top where it is: from then on it grows and shrinks downward, to no
  // more than the height it opened with, or that of eight rows, as the menu at
  // its top has, where that is more.
  property int pinnedTop: -1
  property int rowsCap: -1
  readonly property int top: pinnedTop >= 0 ? pinnedTop : Math.max(Style.gapsOut, Math.round((area.height - cardHeight) / 2))

  function pin() {
    if (!visible || pinnedTop >= 0) return
    const most = Math.max(rowsHeight, menu.choosing ? 0 : MenuModel.listHeight(Array(8).fill({}), roomForRows(), look.rows))
    pinnedTop = Math.min(top, Math.max(Style.gapsOut, area.height - Style.gapsOut - around - most))
    rowsCap = most
  }

  function unpin() {
    pinnedTop = -1
    rowsCap = -1
  }

  readonly property int cardWidth: Math.min(menu.choosing && menu.chooser.width > 0 ? Style.space(menu.chooser.width) : look.width, area.width - Style.gapsOut * 2)
  // What the card has besides its rows.
  readonly property int around: look.padding * 2 + look.headerHeight + look.headerGap
  readonly property int rowsHeight: MenuModel.listHeight(menu.rows, roomForRows(), look.rows)
  readonly property int cardHeight: around + rowsHeight

  // The room the rows have before the card runs off the screen or past 70% of
  // it, where it reads as a page; a chooser may ask for less. Not from <top>:
  // the centred top comes from the card's height, which this decides.
  function roomForRows() {
    let room = Math.min(area.height - (pinnedTop >= 0 ? pinnedTop : Style.gapsOut) - Style.gapsOut - around, Math.round(area.height * 0.7))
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

  function reveal() {
    look.reveal(list, menu.cursor)
  }

  function takeKeys() {
    search.takeKeys()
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

    // A click on the card is not one on the shade.
    MouseArea { anchors.fill: parent }

    Column {
      anchors.fill: parent
      anchors.margins: window.look.padding
      spacing: window.look.headerGap

      SearchHeader {
        id: search
        width: parent.width
        look: window.look
        title: window.menu.title
        typed: window.menu.typed
        inMenu: window.menu.here !== "root"
        press: event => window.menu.press(event)
        onBack: window.menu.back()
        onEdited: text => window.menu.edit(text)
      }

      Item {
        width: parent.width
        height: window.rowsHeight

        ListView {
          id: list
          anchors.fill: parent
          model: shown
          // The cursor is the menu's own. Qt would give a current row a
          // highlight, and draw the screen for a second as that grew.
          currentIndex: -1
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

        EdgeFade { flickable: list; paper: window.look.paper; atTop: true }
        EdgeFade { flickable: list; paper: window.look.paper }

        Text {
          anchors.fill: parent
          visible: shown.count === 0 && (!window.menu.waiting || window.menu.reading)
          textFormat: Text.PlainText
          text: window.menu.reading ? "Looking through your files…" : window.menu.typed ? "No matches for “" + window.menu.typed + "”" : "Nothing here yet"
          color: window.look.quiet
          font.family: window.look.font
          font.pixelSize: Style.font.title
          horizontalAlignment: Text.AlignHCenter
          verticalAlignment: Text.AlignVCenter
          elide: Text.ElideRight
        }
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
