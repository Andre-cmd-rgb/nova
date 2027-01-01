import QtQuick
import QtQuick.Controls
import Quickshell
import Quickshell.Hyprland
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "SettingsSearch.js" as Search

// Settings: one window over the commands Nova already has. Its pages are
// pages.json's, each made of views of their own (README.md); `nova-settings
// state` says what is set, and a change is the command a person would run.
//
// The shell summons it with the page to open, and what else the page takes:
//   nova-shell shell summon nova.settings '{"page":"printers","printer":"Office"}'
Item {
  id: root

  property var shell: null
  property var manifest: null
  readonly property string pluginId: "nova.settings"

  // ---- pages

  property var allPages: []
  Component.onCompleted: readPages()

  function readPages() {
    if (allPages.length === 0) allPages = JSON.parse(searchIndex.text("pages.json"))
  }

  // The pages this computer has a use for; the same list until that changes,
  // so that the sidebar is not made anew at each read.
  readonly property string offers: allPages.filter(offered).map(one => one.id).join(" ")
  readonly property var pages: allPages.filter(one => offers.split(" ").indexOf(one.id) >= 0)
  property string page: ""
  readonly property var entry: pages.find(one => one.id === page) || null
  // What Settings was opened with, for the page it was opened on.
  property var args: ({})

  onPagesChanged: {
    settle()
    if (query !== "") search()
  }
  onPageChanged: {
    args = ({})
    if (!settle()) return
    reveal.stop()
    settingsState.failure = ""
    flick.contentY = 0
    if (window.visible) Qt.callLater(settingsState.load)
  }

  // A page not offered gives way to another; false where it did.
  function settle() {
    if (pages.length === 0 || pages.some(one => one.id === page)) return true
    page = nearest(page)
    return false
  }

  // The page <id> where it is offered, else the one that is there in its
  // place (Power on a computer without a battery), else the first.
  function nearest(id) {
    const own = allPages.find(one => one.id === id) || {}
    const there = pages.find(one => one.id === id) || pages.find(one => id && (one.standsFor === id || one.id === own.standsFor))
    return (there || pages[0]).id
  }

  // Whether this computer has what a page is for. The shell knows its services
  // at once, and as they come and go. Until the rest is known, a page is
  // offered where it says what it needs, and not where it says what not.
  function offered(one) {
    if (one.service && shell) return !!shell.serviceFor(one.service.replace("!", "")) !== one.service.startsWith("!")
    if (!one.when) return true
    const has = settingsState.info.has || {}
    return one.when[0] === "!" ? has[one.when.slice(1)] === false : has[one.when] !== false
  }

  readonly property alias loaded: settingsState.loaded
  SettingsState {
    id: settingsState
    sections: ["has"].concat(root.entry ? root.entry.sections : [])
    keep: root.runtime === "" ? "" : root.runtime + "/nova/settings.json"
  }
  readonly property string runtime: Quickshell.env("XDG_RUNTIME_DIR") || ""

  // A plug, the lid or a key changes the displays while their page shows.
  DisplaysWatch {
    objectName: "displaysWatch"
    active: window.visible && settingsState.sections.indexOf("displays") >= 0
    onReread: settingsState.load()
  }

  // What the page shows may be changed by the menu, a shortcut, the terminal
  // or another program. It is read again once the shell's settings, its look
  // or Hyprland's config is another, and as the window is come back to.
  readonly property var shellConfig: shell ? shell.shellConfig : null
  readonly property var desktop: shell ? shell.serviceFor("nova.background") : null
  readonly property string look: [Commons.Color.background, Commons.Color.foreground, Commons.Color.accent, Style.font.family, Style.font.body, desktop ? desktop.file : ""].join(" ")
  readonly property bool front: keys.Window.active
  property bool away: false
  property real heardAt: 0
  onShellConfigChanged: hear()
  onLookChanged: hear()
  onFrontChanged: {
    if (front && away) hear()
    away = !front
  }
  Connections {
    target: root.hyprland && window.visible ? Hyprland : null
    function onRawEvent(event) { if (event.name === "configreloaded") root.hear() }
  }

  function hear() {
    if (!window.visible) return
    heardAt = Date.now()
    soon.restart()
  }

  // A change of Settings' own is read once it is made.
  Timer {
    id: soon
    interval: 300
    onTriggered: if (window.visible && !settingsState.changing && settingsState.readAt < root.heardAt) settingsState.load()
  }

  // Whether the window can be seen: a page that has a radio look around ends
  // that while it is on a workspace out of sight, or behind the lock.
  readonly property var lock: shell ? shell.serviceFor("nova.lock") : null
  readonly property bool seen: window.visible && !(lock && lock.locked === true)
    && (front || !hyprland
      || !Hyprland.monitors.values.every(one => Util.onAnotherWorkspace(Hyprland.toplevels.values, window.title, one.activeWorkspace?.id)))

  BluetoothScan {
    id: scan
    wanted: root.seen && root.page === "bluetooth"
  }

  // ---- opening and closing

  property bool closingFromHost: false
  // Closed with a change still to make, it stays until that is made
  // (services/Panels.qml).
  readonly property bool busy: settingsState.busy || shown.leaving.length > 0

  // Opens on the page asked for, or the first: never on the one shown last.
  function open(payloadJson) {
    readPages()
    let asked = {}
    try {
      asked = JSON.parse(String(payloadJson || "{}")) || {}
    } catch (notJson) {}
    sidebar.query = ""
    reveal.stop()
    settingsState.failure = ""
    // A window shows on the workspace it is opened on: one open on another
    // is opened anew here.
    if (window.visible && elsewhere()) close()
    if (!window.visible) measure()
    away = false
    page = nearest(asked.page)
    args = asked
    window.visible = true
    settingsState.load()
    Qt.callLater(() => keys.forceActiveFocus())
  }

  function close() {
    closingFromHost = true
    window.visible = false
    closingFromHost = false
  }

  function requestClose() {
    if (shell && typeof shell.hide === "function") shell.hide(pluginId)
    else window.visible = false
  }

  readonly property bool hyprland: !!Quickshell.env("HYPRLAND_INSTANCE_SIGNATURE")

  function elsewhere() {
    const focused = hyprland ? Hyprland.focusedWorkspace : null
    return !!focused && Util.onAnotherWorkspace(Hyprland.toplevels.values, window.title, focused.id)
  }

  // The size it opens at: larger on a larger screen, high enough to show every
  // page's name, and never more than the screen has room for. Taken as it
  // opens, so that it stays.
  property size fit: Qt.size(Style.space(820), Style.space(600))
  property size room: fit

  function measure() {
    const name = hyprland && Hyprland.focusedMonitor ? Hyprland.focusedMonitor.name : ""
    const screen = Quickshell.screens.find(one => one.name === name)
    if (screen) fitTo(screen.width, screen.height)
  }

  function fitTo(width, height) {
    const growth = Util.windowGrowth(width, height, Style.spaceScale)
    room = Qt.size(width - Style.space(48), height - Style.space(80))
    fit = Qt.size(Math.min(Style.space(820 * growth), room.width), Math.min(Math.max(Style.space(600 * growth), sidebar.wants), room.height))
  }

  // ---- search

  property alias query: sidebar.query
  property var found: ({ rows: [], best: -1 })
  onQueryChanged: search()

  function search() {
    found = query.trim() === "" ? { rows: [], best: -1 } : Search.find(searchIndex.get(), pages, query)
  }

  SettingsIndex {
    id: searchIndex
    pages: root.allPages
    onGrew: if (root.query !== "") root.search()
  }

  Reveal {
    id: reveal
    view: flick
    page: shown
  }

  function pick(row) {
    page = row.page
    if (row.target) reveal.show(row.target, row.label)
  }

  // The keys nothing in the window took. One that types starts a search.
  function press(event) {
    const ctrl = (event.modifiers & Qt.ControlModifier) !== 0
    const types = /^[^\s\x00-\x1f\x7f]+$/.test(event.text) && !(event.modifiers & ~(Qt.ShiftModifier | Qt.KeypadModifier))
    if (ctrl && event.key === Qt.Key_F) sidebar.search("")
    else if (event.key === Qt.Key_Escape && query !== "") query = ""
    else if (event.key === Qt.Key_Escape || (ctrl && event.key === Qt.Key_W)) requestClose()
    else if (ctrl && (event.key === Qt.Key_Tab || event.key === Qt.Key_PageDown)) sidebar.step(1)
    else if (ctrl && (event.key === Qt.Key_Backtab || event.key === Qt.Key_PageUp)) sidebar.step(-1)
    else if (types && !sheetUp()) sidebar.search(event.text)
    else return false
    return true
  }

  // A Sheet is over the window, and has the keys.
  function sheetUp() {
    return Array.from(keys.children).some(child => child.opened === true)
  }

  // ---- window

  FloatingWindow {
    id: window
    contentItem { x: Style.nudge; y: Style.nudge }
    title: "Settings"
    visible: false
    color: Commons.Color.background
    implicitWidth: root.fit.width
    implicitHeight: root.fit.height
    minimumSize: Qt.size(Math.min(Style.space(680), root.room.width), Math.min(Style.space(480), root.room.height))
    onVisibleChanged: if (!visible && !root.closingFromHost) root.requestClose()

    FocusScope {
      id: keys
      anchors.fill: parent
      focus: true
      Keys.onPressed: event => { event.accepted = root.press(event) }

      Sidebar {
        id: sidebar
        anchors { left: parent.left; top: parent.top; bottom: parent.bottom }
        width: Style.space(200)
        pages: root.pages
        page: root.page
        found: root.found
        onOpened: id => root.page = id
        onPicked: row => root.pick(row)
      }

      PanelSeparator {
        id: edge
        upright: true
        anchors.left: sidebar.right
      }

      Flickable {
        id: flick
        anchors { left: edge.right; right: parent.right; top: parent.top; bottom: bar.top }
        contentHeight: paper.height
        boundsBehavior: Flickable.StopAtBounds
        clip: true
        ScrollBar.vertical: ScrollBar {}

        // What the keys go to is brought in sight.
        readonly property Item focused: window.visible ? Window.activeFocusItem : null
        onFocusedChanged: {
          if (!focused || !shown.sectionOf(focused)) return
          const top = focused.mapToItem(shown, 0, 0).y
          const bottom = top + focused.height
          const gap = Style.space(24)
          if (bottom + gap > contentY + height) contentY = Math.min(contentHeight - height, bottom + gap - height)
          if (top - gap < contentY) contentY = Math.max(0, top - gap)
        }

        Item {
          id: paper
          width: flick.width
          height: shown.height

          // Under the page, so that a slider has the wheel it is under.
          TouchpadScroll {
            anchors.fill: parent
            z: -1
            flickable: flick
          }

          SettingsPage {
            id: shown
            width: parent.width
            // None while the window is closed: a page follows what it shows.
            entry: window.visible ? root.entry : null
            settings: settingsState
            args: root.args
            shell: root.shell
            seen: root.seen
            overlayParent: keys
            onDiscoveryStarted: scan.owed = true
          }

          // Over the page, where it sees each press and lets it by.
          Item {
            anchors.fill: parent
            PointHandler { onActiveChanged: if (active) shown.touch(point.position) }
          }
        }
      }

      // What failed with no section of the page to say it, or what a search
      // did not find; a click takes it away.
      Rectangle {
        id: bar
        readonly property string failure: shown.blamed ? "" : settingsState.failure
        anchors { left: edge.right; right: parent.right; bottom: parent.bottom }
        height: said.text === "" ? 0 : said.implicitHeight + Style.space(16)
        color: failure !== "" ? Qt.alpha(Commons.Color.urgent, 0.15) : Qt.alpha(Commons.Color.foreground, 0.06)

        Text {
          id: said
          anchors { left: parent.left; right: parent.right; margins: Style.space(16); verticalCenter: parent.verticalCenter }
          text: bar.failure || reveal.note
          color: Commons.Color.foreground
          font.family: Style.font.family
          font.pixelSize: Style.font.bodySmall
          wrapMode: Text.WordWrap
          textFormat: Text.PlainText
          Accessible.role: Accessible.AlertMessage
          Accessible.name: text
        }
        TapHandler {
          onTapped: {
            if (bar.failure !== "") settingsState.failure = ""
            else reveal.note = ""
          }
        }
      }
    }
  }
}
