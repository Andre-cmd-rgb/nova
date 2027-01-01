// stub: bin/nova-update-check answers
// stub: bin/nova-update-run answers
import QtQuick
import Quickshell
import Quickshell.Io
import "lib"
import "plugins/settings" as Settings
import "plugins/settings/UpdatesModel.js" as Model

// Software Update: what it says of the updates there are, and an update it
// follows from its password to its end, whoever started it.
ShellRoot {
  id: root

  PageTest { id: test }

  readonly property var list: ({
    checked: 1000, download: 482000000, restart: true, error: null,
    news: [{ title: "mesa needs a hand", url: "https://archlinux.org/news/mesa/", date: "2026-12-30" }, { title: "No", url: "file:///etc/passwd", date: "" }],
    updates: [
      { name: "nova", old: "2.0.0-1", new: "2.0.1-1", size: 21000000, kind: "nova" },
      { name: "firefox", old: "1:130.0-1", new: "1:131.0-1", size: 70000000, kind: "app" },
      { name: "linux-cachyos", old: "7.0.1-1", new: "7.0.2-1", size: 200000000, kind: "system" },
      { name: "mesa", old: "26.1-1", new: "26.1-2", size: 191000000, kind: "system" },
      { name: "Spotify", old: "", new: "", size: 0, kind: "flatpak" },
      { name: "slack-desktop", old: "4.1-1", new: "4.2-1", size: 0, kind: "aur" }
    ]
  })
  readonly property var none: ({ checked: 1000, download: 0, restart: false, error: null, news: [], updates: [] })
  function summary(list, run, began, looking) {
    const said = Model.summary(list, run || null, began === true, looking === true, "2.0.0-1", 1000 + 300)
    return [said.label, said.detail, said.action]
  }

  FloatingWindow {
    implicitWidth: 600
    implicitHeight: 900
    Settings.UpdatesView {
      id: page
      width: 560
      info: ({ version: "2.0.0" })
    }
  }
  property int checks: 0
  property int finishes: 0
  Connections {
    target: page
    function onChecking() { root.checks++ }
    function onFinished() { root.finishes++ }
  }

  FileView { id: update; path: Quickshell.env("HOME") + "/nova-update-run"; blockWrites: true; printErrors: false }
  FileView { id: calls; path: Quickshell.env("HOME") + "/stub-calls"; blockAllReads: true; printErrors: false }
  function called() {
    calls.reload()
    return (calls.text() || "").trim().split("\n")
  }

  Component.onCompleted: Qt.callLater(words)

  function words() {
    test.same(summary(list), ["5 updates", "482 MB to download, a restart at the end", "update"], "what waits: how many, how much, and the restart; the AUR's are not its own")
    test.same(summary(none), ["Up to date", "Nova 2.0.0. Looked for updates 5 minutes ago", "check"], "nothing waits")
    test.same(summary(Object.assign({}, none, { restart: true })), ["Restart to finish the last update", "", "restart"], "but a restart")
    test.same(summary(Object.assign({}, none, { restart: true, error: "The package servers did not answer." }))[2], "restart", "which needs no servers")
    test.same(summary(Object.assign({}, none, { checked: 0 })), ["Could not look for updates", "", "check"], "servers never asked: nobody knows")
    test.same(summary(null, null, false, true), ["Looking for updates…", "", ""], "the first look")
    test.same(summary(Object.assign({}, none, { error: "The package servers did not answer." })), ["Could not look for updates", "The package servers did not answer.", "check"], "servers that do not answer")
    test.same(summary(Object.assign({}, list, { error: "The package servers did not answer." }))[0], "5 updates", "which take nothing from what was found")
    test.same(summary(list, { phase: "failed", text: "Plug in the charger first." }), ["The update did not start", "Plug in the charger first.", "update"], "one that did not start")
    test.same(summary(list, { phase: "failed", text: "The download stopped." }, true), ["The update did not finish", "The download stopped.", "update"], "one cut off")
    test.same(Model.groups(list).map(one => [one.label, one.detail, one.size]), [
      ["Nova", "2.0.0 → 2.0.1", "21 MB"], ["Apps", "firefox", "70 MB"], ["Apps from Flathub", "Spotify", ""],
      ["System (2)", "linux-cachyos, mesa", "391 MB"], ["From the AUR", "slack-desktop", ""]], "each kind, Nova first")
    test.same(Model.groups(list)[3].all, "linux-cachyos  7.0.1 → 7.0.2\nmesa           26.1", "and its versions, without what only packagers count")
    test.same(Model.names([1, 2, 3, 4, 5, 6].map(n => ({ name: "p" + n })), 4), "p1, p2, p3, p4 and 2 more", "a long list is cut short")
    test.same([Model.found("updates"), Model.found("[]"), Model.found("")], [null, null, null], "an answer that is none")
    test.when(() => called().length === 2, "the page asks as it opens", follow)
  }

  function follow() {
    test.same(called().sort(), ["nova-update-check --json", "nova-update-run --json-progress --if-running"], "for what waits, and for an update under way")
    page.take(JSON.stringify(list))
    test.same(test.labels(page), ["5 updates", "Arch Linux, 30 December 2026", "Nova", "Apps", "Apps from Flathub", "System (2)", "From the AUR"], "the page: the news on the web alone, and what will change")
    const words = "These updates do not fit together yet: mesa breaks firefox."
    page.take(JSON.stringify(Object.assign({}, list, { error: words })))
    test.same([test.labels(page)[0], test.words(page).indexOf(words) >= 0], ["5 updates", true], "what is wrong with those that wait is said before they are installed")
    page.take(JSON.stringify(list))
    test.button(page, "Show Versions").clicked()
    test.same(test.words(page).some(text => /linux-cachyos +7\.0\.1 → 7\.0\.2/.test(text)), true, "the versions, when asked for")

    page.hear('{"phase":"password","percent":0,"text":"Waiting for your password"}')
    test.same([test.labels(page), test.buttons(page)], [["Waiting for your password"], []], "the password is asked for")
    page.hear('{"phase":"cancelled","percent":0,"text":"The update was not started."}')
    test.same(test.labels(page)[0], "5 updates", "not given, nothing happened")
    page.hear('{"phase":"install","percent":42,"text":"Installing 2 of 5: mesa"}')
    test.same([test.labels(page), test.row(page, "Updating").detail, test.words(page).indexOf("42 %") >= 0, test.buttons(page)],
      [["Updating"], "Installing 2 of 5: mesa", true, []], "how far it is, and nothing to press")
    page.hear('{"phase":"failed","percent":42,"text":"The download stopped.","detail":"error: x","back":"Choose number 4.","restart":false,"pacnew":[]}')
    test.same([test.labels(page)[0], test.words(page).indexOf("error: x\n\nChoose number 4.") >= 0, test.button(page, "Try Again") !== null],
      ["The update did not finish", true, true], "a failure: what pacman said, and the way back")

    update.setText('{"phase":"check","percent":1,"text":"Looking for updates"}\n'
      + '{"phase":"done","percent":100,"text":"5 packages updated. Restart to finish.","detail":"","back":"","restart":true,"pacnew":["/etc/pacman.conf.pacnew"]}\n')
    test.button(page, "Try Again").clicked()
    test.when(() => test.labels(page)[0] === "Updated", "the update is through", () => {
      test.same(called().pop(), "nova-update-run --json-progress", "one command does it")
      test.same([test.labels(page), test.row(page, "Updated").detail, test.button(page, "Restart Now") !== null, root.finishes],
        [["Updated", "New versions of settings you changed"], "5 packages updated. Restart to finish.", true, 1], "done: the restart, the settings to compare, and the list gone")
      page.progress = null
      page.take(JSON.stringify(none))
      test.button(page, "Check Now").clicked()
      test.same(root.checks, 1, "Check Now looks for firmware too")
      test.when(() => called().indexOf("nova-update-check --json --refresh") >= 0, "and asks the servers anew", test.done)
    })
  }
}
