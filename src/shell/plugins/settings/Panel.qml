import QtQuick
import QtQuick.Controls
import Quickshell
import Quickshell.Bluetooth
import Quickshell.Hyprland
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "Asked.js" as Asked
import "ChargeLimitModel.js" as ChargeLimit
import "SettingsSearch.js" as SettingsSearch
import "../../Commons/PowerMode.js" as PowerMode
import "../../Commons/IdleTimes.js" as IdleTimes

// Settings: one window over the commands Nova already has. It owns no
// settings of its own. `nova-settings state` fills it, every change runs the
// same command the CLI offers (nova-theme set, nova battery limit, nova bar
// put, ...), and the window reads the state back afterwards, so what it shows
// is what is set. Wi-Fi, Bluetooth, Mobile Data and Sound have the bar's quick
// menus too; here they have a page each, and Screen Time and Battery Life live
// on theirs rather than in windows of their own. Displays is nova monitor's
// and nova nightlight's, Keyboard & Mouse nova input's, Notifications nova
// notification schedule's, Printers nova-printers' (CUPS's own tools).
//
// It reads the state when it opens, after each change (the sections of it
// the change can alter, StateSections.js), when a change waiting on Displays
// goes back, and the displays alone again as Hyprland says they changed
// while it is open (DisplaysWatch).
//
// The search at the top of the sidebar finds pages by their names and other
// words, and the sections and rows on them by what they say, read from the
// pages' own QML (SettingsSearch.js) ahead of time (search-index.json); a
// result opens its page there.
//
// Summoned by the shell, from the menu or the CLI; `range` is Screen Time's
// and Battery Life's, "today" or "week", and Printers opens at the `printer`
// named, and points at its `job`, as a printing notice's button asks:
//   nova-shell shell summon nova.settings '{"page":"battery","range":"week"}'
//   nova-shell shell summon nova.settings '{"page":"printers","printer":"Office"}'
Item {
  id: root

  // Injected by nova-shell.
  property var shell: null
  property var manifest: null

  readonly property string pluginId: "nova.settings"

  property bool closingFromHost: false
  property string page: "wifi"
  property string range: "today"
  property bool confirmRecovery: false
  // The printer Printers opens at, and the job a notice is about.
  property string printer: ""
  property string job: ""

  // What the window shows, and the changes it runs.
  SettingsState { id: settingsState }

  // The displays read again, a moment after Hyprland says they changed, while
  // the window is open: a plug, the lid or a scale key never leaves the
  // Displays page showing them as they were.
  DisplaysWatch {
    objectName: "displaysWatch"
    active: window.visible
    onReread: settingsState.loadDisplays()
  }
  readonly property var info: settingsState.info
  readonly property bool loaded: settingsState.loaded
  readonly property string failure: settingsState.failure

  readonly property var appearance: info.appearance || ({})
  readonly property var battery: info.battery || ({})
  readonly property var bar: info.bar || ({})
  readonly property var lock: info.lock || ({})
  readonly property var apps: info.apps || ({})
  readonly property var about: info.about || ({})
  readonly property var updates: info.updates || ({})
  readonly property var limit: battery.limit || ({})
  readonly property var performance: info.performance || ({})
  readonly property var undervolt: performance.undervolt || ({})
  // The power modes on offer and the one in use, Commons.PowerModes's, as the
  // bar's battery panel and Battery Life have them: read while the window is
  // open, which holds them, and as it loads.
  readonly property var profiles: Commons.PowerModes.names
  readonly property bool gpuSwitch: performance.gpu === "auto" || performance.gpu === "off"

  // `group` starts a new group in the sidebar; `radio` is the rfkill type a
  // page needs the hardware for.
  readonly property var allPages: [
    { id: "wifi", label: "Wi-Fi", icon: "󰖩", radio: "wlan" },
    { id: "bluetooth", label: "Bluetooth", icon: "󰂯", radio: "bluetooth" },
    { id: "mobile-data", label: "Mobile Data", icon: "󰞃", radio: "wwan" },
    { id: "notifications", label: "Notifications", icon: "󰂚", group: true },
    { id: "sound", label: "Sound", icon: "󰕾" },
    { id: "displays", label: "Displays", icon: "󰍹" },
    { id: "keyboard", label: "Keyboard & Mouse", icon: "󰌌" },
    { id: "shortcuts", label: "Keyboard Shortcuts", icon: "󰧺" },
    { id: "dictation", label: "Dictation", icon: "󰍬" },
    { id: "printers", label: "Printers", icon: "󰐪" },
    { id: "battery", label: "Battery", icon: "󰁹" },
    { id: "performance", label: "Performance", icon: "󰓅" },
    { id: "screentime", label: "Screen Time", icon: "󰥔" },
    { id: "appearance", label: "Appearance", icon: "󰸌", group: true },
    { id: "bar", label: "Menu Bar", icon: "󰍜" },
    { id: "lock", label: "Lock Screen", icon: "󰌾" },
    { id: "privacy", label: "Privacy", icon: "󰞀" },
    { id: "apps", label: "Default Apps", icon: "󰀻" },
    { id: "language", label: "Language & Region", icon: "󰗊" },
    { id: "date-time", label: "Date & Time", icon: "󰃰" },
    { id: "updates", label: "Software Update", icon: "󰚰", group: true },
    { id: "about", label: "About", icon: "󰋼" }
  ]
  // Until the state is read, every page is offered; then only the ones this
  // computer has the hardware for.
  readonly property var pages: allPages.filter(function (p) {
    if (!root.loaded) return true
    if (p.id === "battery") return root.battery.present === true
    // Power modes, a discrete GPU Nova switches, or an Intel CPU, which takes
    // an undervolt through its mailbox at all. Until the modes are read, it
    // is offered, as every page is until the state is.
    if (p.id === "performance")
      return !Commons.PowerModes.known || root.profiles.length > 0 || root.gpuSwitch || root.undervolt.intel === true
    // Nova's notifications, unless switched off for another server.
    if (p.id === "notifications") return !root.shell || !!root.shell.serviceFor("nova.notifications")
    if (p.radio) return (root.info.radios || []).indexOf(p.radio) >= 0
    return true
  })
  // A page the state shows this computer has not got (Wi-Fi on a desktop with
  // no card, Battery) gives way to the first one it has.
  onPagesChanged: {
    if (!pages.some(function (p) { return p.id === root.page })) page = pages[0].id
    if (query !== "") search()
  }

  // The default apps by name, and the sides of the screen; a power mode is
  // named by PowerMode.js, as everywhere else.
  readonly property var names: ({
    "chrome": "Chrome", "chromium": "Chromium", "firefox": "Firefox", "brave": "Brave",
    "edge": "Edge", "zen": "Zen",
    "code": "VS Code", "cursor": "Cursor", "zed": "Zed", "zeditor": "Zed",
    "sublime_text": "Sublime Text", "gnome-text-editor": "Text Editor", "helix": "Helix", "nvim": "Neovim", "vim": "Vim", "emacs": "Emacs",
    "nano": "Nano",
    "foot": "Foot", "alacritty": "Alacritty", "ghostty": "Ghostty", "kitty": "Kitty",
    "top": "Top", "bottom": "Bottom", "left": "Left", "right": "Right"
  })

  function nameOf(value) {
    return names[value] || String(value)
  }

  // ---- lifecycle ----------------------------------------------------------

  // Settings opens on the page asked for, or else on its first (Wi-Fi, on a
  // computer that has it), never on whichever was open when it last closed.
  function open(payloadJson) {
    closingFromHost = false
    var payload = {}
    try {
      payload = JSON.parse(String(payloadJson || "{}")) || {}
    } catch (e) {
      // An unparseable payload asks for nothing.
    }
    page = allPages.some(function (p) { return p.id === payload.page }) ? payload.page : pages[0].id
    query = ""
    revealing = null
    searchNote = ""
    unmark()
    indexSoon.restart()
    range = payload.range === "week" ? "week" : "today"
    printer = ""
    printer = typeof payload.printer === "string" ? payload.printer : ""
    job = typeof payload.job === "string" ? payload.job : ""
    confirmRecovery = false
    // Open already, on another workspace: it comes to this one. A window is
    // shown on the workspace it is opened on, so it is closed and opened anew.
    if (window.visible && elsewhere()) close()
    if (!window.visible) measureRoom()
    window.visible = true
    load()
    Qt.callLater(function () {
      keys.forceActiveFocus()
      if (root.page === "lock" && payload.sheet === "password" && pageLoader.item)
        pageLoader.item.showPassword()
    })
  }

  // The room on the focused screen, where the window opens: its full size
  // wherever that fits, and no bigger than a small screen (a 1024x600 panel)
  // where it does not, with space for the bar and the gaps.
  // Taken as it opens, so focusing another screen does not resize it.
  property size room: Qt.size(Style.space(820), Style.space(600))

  // How much bigger than its usual size it opens: more on a bigger screen.
  property real growth: 1

  function measureRoom() {
    // Without Hyprland (a test, a smoke run) there is no screen in focus to
    // measure, and the window keeps its usual size.
    var hyprland = !!Quickshell.env("HYPRLAND_INSTANCE_SIGNATURE")
    var name = hyprland && Hyprland.focusedMonitor ? Hyprland.focusedMonitor.name : ""
    var screens = Quickshell.screens
    for (var i = 0; i < screens.length; i++) {
      if (screens[i].name === name) {
        room = Qt.size(screens[i].width - Style.space(48), screens[i].height - Style.space(80))
        growth = Util.windowGrowth(screens[i].width, screens[i].height, Style.spaceScale)
        return
      }
    }
  }

  function elsewhere() {
    // Hyprland's to answer, and asked only where there is one: without,
    // Quickshell warns that it has no Hyprland to connect to.
    if (!Quickshell.env("HYPRLAND_INSTANCE_SIGNATURE")) return false
    var focused = Hyprland.focusedWorkspace
    return focused !== null && Util.onAnotherWorkspace(Hyprland.toplevels.values, window.title, focused.id)
  }

  function close() {
    closingFromHost = true
    window.visible = false
    closingFromHost = false
  }

  function requestClose() {
    if (shell && typeof shell.hide === "function") shell.hide(root.pluginId)
    else window.visible = false
  }

  function load() {
    settingsState.load()
    Commons.PowerModes.refresh()
  }

  ServiceHold {
    service: window.visible ? Commons.PowerModes : null
    holder: root
  }

  // Changes run one at a time, in order, and the window reloads once the
  // last one is done. <changes>, what a change sets by its path in the state
  // ({ "bar.transparent": true }), shows at once (SettingsState).
  function run(argv, changes) {
    settingsState.run(argv, changes)
  }

  function step(delta) {
    for (var i = 0; i < pages.length; i++) {
      if (pages[i].id === page) {
        page = pages[(i + delta + pages.length) % pages.length].id
        return
      }
    }
    page = pages[0].id
  }

  // ---- search ---------------------------------------------------------------

  // What the search holds, and what it finds on the pages this computer has
  // (SettingsSearch.find()), found again as either changes, or as a page's
  // command adds rows; the pages are read for it a moment after the window
  // opens, or at its first key. The cursor is the row Up, Down and Return
  // go by, on the best as the search changes.
  property string query: ""
  property var found: ({ rows: [], best: -1 })
  property int cursor: -1
  onQueryChanged: search()

  function search() {
    found = query.trim() !== "" ? SettingsSearch.find(searchIndex.get(), pages, query) : { rows: [], best: -1 }
    cursor = found.best
  }

  SettingsIndex {
    id: searchIndex
    onGrew: if (root.query.trim() !== "") root.search()
  }

  // Reads the pages once the window has opened and drawn, so that the first
  // key does not wait for it.
  Timer {
    id: indexSoon
    interval: 300
    onTriggered: searchIndex.get()
  }

  // The keys Settings takes when what has the focus leaves them: Ctrl+F
  // goes to the search, and a key that types a character starts one, unless
  // a sheet is up; Escape clears the search, or else closes; Ctrl+Tab and
  // Ctrl+Page Down go to the next page, Ctrl+Shift+Tab and Ctrl+Page Up to
  // the one before. True for a key taken.
  function press(event) {
    const ctrl = (event.modifiers & Qt.ControlModifier) !== 0
    if (ctrl && event.key === Qt.Key_F) {
      searchField.forceActiveFocus()
      searchField.selectAll()
    } else if (event.key === Qt.Key_Escape) {
      if (query !== "") query = ""
      else requestClose()
    } else if (ctrl && (event.key === Qt.Key_Tab || event.key === Qt.Key_PageDown)) {
      step(1)
    } else if (ctrl && (event.key === Qt.Key_Backtab || event.key === Qt.Key_PageUp)) {
      step(-1)
    } else if (types(event) && (query !== "" || event.text.trim() !== "") && !sheetUp()) {
      searchField.forceActiveFocus()
      query += event.text
      searchField.cursorPosition = searchField.length
    } else {
      return false
    }
    return true
  }

  // The search field's own: Up and Down move along what it found, Return
  // and Enter pick the row the cursor is on, Escape clears it. True for a
  // key taken.
  function searchKey(event) {
    const rows = found.rows.length
    if (event.key === Qt.Key_Down && rows > 0) cursor = Math.min(rows - 1, cursor + 1)
    else if (event.key === Qt.Key_Up && rows > 0) cursor = Math.max(0, cursor - 1)
    else if ((event.key === Qt.Key_Return || event.key === Qt.Key_Enter) && rows > 0) pick(cursor)
    else if (event.key === Qt.Key_Escape && query !== "") query = ""
    else return false
    return true
  }

  // A key that types its character, shifted or not, from the keypad too.
  function types(event) {
    const code = event.text.length === 1 ? event.text.charCodeAt(0) : 0
    return code >= 32 && code !== 127 && (event.modifiers & ~(Qt.ShiftModifier | Qt.KeypadModifier)) === 0
  }

  // Whether a sheet is over the window (a password's, a layout's), which
  // has the keys: every sheet is a SettingsSheet in the window's keys, the
  // pages' too (their overlayParent).
  function sheetUp() {
    for (let i = 0; i < keys.children.length; i++) {
      if (keys.children[i].opened === true) return true
    }
    return false
  }

  // Row <index> of what the search found: a page opens; a section or a row
  // opens its page there.
  function pick(index) {
    const row = found.rows[index]
    if (!row) return
    cursor = index
    if (row.target) reveal(row.page, row.target, row.label)
    else page = row.page
  }

  // What a result opened, while its page may still be filling in (a page
  // shows much of itself only once its commands answer): { page, target,
  // label, row, steering, at }, row the item once found, steering whether
  // the page is still scrolled to it, at where it was scrolled to last;
  // null for none. It is kept a moment (revealWait), and on while the note
  // says its row is not shown, and placed again each time the page's height
  // changes: the mark follows the row until it fades, the page follows it
  // until the user scrolls, by any means.
  property var revealing: null
  // A line under the page saying that a result's row is not shown now, as
  // the page shows it only when it applies; "" for none. Should the row
  // show while it is up, it goes, and the row is revealed.
  property string searchNote: ""
  onPageChanged: searchNote = ""
  onSearchNoteChanged: settle()
  // The row of a framed group the mark is on, marked as found (its
  // `found`), so that its group hides the hairlines next to it; null for
  // none.
  property Item searchLit: null

  // Opens page <id> at <target>, a section or a row as the page writes it
  // (SettingsSearch.targetIn()), scrolled to where it shows and lit a moment
  // with the selected fill. <label> is the result as the list showed it,
  // which the note names should the page not show it.
  function reveal(id, target, label) {
    page = id
    searchNote = ""
    unmark()
    revealing = { page: id, target: target, label: label || target.label, row: null, steering: true, at: scroll.contentItem.contentY }
    revealWait.restart()
    follow()
  }

  // Scrolls to the row being revealed, unless the user has scrolled since,
  // and puts the mark on it: lit the first time it is found, and moved with
  // it after. A row of a framed group is lit as Printers' chosen one is,
  // inside the row, in from the frame by the small corner, its hairlines
  // hidden (light()); the mark is the row's then, so that the group's fill
  // is under it, and it moves with the row. Anything else is lit under the
  // page, a little past it (a section, only above and below).
  function follow() {
    const r = revealing
    if (!r || r.page !== page) return
    const shown = pageLoader.item
    SettingsSearch.layOut(shown)
    const hit = SettingsSearch.targetIn(shown, r.target)
    if (!hit) return
    if (r.steering) {
      const flick = scroll.contentItem
      const y = hit.mapToItem(pageLoader, 0, 0).y
      const to = Math.max(0, Math.min(flick.contentHeight - flick.height, y - Style.space(24)))
      if (!r.row || Math.abs(to - r.at) >= 1) {
        r.at = to
        scrolling.to = to
        scrolling.restart()
      }
    }
    if (hit.parent && hit.parent.groupRows === true) {
      const inset = Style.smallRadius
      mark.parent = hit
      mark.radius = Style.smallRadius
      mark.x = inset
      mark.y = inset
      mark.width = Math.max(0, hit.width - 2 * inset)
      mark.height = Math.max(0, hit.height - 2 * inset)
    } else {
      // A section is as wide as the framed groups above and below it.
      const at = hit.mapToItem(pageLoader, 0, 0)
      const pad = Style.space(8)
      const side = r.target.kind === "section" ? 0 : pad
      mark.parent = pageLoader
      mark.radius = Style.cornerRadius
      mark.x = at.x - side
      mark.y = at.y - pad / 2
      mark.width = hit.width + 2 * side
      mark.height = hit.height + pad
    }
    if (r.row === hit) return
    const first = !r.row
    r.row = hit
    if (first) marking.restart()
    if (marking.running) light(mark.parent === hit ? hit : null)
    if (first) searchNote = ""
  }

  // Marks <row> (null for none) as the one a search opened, through its
  // `found`, which nothing but the search sets (a page's `lit` is the
  // page's), and the one before no longer.
  function light(row) {
    if (searchLit === row) return
    if (searchLit) searchLit.found = false
    searchLit = row && row.found === false ? row : null
    if (searchLit) searchLit.found = true
  }

  // The mark off and back under the page, lighting nothing.
  function unmark() {
    marking.stop()
    mark.opacity = 0
    light(null)
    mark.parent = pageLoader
  }

  // The page moved. Unless the reveal's scrolling moved it, or the page
  // growing shorter held it at its end, the user scrolled it (a wheel, the
  // touchpad, the scroll bar, a drag): it is theirs from then on, and the
  // mark alone still follows the row. While the reveal scrolls, a move is
  // not told from its own: the touchpad (its took()), a wheel or a drag
  // (movementStarted) and the scroll bar (pressed) let go themselves.
  function pageMoved() {
    const r = revealing
    if (!r || !r.steering || scrolling.running) return
    const flick = scroll.contentItem
    const held = Math.max(0, Math.min(flick.contentHeight - flick.height, r.at))
    if (Math.abs(flick.contentY - held) >= 1) letGo()
  }

  function letGo() {
    scrolling.stop()
    if (revealing) revealing.steering = false
  }

  // The reveal is over once its moment is, the mark has faded, and no note
  // waits for its row.
  function settle() {
    if (revealing && !revealWait.running && !marking.running && searchNote === "") revealing = null
  }

  Timer {
    id: revealWait
    interval: 1500
    onTriggered: {
      const r = root.revealing
      if (r && !r.row && r.page === root.page)
        root.searchNote = "\u201C" + r.label + "\u201D is not shown now: it shows only when it applies."
      root.settle()
    }
  }

  Connections {
    target: scroll.contentItem
    enabled: root.revealing !== null
    function onContentHeightChanged() { Qt.callLater(root.follow) }
    function onContentYChanged() { root.pageMoved() }
    function onMovementStarted() { root.letGo() }
  }

  Connections {
    target: scroll.ScrollBar.vertical
    enabled: root.revealing !== null
    function onPressedChanged() { if (scroll.ScrollBar.vertical.pressed) root.letGo() }
  }

  NumberAnimation {
    id: scrolling
    target: scroll.contentItem
    property: "contentY"
    duration: Style.motion.quick
    easing.type: Easing.OutCubic
  }

  // ---- formatting ---------------------------------------------------------

  // Memory as the box says: 31.0 GiB usable on a 32 GB machine reads 32 GB.
  function memoryText(bytes) {
    var gib = Number(bytes || 0) / 1073741824
    if (gib <= 0) return "—"
    var power = Math.pow(2, Math.round(Math.log(gib) / Math.LN2))
    return (Math.abs(gib - power) / power < 0.1 ? power : Math.round(gib)) + " GB"
  }

  // Disks the way their makers count, in powers of ten.
  function diskText(bytes) {
    var gb = Number(bytes || 0) / 1e9
    if (gb >= 1000) return (gb / 1000).toFixed(1) + " TB"
    return Math.round(gb) + " GB"
  }

  function options(values, current) {
    var list = (values || []).slice()
    if (current && list.indexOf(current) < 0) list.unshift(current)
    return list.map(function (v) { return { value: v, label: root.nameOf(v) } })
  }

  // ---- Bluetooth's scan ------------------------------------------------------

  // Bluetooth's page scans for devices while it is open. BlueZ confirms a scan
  // some time after it is asked for, the page can be gone by then, and a write
  // that matches the state BlueZ last reported is not passed on: a stop from
  // the page as it goes misses a scan confirmed after it. So the stop lives
  // here, where it outlasts the page, bound to the confirmed state, as the
  // bar's Bluetooth menu does. Three tries, so a scan some other program keeps
  // starting is not fought forever.
  property bool owesDiscoveryStop: false
  readonly property var bluetoothAdapter: Bluetooth.defaultAdapter

  Timer {
    interval: 1000
    repeat: true
    property int attempts: 0
    running: root.owesDiscoveryStop && !(window.visible && root.page === "bluetooth")
      && !!root.bluetoothAdapter && root.bluetoothAdapter.discovering
    onRunningChanged: if (running) attempts = 0
    onTriggered: {
      attempts += 1
      if (attempts > 3) root.owesDiscoveryStop = false
      else root.bluetoothAdapter.discovering = false
    }
  }

  // The window closed with the page open: Settings is unloaded then, and
  // the timer above with it, so the scan is stopped on the way out.
  Component.onDestruction: {
    if (owesDiscoveryStop && bluetoothAdapter && bluetoothAdapter.discovering) bluetoothAdapter.discovering = false
  }

  // Settled the moment BlueZ reports the scan down, however it ended.
  Connections {
    target: root.bluetoothAdapter
    function onDiscoveringChanged() {
      if (!root.bluetoothAdapter.discovering) root.owesDiscoveryStop = false
    }
  }

  // ---- pieces ---------------------------------------------------------------

  component Heading: Text {
    color: Commons.Color.foreground
    font.family: Style.font.family
    font.pixelSize: Style.font.heading
    font.bold: true
    textFormat: Text.PlainText
  }

  // ---- window -------------------------------------------------------------

  FloatingWindow {
    id: window
    title: "Settings"
    visible: false
    color: Commons.Color.background
    implicitWidth: Math.min(Style.space(820 * root.growth), root.room.width)
    implicitHeight: Math.min(Style.space(600 * root.growth), root.room.height)
    minimumSize: Qt.size(Math.min(Style.space(680), root.room.width), Math.min(Style.space(480), root.room.height))

    onVisibleChanged: {
      if (!visible && !root.closingFromHost && root.shell && typeof root.shell.hide === "function")
        root.shell.hide(root.pluginId)
    }

    FocusScope {
      id: keys
      anchors.fill: parent
      focus: true

      Keys.onPressed: function (event) {
        if (root.press(event)) event.accepted = true
      }

      // ---- sidebar ------------------------------------------------------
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
          Keys.onPressed: function (event) {
            if (root.searchKey(event)) event.accepted = true
          }
        }

        SearchList {
          anchors.left: parent.left
          anchors.right: parent.right
          anchors.top: searchField.bottom
          anchors.bottom: parent.bottom
          anchors.margins: Style.space(12)
          anchors.topMargin: Style.space(14)
          visible: root.query.trim() !== ""
          rows: root.found.rows
          cursor: root.cursor
          onPicked: function (index) { root.pick(index) }
        }

        Flickable {
          id: sideFlick
          anchors.left: parent.left
          anchors.right: parent.right
          anchors.top: searchField.bottom
          anchors.bottom: parent.bottom
          anchors.margins: Style.space(12)
          anchors.topMargin: Style.space(14)
          visible: root.query.trim() === ""
          contentHeight: entries.implicitHeight
          boundsBehavior: Flickable.StopAtBounds
          clip: true

          // The page shown has its entry in sight: Settings opened at one
          // further down (Software Update, from the bar's badge) in a window
          // too short for them all scrolls to it, and so does the list shown
          // again once a search picked a page.
          function showSelected() {
            var item = null
            for (var i = 0; i < entries.children.length; i++)
              if (entries.children[i].selected) item = entries.children[i]
            if (!item || height <= 0) return
            var top = item.y + item.gap
            var bottom = item.y + item.height
            if (top < contentY) contentY = top
            else if (bottom > contentY + height) contentY = Math.min(bottom - height, Math.max(0, contentHeight - height))
          }
          onHeightChanged: Qt.callLater(showSelected)
          onContentHeightChanged: Qt.callLater(showSelected)
          onVisibleChanged: if (visible) Qt.callLater(showSelected)

          Column {
            id: entries
            width: parent.width
            spacing: Style.space(2)

            Repeater {
              model: root.pages

              delegate: Item {
                id: entry
                required property var modelData
                required property int index
                readonly property bool selected: root.page === modelData.id
                readonly property real gap: modelData.group && index > 0 ? Style.space(14) : 0
                width: parent.width
                height: gap + Style.space(32)
                onSelectedChanged: if (selected) Qt.callLater(sideFlick.showSelected)

                Rectangle {
                  anchors.left: parent.left
                  anchors.right: parent.right
                  anchors.bottom: parent.bottom
                  height: Style.space(32)
                  radius: Style.cornerRadius
                  color: entry.selected ? Style.selectedFill : (hover.hovered ? Style.hoverFill : "transparent")

                  HoverHandler { id: hover }
                  TapHandler { onTapped: root.page = entry.modelData.id }

                  Row {
                    anchors.left: parent.left
                    anchors.leftMargin: Style.space(10)
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: Style.space(10)
                    Text {
                      textFormat: Text.PlainText
                      width: Style.space(18)
                      text: entry.modelData.icon
                      color: entry.selected ? Commons.Color.accent : Commons.Color.foreground
                      font.family: Style.font.family
                      font.pixelSize: Style.font.icon
                      horizontalAlignment: Text.AlignHCenter
                    }
                    Text {
                      textFormat: Text.PlainText
                      text: entry.modelData.label
                      color: Commons.Color.foreground
                      font.family: Style.font.family
                      font.pixelSize: Style.font.body
                      font.bold: entry.selected
                    }
                  }
                }
              }
            }
          }
        }
      }

      Rectangle {
        anchors.left: sidebar.right
        anchors.top: parent.top
        anchors.bottom: parent.bottom
        width: 1
        color: Qt.alpha(Commons.Color.foreground, 0.08)
      }

      // ---- page ---------------------------------------------------------
      ScrollView {
        id: scroll
        anchors.left: sidebar.right
        anchors.leftMargin: 1
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.bottom: noteBar.visible ? noteBar.top : failureBar.visible ? failureBar.top : parent.bottom
        clip: true
        ScrollBar.horizontal.policy: ScrollBar.AlwaysOff

        // Made only while the window is open: a page reads what it shows as
        // it is made, and stops following it once the window closes.
        Loader {
          id: pageLoader
          width: scroll.availableWidth
          active: window.visible

          // The touchpad scrolls the page as GTK does; under the page, so a
          // slider still takes the wheel it is under.
          TouchpadScroll {
            anchors.fill: parent
            z: -1
            flickable: scroll.contentItem
            // The fingers on the touchpad: the page is the user's, even
            // while a search's reveal is scrolling it (pageMoved() cannot
            // tell their scroll from its own then).
            onTook: root.letGo()
          }

          // Where a search's result is on the page, lit a moment under it:
          // here, or in the row of a framed group it lights (follow()).
          Rectangle {
            id: mark
            objectName: "searchMark"
            z: -1
            opacity: 0
            visible: opacity > 0
            radius: Style.cornerRadius
            color: Style.selectedFill

            SequentialAnimation on opacity {
              id: marking
              running: false
              NumberAnimation { to: 1; duration: Style.motion.quick }
              PauseAnimation { duration: Style.motion.beat }
              NumberAnimation { to: 0; duration: Style.motion.fade }
              onFinished: {
                root.light(null)
                root.settle()
              }
            }
          }
          onLoaded: root.unmark()
          sourceComponent: {
            switch (root.page) {
            case "wifi": return wifiPage
            case "bluetooth": return bluetoothPage
            case "mobile-data": return mobileDataPage
            case "notifications": return notificationsPage
            case "sound": return soundPage
            case "displays": return displaysPage
            case "keyboard": return keyboardPage
            case "shortcuts": return shortcutsPage
            case "dictation": return dictationPage
            case "printers": return printersPage
            case "bar": return barPage
            case "battery": return batteryPage
            case "performance": return performancePage
            case "screentime": return screenTimePage
            case "lock": return lockPage
            case "privacy": return privacyPage
            case "apps": return appsPage
            case "language": return languagePage
            case "date-time": return dateTimePage
            case "updates": return updatesPage
            case "about": return aboutPage
            default: return appearancePage
            }
          }
        }
      }

      // A search's note (root.searchNote): a tap takes it away.
      Rectangle {
        id: noteBar
        anchors.left: sidebar.right
        anchors.right: parent.right
        anchors.bottom: failureBar.visible ? failureBar.top : parent.bottom
        visible: root.searchNote.length > 0
        height: visible ? noteText.implicitHeight + Style.space(16) : 0
        color: Qt.alpha(Commons.Color.foreground, 0.06)

        Text {
          id: noteText
          anchors.left: parent.left
          anchors.right: parent.right
          anchors.verticalCenter: parent.verticalCenter
          anchors.margins: Style.space(16)
          text: root.searchNote
          color: Commons.Color.foreground
          font.family: Style.font.family
          font.pixelSize: Style.font.bodySmall
          wrapMode: Text.WordWrap
          textFormat: Text.PlainText
        }
        TapHandler { onTapped: root.searchNote = "" }
      }

      Rectangle {
        id: failureBar
        anchors.left: sidebar.right
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        visible: root.failure.length > 0
        height: visible ? failureText.implicitHeight + Style.space(16) : 0
        color: Qt.alpha(Commons.Color.urgent, 0.15)

        Text {
          id: failureText
          anchors.left: parent.left
          anchors.right: parent.right
          anchors.verticalCenter: parent.verticalCenter
          anchors.margins: Style.space(16)
          text: root.failure
          color: Commons.Color.foreground
          font.family: Style.font.family
          font.pixelSize: Style.font.bodySmall
          wrapMode: Text.WordWrap
          textFormat: Text.PlainText
        }
        TapHandler { onTapped: settingsState.failure = "" }
      }
    }
  }

  // ---- pages --------------------------------------------------------------

  // Every page is a column with the same margins and title.
  component Page: Column {
    property alias title: pageTitle.text
    padding: Style.space(28)
    spacing: Style.space(22)
    readonly property real inner: width - leftPadding - rightPadding
    Heading {
      id: pageTitle
      font.pixelSize: Style.font.display
    }
  }

  // One of the lock screen's times to dark: <key> in the state's lock (and
  // shell.json's idle), set by `nova idle screen-off <side>`, under the one
  // title with a battery or without.
  readonly property string screenOffTitle: "WHEN LOCKED, TURN OFF THE SCREEN AFTER"
  component ScreenOffTimes: ButtonGroup {
    required property string key
    required property string side
    readonly property int seconds: IdleTimes.seconds(root.lock[key], key)
    options: IdleTimes.choices([1, 2, 5, 10], seconds)
    value: IdleTimes.chosen(seconds)
    onChanged: function (value) {
      var changes = {}
      changes["lock." + key] = value === "never" ? 0 : Number(value) * 60
      root.run(["nova-idle-screen-off", side, value], changes)
    }
  }

  Component {
    id: wifiPage
    Page {
      id: p
      title: "Wi-Fi"
      WifiView { width: p.inner }
    }
  }

  Component {
    id: bluetoothPage
    Page {
      id: p
      title: "Bluetooth"
      BluetoothView {
        width: p.inner
        le: root.info.bluetooth ? root.info.bluetooth.le === true : null
        onDiscoveryStarted: root.owesDiscoveryStop = true
        onCommand: function (argv, changes) { root.run(argv, changes) }
      }
    }
  }

  Component {
    id: mobileDataPage
    Page {
      id: p
      title: "Mobile Data"
      MobileDataView { width: p.inner }
    }
  }

  Component {
    id: notificationsPage
    Page {
      id: p
      title: "Notifications"
      NotificationsView {
        width: p.inner
        shell: root.shell
        settings: root.info.doNotDisturb || ({})
        onCommand: function (argv, changes) { root.run(argv, Asked.under("doNotDisturb", changes)) }
      }
    }
  }

  Component {
    id: soundPage
    Page {
      id: p
      title: "Sound"
      SoundView {
        width: p.inner
        shell: root.shell
      }
    }
  }

  Component {
    id: displaysPage
    Page {
      id: p
      title: "Displays"
      DisplaysView {
        width: p.inner
        listing: root.info.displays || ({})
        onCommand: function (argv, changes) { root.run(argv, Asked.under("displays", changes)) }
        onExpired: root.load()
        onReread: settingsState.loadDisplays()
      }
      NightLightView {
        width: p.inner
        shell: root.shell
        settings: root.info.nightlight || ({})
        onCommand: function (argv, changes) { root.run(argv, Asked.under("nightlight", changes)) }
      }
    }
  }

  Component {
    id: keyboardPage
    Page {
      id: p
      title: "Keyboard & Mouse"
      KeyboardView {
        width: p.inner
        input: root.info.input || ({})
        overlayParent: keys
        onCommand: function (argv, changes) { root.run(argv, Asked.under("input", changes)) }
      }
    }
  }

  Component {
    id: shortcutsPage
    Page {
      id: p
      title: "Keyboard Shortcuts"
      ShortcutsView {
        width: p.inner
        onAnswered: (command, answer) => searchIndex.told(command, answer)
      }
    }
  }

  Component {
    id: dictationPage
    Page {
      id: p
      title: "Dictation"
      DictationView { width: p.inner }
    }
  }

  Component {
    id: privacyPage
    Page {
      id: p
      title: "Privacy"
      PrivacyView {
        width: p.inner
        shell: root.shell
        nightlight: root.info.nightlight || ({})
      }
    }
  }

  Component {
    id: printersPage
    Page {
      id: p
      title: "Printers"
      PrintersView {
        width: p.inner
        overlayParent: keys
        focusPrinter: root.printer
        focusJob: root.job
      }
    }
  }

  Component {
    id: appearancePage
    Page {
      id: p
      title: "Appearance"

      ThemeView {
        width: p.inner
        appearance: root.appearance
        onCommand: function (argv, changes) { root.run(argv, Asked.under("appearance", changes)) }
        onFailed: function (message) { settingsState.failure = message }
      }

      Section {
        width: p.inner
        title: "TEXT"
        Line {
          label: "Font"
          Dropdown {
            options: root.options(root.appearance.fonts, root.appearance.font)
            value: root.appearance.font || ""
            onChanged: function (value) { root.run(["nova-font-set", value], { "appearance.font": value }) }
          }
        }
        Line {
          label: "Text size"
          detail: textSize.knobAt + " px"
          LevelSlider {
            id: textSize
            width: Style.space(220)
            from: 9
            to: 20
            wheelStep: 1
            whole: true
            notches: 12
            value: Number(root.appearance.textSize || 12)
            onLetGo: at => root.run(["nova-display-text-size", String(Math.round(at))], { "appearance.textSize": Math.round(at) })
          }
        }
      }

      // Hyprland's border round each window, tiled or floating, on unless
      // its toggle is (data/hypr/toggles/window-no-borders.lua): off, the
      // windows keep their gaps and corners, and the shell's pop-ups their
      // frames, which it draws itself. No gaps (Super+Shift+Backspace, the
      // menu's Toggle) takes the borders away too, which the row says.
      Section {
        width: p.inner
        title: "WINDOWS"
        Toggle {
          width: parent.width
          label: "Window borders"
          detail: root.appearance.windowGaps === false ? "Hidden while there are no gaps between windows" : ""
          checked: root.appearance.windowBorders !== false
          onClicked: root.run(["nova-hyprland-toggle", "window-no-borders", checked ? "on" : "off"], { "appearance.windowBorders": !checked })
        }
      }
    }
  }

  Component {
    id: barPage
    Page {
      id: p
      title: "Menu Bar"

      Section {
        width: p.inner
        Toggle {
          width: parent.width
          label: "Transparent"
          checked: root.bar.transparent === true
          onClicked: root.run(["nova", "bar", "transparent", checked ? "false" : "true"], { "bar.transparent": !checked })
        }
      }

      Section {
        width: p.inner
        title: "IN THE BAR"
        visible: (root.bar.widgets || []).length > 0
        Repeater {
          model: root.bar.widgets || []
          delegate: Toggle {
            required property var modelData
            width: parent.width
            label: modelData.name
            // One that shows only while another plugin is on says so while
            // that one is off (Screen Time's, while it does not record).
            detail: modelData.shownWith && root.shell && !root.shell.serviceFor(modelData.shownWith)
              ? "Shows while " + modelData.shownWithName + " is on" : ""
            checked: (root.bar.shown || []).indexOf(modelData.id) >= 0
            onClicked: {
              const shown = (root.bar.shown || []).filter(id => id !== modelData.id)
              root.run(["nova", "bar", checked ? "remove" : "put", modelData.id],
                { "bar.shown": checked ? shown : shown.concat([modelData.id]) })
            }
          }
        }
      }

      TrayIconsView {
        width: p.inner
        bar: root.bar
        onCommand: function (argv, changes) { root.run(argv, changes) }
      }
    }
  }

  Component {
    id: batteryPage
    Page {
      id: p
      title: "Battery"

      BatteryLifeView {
        width: p.inner
        shell: root.shell
        range: root.range
        onRangePicked: function (range) { root.range = range }
      }

      Section {
        width: p.inner
        title: "HEALTH"
        // Of two batteries (a ThinkPad's), both together, and each one's
        // cycles: "312 and 120 cycles".
        Line {
          readonly property var cycles: Array.isArray(root.battery.cycles) ? root.battery.cycles : []
          label: "Battery health"
          detail: root.battery.health !== null && root.battery.health !== undefined
            ? root.battery.health + "% of original capacity" + (cycles.length > 0 ? ", " + cycles.join(" and ") + " cycles" : "")
            : "Not reported"
        }
        // Where Battery Life has seen this battery run out before its gauge's
        // zero, twice at the same place (nova battery empty): the charge
        // everywhere is shown from there, and Nova hibernates above it.
        // Forget gives the gauge's own zero back.
        Line {
          readonly property real empty: Number((root.battery.empty || {}).percent || 0)
          visible: empty > 0
          label: "Runs out early"
          detail: "This battery runs out at about " + Math.round(empty) + "% on its gauge; Nova counts that as empty."
          Button {
            text: "Forget"
            bordered: true
            onClicked: root.run(["nova-battery", "forget", "empty"], { "battery.empty.percent": 0, "battery.empty.hibernate": 0 })
          }
        }
      }

      // Only where the battery has a limit Nova can set: a percentage, of
      // the ones it takes, or the firmware's own switch.
      Section {
        width: p.inner
        title: "CHARGE LIMIT"
        visible: ChargeLimit.shown(root.limit)
        Toggle {
          width: parent.width
          label: "Limit charging"
          checked: root.limit.on === true
          onClicked: root.run(ChargeLimit.switchCommand(root.limit), ChargeLimit.switchChanges(root.limit))
        }
        Line {
          visible: ChargeLimit.ranged(root.limit) && root.limit.on === true
          label: "Stop charging at"
          detail: limitSlider.knobAt + "%"
          LevelSlider {
            id: limitSlider
            width: Style.space(220)
            from: ChargeLimit.ranged(root.limit) ? root.limit.lowest : 50
            to: 100
            wheelStep: 5
            whole: true
            notches: ChargeLimit.ranged(root.limit) ? ChargeLimit.notches(root.limit) : 11
            value: Number(root.limit.limit || 80)
            onLetGo: at => root.run(["nova-battery-limit", String(Math.round(at))], { "battery.limit.limit": Math.round(at) })
          }
        }
        // A battery that stops only at one limit (an LG gram's, a Toshiba's).
        Line {
          visible: root.limit.kind === "threshold" && !ChargeLimit.ranged(root.limit) && root.limit.on === true
          label: "Stop charging at"
          detail: root.limit.limit + "%"
        }
      }

      Section {
        width: p.inner
        title: "LID AND POWER BUTTON"
        Line {
          label: "Closing the lid, plugged in"
          visible: root.battery.lid === "sleep" || root.battery.lid === "lock"
          ButtonGroup {
            options: [{ value: "sleep", label: "Sleep" }, { value: "lock", label: "Lock, Keep Running" }]
            value: root.battery.lid || ""
            onChanged: function (value) { root.run(["nova-power-lid", value], { "battery.lid": value }) }
          }
        }
        Line {
          label: "Power button"
          ButtonGroup {
            options: [{ value: "menu", label: "Menu" }, { value: "sleep", label: "Sleep" }, { value: "off", label: "Shut Down" }]
            value: root.battery.powerButton || "menu"
            onChanged: function (value) { root.run(["nova-power-button", value], { "battery.powerButton": value }) }
          }
        }
        Line {
          label: "Asleep on battery, hibernate after"
          visible: (root.battery.hibernate || "") !== ""
          ButtonGroup {
            options: [{ value: "1h", label: "1 Hour" }, { value: "2h", label: "2 Hours" }, { value: "4h", label: "4 Hours" }, { value: "never", label: "Never" }]
            value: root.battery.hibernate || ""
            onChanged: function (value) { root.run(["nova-power-hibernate", value], { "battery.hibernate": value }) }
          }
        }
      }
    }
  }

  Component {
    id: performancePage
    Page {
      id: p
      title: "Performance"

      // The mode of the power source in use: each has its own.
      Section {
        width: p.inner
        title: PowerMode.title(Commons.PowerModes.pluggedIn)
        visible: root.profiles.length > 0
        ButtonGroup {
          options: root.profiles.map(function (name) { return { value: name, label: PowerMode.name(name) } })
          value: Commons.PowerModes.active
          onChanged: function (value) { Commons.PowerModes.set(value) }
        }
        Caption { text: PowerMode.lasts(Commons.PowerModes.pluggedIn) }
      }

      PowerReadout {
        width: p.inner
      }

      Section {
        width: p.inner
        title: "DISCRETE GPU"
        visible: root.gpuSwitch
        ButtonGroup {
          options: [{ value: "auto", label: "On When Plugged In" }, { value: "off", label: "Always Off" }]
          value: root.performance.gpu || ""
          onChanged: function (value) { root.run(["nova-power-gpu", "mode", value], { "performance.gpu": value }) }
        }
      }

      PerformanceView {
        width: p.inner
        visible: root.undervolt.intel === true
        undervolt: root.undervolt
        onCommand: function (argv, changes) { root.run(argv, Asked.under("performance.undervolt", changes)) }
      }
    }
  }

  Component {
    id: screenTimePage
    Page {
      id: p
      title: "Screen Time"

      Section {
        width: p.inner
        Toggle {
          width: parent.width
          label: "Screen Time"
          checked: root.info.screenTime === true
          onClicked: root.run(["nova-screentime", checked ? "off" : "on"], { "screenTime": !checked })
        }
      }

      ScreenTimeView {
        width: p.inner
        visible: root.info.screenTime === true
        shell: root.shell
        range: root.range
        onRangePicked: function (range) { root.range = range }
      }
    }
  }

  Component {
    id: lockPage
    Page {
      id: p
      title: "Lock Screen"

      function showPassword() { passwordSheet.open() }

      PasswordSheet {
        id: passwordSheet
        parent: keys
        anchors.fill: parent
        z: 100
        onChanged: passwordConfirmation.restart()
      }

      Timer { id: passwordConfirmation; interval: 3000 }

      Section {
        width: p.inner
        Line {
          label: "Password"
          Button { text: "Change…"; bordered: true; onClicked: p.showPassword() }
        }
        footer: Caption { visible: passwordConfirmation.running; text: "Password changed." }
      }

      Section {
        width: p.inner
        title: "LOCK WHEN UNUSED FOR"
        ButtonGroup {
          id: lockAfter
          readonly property int seconds: IdleTimes.seconds(root.lock.seconds, "lock")
          options: IdleTimes.choices([1, 2, 5, 10, 15, 30], seconds)
          value: IdleTimes.chosen(seconds)
          onChanged: function (value) { root.run(["nova-idle-lock", value], { "lock.seconds": value === "never" ? 0 : Number(value) * 60 }) }
        }
        // The screen turns off only under the lock, so with Never it stays on.
        footer: Caption {
          width: parent.width
          visible: lockAfter.seconds <= 0
          text: "The screen stays on until you lock it."
        }
      }

      // How long the screen stays on under the lock after the last key, by
      // the power source (Commons/IdleTimes.js): a group of a row each. Without
      // a battery there is the one time, in a bare section as the ones above.
      // Neither shows until the state says which this computer is, so a
      // laptop's page does not open on the other for a moment.
      Section {
        width: p.inner
        visible: root.loaded && root.battery.present !== true
        title: root.screenOffTitle
        ScreenOffTimes { key: "screenOff"; side: "plugged-in" }
      }

      Section {
        width: p.inner
        visible: root.loaded && root.battery.present === true
        title: root.screenOffTitle
        Line {
          label: "Plugged in"
          ScreenOffTimes { key: "screenOff"; side: "plugged-in" }
        }
        Line {
          label: "On battery"
          ScreenOffTimes { key: "screenOffOnBattery"; side: "battery" }
        }
      }

      FingerprintSettings {
        width: p.inner
        visible: root.lock.fingerprint === true
        overlayParent: keys
      }
    }
  }

  Component {
    id: appsPage
    Page {
      id: p
      title: "Default Apps"

      Section {
        width: p.inner
        Line {
          label: "Web browser"
          Dropdown {
            options: root.options(root.apps.browsers, root.apps.browser)
            value: root.apps.browser || ""
            onChanged: function (value) { root.run(["nova-default-browser", value], { "apps.browser": value }) }
          }
        }
        Line {
          label: "Editor"
          Dropdown {
            options: root.options(root.apps.editors, root.apps.editor === "zeditor" ? "zed" : root.apps.editor)
            value: root.apps.editor === "zeditor" ? "zed" : (root.apps.editor || "")
            onChanged: function (value) { root.run(["nova-default-editor", value], { "apps.editor": value }) }
          }
        }
        Line {
          label: "Terminal"
          Dropdown {
            options: root.options(root.apps.terminals, root.apps.terminal)
            value: root.apps.terminal || ""
            onChanged: function (value) { root.run(["nova-default-terminal", value], { "apps.terminal": value }) }
          }
        }
      }
    }
  }

  Component {
    id: languagePage
    Page {
      id: p
      title: "Language & Region"
      RegionView {
        width: p.inner
        locale: root.info.locale || ({})
        overlayParent: keys
        onCommand: function (argv, changes) { root.run(argv, Asked.under("locale", changes)) }
      }
    }
  }

  Component {
    id: dateTimePage
    Page {
      id: p
      title: "Date & Time"
      DateTimeView {
        width: p.inner
        time: root.info.time || ({})
        clock: root.info.clock || ({})
        barShown: root.bar.shown || []
        overlayParent: keys
        onCommand: function (argv, changes) { root.run(argv, changes) }
      }
    }
  }

  Component {
    id: updatesPage
    Page {
      id: p
      title: "Software Update"

      // Nova's row, its run, and whether it takes release candidates: one
      // group.
      UpdatesView {
        width: p.inner
        shell: root.shell
        version: root.about.version || ""
        onFinished: root.load()
        onChecking: firmwareView.check()

        Toggle {
          width: parent.width
          label: "Test release candidates"
          checked: root.updates.candidates === true
          onClicked: root.run(["nova-update", "--candidates", checked ? "off" : "on"], { "updates.candidates": !checked })
        }
      }

      FirmwareView {
        id: firmwareView
        width: p.inner
        monitor: root.updates.firmware === true
        visible: monitor && shown
      }

      DoctorView {
        width: p.inner
        title: "RECOVERY"
        Line {
          label: "Restart to recovery"
          detail: root.confirmRecovery ? "Restarts now, into the boot menu." : ""
          Button {
            text: root.confirmRecovery ? "Restart Now" : "Restart…"
            bordered: true
            onClicked: {
              if (root.confirmRecovery) root.run(["nova-recovery"])
              else root.confirmRecovery = true
            }
          }
        }
      }
    }
  }

  Component {
    id: aboutPage
    Page {
      id: p
      title: "About"

      Column {
        width: p.inner
        spacing: Style.space(4)
        Text {
          text: "nova"
          color: Commons.Color.foreground
          font.family: Style.font.family
          font.pixelSize: Style.font.displayLarge * 1.6
          font.bold: true
        }
        // The installed version as its release is named (1.0.0rc.5 is
        // v1.0.0-rc.5), or the release the repository is on without one.
        Caption {
          readonly property string version: String(root.about.version || root.about.release || "")
            .replace(/^v/, "").replace(/(\d)([a-z])/, "$1-$2")
          width: parent.width
          visible: version !== ""
          text: "Version " + version
        }
      }

      Section {
        width: p.inner
        Repeater {
          model: [
            { label: "Computer", value: [root.about.vendor === "LENOVO" ? "Lenovo" : (root.about.vendor || ""), root.about.model || ""].join(" ").trim() },
            { label: "Processor", value: root.about.cpu || "" },
            { label: "Memory", value: root.memoryText(root.about.memory) },
            { label: "Storage", value: root.about.disk ? root.diskText(root.about.disk.size) + ", " + root.diskText(root.about.disk.free) + " free" : "" },
            { label: "Name", value: root.about.hostname || "" },
            { label: "Kernel", value: root.about.kernel || "" }
          ]
          delegate: Line {
            required property var modelData
            visible: modelData.value.length > 0
            label: modelData.label
            Text {
              text: modelData.value
              color: Commons.Color.quieter(Commons.Color.foreground, Commons.Color.background, 0.75)
              font.family: Style.font.family
              font.pixelSize: Style.font.body
              textFormat: Text.PlainText
            }
          }
        }
      }
    }
  }
}
