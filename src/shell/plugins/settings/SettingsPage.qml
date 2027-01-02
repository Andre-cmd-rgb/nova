import QtQuick
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "Asked.js" as Asked

// A page of Settings: its title, what of it could not be read, and its views
// one under another (pages.json), made once what they show is known. What a
// view is given is in README.md.
Column {
  id: page

  // The page's entry in pages.json; null for none, as while the window is
  // closed.
  property var entry: null
  required property SettingsState settings
  // What Settings was opened with.
  property var args: ({})
  property var shell: null
  property bool seen: true
  property Item overlayParent: null

  // A view asked for a scan of Bluetooth's.
  signal discoveryStarted()

  readonly property var names: entry ? entry.sections : []
  // One that needs something of the computer waits to hear that it is there.
  readonly property bool ready: names.concat(entry && entry.when ? ["has"] : []).every(name => settings.info[name] !== undefined || settings.unread[name] !== undefined)
  // What of the page could not be read or shown, a line each.
  readonly property var problems: {
    const lines = []
    for (const name of names.concat(["has"]))
      if (settings.unread[name] !== undefined) lines.push(...String(settings.unread[name]).split("\n"))
    return lines.concat(broken).filter((line, i, all) => all.indexOf(line) === i)
      .map(line => line.charAt(0).toUpperCase() + line.slice(1))
  }

  property var views: []
  property var broken: []
  readonly property string wanted: entry && ready ? entry.id : ""
  onWantedChanged: make()

  // As wide as a page reads well, in the middle of a wider window.
  readonly property real side: Math.max(Style.space(28), Math.round((width - Style.space(720)) / 2))
  readonly property real inner: width - 2 * side
  leftPadding: side
  rightPadding: side
  topPadding: Style.space(28)
  bottomPadding: Style.space(28)
  spacing: Style.spacing.huge

  // The views gone from the page that have still to end a change of their own.
  property var leaving: []

  function leave(view) {
    view.visible = false
    if (view.changing !== true) return view.destroy()
    leaving = leaving.concat([view])
    view.changingChanged.connect(() => {
      if (view.changing) return
      leaving = leaving.filter(one => one !== view)
      view.destroy()
    })
  }

  // Makes the page's views anew.
  function make() {
    for (const old of views) if (old) leave(old)
    broken = []
    touched = null
    views = wanted === "" ? [] : entry.views.map(open)
  }

  // Opens a view on the page; null for one that does not, which leaves the
  // others as they are. What it is given is of this page, also while the
  // next one comes.
  function open(name) {
    const names = page.names
    let view = null
    try {
      const made = Qt.createComponent(Qt.resolvedUrl(name + ".qml"))
      view = made.status === Component.Ready ? made.createObject(page) : null
      if (!view) throw new Error(made.errorString())
      const section = view.section || names[0] || ""
      const run = (argv, changes) => page.run(argv, Asked.under(section, changes))
      give(view, "width", () => page.inner)
      give(view, "shell", () => page.shell)
      give(view, "seen", () => page.seen)
      give(view, "overlayParent", () => page.overlayParent)
      give(view, "args", () => page.args)
      if ("info" in view) {
        give(view, "info", () => page.section(section))
        give(view, "sections", () => names.reduce((all, one) => Object.assign(all, { [one]: page.section(one) }), { has: page.section("has") }))
      }
      if ("run" in view && typeof view.run !== "function") view.run = run
      if ("reread" in view && typeof view.reread !== "function") view.reread = page.settings.load
      give(view, "monitor", () => page.section("has").firmware === true)
      view.finished?.connect(() => page.settings.load())
      view.checking?.connect(() => page.viewOf("FirmwareView")?.check())
      view.discoveryStarted?.connect(() => page.discoveryStarted())
      return view
    } catch (error) {
      if (view) view.destroy()
      console.warn("Settings: " + name + ": " + error.message)
      broken = broken.concat(["a part of this page did not open: " + name])
      return null
    }
  }

  // A section of the state as it is shown, empty until it is read.
  function section(name) {
    return settings.info[name] || {}
  }

  // Keeps the view's <name>, where it has it, as <value>() is.
  function give(view, name, value) {
    if (name in view) view[name] = Qt.binding(value)
  }

  function viewOf(name) {
    return views[entry ? entry.views.indexOf(name) : -1] || null
  }

  function run(argv, changes) {
    settings.run(argv, changes, touched)
  }

  // ---- where a change was made

  // The section last used, by the pointer or the keys: a change that fails
  // says so under it.
  property Item touched: null
  readonly property Item blamed: settings.failure === "" ? null : settings.failedAt

  function sectionOf(item) {
    while (item && item !== page) {
      if (item.framed !== undefined) return item
      item = item.parent
    }
    return null
  }

  function itemAt(at) {
    let item = page
    for (let next = item.childAt(at.x, at.y); next; next = item.childAt(at.x, at.y)) {
      at = item.mapToItem(next, at.x, at.y)
      item = next
    }
    return item
  }

  function touch(at) {
    touched = sectionOf(itemAt(at))
  }

  readonly property Item focused: Window.activeFocusItem
  onFocusedChanged: {
    const at = sectionOf(focused)
    if (at) touched = at
  }

  // Nothing of the page shows: it says why (pages.json's `empty`), once its
  // views have had the time to look.
  readonly property bool blank: views.length > 0 && views.every(view => view && !view.visible)
  Timer { id: looking; interval: 600; running: page.blank }

  Failure {
    parent: page.blamed
    leftPadding: page.blamed ? page.blamed.textInset : 0
    rightPadding: leftPadding
    topPadding: Style.space(8)
    text: page.blamed ? page.settings.failure : ""
  }

  // ---- what shows

  Text {
    text: page.entry ? page.entry.label : ""
    color: Commons.Color.foreground
    leftPadding: Style.spacing.rowPaddingX
    font.family: Style.font.words
    font.pixelSize: Style.font.display
    font.weight: Font.DemiBold
    font.letterSpacing: -0.4
    textFormat: Text.PlainText
    Accessible.role: Accessible.Heading
    Accessible.name: text
  }

  Section {
    width: page.inner
    visible: page.entry !== null && page.problems.length > 0
    ListRow {
      label: "Could not read all of this page"
      detail: page.problems.join("\n")
      Button {
        text: "Try again"
        bordered: true
        tabStop: true
        onClicked: page.settings.load()
      }
    }
  }

  Caption {
    visible: page.blank && !looking.running && text !== ""
    width: page.inner
    text: page.entry && page.entry.empty || ""
  }
}
