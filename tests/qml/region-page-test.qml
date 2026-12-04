// stub: bin/nova-locale nova-locale
import QtQuick
import Quickshell
import "plugins/settings"
import "plugins/settings/RegionModel.js" as Model

// Settings → Language & Region, over a nova locale of the test's
// (stubs/nova-locale): glibc's names as Qt takes them, the examples of a
// region's formats (glibc's units and thousands), the language and the
// region found by typing and picked, the commonest English first, the row
// under the pointer lit only as it moves, and the line that says a login is
// due once they differ from what the session started with.
ShellRoot {
  id: test

  property Item stage: Item { width: 700; height: 900 }
  property var sent: []

  function check(name, got, want) {
    const same = JSON.stringify(got) === JSON.stringify(want)
    console.log((same ? "ok   " : "FAIL ") + name + (same ? "" : ": got " + JSON.stringify(got) + ", want " + JSON.stringify(want)))
  }

  function all(item, test) {
    let found = test(item) ? [item] : []
    for (let i = 0; i < item.children.length; i++) found = found.concat(all(item.children[i], test))
    return found
  }

  function line(view, label) {
    return all(view, item => item.label === label && item.detail !== undefined && item.control !== undefined)[0]
  }

  // An example's words: the text at the end of its line.
  function example(view, label) {
    const row = line(view, label)
    return row ? all(row, item => item !== row && typeof item.text === "string" && item.wrapMode === Text.NoWrap).pop().text : null
  }

  function button(under, text) {
    return all(under, item => item.text === text && typeof item.clicked === "function")[0]
  }

  function sheet(title) {
    return all(stage, item => item.title === title && typeof item.picked === "function")[0]
  }

  function listOf(sheet) {
    return all(sheet, item => item.indexAt !== undefined && item.currentIndex !== undefined)[0]
  }

  function caption(view, words) {
    return all(view, item => typeof item.text === "string" && item.text.indexOf(words) === 0 && item.wrapMode !== undefined)[0]
  }

  Component {
    id: page
    RegionView {}
  }

  readonly property var us: ({ locale: "en_US.UTF-8", language: "English", territory: "United States" })
  readonly property var uk: ({ locale: "en_GB.UTF-8", language: "English", territory: "United Kingdom" })
  readonly property var italy: ({ locale: "it_IT.UTF-8", language: "Italian", territory: "Italy" })

  // A turn later: Quickshell takes Qt.quit() only once the shell is up.
  Component.onCompleted: Qt.callLater(run)

  function run() {
    check("glibc's names as Qt takes them",
      ["it_IT.UTF-8", "sr_RS@latin", "uz_UZ@cyrillic", "ca_ES@valencia", "eo", "de_DE", "C.UTF-8", "", "../x"].map(Model.qtName),
      ["it_IT", "sr_Latn_RS", "uz_Cyrl_UZ", "ca_ES", "eo", "de_DE", "C", "C", "C"])
    check("one Qt has not is no example", [Model.known(Qt.locale("xx_YY")), Model.known(Qt.locale("it_IT"))], [false, true])
    const gb = Model.examples(Qt.locale("en_GB"), Model.sample())
    check("the UK's formats", gb, { date: "Thursday, 3 December 2026", time: "22:40", number: "1,234,567.89", currency: "£1,234.56",
      measurement: "Metric", firstDay: "Monday" })
    const usa = Model.examples(Qt.locale("en_US"), Model.sample())
    // CLDR's spaces: narrow before PM, and no break before the euro.
    check("the US's", [usa.date, usa.time, usa.measurement, usa.firstDay], ["Thursday, December 3, 2026", "10:40\u202fPM", "US", "Sunday"])
    const de = Model.examples(Qt.locale("de_DE"), Model.sample())
    check("Germany's, in German", [de.date, de.number, de.currency, de.measurement], ["Donnerstag, 3. Dezember 2026", "1.234.567,89", "1.234,56\u00a0€", "Metric"])
    check("thousands in money parted as glibc parts them, where Qt leaves four digits whole",
      [Model.examples(Qt.locale("it_IT"), Model.sample()).currency, Model.examples(Qt.locale("es_ES"), Model.sample()).currency],
      ["1.234,56\u00a0€", "1.234,56\u00a0€"])
    check("US units in the US alone, as glibc has them", ["en_US", "es_US", "en_GB", "my_MM", "en_LR"].map(n => Model.measurement(Qt.locale(n))),
      ["US", "US", "Metric", "Metric", "Metric"])
    check("a locale for a person", [Model.named(italy), Model.named({ locale: "eo", language: "Esperanto", territory: "" }), Model.placeOf(italy), Model.placeOf({ locale: "eo", language: "Esperanto" })],
      ["Italian (Italy)", "Esperanto", "Italy", "Esperanto"])
    const list = [italy, uk, { locale: "eo", language: "Esperanto", territory: "" }]
    check("languages by language, regions by place, each with its own name for itself",
      [Model.choices(list, "language", n => n === "it_IT.UTF-8" ? "italiano" : ""), Model.choices(list, "region", () => "")],
      [[{ value: "en_GB.UTF-8", name: "English (United Kingdom)", detail: "" }, { value: "eo", name: "Esperanto", detail: "" }, { value: "it_IT.UTF-8", name: "Italian (Italy)", detail: "italiano" }],
       [{ value: "eo", name: "Esperanto", detail: "" }, { value: "it_IT.UTF-8", name: "Italy", detail: "Italian" }, { value: "en_GB.UTF-8", name: "United Kingdom", detail: "English" }]])
    const english = ["en_AG", "en_AU.UTF-8", "en_GB.UTF-8", "en_US.UTF-8", "pt_PT.UTF-8", "pt_BR.UTF-8", "pt_AO"].map(locale =>
      ({ locale: locale, language: locale.indexOf("en") === 0 ? "English" : "Portuguese", territory: locale.slice(3, 5) }))
    check("a language's commonest countries first, then the others by place",
      Model.choices(english, "language", () => "").map(c => c.value), ["en_US.UTF-8", "en_GB.UTF-8", "en_AG", "en_AU.UTF-8", "pt_BR.UTF-8", "pt_PT.UTF-8", "pt_AO"])
    check("a login is due only where the session's differs, glibc's way of writing it aside",
      [Model.pending({ language: us, region: uk, session: { language: "en_US.utf8", region: "en_GB.UTF-8" } }),
       Model.pending({ language: italy, region: uk, session: { language: "en_US.UTF-8", region: "en_GB.UTF-8" } }),
       Model.pending({ language: us, region: italy, session: { language: "en_US.UTF-8", region: "en_US.UTF-8" } }), Model.pending({})],
      [false, true, true, false])

    const view = page.createObject(stage, { locale: { language: us, region: uk, own: true, session: { language: "en_US.UTF-8", region: "en_GB.UTF-8" } }, overlayParent: stage })
    view.command.connect((argv, changes) => test.sent.push({ argv: argv.join(" "), changes: changes }))
    check("Nova's own language said, once", !!caption(view, "Nova's own menus and settings are in English"), true)
    check("the language and the region", [line(view, "Language for apps").detail, line(view, "Region").detail], ["English (United States)", "United Kingdom"])
    check("an example of each format, in the region's",
      ["Dates", "Times", "Numbers", "Currency", "Measurement units", "First day of the week"].map(l => example(view, l)),
      ["Thursday, 3 December 2026", "22:40", "1,234,567.89", "£1,234.56", "Metric", "Monday"])
    check("as the session has them: no login due", Model.pendingText(view.locale), "")

    wait(() => view.listRead, () => {
      button(line(view, "Region"), "Change…").clicked()
      const regions = sheet("Region")
      check("the regions, by place", regions.found.map(c => c.name),
        ["Antigua & Barbuda", "Australia", "Brazil", "Germany", "Italy", "Serbia, Latin", "United Kingdom", "United States"])
      const search = all(regions, item => item.placeholderText === "Search")[0]
      search.text = "ital"
      search.accepted()
      check("Italy picked: its formats, the place said at once", sent,
        [{ argv: "nova-locale region it_IT.UTF-8", changes: { region: italy } }])

      view.locale = { language: us, region: italy, own: true, session: { language: "en_US.UTF-8", region: "en_GB.UTF-8" } }
      check("Italy's formats shown, in Italian", [line(view, "Region").detail, example(view, "Dates"), example(view, "First day of the week")],
        ["Italy", "giovedì 3 dicembre 2026", "Monday"])
      check("and a login said to be due, for the formats", caption(view, "Apps you open from now on").text,
        "Apps you open from now on use the new formats; log out to have them everywhere.")
      view.locale = { language: italy, region: italy, own: true, session: { language: "en_US.UTF-8", region: "en_GB.UTF-8" } }
      check("for both", caption(view, "Apps you open from now on").text,
        "Apps you open from now on use the new language and formats; log out to have them everywhere.")
      view.locale = { language: us, region: italy, own: true, session: { language: "en_US.UTF-8", region: "en_GB.UTF-8" } }

      sent = []
      button(line(view, "Language for apps"), "Change…").clicked()
      const languages = sheet("Language for Apps")
      const field = all(languages, item => item.placeholderText === "Search")[0]
      check("opened on the language in use", languages.found[listOf(languages).currentIndex].value, "en_US.UTF-8")
      field.text = "english"
      check("English found: the United States first, then the United Kingdom, then the others by place",
        languages.found.map(c => c.value), ["en_US.UTF-8", "en_GB.UTF-8", "en_AG", "en_AU.UTF-8"])

      // The pointer lights the row under it as it moves, and only then.
      const rows = listOf(languages)
      const over = index => rows.mapToItem(null, 20, index * rows.currentItem.height + 5 - rows.contentY)
      languages.open("en_US.UTF-8")
      field.text = "english"
      rows.currentIndex = 0
      languages.follow(over(2))
      check("not a pointer where the sheet opens", rows.currentIndex, 0)
      languages.follow(over(3))
      check("a pointer that moves lights the row under it", rows.currentIndex, 3)
      rows.currentIndex = 1
      languages.follow(over(3))
      check("one at rest takes nothing back from the keys", rows.currentIndex, 1)

      field.text = "deutsch"
      check("a language found by its own name", languages.found.map(c => c.value), ["de_DE.UTF-8"])
      field.text = "serb"
      languages.pick(0)
      check("Serbian in Latin picked", sent,
        [{ argv: "nova-locale language sr_RS@latin", changes: { language: { locale: "sr_RS@latin", language: "Serbian", territory: "Serbia, Latin" } } }])

      view.locale = { language: us, region: { locale: "xx_YY.UTF-8", language: "xx", territory: "" }, session: {} }
      check("a region Qt has not: no examples, rather than C's", line(view, "Dates"), undefined)

      console.log("DONE")
      Qt.quit()
    })
  }

  // Calls <then> once <ready>() holds, looking every 20 ms, for 5 s at most.
  function wait(ready, then) {
    const started = Date.now()
    const timer = Qt.createQmlObject("import QtQuick; Timer { interval: 20; repeat: true; running: true }", test)
    timer.triggered.connect(() => {
      if (!ready() && Date.now() - started < 5000) return
      timer.stop()
      if (!ready()) console.log("FAIL waited 5 s for the list")
      then()
    })
  }
}
