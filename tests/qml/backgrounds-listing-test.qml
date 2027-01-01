// stub: bin/nova-theme backgrounds
import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons as Commons
import "lib"

// Commons/Backgrounds.qml's listing against a stub of nova-theme: a
// nova-theme that fails leaves the backgrounds kept as they were, and one
// that never ends is stopped after the listing's patience, the listing
// asked for meanwhile then read. Before, a stuck `bg list --thumbnails`
// (a picture whose decoder never ended) held every later one for the
// shell's life. And one that had no time for every thumbnail is asked again.
ShellRoot {
  id: test

  readonly property string home: Quickshell.env("HOME")
  readonly property var backgrounds: Commons.Backgrounds

  function check(ok, what) { console.log((ok ? "ok   " : "FAIL ") + what) }

  property int writing: 0
  FileView { id: listFile; path: test.home + "/bg-list"; printErrors: false; onSaved: [test.listed, test.shortened, test.unfinished][test.writing]() }
  FileView { id: failFile; path: test.home + "/bg-fail"; printErrors: false; onSaved: test.failing() }
  FileView { id: hangFile; path: test.home + "/bg-hang"; printErrors: false; onSaved: test.hanging() }

  Waiter { id: waiter; seconds: 5 }
  function when(ready, next, what) { waiter.when(ready, what, next) }

  function finish() {
    console.log("DONE")
    Qt.quit()
  }

  // A row of the listing, with its thumbnail or without.
  function row(name, thumbnail) {
    const made = thumbnail ? Commons.Color.stateHome + "/nova/thumbnails/0123456789abcdef.jpg" : ""
    return ["/n/" + name + ".jpg", made, "nova", "/n/" + name + ".jpg"].join("\t") + "\n"
  }

  Component.onCompleted: listFile.setText(row("nord", true) + row("white", true))

  function listed() {
    backgrounds.read()
    when(() => backgrounds.rows.length === 2, () => failFile.setText("1\n"), "the backgrounds are read")
  }

  function failing() {
    const answers = backgrounds.answers
    backgrounds.read()
    check(backgrounds.listing.running, "a listing runs")
    when(() => !backgrounds.listing.running, () => {
      check(backgrounds.rows.length === 2 && backgrounds.answers === answers,
        "a nova-theme that fails leaves the backgrounds as they were: " + JSON.stringify(backgrounds.rows))
      writing = 1
      listFile.setText(row("nord", true))
    }, "the failed listing ends")
  }

  function shortened() {
    hangFile.setText("1\n")
  }

  // nova-theme makes thumbnails for some seconds at a time.
  function unfinished() {
    backgrounds.patience = 60000
    const answers = backgrounds.answers
    backgrounds.read()
    when(() => backgrounds.answers === answers + 2 && !backgrounds.listing.running, () => {
      check(backgrounds.answers === answers + 2, "with a thumbnail missing it asks again, until nothing is new")
      finish()
    }, "with a thumbnail missing it asks again, until nothing is new")
  }

  function hanging() {
    backgrounds.patience = 300
    backgrounds.read()
    backgrounds.read()
    when(() => backgrounds.rows.length === 1, () => {
      check(!backgrounds.listing.running, "the listing stuck was stopped, and the one asked for meanwhile read")
      writing = 2
      listFile.setText(row("nord", false))
    }, "a listing that never ends is stopped, and the next one answers")
  }
}
