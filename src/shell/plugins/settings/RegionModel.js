.pragma library
// Language & Region's rules, apart from its page: what glibc's locale is to
// Qt, the examples of a region's formats, and the lists to pick a language
// and a region from. A locale here is glibc's name, as `nova locale` has it
// ("it_IT.UTF-8", "sr_RS@latin"); Qt's examples come from its own data
// (CLDR), which Chrome and Qt apps use too, but for what glibc, which the
// rest read, has otherwise: units, and thousands in money.

// Qt's numbers for its Locale enums, which a library does not see.
var LONG = 0       // Locale.LongFormat
var SHORT = 1      // Locale.ShortFormat
var SYMBOL = 1     // Locale.CurrencySymbol
var ISO_CODE = 0   // Locale.CurrencyIsoCode

// As Date.getDay() and Qt's firstDayOfWeek number them.
var DAYS = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]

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

// The units a region measures in, as glibc's LC_MEASUREMENT has them: US
// units in the United States, metric everywhere else. glibc knows no
// third (CLDR's imperial for the UK).
function measurement(qtLocale) {
  return String(qtLocale.name).split("_")[1] === "US" ? "US" : "Metric"
}

// An amount of money, 1234.56, in Qt's words, with its thousands parted as
// glibc parts them: Qt leaves four digits whole in some languages ("1234,56
// €" in Italian), glibc does not ("1.234,56 €").
function money(qtLocale, symbol) {
  const said = Number(1234.56).toLocaleCurrencyString(qtLocale, symbol)
  const amount = Number(1234.56).toLocaleString(qtLocale, "f", 2)
  const parted = qtLocale.groupSeparator
  if (!parted || amount.indexOf(parted) >= 0 || said.indexOf(amount) < 0) return said
  return said.replace(amount, amount.slice(0, 1) + parted + amount.slice(1))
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
    currency: symbol ? money(qtLocale, symbol) : "",
    measurement: measurement(qtLocale),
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

// The country most people who speak a language after its first pick it
// for: British English after American, and so on.
var SECOND = { en: "GB", es: "MX", fr: "CA", pt: "PT", zh: "TW" }

// Where a locale comes among its language's: 0 for the country Qt (CLDR)
// takes the language alone for ("en" is the US, "pt" Brazil), 1 for its
// SECOND, 2 for the others. <likely> caches Qt's answers by language.
function rank(locale, likely) {
  const match = /^([a-z]{2,3})_([A-Z]{2})/.exec(String(locale || ""))
  if (!match) return 2
  if (likely[match[1]] === undefined) likely[match[1]] = String(Qt.locale(match[1]).name)
  if (likely[match[1]] === match[1] + "_" + match[2]) return 0
  return SECOND[match[1]] === match[2] ? 1 : 2
}

// The list to pick from, out of `nova locale list --json`: for "language",
// by language, the countries most pick it for first (rank), then the rest
// by place, so that "english" finds American and British English first;
// for "region", by place and then language. <native>(locale) is the
// locale's own name for itself ("italiano"), or "". Each: { value, name,
// detail }, as PickSheet shows them.
function choices(list, which, native) {
  const byRegion = which === "region"
  const likely = {}
  const out = (list || []).map(function (entry) {
    const own = native ? native(entry.locale) : ""
    const name = byRegion ? placeOf(entry) : named(entry)
    const other = byRegion ? (entry.territory ? entry.language : "") : ""
    const detail = [other, own && own.toLowerCase() !== name.toLowerCase() ? own : ""].filter(Boolean).join(" · ")
    const first = byRegion ? name : String(entry.language || entry.locale || "")
    return { value: entry.locale, name: name, detail: detail, first: first, rank: byRegion ? 0 : rank(entry.locale, likely) }
  })
  out.sort(function (a, b) {
    return a.first.localeCompare(b.first) || a.rank - b.rank || a.name.localeCompare(b.name)
      || a.detail.localeCompare(b.detail) || a.value.localeCompare(b.value)
  })
  return out.map(function (c) { return { value: c.value, name: c.name, detail: c.detail } })
}

// What is set now and not what the session started with: { language,
// region }, each true where they differ. Apps the session started keep the
// old one until the next login. glibc's names are compared as it compares
// them, the codeset's case and dash aside.
function changed(locale) {
  if (!locale || !locale.session) return { language: false, region: false }
  const plain = function (name) {
    return String(name || "").replace(/\.([^@]*)/, function (all, codeset) { return "." + codeset.toLowerCase().replace(/-/g, "") })
  }
  const language = locale.language && locale.language.locale
  const region = locale.region && locale.region.locale
  return { language: !!language && plain(language) !== plain(locale.session.language),
    region: !!region && plain(region) !== plain(locale.session.region) }
}

function pending(locale) {
  const now = changed(locale)
  return now.language || now.region
}

// What the page says while a login is due, naming what changed; "" while
// none is.
function pendingText(locale) {
  const now = changed(locale)
  if (now.language && now.region) return "Apps you open from now on use the new language and formats; log out to have them everywhere."
  if (now.language) return "Apps you open from now on use the new language; log out to have it everywhere."
  if (now.region) return "Apps you open from now on use the new formats; log out to have them everywhere."
  return ""
}
