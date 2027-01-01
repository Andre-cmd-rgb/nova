// platform: wayland
// warns: QWaylandTextInputv3
// stub: bin/qalc qalc
// stub: bin/nova-power-profile nova-power-profile
// stub: bin/wl-copy record
import QtQuick
import Quickshell
import Quickshell.Io
import "plugins/menu"
import "plugins/calculator/Calculator.js" as Calculator
import "plugins/menu/MenuModel.js" as MenuModel

// Sums and conversions in the menu's search: how they are put the way qalc reads
// them and its answers read back; then the menu with a stand-in qalc. Plain
// arithmetic is answered as it is typed, without qalc; the rest by one qalc that
// stays while the menu is open, ended with a sum it takes too long at or answers
// another sum for. The answer is the first row, with the cursor on it, the one
// before kept while the next is worked out; Return copies it, with a plain
// minus, and Ctrl+Return opens it in the Calculator.
ShellRoot {
  id: test

  readonly property string home: Quickshell.env("HOME")

  function check(ok, what) { console.log((ok ? "ok   " : "FAIL ") + what) }

  Component {
    id: made
    Menu {}
  }
  property Item stage: Item {}
  property var summoned: []
  property var menu: null

  FileView { id: callsFile; path: test.home + "/stub-calls"; blockAllReads: true; printErrors: false }
  FileView { id: runsFile; path: test.home + "/qalc-calls"; blockAllReads: true; printErrors: false }
  FileView { id: startsFile; path: test.home + "/qalc-starts"; blockAllReads: true; printErrors: false }
  FileView { id: procFile; blockAllReads: true; printErrors: false }
  function lines(file) {
    file.reload()
    return file.text().trim().split("\n").filter(Boolean)
  }
  function copies() { return lines(callsFile).filter(line => line.startsWith("wl-copy")) }

  function answers() { return menu.rows.filter(row => row.kind === "answer").length }

  // Whether process <pid> runs: it is there, and not a zombie.
  function runs(pid) {
    procFile.path = "/proc/" + pid + "/stat"
    procFile.reload()
    const stat = procFile.text()
    return stat !== "" && !/\) Z /.test(stat)
  }

  // <next> once <ready> holds, looked at every 50 ms for up to 5 s.
  function when(ready, next, what) {
    waiter.ready = ready
    waiter.next = next
    waiter.what = what
    waiter.tries = 0
    waiter.restart()
  }

  Timer {
    id: waiter
    property var ready: null
    property var next: null
    property string what: ""
    property int tries: 0
    interval: 50
    repeat: true
    onTriggered: {
      if (ready()) {
        stop()
        next()
      } else if (++tries > 100) {
        stop()
        test.check(false, what)
        test.finish()
      }
    }
  }

  function finish() {
    console.log("DONE")
    Qt.quit()
  }

  // A turn later: Quickshell takes Qt.quit() only once the shell is up.
  Component.onCompleted: Qt.callLater(sums)

  function sums() {
    const asked = {
      "2*(3+4)": "2*(3+4)", "15% of 80": "15% × 80", "50 % of 200": "50 % × 200",
      "5 km in miles": "5 km to -miles", "10 kg to lb": "10 kg to -lb", "12 in to cm": "12 in to -cm",
      "60 mph in km/h": "60 mph to -km/h", "72 f in c": "72 °F to -°C", "72°F to °C": "72 °F to -°C",
      "300 k to c": "300 K to -°C", "-40 C IN F": "-40 °C to -°F","255 to hex": "255 to hex",
      "2 x 3": "2 × 3", "  2+2 = ": "2+2", "-5 - 2": "-5 - 2", "sqrt(2)": "sqrt(2)", "100 usd to eur": "100 usd to -eur"
    }
    const wrong = Object.keys(asked).filter(query => Calculator.expression(query) !== asked[query])
    check(wrong.length === 0, "sums and conversions are put qalc's way: in for to, one unit, the scales' letters, % of, x (" + wrong.map(query => query + " → " + Calculator.expression(query)).join("; ") + ")")
    const words = ["firefox", "2024", "3.5", "1,000", "report 2024", "IMG_2024.jpg", "2024-11-17 notes", "~/notes 2",
      "ms 2024", "notes in 2024", "5g", "what's 2+2?", "pi"]
    const taken = words.filter(query => Calculator.expression(query) !== "")
    check(taken.length === 0, "a word, a number alone, a file's name, a date or a path is no sum (" + taken.join("; ") + ")")
    const words2 = Calculator.command("-5 - 2")
    check(words2[words2.length - 1] === " -5 - 2" && Calculator.command("2+2").slice(0, 5).join(" ") === "qalc -defaults -nocurrencies -set limimpl 1"
      && Calculator.command("2+2").indexOf("-time") > 0, "qalc runs with its own settings, no currencies, unknown words as errors, a time limit, and a minus that is no option")

    const read = (printed, expression) => {
      const found = Calculator.answer(printed, expression || "")
      return found ? found.label + "|" + found.copy : "none"
    }
    check(read("2 × (3 + 4) = 14\n") === "14|14" && read("10 / 4 = 5/2 = 2 + 1/2 = 2.5") === "2.5|2.5"
      && read("5 kilometers ≈ 3.106855961 mi") === "3.106855961 mi|3.106855961 mi" && read("60 mph = 96.56064 km/h") === "96.56064 km/h|96.56064 km/h"
      && read("2^64 ≈ 1.844674407E19") === "1.844674407E19|1.844674407E19" && read("(−5) − 2 = −7") === "−7|-7"
      && read("255 = 0xFF", "255 to hex") === "0xFF|0xFF",
      "the answer is the last step, a unit kept, copied with a plain minus; a base's digits too")
    const refused = ["error: \"x\" is not a valid variable/function/unit.\n0 = 0", "warning: Misplaced operator(s) \"+\" ignored\n2 = 2",
      "are − 1 = 1 a − 1", "2 × x × 3 = 6x", "now + (1 day) ≈ \"2026-11-18T16:09:10\"", "[2  (5 + 1)] = [2  6]", "5 m − 3 kg = 5 m − 3 kg",
      "", "14"].filter(printed => Calculator.answer(printed, "") !== null)
    check(refused.length === 0, "an error, a warning, an expression left over, a date or a vector is no answer (" + refused.join("; ") + ")")
    const row = MenuModel.answerRows({ label: "−7", copy: "-7" }, " -5-2 = ")
    check(row.length === 1 && row[0].kind === "answer" && row[0].label === "−7" && row[0].line === "-5-2 =" && row[0].item.run.join(" ") === "wl-copy -- -7"
      && MenuModel.answerRows(null).length === 0, "an answer is one row under its sum, and copied")

    menu = made.createObject(stage, { shell: {
      appLibrary: { apps: [], iconSource: () => "", removable: () => false, scanner: Quickshell.env("TEST_PLUGINS") + "/../services/app-library" },
      summon: (id, payload) => summoned.push(id + " " + payload)
    } })
    when(() => menu.ready, starts, "the menu is ready")
  }

  function starts() {
    menu.open("{}")
    menu.filter("5 km in miles")
    check(menu.waiting && menu.rows.length === 0, "a sum's answer is a moment coming, meanwhile without a word of no matches")
    when(() => menu.rows.length === 1, answered, "a sum is answered")
  }

  function answered() {
    const runs = lines(runsFile)
    check(menu.rows[0].kind === "answer" && menu.rows[0].label === "3.106855961 mi" && menu.cursor === 0 && !menu.waiting,
      "the answer is the first row, in the unit asked for, and the cursor is on it")
    check(runs.length === 1 && runs[0] === "5 km to -miles|C.UTF-8|" + Quickshell.env("XDG_RUNTIME_DIR") + "/nova/calculator" && lines(startsFile).length === 1,
      "qalc worked it out, in English, writing only into the runtime folder: the qalc that stays while the menu is open (" + runs.join("; ") + ")")
    menu.filter("2*(3+4)")
    check(!menu.waiting && menu.rows.length === 1 && menu.rows[0].label === "14" && menu.cursor === 0 && lines(runsFile).length === 1,
      "plain arithmetic is answered as it is typed, without qalc (calculator-quick-test checks it against qalc)")
    menu.press({ key: Qt.Key_Return, modifiers: Qt.NoModifier, text: "\r" })
    when(() => copies().length === 1, copied, "Return copies the answer")
  }

  function copied() {
    const stayed = lines(startsFile)
    check(copies()[0] === "wl-copy -- 14" && !menu.opened, "Return copies the answer, and the menu closes")
    when(() => stayed.length === 1 && !runs(stayed[0]), () => {
      check(true, "and the qalc that stayed while it was open is gone")
      menu.open("{}")
      for (const typed of ["5", "5 ", "5 k", "5 km", "5 km in", "5 km in m", "5 km in mi"]) menu.filter(typed)
      menu.filter("firefox")
      menu.filter("5 km in miles")
      when(() => menu.rows.length === 1 && !menu.waiting, fast, "a conversion typed fast is answered")
    }, "the qalc that stays ends as the menu closes")
  }

  function fast() {
    const runs = lines(runsFile).map(line => line.split("|")[0])
    check(runs.length === 3 && runs[2] === "5 km to -miles" && menu.rows[0].label === "3.106855961 mi" && lines(startsFile).length === 2,
      "while qalc works out the first sum typed, only the latest waits, a word none, and the next opening starts it again (" + runs.join("; ") + ")")
    conversion()
  }

  function conversion() {
    const runs = lines(runsFile).length
    menu.filter("12*3")
    check(!menu.waiting && menu.rows.length === 1 && menu.rows[0].label === "36" && lines(runsFile).length === runs,
      "a sum is answered at once, without qalc")
    menu.filter("5 km in miles")
    check(!menu.waiting && menu.rows.length === 1 && menu.rows[0].label === "3.106855961 mi" && lines(runsFile).length === runs,
      "and so is one worked out earlier in the same search")
    menu.filter("12*3x")
    when(() => !menu.waiting, () => {
      check(answers() === 0, "a sum qalc cannot work out has no row, and leaves none of the last")
      menu.filter("-5 - 2")
      when(() => menu.rows.length === 1, () => {
        check(menu.rows[0].label === "−7", "an answer below zero shows its minus")
        menu.press({ key: Qt.Key_Return, modifiers: Qt.NoModifier, text: "\r" })
        when(() => copies().length === 2, () => {
          check(copies()[1] === "wl-copy -- -7", "and is copied with a plain one")
          awaited()
        }, "Return copies a negative answer")
      }, "a sum with a leading minus is answered")
    }, "qalc says no to a sum it cannot work out")
  }

  // While the sum typed since is worked out, the answer before stays, so
  // the row does not blink at each key; Return then waits for the new
  // answer and copies that. A search that was no sum in between leaves none
  // to show.
  function awaited() {
    menu.open("{}")
    menu.filter("12*3")
    when(() => menu.rows.length === 1 && !menu.waiting, () => {
      menu.filter("firefox")
      menu.filter("5 km in miles")
      check(menu.waiting && menu.rows.length === 0, "a word in between leaves no answer before to show")
      when(() => menu.rows.length === 1 && !menu.waiting, () => {
        menu.filter("log10(100)")
        check(menu.waiting && menu.rows.length === 1 && menu.rows[0].label === "3.106855961 mi" && menu.cursor === 0,
          "while the next sum is worked out, the answer before stays, with the cursor on it")
        menu.press({ key: Qt.Key_Return, modifiers: Qt.NoModifier, text: "\r" })
        check(menu.opened && copies().length === 2, "Return meanwhile copies nothing yet")
        when(() => copies().length === 3, () => {
          check(copies()[2] === "wl-copy -- 2" && !menu.opened, "and copies the new answer once it comes")
          calculator()
        }, "Return copies the answer that came")
      }, "a conversion is answered again")
    }, "a sum is answered again")
  }

  // Ctrl+Return on the answer opens the sum in the Calculator, as it was
  // typed, and closes the menu; with no answer under the cursor it does
  // nothing.
  function calculator() {
    menu.open("{}")
    menu.filter("12*3")
    when(() => menu.rows.length === 1 && !menu.waiting, () => {
      menu.press({ key: Qt.Key_Return, modifiers: Qt.ControlModifier, text: "\r" })
      check(summoned.length === 1 && summoned[0] === 'nova.calculator {"expression":"12*3"}' && !menu.opened && copies().length === 3,
        "Ctrl+Return on the answer opens the sum in the Calculator, copies nothing, and closes the menu (" + summoned.join("; ") + ")")
      menu.open("{}")
      menu.filter("settings")
      menu.press({ key: Qt.Key_Return, modifiers: Qt.ControlModifier, text: "\r" })
      check(summoned.length === 1 && menu.opened, "with no answer under the cursor, Ctrl+Return does nothing")
      angles()
    }, "12*3 is answered again")
  }

  // Angles are in the Calculator's unit, as its window keeps it, so that a
  // sum opened there with Ctrl+Return is the same: degrees, as the
  // Calculator starts, and radians once it is turned to them.
  function angles() {
    menu.filter("sin(30)")
    when(() => menu.rows.length === 1 && menu.rows[0].label === "0.5", () => {
      // The Calculator turned to radians, a file it had not written before.
      menu.filter("")
      kept.running = true
    }, "sin(30) is in degrees, as the Calculator starts")
  }

  // A sum qalc takes more than half a second at has no answer, as a qalc of
  // its own gives up then (-time 500): the qalc that stays is ended, the sum
  // goes to a qalc of its own, and another that stays works out the next.
  function slow() {
    const before = lines(startsFile)
    const asked = Date.now()
    menu.filter("slow(1)")
    when(() => !menu.waiting, () => {
      const took = Date.now() - asked
      check(answers() === 0 && took >= 450 && took < 2500 && !runs(before[before.length - 1]),
        "a sum qalc takes too long at has no answer after half a second, and that qalc is ended (" + took + " ms)")
      menu.filter("log10(100)")
      when(() => menu.rows.length === 1 && !menu.waiting, () => {
        const runs = lines(runsFile)
        check(menu.rows[0].label === "2" && runs[runs.length - 1].split("|")[0] === "log10(100)" && !test.runs(before[before.length - 1]),
          "and the next sum is answered by another qalc")
        test.long()
      }, "the sum after is answered")
    }, "the slow sum is given up")
  }

  // A sum longer than readline's 80 columns, which it prints again moved
  // sideways unless told the screen is wider, is answered by the qalc that
  // stays, which goes on.
  function long() {
    const started = lines(startsFile)
    const sum = "log10(100)" + "+0".repeat(100)
    menu.filter(sum)
    when(() => !menu.waiting, () => {
      const runs = lines(runsFile)
      check(menu.rows.length === 1 && menu.rows[0].label === "2" && runs[runs.length - 1].split("|")[0] === sum
        && lines(startsFile).length === started.length && test.runs(started[started.length - 1]),
        "a sum of " + sum.length + " characters is answered by the qalc that stays, which goes on")
      garbled()
    }, "the long sum is worked out")
  }

  // A sum the qalc that stays answers another sum for has the answer a qalc
  // of its own gives it, kept as any other; the one that stays is ended.
  function garbled() {
    const started = lines(startsFile)
    menu.filter("garbled(1)")
    when(() => !menu.waiting, () => {
      const runs = lines(runsFile).filter(run => run.split("|")[0] === "garbled(1)")
      check(menu.rows.length === 1 && menu.rows[0].label === "1" && runs.length === 2 && !test.runs(started[started.length - 1]),
        "a sum the qalc that stays answers wrongly is answered by a qalc of its own (" + runs.length + " asked)")
      menu.filter("garbled(1)+")
      menu.filter("garbled(1)")
      check(!menu.waiting && menu.rows.length === 1 && menu.rows[0].label === "1", "and that answer is kept")
      test.finish()
    }, "the garbled sum is worked out")
  }

  Process {
    id: kept
    command: ["sh", "-c", 'mkdir -p "${1%/*}" && printf "%s\\n" "$2" >"$1"', "sh",
      (Quickshell.env("XDG_STATE_HOME") || test.home + "/.local/state") + "/nova/calculator.json",
      JSON.stringify({ mode: "scientific", angle: "rad" })]
    onExited: {
      menu.filter("sin(30)")
      test.when(() => menu.rows.length === 1 && menu.rows[0].label === "−0.9880316241", test.slow,
        "the Calculator turned to radians, a sum in the menu is worked out in them")
    }
  }
}
