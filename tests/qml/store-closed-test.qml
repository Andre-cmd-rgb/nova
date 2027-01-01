// stub: bin/nova apps
// stub: bin/nova-apps-catalog apps
// stub: bin/nova-apps-installed apps
// stub: bin/nova-apps-refresh apps
// stub: bin/nova-apps-autoupdate apps
// stub: bin/nova-apps-job apps
// stub: bin/nova-apps-shots apps
// stub: bin/nova-apps-facts apps
import QtQuick
import Quickshell
import Quickshell.Io
import "lib"
import "plugins/store" as Store

// With its window shut, the App Center asks nothing because a job ended: at
// login, and when nova-apps-job is used by hand. Opening it asks once, and
// what had failed before is not news. An app's page can be asked for before the
// list of apps is read, by a link or a file of Flathub's.
ShellRoot {
  Loader {
    id: loader
    active: false
    sourceComponent: Store.Panel {}
  }

  StoreScene {
    id: scene
    store: loader.item
  }

  FileView {
    id: asked
    path: scene.home + "/installed-calls"
    printErrors: false
    blockAllReads: true
  }

  function times() {
    asked.reload()
    return asked.text().split("\n").filter(Boolean).length
  }

  readonly property string job: "nova-apps-job install foot Foot repo foot"

  Component.onCompleted: scene.play([
    ["", () => scene.ran, () => scene.sh("touch \"$HOME/installed-calls\"; " + job)],
    ["", () => scene.ran, () => { loader.active = true }],
    ["", () => loader.item.jobs.lines === 1, () => scene.sh(job)],
    ["the jobs are followed", () => loader.item.jobs.lines === 2, null],
    ["but nothing is asked while the window is shut", () => times() === 0, () => loader.item.open("{}"), true],
    ["opening it asks", () => loader.item.installed && loader.item.catalog, () => {
      scene.check(times() === 1, "once")
      scene.check(loader.item.statusOf(loader.item.catalog.byId.foot).error === "", "an old failure is not news")
      scene.sh(job)
    }],
    ["a new one is, and asks again", () => times() === 2 && loader.item.statusOf(loader.item.catalog.byId.foot).error !== "", () => { loader.active = false }],

    ["", () => !loader.item, () => { loader.active = true }],
    ["", () => loader.item, () => {
      loader.item.open('{"app":"foot"}')
      scene.check(!loader.item.catalog, "an app is asked for before the list is read")
    }],
    ["its page opens", () => loader.item.shownId === "foot" && scene.button("Discover"), () => scene.press("Discover")],
    ["Back leads to the front page, which has the keys", () => scene.all(item => item.spotlight !== undefined && item.activeFocus).length === 1, null]
  ])
}
