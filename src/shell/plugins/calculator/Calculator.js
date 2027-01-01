.pragma library

// The calculator's engine, the window's and the menu's alike, so that the two
// give the same answer to the same words: a sum put the way qalc
// (libqalculate) reads it, the words qalc is run with, the answer it printed,
// and plain arithmetic worked out here as qalc would (quick).
//
// The menu asks qalc only when a search holds a digit and something that asks
// for a calculation: an operator, a function's brackets, or "in" or "to"
// before a unit. A file's name or a path is not one, and qalc says no to the
// rest: a word it does not know is an error (limimpl), and an error or a
// warning means no answer.

// What asks for a calculation, once a search is put qalc's way.
const ASKS = /[-+*\/×÷^!%(]|\bto\b/
// What no sum holds, and file names, paths and code do.
const NOT_A_SUM = /[_~#@:;\\&|<>{}\[\]"`'?]|\d{4}-\d{1,2}-\d{1,2}/
// A number alone, as a search for a file named so is.
const NUMBER_ALONE = /^[-+−]?(\d[\d.,]*|\.\d+)$/

// Number bases, which qalc converts to without a unit.
const BASES = ["hex", "hexadecimal", "bin", "binary", "oct", "octal", "dec", "decimal", "roman", "duo", "duodecimal"]

// --------------------------------------------------------------- currencies

const CODES = new Set(("AED AFN ALL AMD AOA ARS AUD AWG AZN BAM BBD BDT BGN BHD BIF BMD BND BOB BRL BSD BTC BWP BYN BZD CAD CDF CHF CLP CNY COP "
  + "CRC CUP CVE CZK DJF DKK DOP DZD EGP ERN ETB EUR FJD FKP GBP GEL GHS GIP GMD GNF GTQ GYD HKD HNL HTG HUF IDR ILS INR IQD IRR ISK JMD JOD JPY "
  + "KES KGS KHR KMF KPW KRW KWD KYD KZT LAK LBP LKR LRD LSL LYD MAD MDL MGA MKD MMK MNT MOP MRU MUR MVR MWK MXN MYR MZN NAD NGN NIO NOK NPR NZD "
  + "OMR PAB PEN PGK PHP PKR PLN PYG QAR RON RSD RUB RWF SAR SBD SCR SDG SEK SGD SHP SLE SOS SRD SYP SZL THB TJS TMT TND TOP TRY TTD TWD TZS UAH "
  + "UGX USD UYU UZS VES VND VUV WST XAF XCD XOF XPF YER ZAR ZMW").split(" "))
// Codes that are words or units as well: currencies only in capitals.
const WORDS = new Set(["all", "cup", "gel", "pen", "top", "try"])
const SIGNS = { "€": "EUR", "$": "USD", "£": "GBP", "¥": "JPY", "₿": "BTC", "₹": "INR", "₽": "RUB", "₩": "KRW", "₺": "TRY" }
const SIGN = "[" + Object.keys(SIGNS).join("") + "]"
const NAMES = { dollar: "USD", euro: "EUR", yen: "JPY", bitcoin: "BTC" }

// <sum> with its money by code, as qalc reads it: $5 and 5 dollars are 5 USD,
// "to -eur" is to EUR, and a pound beside another currency is no weight.
function coined(sum) {
  const coins = String(sum || "")
    .replace(new RegExp("(" + SIGN + ") ?(\\d[\\d.,]*|\\.\\d+)", "g"), (all, sign, amount) => amount.replace(/,(?=\d{3}(\D|$))/g, "") + " " + SIGNS[sign])
    .replace(new RegExp(" ?(" + SIGN + ")", "g"), (all, sign) => " " + SIGNS[sign])
    .replace(/[A-Za-z]+/g, word => NAMES[word.toLowerCase().replace(/s$/, "")]
      || (CODES.has(word.toUpperCase()) && !WORDS.has(word) ? word.toUpperCase() : word))
  return hasCode(coins) ? coins.replace(/\bpounds?\b/gi, "GBP").replace(/ to - ?([A-Z]{3})$/, " to $1") : String(sum || "")
}

function hasCode(text) {
  return (text.match(/[A-Za-z]+/g) || []).some(word => CODES.has(word))
}

// Whether <sum> is about money, for which qalc needs the day's rates.
function money(sum) {
  return hasCode(coined(sum))
}

// qalc's amount of money, to the cent, its sign before it: "€451.04",
// "12.50 CHF"; or "" for what is none. Less than ten cents keeps three
// digits, and the yen and the won have no cents.
function cash(result) {
  const found = new RegExp("^(−?)(" + SIGN + "|[A-Z]{3} )?(−?)(\\d[\\d ]*(?:\\.\\d+)?(?:E−?\\d+)?) ?([A-Z]{3}|" + SIGN + ")?$").exec(result)
  const coin = found ? (found[2] || found[5] || "").trim() : ""
  if (!coin) return ""
  const code = SIGNS[coin] || coin
  const sign = Object.keys(SIGNS).find(s => SIGNS[s] === code)
  const amount = Number(found[4].replace(/ /g, "").replace("−", "-"))
  const cents = code === "JPY" || code === "KRW" ? 0 : 2
  const shown = amount > 0 && amount < 0.1 ? amount.toFixed(Math.min(20, 2 - Math.floor(Math.log10(amount)))) : amount.toFixed(cents)
  return found[1] + found[3] + (sign ? sign + shown : shown + " " + code)
}

// ---------------------------------------------------------------- to qalc

// The words as typed, on one line, without the = a sum may end with.
function written(text) {
  return String(text || "").trim().replace(/\s+/g, " ").replace(/\s*[=]+$/, "")
}

// <text> with its numbers as qalc reads them, a point before the decimals and
// nothing between the thousands: 1,234.5 and 1.234,5 are 1234.5, and 3,5 is
// 3.5. One comma before three digits (1,234) is what it is in the user's
// language, decimals where <comma>. In a function's brackets (gcd(100,250))
// commas part its values, and stay.
function pointed(text, comma = Qt.locale().decimalPoint === ",") {
  const calls = []
  return String(text).replace(/[A-Za-z_]\w*\s*\(|[()]|\d[\d.,]*\d/g, part => {
    if (part === ")") calls.pop()
    else if (part.endsWith("(")) calls.push(part !== "(" && !/^(sin|cos|tan|ln|sqrt|abs|exp)\b/i.test(part))
    else if (!calls.includes(true)) return pointedNumber(part, comma)
    return part
  })
}

function pointedNumber(number, comma) {
  if (/^\d{1,3}(,\d{3}){2,}$/.test(number) || /^\d{1,3}(,\d{3})+\.\d+$/.test(number)) return number.replace(/,/g, "")
  if (/^\d{1,3}(\.\d{3}){2,}$/.test(number) || /^\d{1,3}(\.\d{3})+,\d+$/.test(number)) return number.replace(/\./g, "").replace(",", ".")
  if (!/^\d+,\d+$/.test(number)) return number
  return number.replace(",", !comma && /^[1-9]\d{0,2},\d{3}$/.test(number) ? "" : ".")
}

// <text> (written) the way qalc should read it. qalc reads × ÷ − √ ∛ ² ³ ⁻¹
// π and sin⁻¹ as they are; the rest is put its way:
//   "3,5 + 1"        3.5 + 1 (pointed)
//   "15% of 80"      15% × 80
//   "2 x 3"          2 × 3
//   "log(100)"       log10(100): a calculator's log, where qalc's own warns
//   "5 km in miles"  5 km to -miles: the conversion in one unit, not in
//                    miles, yards and inches
//   "72 f in c"      72 °F to -°C: a letter of the three temperature scales
//                    on both sides is that scale, not a farad and a coulomb
function qalcForm(text) {
  text = pointed(text).replace(/(\d\s*%) of /gi, "$1 × ").replace(/(\d) [x×] (?=[\d(.])/gi, "$1 × ").replace(/(^|[^a-z])log\(/gi, "$1log10(")
  const conversion = /^(.+) (?:in|to|into|as) ([^\d\s()+*\/^=!%,][^()+*=!%,]*)$/i.exec(text)
  if (!conversion) return text
  const [, amount, unit] = conversion
  const scale = word => ({ f: "°F", c: "°C", k: "K" })[word.replace(/^°/, "").toLowerCase()]
  const measured = /^(.*\d) ?(°?[fckFCK])$/.exec(amount)
  if (measured && scale(measured[2]) && scale(unit)) return measured[1] + " " + scale(measured[2]) + " to -" + scale(unit)
  return amount + " to " + (BASES.includes(unit.toLowerCase()) ? "" : "-") + unit
}

// A search of the menu as qalc should read it, or "" when it is not a sum.
function expression(query) {
  const text = written(query)
  if (!/\d/.test(text) || NUMBER_ALONE.test(text) || NOT_A_SUM.test(text)) return ""
  const sum = qalcForm(text)
  return ASKS.test(sum) ? sum : ""
}

// The words qalc is run with for one sum: its own settings, none of the
// user's, so that an answer reads the same for everyone; a word it does not
// know an error rather than a product of units (limimpl); the <settings>
// asked for besides ("angle deg"); and no more than half a second. Only a sum
// about money knows the currencies, at the rates kept (Qalc.qml): qalc is
// never to ask whether to fetch newer ones. A leading minus is not an option.
function command(expression, settings) {
  const sum = coined(expression)
  return qalcWords(settings, money(sum)).concat(["-time", "500", (/^-/.test(sum) ? " " : "") + sum])
}

// Three dollars times four are dollars, and not the local currency (curconv).
function qalcWords(settings, currencies) {
  const set = ["limimpl 1"].concat(currencies ? ["upxrates 10000", "curconv 0"] : [], settings || [])
  return ["qalc", "-defaults"].concat(currencies ? [] : ["-nocurrencies"], ...set.map(setting => ["-set", setting]))
}

// ------------------------------------------------- one qalc for many sums

// The words of a qalc that stays, reading a sum a line, while the menu or the
// Calculator is open (Qalc.qml). It ends with the shell (setpriv), as it does
// not at the end of its input while it works a sum out.
function session(settings) {
  return ["setpriv", "--pdeathsig", "TERM"].concat(qalcWords(settings, false), ["-set", "color 0"])
}

// Whether the qalc that stays may be asked <expression>, as it gives the same
// answer as one run for it alone: a line that starts as a sum does, not as
// one of qalc's commands (FIRST); nothing it keeps from one sum to the next,
// nor a file (KEPT), nor a name given (:=); no control character, which its
// line editor would take for a key; and no money, whose rates it has not.
const NAMED = /[A-Za-z_][A-Za-z0-9_]*/g
const KEPT = /^(?:ans\d*|answer|mr|save|load|export|command|plot|register|stack)$/i
const FIRST = /^(?:[\d.(+\-−√∛]|[A-Za-z_][A-Za-z0-9_]*\()/
const CONTROL = /[\x00-\x1f\x7f-\x9f]/

function piped(expression) {
  const text = String(expression || "")
  if (CONTROL.test(text) || /:=/.test(text) || !FIRST.test(text.trim()) || money(text)) return false
  return !(text.match(NAMED) || []).some(name => KEPT.test(name))
}

// The environment qalc runs in: in English with a dot for decimals, whatever
// the locale, and <folder> for what it writes. The one that stays reads
// through readline, which prints a line longer than the screen otherwise than
// it was written: it is told of a very wide one.
function environment(folder) {
  return { LC_ALL: "C.UTF-8", QALCULATE_USER_DIR: folder }
}

function sessionEnvironment(folder) {
  return Object.assign({ COLUMNS: "100000", INPUTRC: "/dev/null" }, environment(folder))
}

// What the qalc that stays is given before any sum. The first time a sum can
// be read two ways ("1/2x"), qalc asks which, and takes the next line for the
// answer: it is given such a sum and 0, its own way, which it keeps; then
// 1+1, whose answer says that the rest is done.
const PRIMER = ["1/-1^1", "0", "1+1"]

function primer() {
  return PRIMER.join("\n") + "\n"
}

function primed(printed) {
  return sessionLines(printed, PRIMER[PRIMER.length - 1]) !== null
}

// What the qalc that stays printed for the sum <sent>, ready for answer():
// the lines after the sum itself, without its styles and its note that it is
// at work; or null when the sum it read is another.
function sessionLines(printed, sent) {
  const lines = String(printed || "").replace(/^> /, "").replace(/\x1b\[[0-9;]*m/g, "").split("\n")
  if (lines.shift().trim() !== String(sent).trim()) return null
  return lines.filter(line => !/^\s*Calculating \(press Enter to abort\)/.test(line)).join("\n")
}

// qalc's answer, from what it printed: "2 × (3 + 4) = 14", the reading and
// the result, with each step between ("10 / 4 = 5/2 = 2.5"). { label, copy }:
// the result, without the zeros a rounded one can end in, and the text a copy
// takes, with a plain minus; or null for anything else, as an error, a
// warning, what it could not work out ("1 a − 1"), a date or a vector.
function answer(printed, expression) {
  const lines = String(printed || "").split("\n").map(line => line.trim()).filter(Boolean)
  if (lines.length !== 1 || /^(error|warning):/i.test(lines[0])) return null
  const steps = lines[0].split(/ [=≈] /)
  const result = steps[steps.length - 1]
  if (steps.length < 2 || !result) return null
  const base = BASES.some(name => new RegExp(" to " + name + "$", "i").test(String(expression || "")))
  const number = /^−?(\d[\d ]*(\.\d+)?|\.\d+)(E−?\d+)?( (?!.* [−+×\/] )[^\d\s"\[\]=≈][^"\[\]=≈]*)?$/
  const amount = money(expression) ? cash(result) : ""
  if (!amount && !base && !number.test(result)) return null
  if (base && /["\[\]]| [−+×\/] /.test(result)) return null
  const shown = amount || (base ? result : result.replace(/^(−?[\d ]*\.\d*?)0+(?=$|E| )/, "$1").replace(/\.(?=$|E| )/, ""))
  return { label: shown, copy: shown.replace(/−/g, "-") }
}

// --------------------------------------------------- plain arithmetic here

// Plain arithmetic as qalc answers it, so that its answer shows as it is
// typed: numbers, + − × ÷, ^ to a whole power, brackets and signs, read as
// qalc reads them (-2^2 is −4), worked out exactly, as a fraction, and
// printed as qalc prints it: a whole number in full up to 13 digits, any
// other to 10 significant digits, and past either end with E. undefined for
// every other sum, which is qalc's. tests/qml/calculator-quick-test.qml asks
// qalc the same.
function quick(expression) {
  try {
    return worked(String(expression || ""))
  } catch (notHere) {
    return undefined
  }
}

const QUICK_TOKEN = /^\s*(?:(\d+\.?\d*|\.\d+)|([-+−*×\/÷^()]))/
const QUICK_OPERATOR = { "−": "-", "×": "*", "÷": "/" }

function worked(text) {
  const tokens = []
  for (let rest = text; rest.trim();) {
    const found = QUICK_TOKEN.exec(rest)
    if (!found) throw "unread"
    rest = rest.slice(found[0].length)
    const token = found[1] !== undefined ? { number: found[1] } : { op: QUICK_OPERATOR[found[2]] || found[2] }
    const before = tokens[tokens.length - 1]
    // A number or a bracket opened after a number or a bracket closed.
    if (before && (before.number !== undefined || before.op === ")") && (token.number !== undefined || token.op === "(")) throw "joined"
    if (token.number !== undefined && /^0\d/.test(token.number)) throw "leading zero"
    tokens.push(token)
  }
  let at = 0
  function op() {
    return tokens[at] ? tokens[at].op : undefined
  }
  function sum() {
    let value = product()
    while (op() === "+" || op() === "-") value = tokens[at++].op === "+" ? plus(value, product()) : plus(value, negated(product()))
    return value
  }
  function product() {
    let value = signed()
    while (op() === "*" || op() === "/") value = tokens[at++].op === "*" ? times(value, signed()) : times(value, inverse(signed()))
    return value
  }
  function signed() {
    if (op() === "-") return (at++, negated(signed()))
    if (op() === "+") return (at++, signed())
    const base = atom()
    return op() === "^" ? (at++, raised(base, signed())) : base
  }
  function atom() {
    const token = tokens[at++]
    if (token && token.number !== undefined) return decimal(token.number)
    if (!token || token.op !== "(") throw "no number"
    const value = sum()
    if (op() !== ")") throw "unclosed"
    at++
    return value
  }
  // A number alone, in brackets or with a sign, qalc answers with its
  // fraction (0.5 = 1/2), which is no answer.
  if (tokens.filter(token => token.number !== undefined).length < 2) throw "a number alone"
  const value = sum()
  if (at !== tokens.length) throw "left over"
  const label = printed(value)
  return { label: label, copy: label.replace(/−/g, "-") }
}

// A fraction { n, d }: whole numbers no longer than 2^53, d above 0, in
// lowest terms.
function fraction(n, d) {
  if (d === 0) throw "division by zero"
  if (!Number.isSafeInteger(n) || !Number.isSafeInteger(d)) throw "too long"
  if (d < 0) [n, d] = [-n, -d]
  let [a, b] = [Math.abs(n), d]
  while (b) [a, b] = [b, a % b]
  return { n: n / a || 0, d: d / a }
}

function exactly(value) {
  if (!Number.isSafeInteger(value)) throw "too long"
  return value
}

function decimal(written) {
  const [whole, part] = written.split(".")
  const places = (part || "").length
  if (places > 15) throw "too long"
  return fraction(exactly(Number((whole || "0") + (part || ""))), Math.pow(10, places))
}

function plus(a, b) {
  return fraction(exactly(exactly(a.n * b.d) + exactly(b.n * a.d)), exactly(a.d * b.d))
}

function times(a, b) {
  return fraction(exactly(a.n * b.n), exactly(a.d * b.d))
}

function negated(a) {
  return fraction(-a.n, a.d)
}

function inverse(a) {
  return fraction(a.d, a.n)
}

function raised(base, power) {
  if (power.d !== 1 || Math.abs(power.n) > 2000 || (power.n === 0 && base.n === 0)) throw "power"
  let value = fraction(1, 1)
  for (let i = 0; i < Math.abs(power.n); i++) value = times(value, base)
  return power.n < 0 ? inverse(value) : value
}

// <value> as answer() reads it from what qalc prints (above).
function printed(value) {
  const sign = value.n < 0 ? "−" : ""
  const n = Math.abs(value.n), d = value.d
  const rest = n % d
  const whole = String((n - rest) / d)
  if (rest === 0) return sign + (whole.length <= 13 ? whole : scientific(whole, 0))
  if (d > 9e14) throw "too long"
  // The digits after the point, as many as asked for, and whether more
  // follow that are not all 0.
  const places = count => {
    let digits = "", left = rest
    for (let i = 0; i < count; i++) {
      digits += Math.floor(left * 10 / d)
      left = left * 10 % d
    }
    return { digits: digits, more: left !== 0 }
  }
  if (whole.length >= 14) return sign + scientific(whole, 0)
  if (whole.length >= 10) {
    const rounded = String(Number(whole) + (2 * rest >= d ? 1 : 0))
    if (rounded.length > 13) throw "an edge"
    return sign + rounded
  }
  if (whole !== "0") {
    const shown = rounded(whole + places(10 - whole.length + 1).digits, 10)
    const point = shown.length - (10 - whole.length)
    return sign + trimmed(shown.slice(0, point) + "." + shown.slice(point))
  }
  // Below 1: the first digit that is not 0, at <zeros> + 1 past the point.
  const lead = places(30).digits
  const zeros = lead.search(/[1-9]/)
  if (zeros < 0) throw "too small"
  if (zeros + 1 >= 10) return sign + scientific(lead.slice(zeros), -(zeros + 1))
  // Rounded up past a power of ten (0.0999999999996 is 0.1), the zeros are one fewer.
  const shown = rounded(places(zeros + 11).digits.slice(zeros), 10)
  if (shown.length <= 10) return sign + trimmed("0." + "0".repeat(zeros) + shown)
  return sign + (zeros === 0 ? "1" : trimmed("0." + "0".repeat(zeros - 1) + shown))
}

// <digits> to their first <count>, rounded half away from zero: one more
// digit when 99... rounds up.
function rounded(digits, count) {
  const kept = digits.slice(0, count).split("").map(Number)
  if (Number(digits[count] || 0) >= 5) {
    let i = kept.length - 1
    while (i >= 0 && kept[i] === 9) kept[i--] = 0
    if (i < 0) kept.unshift(1)
    else kept[i] += 1
  }
  return kept.join("")
}

function trimmed(text) {
  return text.includes(".") ? text.replace(/0+$/, "").replace(/\.$/, "") : text
}

// <digits> (the first is not 0) with E: 10 significant digits, the point
// after the first; <exponent> is the power of ten of the first digit, or,
// for a whole number (<exponent> 0), its length less one.
function scientific(digits, exponent) {
  let power = exponent || digits.length - 1
  let shown = rounded(digits, 10)
  if (shown.length > 10) {
    // 9.9999999999 rounded is 10: at E−10, that is qalc's edge.
    if (power === -10) throw "an edge"
    shown = shown.slice(0, 10)
    power += 1
  }
  return trimmed(shown[0] + "." + shown.slice(1)) + "E" + (power < 0 ? "−" + -power : power)
}
