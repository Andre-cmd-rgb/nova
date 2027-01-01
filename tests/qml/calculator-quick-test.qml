import QtQuick
import Quickshell
import Quickshell.Io
import "lib"
import "plugins/calculator/Calculator.js" as Calculator

// Plain arithmetic the menu and the Calculator work out themselves
// (Calculator.quick), so that its answer shows as it is typed, without
// starting qalc, against qalc itself: some 550 sums (whole and decimal
// numbers big and small, powers, quotients that round at qalc's edges,
// signs, brackets and some 350 more made up from a fixed seed), each run in a
// qalc of its own as the shell runs one (Calculator.command). Every sum quick
// answers, it answers as qalc does, label and copy; the rest, a % or a
// comma, a number joined to a bracket, 0 as a divisor, it leaves to qalc.
// And the qalc that stays while the menu or the Calculator is open
// (Calculator.session) answers each sum it is asked as a qalc of its own
// does, one sum after another, and is not asked those it would answer
// otherwise (ans, its commands, a name it would keep, a line that starts
// as no sum does, a control character its line editor would take for a
// key), a sum longer than a screen's line among them; money is worked out by a
// qalc of its own, to the cent; and the one that stays ends with the shell, however the shell ends, even at a sum, when it would not end at
// the end of its input.
ShellRoot {
  id: test

  function check(ok, what) { console.log((ok ? "ok   " : "FAIL ") + what) }

  Waiter { id: waiter }
  FileView { id: procFile; blockAllReads: true; printErrors: false }

  // Process <pid>: its state (R running, S waiting, Z a zombie...), "" when
  // it is gone, and the time its threads have worked, in ticks.
  function process(pid) {
    procFile.path = "/proc/" + pid + "/stat"
    procFile.reload()
    const stat = procFile.text()
    const fields = stat.slice(stat.lastIndexOf(")") + 2).split(" ")
    return stat ? { state: fields[0], ticks: Number(fields[11]) + Number(fields[12]) } : { state: "", ticks: 0 }
  }

  // The sums quick is checked on.
  readonly property var sums: {
    const list = []
    for (let p = 9; p <= 21; p++)
      list.push("10^" + p, "10^" + p + "+1", "10^" + p + "-1", "123456789*10^" + (p - 8), "-(10^" + p + "+1)")
    for (let p = 5; p <= 12; p++)
      list.push("1/10^" + p, "1/(3*10^" + p + ")", "-1/10^" + p, "5/10^" + p + "+0", "123/10^" + p)
    for (const p of [1, 2, 3, 5, 7, 8, 9, 10, 11, 12, 13, 14])
      list.push("10^" + p + "/3", "10^" + p + "/7*2", "(10^" + p + "+1)/2", "-10^" + p + "/3")
    // qalc's rounding: half away from zero, 10 digits, and where it turns
    // to a whole number or to E.
    list.push("12345678905/10", "1.0000000005*1", "1.0000000015*1", "1.0000000025*1", "0.12345678905*1",
      "123456789050000+0", "123456789150000+0", "123456789250000+0", "0.999999999951*1", "0.99999999995*1",
      "9999999999.5*1", "99999999999.5*1", "-0.99999999995*1", "-12345678905/10", "2/3", "-2/3", "1/7", "22/7",
      "0.1+0.2", "0.3-0.1", "1.1*1.1", "100−0.01", "3.14159265358979*2", "9007199254740991+0", "2^53+1")
    // Signs, powers and brackets as qalc reads them.
    list.push("2*-3", "2^-1^2", "2--3", "2/-4", "-2^-2", "2^+3", "+2+3", "2+-+3", "-2^2", "(-2)^2", "2^3^2",
      "-(3)+1", "1.5^2", "(-2)^3", "1/3^2", "2^2^-1", "8/2/2", "2^3*2", "2*3^2", "2 × 3 ÷ 4 − 5", "((1+2)*(3+4))^2",
      ".5+.25", "5.+1", "2^0", "0^5", "2^-10", "10^-9*3", "-(-(-1))+0")
    // Made up, from a fixed seed: numbers of every size, any operator.
    let seed = 1
    const random = k => {
      seed = (seed + 0x6D2B79F5) | 0
      let t = Math.imul(seed ^ (seed >>> 15), 1 | seed)
      t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t
      return Math.floor((((t ^ (t >>> 14)) >>> 0) / 4294967296) * k)
    }
    const number = () => {
      const r = random(10)
      if (r < 4) return String(random(100))
      if (r < 6) return String(random(100000))
      if (r < 8) return (random(1000) / Math.pow(10, random(4) + 1)).toString()
      if (r < 9) return String(random(1e9))
      return "0." + "0".repeat(random(12)) + (random(999) + 1)
    }
    const operators = ["+", "-", "*", "/", "×", "÷", "−", "^"]
    const made = depth => {
      const r = random(10)
      if (depth > 2 || r < 4) return (random(8) === 0 ? "-" : "") + number()
      if (r < 5) return "(" + made(depth + 1) + ")"
      const o = operators[random(operators.length)]
      return made(depth + 1) + (random(3) === 0 ? " " + o + " " : o) + (o === "^" ? String(random(12) - (random(4) === 0 ? 6 : 0)) : made(depth + 1))
    }
    for (let i = 0; i < 350; i++) list.push(made(0))
    return list
  }

  // Sums quick leaves to qalc, which reads them otherwise or not at all.
  readonly property var left: ["1/0", "5/(2-2)", "50%", "10%3", "50+10%", "2(3)", "(2)(3)", "2 3", "0^0", "0^-1",
    "2^0.5", "4^(1/2)", "(-8)^(1/3)", "1,5+1", "007+1", "2^9999", "12", "(3)", "-4", "2*", "(1+2", "1+2)", "",
    "sqrt(4)", "2 km + 1", "0x10+1", "1e3+1", "2**3"]

  // Sums the qalc that stays is asked in turn, and what it is not asked.
  readonly property var piped: ["255 to hex", "5 km in miles", "sin(30)", "sqrt(2)", "2^0.5", "10%3", "50%",
    "1/0", "2 foo", "3 > 2", "log10(100)", "17 mod 5", "2*e^2", "100 kph in mph", "12!", "1 m + 1 ft", "2+2",
    "1/3 to fraction", "−5 − 2", " -5 - 2", "7/-2^2", "5 m/2 s", "1/2x", "ln(10)", "15% of 200", "0b101 + 1", "(1+2)*3 m in cm",
    "sqrt(2)" + "+1".repeat(110), "2" + "+sin(30)".repeat(30) + " m in cm", "√2+1"]
  readonly property var unpiped: ["ans+1", "answer", "ans2*2", "MR+1", "set precision 3", "factor 12",
    "x := 5", "f(x) := x^2", "/help", "save(5, a)", "pi*2", "", "> 2", "plot(x)", "exrates",
    "1+\u0015exrates", "1+\u0001\u000bset base 16", "comm\u0002\u0006and(1)", "2\u007f+1", "→ bin", "? 1", "# 1", "* 2", "π*2",
    "100 usd to eur", "€5 + 1"]

  // Sums about money, and what their answers look like, at whatever rates
  // qalc brought.
  readonly property var money: ({
    "100 usd to eur": /^€\d+\.\d\d$/, "$100 in chf": /^\d+\.\d\d CHF$/, "€1,000 + 2 euros": /^€1002\.00$/, "20 pounds in euros": /^€\d+\.\d\d$/,
    "3 dollars * 4": /^\$12\.00$/, "1 btc in usd": /^\$\d+\.\d\d$/, "1 eur in yen": /^¥\d+$/, "1 eur in btc": /^₿0\.0000\d+$/, "5 usd - 8 usd": /^−\$3\.00$/
  })

  // Sums as they are typed, and the answer everybody expects: a percent of
  // what it is added to, commas, brackets not closed, a power of a power.
  readonly property var expected: ({
    "50+10%": "55", "100-10%": "90", "200*15%": "30", "15% of 80": "12", "50%": "0.5", "3,5+1": "4.5", "1.234,5+1": "1235.5",
    "1,234.5+1": "1235.5", "gcd(100,250)": "50", "2^3^2": "512", "-3^2": "−9", "(2+3)*(4+1": "25", "sqrt(16": "4", "7 mod 4": "3",
    "1/3": "0.3333333333", "0.1+0.2": "0.3", "1 m + 1 cm": "1.01 m", "2 x 3": "6", "10!": "3628800", "1e3+1": "1001", "1/0": "", "3 apples + 2": ""
  })

  // Runs <sums>, each in a qalc of its own as Calculator.command words it
  // with <settings>, four at a time, each into a file of its own; <then>
  // gets what each printed, in their order.
  Process {
    id: oneShot
    property var then: null
    environment: test.qalcs
    stdout: StdioCollector {
      onStreamFinished: {
        if (text === "NEEDS\n") {
          console.log("NEEDS qalc")
          Qt.quit()
          return
        }
        // A sum that reads two ways has qalc ask how to read it first; it
        // is told 0, its own way, as the qalc that stays is
        // (Calculator.primer), and what it printed after is its answer.
        const printed = []
        for (const record of text.split("\n@@").slice(1)) {
          const end = record.indexOf("\n")
          const answer = record.slice(end + 1)
          const asked = answer.lastIndexOf("Parsing mode: 0")
          printed[Number(record.slice(0, end))] = asked < 0 ? answer : answer.slice(asked + 15).replace(/^\n+/, "")
        }
        oneShot.then(printed)
      }
    }

    // <first> has the words every sum of them is run with.
    function ask(sums, settings, then, first) {
      oneShot.then = then
      const words = Calculator.command(first || "1", settings).slice(1, -1)
      command = ["bash", "-c", `
        [ -x /usr/bin/qalc ] || { echo NEEDS; exit 0; }
        n=$1; shift
        options=("\${@:1:n}"); shift "$n"
        printed=$XDG_RUNTIME_DIR/printed.$RANDOM
        mkdir -p "$printed"
        i=0
        for sum; do printf '%s\\0%s\\0' "$printed/$i" "$sum"; i=$((i + 1)); done |
          xargs -0 -n 2 -P 4 bash -c '/usr/bin/qalc "\${@:1:$#-2}" "\${@: -1}" <<<0 >"\${@: -2:1}" 2>&1' bash "\${options[@]}"
        for ((j = 0; j < $#; j++)); do printf '\\n@@%s\\n' "$j"; cat "$printed/$j"; done`,
        "bash", String(words.length)].concat(words, sums.map(sum => Calculator.command(sum).slice(-1)[0]))
      running = true
    }
  }

  // The qalc that stays, given its primer and <sums> a line each; <then>
  // gets what it printed for the sums, split as Qalc.qml splits it.
  Process {
    id: staying
    property var then: null
    environment: Calculator.sessionEnvironment(test.scratch)
    stdout: StdioCollector {
      onStreamFinished: {
        const printed = text.split("\n\n> ")
        staying.then(printed.slice(printed.findIndex(chunk => Calculator.primed(chunk)) + 1))
      }
    }

    function ask(sums, then) {
      staying.then = then
      environment = Object.assign({ primer: Calculator.primer() }, Calculator.sessionEnvironment(test.scratch))
      const words = Calculator.session(["angle deg"])
      command = ["bash", "-c", 'n=$1; shift; words=("${@:1:n}"); shift "$n"; { printf %s "$primer"; printf "%s\\n" "$@"; } | env PATH=/usr/bin "${words[@]}"',
        "bash", String(words.length)].concat(words, sums)
      running = true
    }
  }

  // qalc as the shell runs it for one sum (Qalc.qml).
  readonly property string scratch: Quickshell.env("XDG_RUNTIME_DIR") + "/nova/calculator"
  readonly property var qalcs: Calculator.environment(scratch)

  function shown(found) {
    return found === null || found === undefined ? String(found) : found.label + "|" + found.copy
  }

  Component.onCompleted: oneShot.ask(sums, [], compared)

  function compared(printed) {
    const differ = [], quick = []
    sums.forEach((sum, i) => {
      const found = Calculator.quick(sum)
      if (found === undefined) return
      quick.push(sum)
      const qalc = Calculator.answer(printed[i] || "", sum)
      if (shown(found) !== shown(qalc)) differ.push(sum + ": " + shown(found) + " where qalc says " + shown(qalc) + " (" + JSON.stringify(printed[i] || "") + ")")
    })
    check(printed.length === sums.length && quick.length >= 280,
      "qalc ran each sum, and plain arithmetic worked out in the shell takes " + quick.length + " of the " + sums.length)
    check(differ.length === 0, "each of them is answered as qalc answers it, to the digit and the sign (" + differ.slice(0, 5).join("; ") + ")")
    const taken = left.filter(sum => Calculator.quick(sum) !== undefined)
    check(taken.length === 0, "a %, a comma, a number joined to another or a bracket, 0 as a divisor, a power not whole, a lone number and the rest are left to qalc (" + taken.join("; ") + ")")
    const asked = piped.map(sum => Calculator.expression(sum) || sum)
    oneShot.ask(asked, ["angle deg"], alone => staying.ask(asked, together => same(alone, together)))
  }

  function same(alone, together) {
    const asked = piped.map(sum => Calculator.expression(sum) || sum)
    const wrong = asked.filter((sum, i) => {
      const lines = Calculator.sessionLines(together[i], sum)
      return lines === null || shown(Calculator.answer(lines, sum)) !== shown(Calculator.answer(alone[i] || "", sum))
    })
    const answered = asked.filter((sum, i) => Calculator.answer(alone[i] || "", sum) !== null)
    check(asked.every(sum => Calculator.piped(sum)) && together.length === asked.length + 1 && wrong.length === 0 && answered.length >= 12,
      "the qalc that stays answers each sum, one after another, as a qalc of its own does (" + answered.length + " answered; differ: " + wrong.join("; ") + ")")
    const asks = unpiped.filter(sum => Calculator.piped(sum))
    check(asks.length === 0, "and is not asked what it would answer otherwise: ans, a command, a name it would keep, a sum after a word, money (" + asks.join("; ") + ")")
    oneShot.ask(Object.keys(money).map(sum => Calculator.qalcForm(Calculator.written(sum))), [], cents, "1 USD")
  }

  function cents(printed) {
    const wrong = Object.keys(money).filter((sum, i) => {
      const found = Calculator.answer(printed[i] || "", Calculator.qalcForm(Calculator.written(sum)))
      return found === null || !money[sum].test(found.label)
    })
    oneShot.ask(Object.keys(expected).map(sum => Calculator.qalcForm(Calculator.written(sum))), ["angle deg"], everyday)
    check(wrong.length === 0, "money is worked out to the cent, its sign before it (" + wrong.map(sum => sum + " → " + printed[Object.keys(money).indexOf(sum)]).join("; ") + ")")
  }

  function everyday(printed) {
    const wrong = Object.keys(expected).map((sum, i) => {
      const found = Calculator.answer(printed[i] || "", Calculator.qalcForm(Calculator.written(sum)))
      return [sum, found ? found.label : "", printed[i]]
    }).filter(([sum, label]) => label !== expected[sum])
    check(wrong.length === 0, "sums as they are typed come out as expected (" + wrong.map(w => w.join(" → ")).join("; ") + ")")
    shell.running = true
  }

  // A shell that starts the qalc that stays as Qalc.qml does, its input the
  // shell's own, gives it a sum it takes long at, and is killed once it
  // works at it.
  Process {
    id: shell
    stdinEnabled: true
    environment: Calculator.sessionEnvironment(test.scratch)
    command: ["bash", "-c", '"$@" 0<&0 >/dev/null & echo "$!"; wait', "bash"].concat(Calculator.session([]))
    stdout: SplitParser {
      onRead: pid => {
        shell.write("10000000!\n")
        waiter.when(() => test.process(pid).ticks > 20, "the qalc that stays works at a long sum", () => {
          shell.signal(9)
          waiter.when(() => ["", "Z"].includes(test.process(pid).state), "the qalc that stays ends with the shell that started it", () => {
            test.check(true, "the qalc that stays ends with the shell that started it, even at a sum")
            console.log("DONE")
            Qt.quit()
          })
        })
      }
    }
  }
}
