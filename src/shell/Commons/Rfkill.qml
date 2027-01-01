pragma Singleton
import QtQuick
import Quickshell.Io

// The radios' switches as `rfkill event` says them: a line for each as it starts,
// then one at each change ("idx 0 type 2 op 2 soft 1 hard 0"). One watch for the
// whole shell, while something holds it; it sleeps between changes.
QtObject {
  id: rfkill

  // The kernel's types of switch.
  readonly property int bluetooth: 2
  readonly property int wwan: 5

  // { idx: { type, soft, hard } }, a new object at each change.
  property var switches: ({})
  // { idx, type, op, soft, hard }: op 0, 2 or 3 for one come or changed, 1 for one
  // gone.
  signal heard(var change)

  // Let go a turn later, so that a bar built again does not restart the watch.
  property int holds: 0

  function hold() {
    holds++
    keep()
  }

  function release() {
    Qt.callLater(function () {
      if (rfkill.holds > 0) rfkill.holds--
      rfkill.keep()
    })
  }

  // { idx: blocked } for the switches of <type>.
  function blocked(type) {
    const found = {}
    for (const idx in switches) {
      const one = switches[idx]
      if (one.type === type) found[idx] = one.soft || one.hard
    }
    return found
  }

  // As the watch says them when it starts, for one that listens from later on.
  function lines() {
    return Object.keys(switches).map(idx => "idx " + idx + " type " + switches[idx].type + " op 0 soft "
      + (switches[idx].soft ? 1 : 0) + " hard " + (switches[idx].hard ? 1 : 0))
  }

  function take(line) {
    const found = /idx (\d+) type (\d+) op (\d+) soft (\d+) hard (\d+)/.exec(String(line))
    if (!found) return
    const change = { idx: found[1], type: Number(found[2]), op: Number(found[3]), soft: found[4] === "1", hard: found[5] === "1" }
    const next = Object.assign({}, switches)
    if (change.op === 1) delete next[change.idx]
    else next[change.idx] = { type: change.type, soft: change.soft, hard: change.hard }
    switches = next
    heard(change)
  }

  // Whether the watch was last asked to run, which its running lags behind: one
  // asked to stop runs on until it has ended, and a hold meanwhile must still ask
  // for it. <stopping> until that one has ended, as its end is no failure.
  property bool asked: false
  property bool stopping: false
  property double since: 0

  // One that ends by itself while held is started again after a wait.
  function keep() {
    const want = holds > 0
    if (!want) backoff.reset()
    else if (backoff.running) return
    if (want === asked && (!want || watch.running)) return
    if (!want && watch.running) stopping = true
    asked = want
    watch.running = want
  }

  property Backoff backoff: Backoff {
    onTriggered: rfkill.keep()
  }

  property Process watch: Process {
    command: ["rfkill", "event"]
    stdout: SplitParser {
      onRead: line => rfkill.take(line)
    }
    // Stopped, it knows nothing until it starts again and says them all.
    onRunningChanged: {
      if (running) {
        rfkill.since = Date.now()
        return
      }
      rfkill.switches = ({})
      if (rfkill.stopping) {
        rfkill.stopping = false
        return
      }
      if (!rfkill.asked) return
      rfkill.asked = false
      rfkill.backoff.failed(rfkill.since)
    }
  }
}
