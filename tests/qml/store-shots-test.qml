// stub: bin/nova-apps-catalog apps
// stub: bin/nova-apps-installed apps
// stub: bin/nova-apps-refresh apps
// stub: bin/nova-apps-behind apps
// stub: bin/nova-apps-autoupdate apps
// stub: bin/nova-apps-shots apps
// stub: bin/nova-apps-size apps
import QtQuick
import Quickshell
import Quickshell.Io
import "lib"
import "plugins/store" as Store

// An app's pictures are each drawn as it comes: nova-apps-shots says a
// picture as soon as it has it, and GIMP's page draws its first while the
// second is still on its way (the stub holds it until the test lets it go),
// rather than both once the slowest is in.
ShellRoot {
  id: test

  readonly property string home: Quickshell.env("HOME")
  readonly property string first: "https://dl.flathub.org/media/gimp.png"
  readonly property string second: "https://dl.flathub.org/media/gimp-2.png"

  function check(ok, what) {
    console.log((ok ? "ok   " : "FAIL ") + what)
  }

  function finish() {
    console.log("DONE")
    Qt.quit()
  }

  Store.Panel { id: store }
  Waiter { id: waiter }

  // The stub holds every picture but the first while shots-held is there,
  // until shots-go is.
  FileView { id: held; path: test.home + "/shots-held"; printErrors: false; onSaved: test.opened() }
  FileView { id: go; path: test.home + "/shots-go"; printErrors: false; onSaved: test.released() }

  function window() {
    for (var i = 0; i < store.data.length; i++)
      if (store.data[i] && store.data[i].contentItem !== undefined) return store.data[i]
    return null
  }

  function all(ok) {
    var found = []
    function walk(item) {
      if (!item) return
      if (ok(item)) found.push(item)
      for (var i = 0; i < item.children.length; i++) walk(item.children[i])
    }
    walk(window().contentItem)
    return found
  }

  function page() {
    var list = all(function (i) { return i.picked !== undefined && i.archSize !== undefined })
    return list.length > 0 ? list[0] : null
  }

  // Whether the page draws the picture at <url>: its file said, and read.
  function drawn(url) {
    return all(function (i) { return i.modelData !== undefined && i.ready !== undefined && i.file !== undefined })
      .some(function (shot) { return shot.modelData.url === url && shot.file !== "" && shot.ready })
  }

  Component.onCompleted: held.setText("1\n")

  function opened() {
    store.open("{}")
    waiter.when(() => store.catalog !== null, "the catalog is read", () => {
      store.show(store.catalog.byId["org.gimp.GIMP"])
      waiter.when(() => page() !== null && page().full !== null && page().entry.shots.length === 2, "GIMP's page, with its two pictures", () => {
        waiter.when(() => drawn(test.first), "the first picture is drawn while the second is on its way", () => {
          check(!page().shotFiles[test.second], "the first picture is drawn while the second is on its way")
          go.setText("1\n")
        })
      })
    })
  }

  function released() {
    waiter.when(() => page().shotFiles[test.second] !== undefined, "then the second, as it comes", () => {
      check(page().shotFiles[test.first] !== undefined, "then the second, as it comes, the first still there")
      test.finish()
    })
  }
}
