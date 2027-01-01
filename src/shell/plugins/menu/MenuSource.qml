import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import "../calculator" as Calc
import "../calculator/Calculator.js" as Calculator
import "MenuModel.js" as MenuModel

// Where the menu's rows come from: Nova's menu.jsonc with the user's laid over
// it, the apps, the power modes, the answers of every when: and checked:, what
// was picked before, the files of the home folder, and the answer to a sum.
Item {
  id: source

  // The apps (MenuApps.qml), and the shell, whose services know some answers.
  required property var apps
  property var shell: null
  property bool open: false

  // Something a list may show changed.
  signal updated()

  onOpenChanged: if (!open) {
    search("")
    finder.running = false
  }

  // <text> is worked out where it is a sum; for anything else files are
  // looked for too ("" for neither).
  function search(text) {
    query = text
    calculate(text)
    seek()
  }

  property string query: ""

  // The files found last stay while it is seen whether this is a sum.
  function seek() {
    if (!calculating) find(isSum ? "" : query)
  }

  // ------------------------------------------------------------ the catalog

  property var shipped: null
  property string pages: ""
  property var mine: null
  readonly property bool ready: shipped !== null && mine !== null
  readonly property var catalog: MenuModel.catalogOf(MenuModel.withPages(shipped || new Map(), pages), mine,
    MenuModel.appItems(apps ? apps.apps : []).concat(MenuModel.modeItems(PowerModes.names, PowerModes.active, PowerModes.name, PowerModes.icon)))
  onCatalogChanged: updated()
  // Whether the apps are still to be read, as the shell starts. Said once
  // what goes by it is known too, or the menu would wait on for apps read.
  readonly property bool unread: !!apps && apps.unread === true
  onUnreadChanged: Qt.callLater(updated)

  WatchedFile {
    path: Quickshell.env("NOVA_PATH") + "/default/menu.jsonc"
    onLoaded: {
      source.shipped = MenuModel.readMenuFile(text())
      source.askGuards()
    }
    onLoadFailed: source.shipped = new Map()
  }

  FileView {
    path: Quickshell.env("NOVA_PATH") + "/shell/plugins/settings/pages.json"
    printErrors: false
    onLoaded: {
      source.pages = text()
      source.askGuards()
    }
  }

  WatchedFile {
    path: Quickshell.env("HOME") + "/.config/nova/menu.jsonc"
    onLoaded: {
      source.mine = MenuModel.readMenuFile(text())
      source.askGuards()
    }
    onLoadFailed: source.mine = new Map()
  }

  // The power modes are read well before the menu first opens, and not while
  // the shell starts.
  Timer {
    interval: 3000
    running: true
    onTriggered: PowerModes.hold(source)
  }

  // ------------------------------------------------------- what is learned

  property var memory: MenuModel.readMemory("")

  FileView {
    id: memoryFile
    path: Commons.Color.stateHome + "/nova/menu-use.json"
    atomicWrites: true
    printErrors: false
    onLoaded: source.memory = MenuModel.readMemory(text())
  }

  // The item <id> was picked for the search <query>.
  function learn(query, id) {
    memory = MenuModel.remembered(memory, query, id, Date.now())
    memoryFile.setText(MenuModel.writtenMemory(memory))
  }

  // ------------------------------------------------- when: and checked:

  // Asked as a menu file is read and each time the menu opens. What the shell
  // knows itself is answered at once, the rest by one bash script; until it
  // ends the last answers stand.
  property var answers: MenuModel.noAnswers()
  property var known: MenuModel.noAnswers()
  property var kept: new Map()

  // The facts an entry may name (fact:), null for what is not known yet.
  function facts() {
    const service = id => shell && shell.serviceFor ? shell.serviceFor(id) : null
    const notifications = service("nova.notifications")
    const idle = service("nova.idle")
    const light = service("nova.nightlight")
    return {
      doNotDisturb: notifications ? notifications.doNotDisturb === true : null,
      caffeine: idle && idle.switchRead === true ? idle.caffeine === true : null,
      nightLight: light ? light.enabled === true : null,
      transparentBar: shell && shell.shellJson && shell.shellJson.ready === true ? !!shell.barConfig && shell.barConfig.transparent === true : null
    }
  }

  function askGuards() {
    if (!ready) return
    if (guards.running) {
      guards.again = true
      return
    }
    known = MenuModel.knownAnswers(catalog, facts(), kept)
    answers = MenuModel.withKnown(answers, known)
    updated()
    const script = MenuModel.guardScript(catalog, known)
    if (!script) return
    guards.command = ["bash", "-c", script]
    start.restart()
  }

  // Once the menu that asks is on the screen: starting a program takes the
  // shell a few milliseconds.
  Timer {
    id: start
    interval: 50
    onTriggered: guards.running = true
  }

  Process {
    id: guards
    property bool again: false
    stdout: StdioCollector {}
    // One that was killed has answered only some rows: the last answers stand.
    onExited: (code, status) => {
      if (code === 0 && status === 0) {
        const heard = MenuModel.readAnswers(stdout.text)
        source.kept = MenuModel.keptOnce(source.catalog, heard, source.kept)
        source.answers = MenuModel.withKnown(heard, source.known)
        source.updated()
      }
      if (again) Qt.callLater(source.askGuards)
      again = false
    }
  }

  // -------------------------------------------------------------- windows

  // The windows open now, to be found by name from any workspace. Not the
  // shell's own: what opens one in the menu brings it here.
  function windows() {
    if (!Quickshell.env("HYPRLAND_INSTANCE_SIGNATURE")) return []
    return MenuModel.windowItems(Hyprland.toplevels.values.filter(window => window.wayland && window.title && window.wayland.appId !== "org.quickshell").map(window => {
      const name = window.wayland.appId
      const entry = DesktopEntries.heuristicLookup(name)
      const app = (apps ? apps.apps : []).find(app => app.id === (entry ? entry.id : name))
      const desk = window.workspace ? window.workspace.name : ""
      return { address: window.address, title: window.title, app: app ? app.name : name, icon: app ? app.icon : "",
        place: desk.startsWith("special") ? "the scratchpad" : "workspace " + desk }
    }))
  }

  // ---------------------------------------------------------------- files

  // The files found last, for the search <found>, and the search asked now
  // (none under three letters). nova-app-library reads the home folder once
  // something is asked, and ends with the menu. Until it has read all of it,
  // which a slow disk makes long (<reading>), <files> are those so far.
  property var files: []
  property string found: ""
  property string sought: ""
  property bool reading: false
  readonly property bool seeking: sought !== "" && found !== sought

  function find(query) {
    const text = query.trim().replace(/\s+/g, " ")
    const next = text.length >= 3 ? text : ""
    if (next === sought) return
    // Where nothing was found, nothing is for more letters.
    const none = found !== "" && files.length === 0 && next.startsWith(found)
    sought = next
    if (none) {
      ask.stop()
      found = next
    } else if (next) {
      ask.restart()
    } else {
      ask.stop()
      files = []
      found = ""
      reading = false
    }
  }

  // Asked at the first pause in the typing.
  Timer {
    id: ask
    interval: 100
    onTriggered: {
      if (finder.running) finder.write(source.sought + "\n")
      else finder.running = true
    }
  }

  Process {
    id: finder
    command: [source.apps ? source.apps.scanner : "", "files"]
    stdinEnabled: true
    onStarted: write(source.sought + "\n")
    stdout: SplitParser {
      onRead: line => {
        const answer = JSON.parse(line)
        if (answer.query !== source.sought) return
        const same = !answer.done && source.reading && JSON.stringify(answer.files) === JSON.stringify(source.files)
        source.files = answer.files
        source.found = answer.done ? answer.query : ""
        source.reading = !answer.done
        if (!same) source.updated()
      }
    }
    onExited: {
      source.found = source.sought
      source.reading = false
      source.updated()
    }
  }

  // ----------------------------------------------------------------- sums

  // The sum the search is ("" for none: Calculator.js); the answers to those
  // typed since it became one, { sum: { label, copy } or null }; and the one
  // shown last, which stays while the next is worked out, so that the row does
  // not blink at each key.
  property string sum: ""
  property var worked: ({})
  property var shown: null
  readonly property bool calculating: sum !== "" && !worked.hasOwnProperty(sum)
  // One without an answer is a sum still being typed ("12 *"); but with a
  // letter in it, it is none ("covid-19").
  readonly property bool isSum: sum !== "" && !(worked[sum] === null && sum.toLowerCase() !== sum.toUpperCase())

  function calculate(query) {
    const next = Calculator.expression(query)
    if (next === sum) return
    if (!sum && next) angleFile.reload()
    sum = next
    calculator.drop()
    if (sum) {
      work()
    } else {
      worked = {}
      shown = null
    }
  }

  // Plain arithmetic is worked out here, as qalc would answer it; the rest
  // by the qalc that stays while the menu is open.
  function work() {
    if (!worked.hasOwnProperty(sum)) {
      const quick = Calculator.quick(sum)
      if (quick === undefined) return calculator.ask(sum)
      keep(sum, quick)
    }
    shown = worked[sum]
  }

  function keep(sum, answer) {
    const next = Object.assign({}, worked)
    next[sum] = answer
    worked = next
  }

  function answerFor(query) {
    return sum && Calculator.expression(query) === sum ? shown : null
  }

  // Angles are in the unit of the Calculator's window, where Ctrl+Return
  // opens the sum.
  property string angle: "deg"
  onAngleChanged: {
    worked = {}
    calculator.drop()
    if (sum) work()
  }

  WatchedFile {
    id: angleFile
    path: Commons.Color.stateHome + "/nova/calculator.json"
    onLoaded: {
      let kept = null
      try { kept = JSON.parse(text()) } catch (e) {}
      source.angle = kept && kept.angle === "rad" ? "rad" : "deg"
    }
    onLoadFailed: source.angle = "deg"
  }

  Calc.Qalc {
    id: calculator
    active: source.open
    settings: ["angle " + source.angle]
    onAnswered: (sum, answer) => {
      if (!source.sum || source.worked.hasOwnProperty(sum)) return
      source.keep(sum, answer || null)
      if (sum === source.sum) {
        source.shown = answer || null
        source.seek()
      }
      source.updated()
    }
  }
}
