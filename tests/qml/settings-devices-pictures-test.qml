// stub: bin/nova-power-lid answers
// stub: bin/nova-input answers
// stub: bin/nova-audio-sink-availability answers
// stub: bin/nova-shortcuts nova-shortcuts
// stub: bin/nova-printers nova-printers
// warns: Window handle is not a QWaylandWindow
import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import "lib"
import "plugins/settings" as Settings

// Settings' pages for displays, sound, keys and printers with something on
// them, which CI's session has none of: dark at the window's own width, light
// at its narrowest, and with text at twice its size. In none do words lie over
// others, leave the page or end short, but for the long names a scene says. A
// picture of each goes to nova-shots/settings-devices, which CI keeps.
ShellRoot {
  id: root

  readonly property string tree: Quickshell.env("TEST_PLUGINS") + "/../.."
  readonly property string shots: tree + "/../../../../nova-shots/settings-devices"

  // ------------------------------------------------------------- the devices

  readonly property var modes: [[3840, 2160, 59.997], [3840, 2160, 30], [2560, 1440, 143.97], [2560, 1440, 59.95], [1920, 1080, 60], [1280, 720, 60]]
    .map(m => ({ width: m[0], height: m[1], refresh: m[2], mode: m[0] + "x" + m[1] + "@" + m[2].toFixed(2) }))
  function display(name, label, more) {
    return Object.assign({ name: name, description: label + " " + name, key: name, label: label, internal: false, enabled: true, focused: false,
      mirrorOf: "", mirror: "", vrr: "fullscreen", main: false, width: 2560, height: 1440, refresh: 143.97, scale: 1, scales: [1, 1.25, 1.6, 2],
      x: 0, y: 0, transform: 0, logicalWidth: 2560, logicalHeight: 1440, modes: modes, saved: false }, more)
  }
  function panel(more) {
    return display("eDP-1", "Built-in display", Object.assign({ internal: true, focused: true, main: true, width: 3840, height: 2400, refresh: 60, scale: 2,
      scales: [1, 1.25, 1.6, 2, 2.5, 3], logicalWidth: 1920, logicalHeight: 1200, modes: [{ width: 3840, height: 2400, refresh: 60, mode: "3840x2400@60.00" }] }, more))
  }
  function displays(list, more) {
    return { displays: Object.assign({ arrange: true, displays: list, pending: null }, more) }
  }
  readonly property var upright: display("DP-2", "Dell Inc. DELL U2724D", { x: 1920, y: -680, transform: 1, logicalWidth: 1440, logicalHeight: 2560, saved: true })
  readonly property var tv: display("HDMI-A-1", "LG Electronics LG TV SSCR2", { x: -2560, y: 60, width: 3840, height: 2160, refresh: 59.997, scale: 1.5, scales: [1, 1.25, 1.5, 1.6, 2, 2.5, 3] })
  readonly property var hours: ({ nightlight: { schedule: "hours", from: "22:00", to: "07:00", temperature: 4000 } })
  readonly property var sunset: ({ nightlight: { schedule: "sunset", temperature: 3200 } })

  QtObject {
    id: night
    property bool enabled: true
    property var place: ({ name: "Zurich" })
    function sun() { return { rise: new Date(2026, 11, 30, 8, 12).getTime(), set: new Date(2026, 11, 30, 16, 45).getTime() } }
    function locate() {}
    function setNightlight(on) { enabled = on }
  }
  readonly property var shell: ({ shellConfig: {}, serviceFor: id => id === "nova.nightlight" ? night : null })

  component Node: QtObject {
    property int id
    property string name
    property string description
    property string nickname: ""
    property string type: ""
    property bool isSink: false
    property bool isStream: false
    property bool ready: true
    property var properties: ({})
    property real volume: 0.5
    property bool muted: false
    readonly property QtObject audio: QtObject {
      property real volume: 0.5
      property bool muted: false
    }
    Component.onCompleted: { audio.volume = volume; audio.muted = muted }
  }
  Node { id: speakers; name: "alsa_output.pci"; description: "Family 17h/19h HD Audio Controller Analog Stereo"; nickname: "Speakers"; isSink: true; volume: 0.45 }
  Node { id: headset; name: "bluez_output.1"; description: root.longName; isSink: true }
  Node { id: microphone; name: "alsa_input.pci"; description: "Digital Microphone"; volume: 0.8 }
  Node { id: muted; name: "alsa_input.usb"; description: "C920 Webcam"; muted: true }
  component App: Node { isSink: true; isStream: true; description: "" }
  App { id: firefox; name: "Firefox"; volume: 1; properties: ({ "application.name": "Firefox" }) }
  App { id: loud; name: "mpv"; volume: 1.8; properties: ({ "application.name": "mpv" }) }
  App { id: nameless; name: ""; volume: 0.3; muted: true }
  Instantiator {
    id: many
    model: 27
    App { required property int index; name: "app" + index; volume: index / 20; properties: ({ "application.name": index === 3 ? root.longName : "Application " + (index + 1) }) }
  }

  readonly property string longName: "A device whose makers gave it a name far too long for one line of any page at all"

  readonly property var input: ({
    layouts: ["us", "de:nodeadkeys", "gr"], nonLatin: ["gr", "ru"], switch: "alt-shift", caps: "escape", repeat: { delay: 250, rate: 40 },
    mouse: { speed: 0.3, acceleration: true, natural: false, leftHanded: false },
    touchpad: { speed: -0.4, natural: true, tap: true, corner: false, swipe: 3 }
  })
  readonly property var board: ["`~1!2@3#4$5%6^7&8*9(0)-_=+", "qQwWeErRtTyYuUiIoOpP[{]}", "aAsSdDfFgGhHjJkKlL;:'\"\\|", "<>zZxXcCvVbBnNmM,<.>/?"]
    .map(row => row.match(/../g))

  function printer(name, more) {
    return Object.assign({ name: name, info: name, location: "", model: "", uri: "ipp://" + name, state: 3, reasons: [], message: "", accepting: true, jobs: [] }, more)
  }

  // ------------------------------------------------------------- the scenes

  // <page> of pages.json with <read> read, <show> what is done to its first
  // view once <ready>; <over> for one with a sheet over the page, and <long>
  // the words that may end short.
  readonly property var scenes: [
    { name: "displays-laptop", page: "displays", read: Object.assign(displays([panel({ main: true })]), hours), ready: view => view.lid !== "" },
    { name: "displays-three", page: "displays", read: Object.assign(displays([panel(), upright, tv]), sunset), show: view => { view.chosen = "DP-2" }, long: ["Built-in display"] },
    { name: "displays-mirror", page: "displays", read: Object.assign(displays([panel(), display("DP-1", "HP Inc. HP E24", { x: 1920 }),
      display("DP-2", "HP Inc. HP E24", { mirrorOf: "0", mirror: "eDP-1" })]), hours), show: view => { view.chosen = "DP-2" } },
    { name: "displays-off", page: "displays", read: Object.assign(displays([panel(), display("DP-1", longName, { enabled: false, logicalWidth: 0, logicalHeight: 0 })]), hours),
      show: view => { view.chosen = "DP-1" }, long: [longName] },
    { name: "displays-keep", page: "displays", read: Object.assign(displays([panel(), upright], { pending: { until: Date.now() / 1000 + 3600 } }), hours), over: true },
    { name: "displays-unread", page: "displays", read: hours, unread: { displays: "The displays: Hyprland does not answer; log out and back in" } },
    { name: "sound", page: "sound", show: view => hear(view, [speakers, headset, microphone, muted, firefox, loud, nameless], speakers, microphone), ready: view => view.apps.length === 3 },
    { name: "sound-many", page: "sound", show: view => hear(view, [speakers, headset, muted, firefox, loud, nameless].concat(Array.from({ length: many.count }, (none, i) => many.objectAt(i))), headset, muted),
      ready: view => view.apps.length === 30, long: [longName] },
    { name: "sound-none", page: "sound", show: view => hear(view, [], null, null) },
    { name: "sound-off", page: "sound" },
    { name: "keyboard", page: "keyboard", read: { input: input }, ready: view => view.known.length > 0 },
    { name: "keyboard-one", page: "keyboard", read: { input: Object.assign({}, input, { layouts: ["us"], switch: "none", caps: "other", touchpad: null }) }, ready: view => view.known.length > 0 },
    { name: "keyboard-add", page: "keyboard", read: { input: input }, ready: view => view.known.length > 0, over: true,
      show: view => { test.button(view, "Add layout…").clicked(); field(over, "Search").text = "us" }, then: () => test.all(over, item => item.types !== undefined && item.letter === true).length > 20 },
    { name: "shortcuts", page: "shortcuts", ready: view => view.loaded, show: view => view.refuse("terminal", "“Super+Return” is already used for “Files” in your config.") },
    { name: "shortcuts-clash", page: "shortcuts", ready: view => view.loaded, show: view => view.give("terminal", "SUPER + K") },
    { name: "shortcuts-recording", page: "shortcuts", ready: view => view.loaded, show: view => { view.record("search-shortcuts"); view.heldCaps = ["Super", "Shift", "Ctrl", "Alt"] } },
    { name: "shortcuts-none", page: "shortcuts", ready: view => view.loaded, show: view => { field(view, "Search shortcuts").text = "zzz" } },
    { name: "printers", page: "printers", ready: view => view.loaded, show: view => view.select("Office"), then: view => view.shown.name === "Office", long: ["Low on ink or toner  ·  Printing “report.pdf”"] },
    { name: "printers-names", page: "printers", ready: view => view.loaded, show: view => {
      view.listing = { default: longName.replace(/ /g, "_"), admin: { allowed: false, groups: ["sys", "root", "wheel"] }, printers: [
        printer(longName.replace(/ /g, "_"), { info: "<b>bold</b>", model: "<img src=x> " + longName, location: longName, state: 5, reasons: ["media-jam-error"] }),
        printer("Zweitdrucker", { state: 4, reasons: ["toner-low-warning"], jobs: [{ id: 1, name: longName, state: 5, reasons: [] }] })] }
      view.select(longName.replace(/ /g, "_"))
      view.detail = { name: view.chosen, markers: [{ name: longName, level: 0, color: "#00FFFF" }], jobs: [{ id: 2, name: longName, state: 3, reasons: [], user: "somebody" }] }
    }, long: [longName, longName.replace(/ /g, "_"), longName.replace(/ /g, "_").toUpperCase(), "<img src=x> " + longName, "Low on ink or toner  ·  Printing “" + longName + "”"] },
    { name: "printers-off", page: "printers", ready: view => view.loaded, show: view => { view.listing = { service: "off", printers: [] } } },
    { name: "printers-absent", page: "printers", ready: view => view.loaded, show: view => { view.listing = { service: "absent", printers: [] } } },
    { name: "printers-none", page: "printers", ready: view => view.loaded, show: view => { view.listing = { printers: [], admin: { allowed: true } } } },
    { name: "printers-add", page: "printers", ready: view => view.loaded, over: true, show: view => view.addSheet.open(), then: view => view.addSheet.searched },
    { name: "printers-driver", page: "printers", ready: view => view.loaded, over: true, show: view => {
      view.addSheet.open()
      view.addSheet.choose({ uri: "usb://Acme/Inkjet%20Z", info: "Acme Inkjet Z", model: "Acme Inkjet Z", driverless: false })
    }, then: view => view.addSheet.ready },
    { name: "printers-remove", page: "printers", ready: view => view.loaded, over: true, show: view => { view.select("Office"); view.removeSheet.opened = true }, then: view => view.shown.name === "Office" }
  ]

  function hear(view, nodes, sink, source) {
    nodes.forEach((node, i) => { node.id = i + 1 })
    view.answers = true
    view.nodes = nodes
    view.selected = sink
    view.source = source
  }
  function field(under, words) {
    return test.all(under, item => item.placeholderText === words)[0]
  }

  readonly property var looks: [
    { name: "dark", theme: "catppuccin", width: 660, size: 12 },
    { name: "light", theme: "flexoki-light", width: 480, size: 12 },
    { name: "large", theme: "catppuccin", width: 784, size: 24 }
  ]

  // ------------------------------------------------------------- the checks

  // The part of <item> that shows on the stage, past what clips it; null for
  // none.
  function seen(item, x, y, width, height) {
    let from = item.mapToItem(stage, x, y)
    let to = Qt.point(from.x + width, from.y + height)
    for (let up = item.parent; up && up !== stage; up = up.parent) {
      if (up.clip !== true) continue
      const at = up.mapToItem(stage, 0, 0)
      from = Qt.point(Math.max(from.x, at.x), Math.max(from.y, at.y))
      to = Qt.point(Math.min(to.x, at.x + up.width), Math.min(to.y, at.y + up.height))
      if (to.x <= from.x || to.y <= from.y) return null
    }
    return { x: from.x, y: from.y, right: to.x, bottom: to.y }
  }

  // The words under <item>, each where its ink is.
  function inks(item) {
    return texts(item, []).map(text => {
      const wide = Math.min(text.contentWidth, text.width)
      const left = text.horizontalAlignment === Text.AlignRight ? text.width - wide : text.horizontalAlignment === Text.AlignHCenter ? (text.width - wide) / 2 : 0
      return { text: text, at: seen(text, left, text.topPadding, wide, text.contentHeight) }
    }).filter(ink => ink.at !== null)
  }
  function texts(item, found) {
    for (const child of Array.from(item.children)) {
      if (!child.visible || child.opacity === 0) continue
      if (child.truncated !== undefined && String(child.text).trim() !== "") found.push(child)
      texts(child, found)
    }
    return found
  }

  // What is wrong with the words under <item>: a line each.
  function wrongs(item, long) {
    const all = inks(item)
    const say = ink => JSON.stringify(String(ink.text.text).slice(0, 40))
    const wrong = []
    for (const ink of all) {
      if (ink.at.x < 0 || ink.at.right > stage.width) wrong.push(say(ink) + " leaves the page")
      if (ink.text.truncated && (long || []).indexOf(ink.text.text) < 0) wrong.push(say(ink) + " ends short")
      if (!ink.text.truncated && ink.text.contentWidth > ink.text.width + 1) wrong.push(say(ink) + " is wider than its place")
    }
    all.forEach((a, i) => all.slice(i + 1).forEach(b => {
      if (a.at.right > b.at.x + 1 && b.at.right > a.at.x + 1 && a.at.bottom > b.at.y + 2 && b.at.bottom > a.at.y + 2) wrong.push(say(a) + " lies over " + say(b))
    }))
    return wrong
  }

  // Everything that shows, by its place, which changes while anything moves.
  function shape(item) {
    return item.visible ? [item.x, item.y, item.width, item.height, item.opacity * 100, item.scale * 100].map(Math.round).join() + Array.from(item.children).map(shape).join(";") : ""
  }

  // ------------------------------------------------------------- one by one

  PageTest { id: test; seconds: 6 }

  Settings.SettingsState { id: settings }

  FileView {
    id: colors
    blockAllReads: true
  }
  FileView {
    id: pages
    path: root.tree + "/shell/plugins/settings/pages.json"
    blockAllReads: true
  }
  readonly property var entries: JSON.parse(pages.text())

  FloatingWindow {
    implicitWidth: 800
    implicitHeight: 800
    Rectangle {
      id: stage
      width: 660
      height: 620
      color: Commons.Color.background
      Settings.SettingsPage {
        id: page
        width: parent.width
        settings: settings
        shell: root.shell
        overlayParent: over
      }
      Item { id: over; anchors.fill: parent }
    }
  }

  Process {
    running: true
    command: ["sh", "-c", 'mkdir -p "$1"; shift; while [ $# -gt 0 ]; do printf %s "$2" >"$HOME/$1"; shift 2; done', "answers", root.shots,
      "nova-power-lid", "sleep\n", "nova-input.preview", JSON.stringify(root.board)]
    onExited: root.next()
  }

  property int at: -1
  property int look: 0

  function next() {
    page.entry = null
    if (++at === scenes.length) {
      at = 0
      if (++look === looks.length) return test.done()
    }
    const scene = scenes[at]
    const now = looks[look]
    const name = scene.name + ", " + now.name
    if (at === 0) {
      colors.path = tree + "/themes/" + now.theme + "/colors.toml"
      Commons.Color.loadColors(colors.text())
      Commons.Color.shellValues = Object.assign({}, Commons.Color.shellValues, { "font.base-size": String(now.size) })
      stage.width = now.width
    }
    settings.read = scene.read || {}
    settings.unread = scene.unread || {}
    page.entry = entries.find(entry => entry.id === scene.page)
    const view = page.views[0]
    test.when(() => (scene.show && scene.page === "sound") || !scene.ready || scene.ready(view), name + " is read", () => {
      if (scene.show) scene.show(view)
      let was = ""
      let still = 0
      test.when(() => {
        stage.height = scene.over ? 620 * (now.size === 24 ? 1.25 : 1) : Math.max(200, Math.ceil(page.implicitHeight))
        const is = shape(stage)
        still = is === was ? still + 1 : 0
        was = is
        return still >= 3 && (!scene.ready || scene.ready(view)) && (!scene.then || scene.then(view))
      }, name + " is drawn", () => {
        test.same(wrongs(scene.over ? over : page, scene.long), [], name + ": every word has its place")
        stage.grabToImage(result => {
          test.same(result.saveToFile(shots + "/" + String(at + 1).padStart(2, "0") + "-" + scene.name + "-" + now.name + ".png"), true, name + ": a picture of it")
          Qt.callLater(next)
        })
      })
    })
  }
}
