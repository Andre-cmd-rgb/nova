import QtQuick
import Quickshell
import Quickshell.Io
import "Calculator.js" as Calculator

// qalc, one sum at a time, for the menu and the Calculator window: ask()
// works it out at once, or, while a sum is being worked out, keeps the one
// asked for to work out after it, the latest only (none, for the sum being
// worked out). answered() gives each sum asked its answer
// (Calculator.answer), null for none, once, with its number (round), which
// counts the sums started. A sum whose settings changed while it was worked
// out is worked out again, unless another waits. Plain
// arithmetic never comes here: the menu and the Calculator work it out
// themselves (Calculator.quick).
//
// While <active> (the menu or the Calculator window open), one qalc stays,
// started at the first sum asked, and answers each sum in well under a
// millisecond, where a qalc started for it takes some 30 ms. It reads a sum
// a line, and prints it again, its answer, a blank line and its prompt
// ("> "), which end what it printed for the sum (Calculator.sessionLines);
// before the first, it is told how to read a sum that reads two ways
// (Calculator.primer). It ends as <active> goes, and with the shell
// (Calculator.session). A sum it may not be asked (Calculator.piped),
// and every sum while not active, runs in a qalc of its own, as before.
//
// A sum the one that stays gives no answer to is worked out by a qalc of its
// own, as before one stayed, and what that answers is the sum's answer: one
// it printed another sum for, one it ended at, and one it took more than
// half a second at (it keeps no time limit, and would read the next sum as
// the Enter that stops it), when it is ended. The next sum starts another.
// A qalc of its own gives up after half a second (-time 500).
//
// qalc in English with a dot for decimals, whatever the locale, as sums are
// typed so; and with its settings and history in the runtime folder, gone at
// logout, rather than in the home (Calculator.environment).
Item {
  id: qalc

  // More of qalc's settings, as -set takes them ("angle deg").
  property var settings: []
  // Whether the qalc that stays may run.
  property bool active: false

  // The sums started, the one being worked out, the settings it was asked
  // with, whether it has its answer, and the one waiting.
  property int round: 0
  property string sum: ""
  property string askedWith: ""
  property bool said: true
  property string next: ""
  readonly property bool busy: !said

  signal answered(string sum, var answer, int round)

  onActiveChanged: if (!active) end()
  // Another setting is another qalc, and an answer worked out with the
  // setting before is none: the sum is worked out again (tell()).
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
      run.round = round
      run.printed = ""
      run.command = Calculator.command(sum, settings)
      run.running = true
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

  // The sum of <round>, which the qalc that stays gave no answer to, asked
  // of a qalc of its own, once; with the settings changed since, it is
  // asked again instead (tell()).
  function again(round) {
    if (round !== qalc.round || said || run.round === round) return
    if (askedWith !== JSON.stringify(settings)) return tell(round, null)
    run.round = round
    run.printed = ""
    run.command = Calculator.command(sum, settings)
    run.running = true
  }

  function start() {
    stay.priming = true
    stay.startedWith = askedWith
    stay.command = Calculator.session(settings)
    stay.running = true
  }

  // Ends the qalc that stays. Until it has, the sums go to a qalc of their
  // own.
  function end() {
    if (!stay.running || stay.ending) return
    stay.ending = true
    stay.running = false
  }

  // Half a second, as a qalc of its own keeps (-time 500); another half for
  // the sum that starts it, which takes some 30 ms.
  Timer {
    id: limit
    onTriggered: {
      qalc.end()
      qalc.again(stay.round)
    }
  }

  // The qalc that stays. What it prints for a sum ends at the blank line
  // and the prompt after its answer. A sum it does not print again first is
  // not the sum it answers: it is ended, and the sum goes to a qalc of its
  // own (again()). <round> is the sum written to it last, which its end, or
  // its being ended, sends there too.
  Process {
    id: stay
    property int round: 0
    property string startedWith: ""
    property bool ending: false
    property bool priming: false
    stdinEnabled: true
    environment: Calculator.sessionEnvironment(Quickshell.env("XDG_RUNTIME_DIR"))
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
    environment: Calculator.environment(Quickshell.env("XDG_RUNTIME_DIR"))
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
}
