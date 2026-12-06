import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import "../calculator" as Calc
import "../calculator/Calculator.js" as Calculator
import "MenuModel.js" as MenuModel
import "../../Commons/PowerMode.js" as PowerMode

// Where the menu's items come from: Nova's menu.jsonc with the user's laid
// over it, each read again when it changes; the apps of the shell's
// library and the rows of the two bash providers, added to a menu as it is
// first shown or searched; the answers of every when: and checked:; and the
// answer to a sum typed, plain arithmetic's worked out here
// (Calculator.quick), the rest qalc's.
//
// The providers and the guards run in plain bash, with the shell's environment,
// which is the session's: uwsm read /etc/profile and ~/.profile as the session
// started, and nova-session-profile added what the login shell sets
// (~/.bash_profile). A login shell would read them again at every opening (and
// run what they start, debuginfod's finds among them); a change to them is
// here from the next login, and at once for an action, which runs in a login
// shell (Util.execDetached).
Item {
  id: source

  // The shell's AppLibrary, once the shell has set it.
  required property var apps
  // The shell, once it has set it: its services answer the guards about
  // its own state.
  property var shell: null
  // Whether the menu is open: qalc stays for its sums meanwhile (Qalc.qml).
  property bool open: false

  // The catalog (MenuModel.js): none, and not ready, until a file is read.
  property var catalog: MenuModel.catalogFrom([])
  property bool ready: false
  property var answers: MenuModel.noAnswers()

  // The menu files were read again, and the catalog made anew without the
  // rows the providers had added.
  signal reread()
  // Rows came or answers changed.
  signal updated()
  // A provider's rows came.
  signal providerDone()

  function reload() {
    shippedFile.reload()
    userFile.reload()
  }

  // ------------------------------------------------------------ the files

  property var shipped: new Map()
  property var mine: new Map()

  WatchedFile {
    id: shippedFile
    path: Quickshell.env("NOVA_PATH") + "/default/menu.jsonc"
    onLoaded: {
      source.shipped = MenuModel.readMenuFile(text())
      source.rebuild()
    }
  }

  WatchedFile {
    id: userFile
    path: Quickshell.env("HOME") + "/.config/nova/menu.jsonc"
    onLoaded: {
      source.mine = MenuModel.readMenuFile(text())
      source.rebuild()
    }
    onLoadFailed: {
      source.mine = new Map()
      source.rebuild()
    }
  }

  // A provider still running for the catalog before is not heard: its
  // generation is gone.
  property int generation: 0

  function rebuild() {
    generation += 1
    filled = new Set()
    waiting = []
    catalog = MenuModel.catalogOf(shipped, mine)
    ready = true
    askGuards()
    reread()
  }

  // -------------------------------------------------------- the providers

  // The menus filled since the catalog was made, by id, and those waiting
  // for the provider running.
  property var filled: new Set()
  property var waiting: []

  // The bash providers: what lists the values, what prints the one set
  // now, and what sets one, and the words a value is shown in where they
  // are not the value itself (a power mode, which PowerMode.js names for
  // every place that shows one); a volatile one runs again each time its
  // menu is entered, so that a font installed since shows. "apps" is the
  // app library; a provider of any other name fills nothing.
  readonly property var providers: new Map([
    ["fonts", { list: "nova-font-list", now: "nova-font-current", set: "nova-font-set", glyph: "", volatile: true, label: null }],
    ["power-profiles", { list: "nova-power-profile list", now: "nova-power-profile get", set: "nova-power-profile set", glyph: "󰐋", volatile: false, label: PowerMode.name }]
  ])

  // Fills the menu <id> from its provider, once for this catalog: the apps
  // at once, a bash provider after the one running.
  function fill(id) {
    const menu = catalog.items.get(id)
    if (!menu || !menu.provider || filled.has(id)) return
    if (menu.provider === "apps") {
      filled.add(id)
      addApps()
    } else if (providers.has(menu.provider)) {
      if (!lister.running) start(id)
      else if (!waiting.includes(id)) waiting.push(id)
    }
  }

  // A menu entered runs its volatile provider again: the last pick may
  // have changed what it lists. A search does not, or each key would.
  function refill(id) {
    const menu = catalog.items.get(id)
    const kind = menu ? providers.get(menu.provider) : null
    if (kind && kind.volatile) filled.delete(id)
    fill(id)
  }

  // Every provider a search of the menu <menuId> reaches: its own and those
  // of the menus under it, or all of them from the root.
  function fillUnder(menuId) {
    const top = catalog.items.has(menuId) ? menuId : "root"
    for (const item of catalog.items.values()) {
      if (item.provider && (top === "root" || item.id === top || MenuModel.above(catalog, item).includes(top))) fill(item.id)
    }
  }

  function start(id) {
    const kind = providers.get(catalog.items.get(id).provider)
    filled.add(id)
    lister.menuId = id
    lister.kind = kind
    lister.generation = generation
    lister.printed = ""
    // The value set now on the first line, then the values.
    lister.command = ["bash", "-c", "now=$(" + kind.now + " 2>/dev/null); printf '%s\\n' \"${now//$'\\n'/ }\"; " + kind.list + " 2>/dev/null"]
    lister.running = true
  }

  function startWaiting() {
    if (lister.running) return
    while (waiting.length > 0) {
      const id = waiting.shift()
      if (filled.has(id) || !catalog.items.has(id)) continue
      start(id)
      return
    }
  }

  Process {
    id: lister
    property string menuId: ""
    property var kind: null
    property int generation: 0
    property string printed: ""
    stdout: SplitParser {
      onRead: line => lister.printed += line + "\n"
    }
    onExited: {
      if (lister.generation === source.generation) {
        const set = lister.kind.set
        const rows = MenuModel.providerItems(lister.menuId, lister.printed, lister.kind.glyph, value => set + " " + Util.shellQuote(value), lister.kind.label)
        source.catalog = MenuModel.withFilled(source.catalog, lister.menuId, rows)
        source.updated()
        source.providerDone()
      }
      source.startWaiting()
    }
  }

  function addApps() {
    if (!apps) return
    catalog = MenuModel.withApps(catalog, MenuModel.appItems(apps))
    updated()
  }

  Connections {
    target: source.apps
    function onAppsChanged() {
      if (source.filled.has("apps")) source.addApps()
    }
  }

  // ------------------------------------------------- when: and checked:

  // Asked each time the catalog is made and the menu opens. The guards
  // about the shell's own state, and the when: of an entry marked once that
  // has been asked already, are answered at once (MenuModel.knownAnswers);
  // the rest run as one bash script, and the menu shows their last answers
  // until the new ones come. A run's command cannot change while it runs,
  // and its output is the only answer for its rows: one asked for meanwhile
  // waits for it to end.
  property bool askAgain: false
  // The answers given at once to the run under way, laid over what it says.
  property var known: MenuModel.noAnswers()
  // The when: of each entry marked once, by the guard, as its first run
  // answered it: what the computer is does not change while the shell runs.
  property var kept: new Map()

  // The shell's own state, as the guards SHELL_ANSWERS lists ask it; null
  // for what it does not know just now (its service switched off, its state
  // or the config not read yet), which bash is asked instead. Screen Time's
  // answer is whether its service runs, as the plugin switched on is what
  // `nova-screentime enabled` asks. Whether a screen recording runs is the
  // bar's recording indicator's answer while it is on the bar and has
  // looked: it looks as it comes, as nova-capture-screenrecording starts
  // and stops one, and every few seconds while one runs.
  function shellFacts() {
    const service = id => shell && typeof shell.serviceFor === "function" ? shell.serviceFor(id) : null
    const notifications = service("nova.notifications")
    const idle = service("nova.idle")
    // The bar's recording indicator's look (RecorderSearch.qml): what it
    // lights is what the menu says, its Stop Recording row.
    const recorder = service("nova.indicators")
    const bar = shell && shell.barConfig
    // The config in effect has its defaults' bar before shell.json is read.
    const configRead = !!shell && !!shell.shellJson && shell.shellJson.ready === true
    return {
      doNotDisturb: notifications ? notifications.doNotDisturb === true : null,
      caffeine: idle && idle.switchRead === true ? idle.caffeine === true : null,
      screenTime: shell ? service("nova.screentime") !== null : null,
      transparentBar: configRead ? !!bar && bar.transparent === true : null,
      recording: recorder && recorder.wanted === true && recorder.looked === true ? recorder.found === true : null
    }
  }

  function askGuards() {
    if (guards.running) {
      askAgain = true
      return
    }
    askAgain = false
    known = MenuModel.knownAnswers(catalog, shellFacts(), kept)
    const script = MenuModel.guardScript(catalog, known)
    if (!script) {
      answers = MenuModel.withKnown(MenuModel.noAnswers(), known)
      updated()
      return
    }
    // The answers given at once are shown at once; the rest, the last ones,
    // until the run's.
    answers = MenuModel.withKnown(answers, known)
    updated()
    guards.printed = ""
    guards.asked = catalog
    guards.command = ["bash", "-c", script]
    guards.running = true
  }

  Process {
    id: guards
    property string printed: ""
    // The catalog the run asks about, whose entries marked once it keeps.
    property var asked: null
    stdout: SplitParser {
      onRead: line => guards.printed += line + "\n"
    }
    // A run killed part way has answered only the rows it reached, and a
    // row with no answer shows: the last whole answers stand. A signal
    // leaves the exit code at 0, and the status tells.
    onExited: function(code, status) {
      if (code === 0 && status === 0) {
        const heard = MenuModel.readAnswers(guards.printed)
        source.kept = MenuModel.keptOnce(guards.asked, heard, source.kept)
        source.answers = MenuModel.withKnown(heard, source.known)
        source.updated()
      }
      // The run that waited, a turn later, once this one has settled.
      if (source.askAgain) Qt.callLater(source.askGuards)
    }
  }

  // --------------------------------------------------------------- answers

  // The sum the search is ("" for none: Calculator.js); the answers to the
  // sums typed since the search became one, { sum: answer }, an answer
  // being { label, copy }, or null for none; and the answer shown last.
  property string sum: ""
  property var worked: ({})
  property var shown: null
  // A sum asked and not answered yet.
  readonly property bool calculating: sum !== "" && !worked.hasOwnProperty(sum)

  // The answer to <query>: plain arithmetic's at once, worked out here
  // (Calculator.quick), as qalc would answer it; the rest qalc's, in a
  // millisecond or so from the qalc that stays while the menu is open. One
  // asked for while qalc works another out waits for it, and only the latest
  // waits. Nothing is worked out for a search that is not a sum, as an
  // app's name is not, and a search that stops being one drops the answers.
  function calculate(query) {
    const next = Calculator.expression(query)
    if (next === sum) return
    // A search that becomes a sum reads the Calculator's unit again: the file
    // is not watched until it is there.
    if (!sum && next) angleFile.reload()
    sum = next
    calculator.drop()
    if (!sum) {
      worked = {}
      shown = null
    } else {
      work()
    }
  }

  // The sum's answer, known already, worked out here, or asked of qalc.
  function work() {
    if (!worked.hasOwnProperty(sum)) {
      const found = Calculator.quick(sum)
      if (found === undefined) return calculator.ask(sum)
      const next = Object.assign({}, worked)
      next[sum] = found
      worked = next
    }
    shown = worked[sum]
  }

  // The answer while <query> is the sum. While a sum typed since is worked
  // out, the one shown stays, so that the row does not blink at each key;
  // Return waits for the new one (Menu.qml).
  function answerFor(query) {
    if (!sum || Calculator.expression(query) !== sum) return null
    return worked.hasOwnProperty(sum) ? worked[sum] : shown
  }

  // An answer that comes once the search is no longer a sum is dropped.
  function settle(sum, found) {
    if (!sum || !source.sum || worked.hasOwnProperty(sum)) return
    const next = Object.assign({}, worked)
    next[sum] = found || null
    worked = next
    if (sum === source.sum) shown = next[sum]
    updated()
  }

  // Angles in the Calculator's unit, which its window keeps (Deg, unless it
  // was turned to Rad): sin(30) is the same here and there, as Ctrl+Return
  // opens it there. Answers in the other unit go when it is turned. The file
  // is read again when it changes, and as a search becomes a sum.
  property string angle: "deg"
  onAngleChanged: {
    worked = {}
    if (sum) {
      calculator.drop()
      work()
    }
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
    onAnswered: (sum, found) => source.settle(sum, found)
  }
}
