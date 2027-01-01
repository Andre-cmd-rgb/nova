// stub: bin/nova-locale nova-locale
import QtQuick
import Quickshell
import "lib"
import "plugins/settings"
import "plugins/settings/RegionModel.js" as Model

// Settings → Language & region, over stubs/nova-locale: glibc's names as Qt
// takes them, how a region writes things, the language and the region found
// by typing and picked, and the line that says a login is due.
ShellRoot {
  id: root

  PageTest { id: test }
  Item { id: stage; width: 700; height: 900 }
  property var sent: []

  readonly property var us: ({ locale: "en_US.UTF-8", language: "English", territory: "United States" })
  readonly property var uk: ({ locale: "en_GB.UTF-8", language: "English", territory: "United Kingdom" })
  readonly property var italy: ({ locale: "it_IT.UTF-8", language: "Italian", territory: "Italy" })
  readonly property var esperanto: ({ locale: "eo", language: "Esperanto", territory: "" })
  readonly property var session: ({ language: "en_US.utf8", region: "en_GB.UTF-8" })

  RegionView {
    id: page
    parent: stage
    width: 560
    overlayParent: stage
    info: ({ language: root.us, region: root.uk, session: root.session })
    run: (argv, changes) => root.sent.push([argv.join(" "), changes])
  }

  function examples(name) {
    return Model.examples(Qt.locale(name)).map(one => one.example)
  }
  // What a row says at its end.
  function at(label) {
    const row = test.row(page, label)
    return row ? test.words(row).pop() : null
  }
  function sheet(title) {
    return test.all(stage, item => item.title === title && typeof item.picked === "function")[0]
  }
  function listOf(sheet) {
    return test.all(sheet, item => item.indexAt !== undefined && item.currentIndex !== undefined)[0]
  }

  // A turn later: Quickshell takes Qt.quit() only once the shell is up.
  Component.onCompleted: Qt.callLater(words)

  function words() {
    test.same(["it_IT.UTF-8", "sr_RS@latin", "uz_UZ@cyrillic", "ca_ES@valencia", "eo", "de_DE", "C.UTF-8", "", "../x"].map(Model.qtName),
      ["it_IT", "sr_Latn_RS", "uz_Cyrl_UZ", "ca_ES", "eo", "de_DE", "C", "C", "C"], "glibc's names as Qt takes them")
    // CLDR's spaces: narrow before PM, and no break before the euro.
    test.same(examples("en_US"), ["Thursday, December 3, 2026", "10:40\u202fPM", "1,234,567.89", "$1,234.56", "US", "Sunday"], "the US's way of writing")
    test.same(examples("de_DE"), ["Donnerstag, 3. Dezember 2026", "22:40", "1.234.567,89", "1.234,56\u00a0€", "Metric", "Monday"], "Germany's, in German")
    test.same(["it_IT", "es_ES"].map(name => Model.money(Qt.locale(name))), ["1.234,56\u00a0€", "1.234,56\u00a0€"], "thousands in money parted as glibc parts them")
    test.same(["es_US", "en_GB", "en_LR"].map(name => examples(name)[4]), ["US", "Metric", "Metric"], "US units in the US alone, as glibc has them")
    test.same([italy, esperanto].map(Model.named).concat([italy, esperanto].map(Model.placeOf)), ["Italian (Italy)", "Esperanto", "Italy", "Esperanto"], "a locale in words")
    test.same([Model.choices([italy, uk, esperanto], "language", name => name === "it_IT.UTF-8" ? "italiano" : "").map(one => [one.name, one.detail]),
      Model.choices([italy, uk, esperanto], "region", () => "").map(one => [one.name, one.detail])],
      [[["English (United Kingdom)", ""], ["Esperanto", ""], ["Italian (Italy)", "italiano"]],
       [["Esperanto", ""], ["Italy", "Italian"], ["United Kingdom", "English"]]], "languages by language, regions by place, each with its own name for itself")
    test.same(["language", "region"].map(which => Model.choices([uk], which, () => "British English")[0].detail), ["", "English"], "a name for itself that says the same again is left out")
    const many = ["en_AG", "en_AU.UTF-8", "en_GB.UTF-8", "en_US.UTF-8", "pt_PT.UTF-8", "pt_BR.UTF-8", "pt_AO"].map(locale =>
      ({ locale: locale, language: locale.indexOf("en") === 0 ? "English" : "Portuguese", territory: locale.slice(3, 5) }))
    test.same(Model.choices(many, "language", () => "").map(one => one.value),
      ["en_US.UTF-8", "en_GB.UTF-8", "en_AG", "en_AU.UTF-8", "pt_BR.UTF-8", "pt_PT.UTF-8", "pt_AO"], "a language's commonest countries first")

    test.same([test.row(page, "Language for apps").detail, test.row(page, "Region").detail, at("Dates"), at("First day of the week")],
      ["English (United States)", "United Kingdom", "Thursday, 3 December 2026", "Monday"], "the page: the language, the region and its ways")
    test.same(Model.pendingText(page.info), "", "the session has them: no login due")
    test.when(() => page.listRead, "the list is read", pick)
  }

  function pick() {
    test.button(test.row(page, "Region"), "Change…").clicked()
    const regions = sheet("Region")
    test.same(regions.found.map(one => one.name),
      ["Antigua & Barbuda", "Australia", "Brazil", "Germany", "Italy", "Serbia, Latin", "United Kingdom", "United States"], "the regions, by place")
    const search = test.all(regions, item => item.placeholderText === "Search")[0]
    search.text = "ital"
    regions.accepted()
    test.same([sent[0][0], sent[0][1].region.territory], ["nova-locale region it_IT.UTF-8", "Italy"], "one picked: its place shows at once")
    page.info = { language: us, region: italy, session: session }
    test.same([at("Dates"), test.words(page).pop()], ["giovedì 3 dicembre 2026", "Apps you open from now on use the new formats. Log out to have them everywhere."], "its ways, and a login due")
    page.info = { language: italy, region: uk, session: session }
    test.same(test.words(page).pop(), "Apps you open from now on use the new language. Log out to have it everywhere.", "for the language alone")

    page.info = { language: us, region: uk, session: session }
    test.button(test.row(page, "Language for apps"), "Change…").clicked()
    const languages = sheet("Language for apps")
    const field = test.all(languages, item => item.placeholderText === "Search")[0]
    test.same(languages.found[listOf(languages).currentIndex].value, "en_US.UTF-8", "the sheet opens on the language in use")
    test.same(test.all(listOf(languages), item => item.Accessible.focused).map(row => [row.Accessible.role === Accessible.ListItem, row.Accessible.name.startsWith("English (United States)")]),
      [[true, true]], "which a screen reader is told")
    field.text = "deutsch"
    test.same(languages.found.map(one => one.value), ["de_DE.UTF-8"], "a language found by its own name")
    field.text = "serb"
    languages.pick(0)
    test.same(sent[1][0], "nova-locale language sr_RS@latin", "and picked")

    page.info = { language: us, region: { locale: "xx_YY.UTF-8", language: "xx", territory: "" }, session: {} }
    test.same(test.row(page, "Dates"), null, "a region Qt has not: no examples, rather than C's")
    test.done()
  }
}
