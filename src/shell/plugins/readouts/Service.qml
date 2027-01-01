import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import "Readouts.js" as Readouts

// What the bar's CPU, Graphics and Memory readouts show, read for all of them at
// once. Each holds its part (hold, release); only the parts held are read, and none
// while the screen is locked or dark. Each new number has the bar and what is
// under it drawn again on every screen: on battery that is less often.
Item {
  id: root

  property var shell: null

  // The tests' and the pictures' (NOVA_PROC, NOVA_SYS) have a made-up tree.
  property string procRoot: Quickshell.env("NOVA_PROC") || "/proc"
  property string drmRoot: (Quickshell.env("NOVA_SYS") || "/sys") + "/class/drm"
  property int interval: PowerSource.battery ? 5000 : 2000

  readonly property string probe: decodeURIComponent(String(Qt.resolvedUrl("bin/drm-cards")).replace(/^file:\/\//, ""))

  property int cpuHolds: 0
  property int memoryHolds: 0
  property int gpuHolds: 0
  readonly property bool wanted: cpuHolds + memoryHolds + gpuHolds > 0

  property var lock: null
  readonly property bool paused: !!lock && (lock.locked === true || lock.darkened === true)
  readonly property bool sampling: wanted && !paused

  // Whole percentages, -1 until there is one.
  property int cpu: -1
  property int memory: -1
  property int graphics: -1
  property int memoryUsedKb: 0
  property int memoryTotalKb: 0
  property var card: null
  property var otherCards: []

  signal cardsRead()

  readonly property string memoryWords: Readouts.memoryWords(memoryTotalKb > 0 ? { usedKb: memoryUsedKb, totalKb: memoryTotalKb } : null)
  readonly property string graphicsWords: Readouts.graphicsWords(card, graphics, otherCards)

  property var cpuBefore: null
  property real gpuBefore: NaN
  property real gpuBeforeAt: 0

  function hold(part) {
    if (!lock && shell && typeof shell.serviceFor === "function") lock = shell.serviceFor("nova.lock")
    if (part === "cpu") cpuHolds++
    else if (part === "memory") memoryHolds++
    else if (part === "gpu") {
      if (gpuHolds++ === 0) refreshCards()
    }
  }

  function release(part) {
    if (part === "cpu" && cpuHolds > 0 && --cpuHolds === 0) { cpuBefore = null; cpu = -1 }
    else if (part === "memory" && memoryHolds > 0 && --memoryHolds === 0) memory = -1
    else if (part === "gpu" && gpuHolds > 0 && --gpuHolds === 0) { gpuBefore = NaN; graphics = -1 }
  }

  // Not on a timer: at the first readout, and when a tooltip is wanted.
  function refreshCards() {
    if (!cardsProc.running) cardsProc.running = true
  }

  function sample() {
    if (cpuHolds > 0) cpuFile.reload()
    if (memoryHolds > 0) memoryFile.reload()
    if (gpuHolds > 0 && card) gpuFile.reload()
  }

  // Set only when it differs; with no reading (-1) the last number stands.
  function takeCpu(text) {
    const now = Readouts.parseCpu(text)
    const percent = Readouts.cpuPercent(cpuBefore, now)
    cpuBefore = now
    if (percent >= 0 && percent !== cpu) cpu = percent
  }

  function takeMemory(text) {
    const now = Readouts.parseMemory(text)
    if (!now) return
    const percent = Readouts.memoryPercent(now)
    if (percent !== memory) memory = percent
    if (now.usedKb !== memoryUsedKb) memoryUsedKb = now.usedKb
    if (now.totalKb !== memoryTotalKb) memoryTotalKb = now.totalKb
  }

  function takeGpu(text) {
    const now = Readouts.number(text)
    const at = Date.now()
    const percent = Readouts.gpuPercent(card ? card.kind : "", gpuBefore, now, at - gpuBeforeAt)
    gpuBefore = now
    gpuBeforeAt = at
    if (percent >= 0 && percent !== graphics) graphics = percent
  }

  function takeCards(text) {
    const cards = Readouts.parseCards(text)
    const chosen = Readouts.chooseCard(cards)
    if (!chosen !== !card || (chosen && chosen.file !== card.file)) {
      gpuBefore = NaN
      graphics = -1
      card = chosen
    }
    otherCards = Readouts.otherCards(cards, chosen)
    cardsRead()
  }

  // The first reading after a pause only starts a new measure.
  onSamplingChanged: {
    cpuBefore = null
    gpuBefore = NaN
  }

  Timer {
    interval: root.interval
    running: root.sampling
    repeat: true
    triggeredOnStart: true
    onTriggered: root.sample()
  }

  FileView {
    id: cpuFile
    path: root.cpuHolds > 0 ? root.procRoot + "/stat" : ""
    printErrors: false
    onLoaded: root.takeCpu(text())
  }

  FileView {
    id: memoryFile
    path: root.memoryHolds > 0 ? root.procRoot + "/meminfo" : ""
    printErrors: false
    onLoaded: root.takeMemory(text())
  }

  FileView {
    id: gpuFile
    path: root.gpuHolds > 0 && root.card ? root.card.file : ""
    printErrors: false
    onLoaded: root.takeGpu(text())
  }

  Process {
    id: cardsProc
    command: [root.probe, root.drmRoot]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: root.takeCards(text)
    }
  }
}
