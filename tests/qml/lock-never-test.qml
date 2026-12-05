// stub: bin/nova-settings nova-settings
// stub: bin/nova-power-profile nova-power-profile
// stub: bin/nova-idle-lock record
import QtQuick
import Quickshell
import Quickshell.Io
import "lib"
import "plugins/settings" as Settings

// Settings → Lock Screen's "Lock when unused for": with Never, a caption
// under the choice says the screen stays on until you lock it, as the
// screen turns off only under the lock; with a time, there is none. As the
// state says when the page opens, and at once when a choice is made.
ShellRoot {
  id: test

  readonly property string home: Quickshell.env("HOME")
  readonly property string words: "The screen stays on until you lock it."

  function check(ok, what) {
    console.log((ok ? "ok   " : "FAIL ") + what)
  }

  function finish() {
    console.log("DONE")
    Qt.quit()
  }

  Waiter { id: waiter }

  FileView {
    id: stateFile
    path: test.home + "/settings-state.json"
    printErrors: false
    blockWrites: true
  }

  FileView {
    id: callsFile
    path: test.home + "/stub-calls"
    blockAllReads: true
    printErrors: false
  }

  // Whether nova idle lock was run with <value>.
  function ran(value) {
    callsFile.reload()
    return callsFile.text().split("\n").indexOf("nova-idle-lock " + value) >= 0
  }

  Settings.Panel { id: settings }

  // The state Settings reads: the lock after <seconds>, 0 for never.
  function state(seconds) {
    return JSON.stringify({ lock: { seconds: seconds, fingerprint: false } })
  }

  // The first item under Settings' window that <match> takes, or null.
  function find(match) {
    let window = null
    for (const part of settings.data) if (part && part.contentItem !== undefined) window = part
    const queue = window ? [window.contentItem] : []
    while (queue.length) {
      const item = queue.shift()
      if (match(item)) return item
      for (const child of item.children) queue.push(child)
    }
    return null
  }

  function caption() {
    return find(item => item.text === test.words)
  }

  function choice() {
    return find(item => Array.isArray(item.options) && item.options.some(option => option.value === "never"))
  }

  // The Section the caption is in: its title.
  function sectionOf(item) {
    for (let up = item; up; up = up.parent) if (up.framed !== undefined && up.title !== undefined) return up.title
    return ""
  }

  Component.onCompleted: Qt.callLater(timed)

  function timed() {
    stateFile.setText(state(300))
    settings.open(JSON.stringify({ page: "lock" }))
    waiter.when(() => settings.loaded && settings.page === "lock" && choice() !== null && choice().value === "5",
      "Settings opens on Lock Screen, with five minutes chosen", () => {
        check(caption() !== null, "the caption is on the page")
        same(sectionOf(caption()), "LOCK WHEN UNUSED FOR", "under the choice of when the computer locks")
        waiter.stays(() => !caption().visible, "with a time chosen, it is not shown", pickNever)
      })
  }

  function pickNever() {
    stateFile.setText(state(0))
    choice().changed("never")
    check(caption().visible, "Never chosen, it shows at once")
    waiter.when(() => ran("never"), "and nova idle lock never is run", () => {
      waiter.stays(() => caption().visible && choice().value === "never", "it stays once the state is read again", pickTime)
    })
  }

  function pickTime() {
    stateFile.setText(state(600))
    choice().changed("10")
    check(!caption().visible, "a time chosen, it goes at once")
    waiter.when(() => ran("10"), "and nova idle lock 10 is run", () => {
      waiter.stays(() => !caption().visible && choice().value === "10", "and stays gone once the state is read again", reopened)
    })
  }

  // Opened again on a computer that never locks by itself: shown from the start.
  function reopened() {
    settings.close()
    stateFile.setText(state(0))
    settings.open(JSON.stringify({ page: "lock" }))
    waiter.when(() => settings.loaded && choice() !== null && choice().value === "never" && caption().visible,
      "opened on a computer set to Never, the caption shows", () => {
        check(true, "opened on a computer set to Never, the caption shows")
        finish()
      })
  }

  function same(got, want, what) {
    const ok = JSON.stringify(got) === JSON.stringify(want)
    check(ok, what + (ok ? "" : ": got " + JSON.stringify(got) + ", want " + JSON.stringify(want)))
  }
}
