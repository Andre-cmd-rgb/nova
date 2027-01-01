import QtQuick
import QtQuick.Controls
import Quickshell
import Quickshell.Hyprland
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "StoreModel.js" as Model

// The App Center: one window to find apps, try them and take them off again.
// StoreData is what it knows and does; this is the window, and where in it
// somebody is.
//
//   nova-shell shell summon nova.store '{"app":"org.gimp.GIMP"}'
//   nova-shell shell summon nova.store '{"search":"paint"}'
//   nova-shell shell summon nova.store '{"page":"updates"}'
StoreData {
  id: root

  // Injected by nova-shell, as shell is.
  property var manifest: null

  readonly property string pluginId: "nova.store"
  readonly property var pages: Model.pages
  property string page: "discover"

  // The search as typed, and as searched for a moment later.
  property string query: ""
  property string searched: ""
  // The app whose page is open, by ID; one asked for before the catalog was
  // read waits in <wanted>.
  property string shownId: ""
  property string wanted: ""
  readonly property var shown: catalog && shownId ? catalog.byId[shownId] || null : null
  readonly property string backLabel: searched !== "" ? "Search" : Model.pageLabel(page)

  property bool closingFromHost: false

  following: window.visible

  // Where the page under an app's was, for Back.
  property var scrolled: null

  // Through none, so that another app's page is made anew. The page keeps
  // its app while it goes.
  property var opened: null
  function show(app) {
    if (shownId === "" && content.item) scrolled = { y: content.item.contentY, index: content.item.currentIndex }
    shownId = ""
    opened = app
    shownId = app.id
  }

  function back() {
    shownId = ""
    Qt.callLater(() => {
      var page = content.item
      if (!page) return
      if (scrolled && scrolled.index !== undefined) page.currentIndex = scrolled.index
      if (scrolled) page.contentY = scrolled.y
      if (page.currentItem) page.currentItem.forceActiveFocus()
      else page.forceActiveFocus()
    })
  }

  // A button that goes as it is pressed, as Get does, would keep the keys: a
  // second Return would be one more Get that nobody sees.
  readonly property Item focused: keys.Window.activeFocusItem
  Connections {
    target: root.focused
    function onVisibleChanged() { Qt.callLater(root.leaveHidden) }
  }
  function leaveHidden() {
    if (!window.visible || !focused || focused.visible || !content.item) return
    focused.focus = false
    content.item.forceActiveFocus()
  }

  function choose(id) {
    seek("")
    shownId = ""
    page = id
  }

  function seek(words) {
    query = words
    searched = words.trim()
  }

  function step(by) {
    var at = pages.findIndex(p => p.id === page)
    choose(pages[(at + by + pages.length) % pages.length].id)
  }

  // An app's pictures, large.
  function look(pictures, index) {
    viewer.pictures = pictures
    viewer.at = index
    viewer.forceActiveFocus()
  }

  // From the search into the page: a list, or a page's first control.
  function focusPage() {
    var page = content.item
    if (!page) return
    if (page.currentItem) page.currentItem.forceActiveFocus()
    else page.nextItemInFocusChain().forceActiveFocus()
  }

  onShownIdChanged: viewer.pictures = []
  onQueryChanged: settle.restart()
  onSearchedChanged: if (searched !== "") shownId = ""
  onShownChanged: if (shown) opened = shown
  onCatalogChanged: findWanted()

  Timer {
    id: settle
    interval: 80
    onTriggered: root.searched = root.query.trim()
  }

  // An app the catalog does not know by that word is looked for instead.
  function findWanted() {
    if (!wanted || !catalog) return
    var app = Model.find(catalog, wanted)
    if (app) show(app)
    else seek(wanted)
    wanted = ""
  }

  // ---- opening and closing ----------------------------------------------------

  // On its front page, or what is asked for; never where it was last.
  function open(payloadJson) {
    var payload = Model.object(payloadJson) || {}
    page = pages.some(p => p.id === payload.page) ? payload.page : pages[0].id
    seek(typeof payload.search === "string" ? payload.search : "")
    shownId = ""
    wanted = typeof payload.app === "string" ? payload.app : ""
    failure = ""
    if (window.visible && elsewhere()) close()
    if (!window.visible) measureRoom()
    window.visible = true
    readAll()
    findWanted()
    Qt.callLater(() => { if (root.shownId === "") searchField.forceActiveFocus() })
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

  // The room on the focused screen, and how much bigger than its usual size
  // the window opens there, as Settings does.
  property size room: Qt.size(Style.space(960), Style.space(640))
  property real growth: 1
  readonly property bool hyprland: !!Quickshell.env("HYPRLAND_INSTANCE_SIGNATURE")

  function measureRoom() {
    var name = hyprland && Hyprland.focusedMonitor ? Hyprland.focusedMonitor.name : ""
    var screen = Quickshell.screens.filter(s => s.name === name)[0]
    if (!screen) return
    room = Qt.size(screen.width - Style.space(48), screen.height - Style.space(80))
    growth = Util.windowGrowth(screen.width, screen.height, Style.spaceScale)
  }

  function elsewhere() {
    var focused = hyprland ? Hyprland.focusedWorkspace : null
    return focused !== null && Util.onAnotherWorkspace(Hyprland.toplevels.values, window.title, focused.id)
  }

  FloatingWindow {
    id: window
    title: "App Center"
    visible: false
    color: Commons.Color.background
    implicitWidth: Math.min(Style.space(960 * root.growth), root.room.width)
    implicitHeight: Math.min(Style.space(640 * root.growth), root.room.height)
    minimumSize: Qt.size(Math.min(Style.space(680), root.room.width), Math.min(Style.space(480), root.room.height))

    onVisibleChanged: if (!visible && !root.closingFromHost) root.requestClose()

    FocusScope {
      id: keys
      anchors.fill: parent
      focus: true

      Keys.onPressed: event => {
        var control = event.modifiers & Qt.ControlModifier
        if (event.key === Qt.Key_Escape) {
          if (root.shownId !== "") root.back()
          else if (root.query !== "") root.seek("")
          else root.requestClose()
        } else if (control && event.key === Qt.Key_F) {
          searchField.forceActiveFocus()
          searchField.selectAll()
        } else if (control && (event.key === Qt.Key_Tab || event.key === Qt.Key_PageDown)) {
          root.step(1)
        } else if (control && (event.key === Qt.Key_Backtab || event.key === Qt.Key_PageUp)) {
          root.step(-1)
        } else if (root.shownId !== "" && (event.key === Qt.Key_Back || (event.modifiers & Qt.AltModifier && event.key === Qt.Key_Left))) {
          root.back()
        } else return
        event.accepted = true
      }

      // A mouse's back button.
      TapHandler {
        acceptedButtons: Qt.BackButton
        onTapped: if (root.shownId !== "") root.back()
      }

      Rectangle {
        id: sidebar
        anchors.left: parent.left
        anchors.top: parent.top
        anchors.bottom: parent.bottom
        width: Style.space(200)
        color: Qt.alpha(Commons.Color.foreground, 0.03)

        TextField {
          id: searchField
          anchors.left: parent.left
          anchors.right: parent.right
          anchors.top: parent.top
          anchors.margins: Style.space(12)
          anchors.topMargin: Style.space(18)
          placeholderText: "Search"
          text: root.query
          onTextEdited: root.query = text
          Accessible.name: "Search apps"
          // Return opens the first app found; Down goes into the page.
          onAccepted: {
            root.searched = root.query.trim()
            var found = Model.search(root.apps, root.searched, 1).apps
            if (found.length > 0) root.show(found[0])
          }
          Keys.onDownPressed: root.focusPage()
        }

        Sidebar {
          anchors.left: parent.left
          anchors.right: parent.right
          anchors.top: searchField.bottom
          anchors.bottom: parent.bottom
          anchors.margins: Style.space(12)
          anchors.topMargin: Style.space(14)
          pages: root.pages
          chosen: root.searched === "" ? root.page : ""
          counts: ({ updates: root.updatable.length })
          onPicked: id => root.choose(id)
        }
      }

      Rectangle {
        anchors.left: sidebar.right
        anchors.top: parent.top
        anchors.bottom: parent.bottom
        width: 1
        color: Qt.alpha(Commons.Color.foreground, 0.08)
      }

      // Made only while the window is open.
      Loader {
        id: content
        anchors.left: sidebar.right
        anchors.leftMargin: 1
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.bottom: failureBar.visible ? failureBar.top : parent.bottom
        active: window.visible
        sourceComponent: !root.catalog ? waiting
          : root.shown ? appPage
          : root.searched !== "" ? results
          : root.page === "discover" ? discover
          : root.page === "installed" ? installedPage
          : root.page === "updates" ? updatesPage
          : category
        onLoaded: {
          arrive.restart()
          if (root.shown) item.forceActiveFocus()
        }
      }

      NumberAnimation {
        id: arrive
        target: content.item
        property: "opacity"
        from: 0
        to: 1
        duration: Style.motion.quick
      }

      Rectangle {
        id: failureBar
        anchors.left: sidebar.right
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        visible: root.failure !== ""
        height: dismiss.height + Style.space(16)
        color: Qt.alpha(Commons.Color.urgent, 0.15)

        Text {
          anchors.left: parent.left
          anchors.right: dismiss.left
          anchors.verticalCenter: parent.verticalCenter
          anchors.margins: Style.space(16)
          text: root.failure
          color: Commons.Color.foreground
          font.family: Style.font.family
          font.pixelSize: Style.font.bodySmall
          maximumLineCount: 2
          elide: Text.ElideRight
          wrapMode: Text.WordWrap
          textFormat: Text.PlainText
        }
        Button {
          id: dismiss
          anchors.right: parent.right
          anchors.rightMargin: Style.space(12)
          anchors.verticalCenter: parent.verticalCenter
          tabStop: true
          text: "Dismiss"
          onClicked: root.failure = ""
        }
      }

      Viewer {
        id: viewer
        anchors.fill: parent
        onClosed: {
          pictures = []
          if (root.shown) content.item.looked(at)
        }
      }
    }
  }

  // ---- the pages --------------------------------------------------------------

  Component {
    id: waiting
    Item {
      Caption {
        anchors.centerIn: parent
        text: root.catalogFailed ? "The list of apps could not be made. Close the App Center and open it again." : "Loading…"
      }
    }
  }
  Component {
    id: discover
    DiscoverPage { store: root }
  }
  Component {
    id: category
    AppGrid {
      store: root
      title: Model.pageLabel(root.page)
      model: Model.inCategory(root.apps, root.page)
    }
  }
  Component {
    id: results
    SearchPage { store: root }
  }
  Component {
    id: installedPage
    InstalledPage { store: root }
  }
  Component {
    id: updatesPage
    UpdatesPage { store: root }
  }
  Component {
    id: appPage
    AppPage { store: root; app: root.opened }
  }
}
