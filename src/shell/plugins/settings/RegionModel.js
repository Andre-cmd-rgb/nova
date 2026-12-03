.pragma library
// Language & Region's rules, apart from its page: what glibc's locale is to
// Qt, the examples of a region's formats, and the lists to pick a language
// and a region from. A locale here is glibc's name, as `nova locale` has it
// ("it_IT.UTF-8", "sr_RS@latin"); Qt's examples come from its own data
// (CLDR), which Chrome and Qt apps use too.

// Qt's numbers for its Locale enums, which a library does not see.
var LONG = 0       // Locale.LongFormat
var SHORT = 1      // Locale.ShortFormat
var SYMBOL = 1     // Locale.CurrencySymbol
var ISO_CODE = 0   // Locale.CurrencyIsoCode

// As Date.getDay() and Qt's firstDayOfWeek number them.
var DAYS = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]
// As Qt's measurementSystem numbers them.
var MEASURES = ["Metric", "US", "Imperial (UK)"]

// The scripts glibc writes as a modifier, as Qt names them.
var SCRIPTS = { latin: "Latn", cyrillic: "Cyrl", devanagari: "Deva" }

// The moment every example shows: a Thursday evening, the 3rd of December.
function sample() {
  return new Date(2026, 11, 3, 22, 40)
}

// glibc's name as Qt takes it: "it_IT.UTF-8" is "it_IT", "sr_RS@latin"
// "sr_Latn_RS". A modifier that is no script (valencia) is left out.
function qtName(locale) {
  const match = /^([a-z]{2,3})(?:_([A-Z]{2}))?(?:\.[^@]*)?(?:@([a-z]+))?$/.exec(String(locale || ""))
  if (!match) return "C"
  const script = SCRIPTS[match[3]]
  return [match[1]].concat(script ? [script] : []).concat(match[2] ? [match[2]] : []).join("_")
}

// Whether Qt has the locale at all: one it has not is its "C".
function known(qtLocale) {
  return !!qtLocale && qtLocale.name !== "C"
}

// How a region writes <when> and its numbers, from Qt's locale:
// { date, time, number, currency, measurement, firstDay }; currency is ""
// where Qt knows no symbol for it.
function examples(qtLocale, when) {
  const at = when || sample()
  const symbol = qtLocale.currencySymbol(SYMBOL) || qtLocale.currencySymbol(ISO_CODE)
  return {
    date: at.toLocaleDateString(qtLocale, LONG),
    time: at.toLocaleTimeString(qtLocale, SHORT),
    number: Number(1234567.89).toLocaleString(qtLocale, "f", 2),
    currency: symbol ? Number(1234.56).toLocaleCurrencyString(qtLocale, symbol) : "",
    measurement: MEASURES[qtLocale.measurementSystem] || MEASURES[0],
    firstDay: DAYS[qtLocale.firstDayOfWeek % 7] || DAYS[1]
  }
}

// A locale as `nova locale` describes it ({locale, language, territory}),
// for a person: "Italian (Italy)", "Esperanto".
function named(entry) {
  if (!entry) return ""
  const language = entry.language || entry.locale || ""
  return entry.territory ? language + " (" + entry.territory + ")" : language
}

// A region by its place first: "Italy", "Serbia, Latin"; a locale of no
// place by its language.
function placeOf(entry) {
  if (!entry) return ""
  return entry.territory || entry.language || entry.locale || ""
}

// The list to pick from, out of `nova locale list --json`: for "language",
// by language and then place; for "region", by place and then language.
// <native>(locale) is the locale's own name for itself ("italiano"), or "".
// Each: { value, name, detail }, as PickSheet shows them.
function choices(list, which, native) {
  const byRegion = which === "region"
  const out = (list || []).map(function (entry) {
    const own = native ? native(entry.locale) : ""
    const name = byRegion ? placeOf(entry) : named(entry)
    const other = byRegion ? (entry.territory ? entry.language : "") : ""
    const detail = [other, own && own.toLowerCase() !== name.toLowerCase() ? own : ""].filter(Boolean).join(" · ")
    return { value: entry.locale, name: name, detail: detail }
  })
  return out.sort(function (a, b) {
    return a.name.localeCompare(b.name) || a.detail.localeCompare(b.detail) || a.value.localeCompare(b.value)
  })
}

// Whether what the session started with is not what is set now: apps the
// session started keep the old one until the next login. glibc's names are
// compared as it compares them, the codeset's case and dash aside.
function pending(locale) {
  if (!locale || !locale.session) return false
  const plain = function (name) {
    return String(name || "").replace(/\.([^@]*)/, function (all, codeset) { return "." + codeset.toLowerCase().replace(/-/g, "") })
  }
  const language = locale.language && locale.language.locale
  const region = locale.region && locale.region.locale
  return (!!language && plain(language) !== plain(locale.session.language))
    || (!!region && plain(region) !== plain(locale.session.region))
}
