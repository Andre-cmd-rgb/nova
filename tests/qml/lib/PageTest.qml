import QtQuick

// What the tests of Settings' pages share: a check, the rows and buttons of
// a page by their words, a wait, and a picture.
Waiter {
  id: test

  function same(got, want, what) {
    const ok = JSON.stringify(got) === JSON.stringify(want)
    console.log((ok ? "ok   " : "FAIL ") + what + (ok ? "" : ": got " + JSON.stringify(got) + ", want " + JSON.stringify(want)))
  }

  // What shows of <item> and matches.
  function all(item, match) {
    if (!item || !item.visible) return []
    return Array.from(item.children).reduce((found, child) => found.concat(all(child, match)), match(item) ? [item] : [])
  }

  function rows(page) {
    return all(page, item => item.settingsRow === true && item.label !== undefined)
  }
  function labels(page) {
    return rows(page).map(row => row.label)
  }
  function row(page, label) {
    return rows(page).find(row => row.label === label) || null
  }
  function buttons(under) {
    return all(under, item => typeof item.clicked === "function" && typeof item.text === "string").map(button => button.text)
  }
  function button(under, text) {
    return all(under, item => typeof item.clicked === "function" && item.text === text)[0] || null
  }
  // The words on <item> that are neither a row's label nor its detail.
  function words(item) {
    return all(item, one => typeof one.text === "string" && one.wrapMode !== undefined && one.echoMode === undefined).map(one => one.text)
  }
  // Those that do not fit.
  function cut(item) {
    return all(item, one => one.truncated === true).map(one => one.text)
  }

  function done() {
    console.log("DONE")
    Qt.quit()
  }
}
