import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.SystemTray
import qs.Commons
import qs.Ui
import "tray"
import "tray/TrayList.js" as TrayList
import "../../../Commons/TrayKey.js" as TrayKey

// The icon of every app that asks for one, by the order of their ids. A
// click is the app's, or opens its menu where the app does nothing with one;
// a middle click and the wheel are the app's; a right click opens its menu
// (TrayMenu), and any click on the icon closes it. Icons past the room on
// the bar are behind a chevron, which lists them. The `hidden` setting names
// those Settings → Menu Bar hides.
BarWidget {
  id: tray
  widgetId: "nova.tray"

  // A test hands its own.
  property var items: SystemTray.items.values
  readonly property var icons: TrayList.shown(items.filter(item => item.status !== Status.Passive), setting("hidden", []))

  readonly property int slot: Style.bar.iconSlot
  readonly property int room: Math.floor((width + 0.5) / slot)
  readonly property var onBar: icons.length <= room ? icons : icons.slice(0, Math.max(0, room - 1))
  readonly property var rest: icons.slice(onBar.length)
  readonly property real leastWidth: slot

  visible: icons.length > 0
  implicitWidth: icons.length * slot
  implicitHeight: thickness

  function script(name) {
    return decodeURIComponent(String(Qt.resolvedUrl("tray/" + name)).replace(/^file:\/\//, ""))
  }

  // ----------------------------------------------------- the pictures

  // An app may keep its icon in a folder of its own. Quickshell asks for that
  // only if the app named one as its icon came: of one that does so later, as
  // Electron's do, it has the name alone, which no theme knows. So the app is
  // asked here; until it has said, the picture before stays.
  property var folders: []

  function pictureOf(item) {
    const name = TrayList.nameAlone(item.icon)
    if (name === "" || Pictures.icon(name) !== "") return String(item.icon || "")
    const known = folders.find(one => one.item === item)
    if (known?.name !== name) Qt.callLater(asker.next)
    return known?.url || String(item.icon)
  }

  Process {
    id: asker

    property var item: null
    property string name: ""

    function next() {
      if (running) return
      item = tray.icons.find(one => {
        const name = TrayList.nameAlone(one.icon)
        return name !== "" && Pictures.icon(name) === "" && tray.folders.find(known => known.item === one)?.name !== name
      }) ?? null
      if (!item) return
      name = TrayList.nameAlone(item.icon)
      exec([tray.script("folder.sh"), item.id, TrayKey.titleOf(item)])
    }

    stdout: StdioCollector {
      id: told
      waitForEnd: true
    }
    onExited: {
      const [name, folder] = told.text.split("\n")
      const url = folder ? "image://icon/" + name + "?path=" + encodeURIComponent(folder) : ""
      tray.folders = tray.folders.filter(one => one.item !== item && tray.items.includes(one.item))
        .concat(item ? [{ item: item, name: asker.name, url: url }] : [])
      Qt.callLater(next)
    }
  }

  // ------------------------------------------------------- the clicks

  function act(item, button, at) {
    if (shut(item, at)) return
    const known = deaf[nameIn(item)]
    if (button === Qt.MiddleButton) item.secondaryActivate()
    else if (button === Qt.RightButton || item.onlyMenu || known === true) openMenu(item, at)
    else if (known === false || clicker.running) item.activate()
    else clicker.click(item, at)
  }

  function nameIn(item) {
    return item.id + "\n" + TrayKey.titleOf(item)
  }

  // The icons known to take a click (false) or to answer none (true): found
  // out with the first one.
  property var deaf: ({})

  Process {
    id: clicker

    property var item: null
    property Item at: null

    function click(item, at) {
      clicker.item = item
      clicker.at = at
      exec([tray.script("click.sh"), item.id, TrayKey.titleOf(item)])
    }

    onExited: code => {
      if (!item) return
      // One that could not be asked, as it hung, is asked at the next click.
      if (code !== 2) tray.deaf = Object.assign({}, tray.deaf, { [tray.nameIn(item)]: code === 1 })
      if (code === 2) item.activate()
      else if (code === 1 && at) tray.openMenu(item, at)
    }
  }

  // --------------------------------------------------------- the card

  // For tests/qml/bar-tray-test.qml.
  readonly property alias card: menu
  property Item menuAt: null
  // The bar's mark is under the icon, not the whole tray.
  readonly property Item markUnder: menuAt
  property bool menuOpen: false

  function close() {
    menuOpen = false
  }

  // Tab, in the card.
  function switchPanel(by) {
    menu.step(by)
  }

  // Closes the card. Whether it was <item>'s at <at>: a second click on an
  // icon only puts its menu away.
  function shut(item, at) {
    const same = menuOpen && menuAt === at && menu.item === item
    close()
    return same
  }

  // An app that ends, or hides its icon, takes its menu along.
  onIconsChanged: if (menuOpen && !menu.overflow && !icons.includes(menu.item)) close()

  // The menu of <item>, or for null the icons that are not on the bar.
  function openMenu(item, at) {
    if (shut(item, at)) return
    menuAt = at
    menu.load(item)
    menuOpen = true
  }

  TrayMenu {
    id: menu
    widget: tray.menuAt ?? tray
    host: tray
    wanted: tray.menuOpen
    face: tray.bar?.fontFamily ?? Style.font.family
    rest: tray.rest.map(item => ({
      text: TrayList.nameOf(item), owner: TrayList.nameOf(item), icon: tray.pictureOf(item), enabled: true, isSeparator: false, hasChildren: false, buttonType: QsMenuButtonType.None,
      act: button => tray.act(item, button, chevron)
    }))
    onChosen: tray.close()
    onUnwanted: tray.close()
  }

  // ---------------------------------------------------------- the bar

  Row {
    anchors.right: parent.right

    BarIcon {
      id: chevron
      bar: tray.bar
      visible: tray.rest.length > 0
      glyph: "\uf053"
      fontSize: Style.font.caption
      slot: tray.slot
      urgent: tray.rest.some(item => item.status === Status.NeedsAttention)
      tip: tray.rest.length + " more"

      menuClick: Qt.LeftButton

      Accessible.role: Accessible.Button
      Accessible.name: tip

      onClicked: tray.openMenu(null, chevron)
    }

    Repeater {
      model: ScriptModel { values: tray.onBar }

      BarButton {
        id: tile

        required property var modelData

        bar: tray.bar
        hasContent: true
        implicitWidth: tray.slot
        tip: TrayList.nameOf(modelData)
        menuClick: Qt.RightButton

        Accessible.role: Accessible.Button
        Accessible.name: tip

        onClicked: button => tray.act(modelData, button, tile)

        TrayGlyph {
          anchors.centerIn: parent
          width: Style.bar.iconCanvas
          height: width
          source: tray.pictureOf(tile.modelData)
          name: tile.tip
          tint: tile.ink
        }

        Item {
          anchors.fill: parent

          // In whole notches, as an app takes each turn for a step and a
          // touchpad's are many and small.
          WheelHandler {
            property real down: 0
            property real across: 0

            function turned(carried, delta, sideways) {
              const turn = Util.wheelSteps(carried, delta)
              if (turn.steps !== 0) tile.modelData.scroll(turn.steps * 120, sideways)
              return turn.remainder
            }

            acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
            orientation: Qt.Vertical | Qt.Horizontal
            onWheel: wheel => {
              down = turned(down, wheel.angleDelta.y, false)
              across = turned(across, wheel.angleDelta.x, true)
            }
          }
        }
      }
    }
  }
}
