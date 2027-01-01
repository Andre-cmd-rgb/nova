.pragma library

// Language & region's words: what glibc's locale is to Qt, how a region
// writes things, and the lists to pick from. A locale is glibc's name for it
// ("it_IT.UTF-8", "sr_RS@latin"). The examples are Qt's (CLDR's), but where
// glibc, which most apps go by, has it otherwise.

const DAYS = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]
// The scripts glibc writes as a modifier, as Qt names them.
const SCRIPTS = { latin: "Latn", cyrillic: "Cyrl", devanagari: "Deva" }

// "it_IT.UTF-8" is Qt's "it_IT", and "sr_RS@latin" its "sr_Latn_RS".
function qtName(locale) {
  const match = /^([a-z]{2,3})(?:_([A-Z]{2}))?(?:\.[^@]*)?(?:@([a-z]+))?$/.exec(String(locale || ""))
  return match ? [match[1], SCRIPTS[match[3]], match[2]].filter(Boolean).join("_") : "C"
}

// One that Qt does not have is its "C".
function known(qtLocale) {
  return !!qtLocale && qtLocale.name !== "C"
}

// 1234.56 in money, its thousands parted as glibc does: Qt leaves four
// digits whole in some languages ("1234,56 €" in Italian).
function money(qtLocale) {
  const symbol = qtLocale.currencySymbol(1) || qtLocale.currencySymbol(0) // Locale.CurrencySymbol, .CurrencyIsoCode
  if (!symbol) return ""
  const said = Number(1234.56).toLocaleCurrencyString(qtLocale, symbol)
  const amount = Number(1234.56).toLocaleString(qtLocale, "f", 2)
  const parted = qtLocale.groupSeparator
  if (!parted || amount.indexOf(parted) >= 0) return said
  return said.replace(amount, amount.slice(0, 1) + parted + amount.slice(1))
}

// How a region writes an evening in December, numbers and money: [{label,
// example}]. glibc knows two systems of units, the United States' and the
// metric one.
function examples(qtLocale) {
  const evening = new Date(2026, 11, 3, 22, 40)
  return [
    { label: "Dates", example: evening.toLocaleDateString(qtLocale, 0) }, // Locale.LongFormat
    { label: "Times", example: evening.toLocaleTimeString(qtLocale, 1) }, // Locale.ShortFormat
    { label: "Numbers", example: Number(1234567.89).toLocaleString(qtLocale, "f", 2) },
    { label: "Money", example: money(qtLocale) },
    { label: "Units", example: /_US$/.test(qtLocale.name) ? "US" : "Metric" },
    { label: "First day of the week", example: DAYS[qtLocale.firstDayOfWeek % 7] }
  ].filter(row => row.example !== "")
}

// "Italian (Italy)", "Esperanto"
function named(entry) {
  const language = (entry || {}).language || (entry || {}).locale || ""
  return entry && entry.territory ? language + " (" + entry.territory + ")" : language
}

// "Italy", "Serbia, Latin"; a locale of no place by its language.
function placeOf(entry) {
  return entry ? entry.territory || entry.language || entry.locale || "" : ""
}

// The country most people pick a language for after its first.
const SECOND = { en: "GB", es: "MX", fr: "CA", pt: "PT", zh: "TW" }

// Where a country comes among its language's: 0 for the one Qt takes the
// language alone for ("en" is the US), 1 for its SECOND, 2 for the others.
function rank(locale, likely) {
  const match = /^([a-z]{2,3})_([A-Z]{2})/.exec(String(locale || ""))
  if (!match) return 2
  const [name, language, country] = match
  if (likely[language] === undefined) likely[language] = String(Qt.locale(language).name)
  return likely[language] === name ? 0 : SECOND[language] === country ? 1 : 2
}

// The list to pick from (PickSheet's {value, name, detail}) out of `nova
// locale list --json`: languages by name, the country most pick one for
// first; regions by place. <native>(locale) is its own name for itself.
function choices(list, which, native) {
  const byRegion = which === "region"
  const likely = {}
  return (list || []).map(entry => {
    const own = native ? native(entry.locale) : ""
    const name = byRegion ? placeOf(entry) : named(entry)
    // "American English" says no more than "English (United States)".
    const same = own.toLowerCase().split(" ").indexOf(String(entry.language || name).toLowerCase()) >= 0
    const beside = [byRegion && entry.territory ? entry.language : "", same ? "" : own]
    return {
      value: entry.locale, name: name, detail: beside.filter(Boolean).join(" · "),
      first: byRegion ? name : entry.language || entry.locale, rank: byRegion ? 0 : rank(entry.locale, likely)
    }
  }).sort((a, b) => a.first.localeCompare(b.first) || a.rank - b.rank || a.name.localeCompare(b.name)
    || a.detail.localeCompare(b.detail) || a.value.localeCompare(b.value))
    .map(({ value, name, detail }) => ({ value, name, detail }))
}

// What the page says while something is set that the session did not start
// with: glibc takes a codeset's name in any case, with and without dashes.
function pendingText(info) {
  const plain = name => String(name || "").replace(/\.[^@]*/, codeset => codeset.toLowerCase().replace(/-/g, ""))
  const differs = which => {
    const now = info && info[which] && info[which].locale
    return !!now && !!info.session && plain(now) !== plain(info.session[which])
  }
  const what = [differs("language") ? "language" : "", differs("region") ? "formats" : ""].filter(Boolean).join(" and ")
  return what === "" ? "" : "Apps you open from now on use the new " + what + ". Log out to have " + (what === "language" ? "it" : "them") + " everywhere."
}
