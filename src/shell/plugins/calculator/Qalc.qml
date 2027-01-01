import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons as Commons
import "Calculator.js" as Calculator

// qalc, one sum at a time, for the menu and the Calculator window: ask()
// works it out at once or, while another is worked out, after it, the latest
// asked only. answered() gives each sum its answer (Calculator.answer), null
// for none, once, with its number (round), which counts the sums started.
//
// While <active> (the menu or the window open), one qalc stays, which answers
// in well under a millisecond where starting one takes some 30. It reads a
// sum a line, and prints it again, its answer and its prompt. What it may not
// be asked (Calculator.piped), and what it gives no answer to, goes to a qalc
// of its own: a sum it read otherwise, one it ended at, and one it took half
// a second at, as it keeps no time limit itself.
//
// A sum about money goes there too, with the rates `nova-calculator --rates`
// keeps, which fetches them first when they are old.
Item {
  id: qalc

  // More of qalc's settings, as -set takes them ("angle deg").
  property var settings: []
  // Whether the qalc that stays may run.
  property bool active: false
  // The day of the rates money was last worked out at: "2027-01-01".
  readonly property alias ratesDay: rates.day

  // The sums started, the one being worked out, the settings it was asked
  // with, whether it has its answer, and the one waiting.
  property int round: 0
  property string sum: ""
  property string askedWith: ""
  property bool said: true
  property string next: ""
  readonly property bool busy: !said

  readonly property string scratch: Quickshell.env("XDG_RUNTIME_DIR") + "/nova/calculator"

  signal answered(string sum, var answer, int round)

  onActiveChanged: if (!active) end()
  // Another setting is another qalc; the sum is worked out again (tell()).
  onSettingsChanged: end()

  function ask(sum) {
    const settled = JSON.stringify(settings)
    if (busy) {
      next = sum === qalc.sum && askedWith === settled ? "" : sum
      return
    }
    next = ""
    qalc.sum = sum
    askedWith = settled
    round += 1
    said = false
    if (stay.running && stay.startedWith !== settled) end()
    if (active && !stay.ending && Calculator.piped(sum)) {
      stay.round = round
      limit.interval = stay.running ? 500 : 1000
      limit.restart()
      if (stay.running) stay.write(sum + "\n")
      else start()
    } else {
      alone()
    }
  }

  // The sum waiting is not worked out.
  function drop() {
    next = ""
  }

  // The answer to the sum of <round>, unless it has had one; then the sum
  // that waited, a turn later.
  function tell(round, found) {
    if (round !== qalc.round || said) return
    said = true
    limit.stop()
    if (askedWith === JSON.stringify(settings)) answered(sum, found, round)
    else if (!next) next = sum
    Qt.callLater(askWaiting)
  }

  function askWaiting() {
    if (next && !busy) ask(next)
  }

  // The sum in a qalc of its own.
  function alone() {
    const money = Calculator.money(sum)
    run.round = round
    run.printed = ""
    run.command = Calculator.command(sum, settings)
    run.environment = Calculator.environment(money ? Commons.Color.stateHome + "/nova/exchange-rates" : scratch)
    if (money && Date.now() - rates.asked > 3600000) rates.running = true
    else run.running = true
  }

  // The sum of <round>, which the qalc that stays gave no answer to, in one
  // of its own, once.
  function again(round) {
    if (round !== qalc.round || said || run.round === round) return
    if (askedWith !== JSON.stringify(settings)) tell(round, null)
    else alone()
  }

  function start() {
    stay.priming = true
    stay.startedWith = askedWith
    stay.command = Calculator.session(settings)
    stay.running = true
  }

  function end() {
    if (!stay.running || stay.ending) return
    stay.ending = true
    stay.running = false
  }

  Timer {
    id: limit
    onTriggered: {
      qalc.end()
      qalc.again(stay.round)
    }
  }

  // The qalc that stays; <round> is the sum written to it last.
  Process {
    id: stay
    property int round: 0
    property string startedWith: ""
    property bool ending: false
    property bool priming: false
    stdinEnabled: true
    environment: Calculator.sessionEnvironment(qalc.scratch)
    stdout: SplitParser {
      splitMarker: "\n\n> "
      onRead: data => stay.heard(data)
    }
    onStarted: {
      write(Calculator.primer())
      if (qalc.round === round && !qalc.said) write(qalc.sum + "\n")
    }
    onExited: {
      ending = false
      qalc.again(round)
    }

    function heard(data) {
      if (ending) return
      if (priming) {
        priming = !Calculator.primed(data)
        return
      }
      const lines = Calculator.sessionLines(data, qalc.sum)
      if (lines === null || round !== qalc.round) {
        qalc.end()
        qalc.again(round)
      } else {
        qalc.tell(round, Calculator.answer(lines, qalc.sum))
      }
    }
  }

  // A qalc of its own, for one sum.
  Process {
    id: run
    property int round: 0
    property string printed: ""
    stdout: SplitParser {
      onRead: line => run.printed += line + "\n"
    }
    onExited: function(code, status) {
      qalc.tell(run.round, code === 0 && status === 0 ? Calculator.answer(run.printed, qalc.sum) : null)
    }
    // One that never started (no qalc) answers nothing, a turn later, once
    // an exit has had its say.
    onRunningChanged: if (!running) {
      const round = run.round
      Qt.callLater(() => qalc.tell(round, null))
    }
  }

  // The rates, seen to before the first sum about money in an hour.
  Process {
    id: rates
    property real asked: 0
    property string day: ""
    command: ["nova-calculator", "--rates"]
    stdout: SplitParser {
      onRead: line => rates.day = line
    }
    onRunningChanged: if (!running) {
      asked = Date.now()
      run.running = true
    }
  }
}
