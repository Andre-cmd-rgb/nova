// stub: bin/nova-settings nova-settings
// stub: bin/nova-power-profile nova-power-profile
// stub: bin/nova-battery nova-battery
// stub: bin/nova-shortcuts nova-shortcuts
// stub: bin/nova-hyprland-toggle record
// stub: bin/nova-theme backgrounds
import QtQuick
import Quickshell
import Quickshell.Io
import "plugins/settings" as Settings
import "lib"

// Settings → Appearance → Window borders, over a nova-settings state of the
// test's (stubs/nova-settings): on as the state has it, and on when it says
// nothing; a click turns it off with Nova's toggle for it, at once, and on
// again; and while there are no gaps between windows, which takes the
// borders away too, the row says so.
ShellRoot {
  id: test

  readonly property string home: Quickshell.env("HOME")

  function same(got, want, what) {
    const ok = JSON.stringify(got) === JSON.stringify(want)
    console.log((ok ? "ok   " : "FAIL ") + what + (ok ? "" : ": got " + JSON.stringify(got) + ", want " + JSON.stringify(want)))
  }

  function finish() {
    console.log("DONE")
    Qt.quit()
  }

  Waiter { id: waiter }

  FileView { id: stateFile; path: test.home + "/settings-state.json"; printErrors: false; blockWrites: true }
  FileView { id: calls; path: test.home + "/stub-calls"; printErrors: false; blockAllReads: true }

  Settings.Panel { id: settings }

  function window() {
    for (const part of settings.data) if (part && part.contentItem !== undefined) return part
    return null
  }

  function all(item, match) {
    let found = match(item) ? [item] : []
    for (let i = 0; i < item.children.length; i++) found = found.concat(all(item.children[i], match))
    return found
  }

  function row() {
    const w = window()
    return w ? all(w.contentItem, item => item.label === "Window borders" && item.checked !== undefined && typeof item.clicked === "function")[0] || null : null
  }

  // The Section the row is in, by its title.
  function sectionOf(item) {
    while (item && item.framed === undefined) item = item.parent
    return item
  }

  // The toggles asked for, in order: the power modes' stub notes its own
  // calls in the same file.
  function asked() {
    calls.reload()
    return calls.text().split("\n").filter(line => line.startsWith("nova-hyprland-toggle "))
  }

  function state(appearance) {
    stateFile.setText(JSON.stringify({ appearance: appearance }))
  }

  // Settings' state (SettingsState): nothing running, waiting or laid over.
  function idle() {
    let s = null
    for (const part of settings.data) if (part && part.actionProc !== undefined) s = part
    return settings.loaded && s !== null && !s.actionProc.running && !s.stateProc.running && s.queue.length === 0 && s.asked.length === 0
  }

  // A turn later: Quickshell takes Qt.quit() only once the shell is up.
  Component.onCompleted: Qt.callLater(begin)

  function begin() {
    state({ theme: "white", windowBorders: true, windowGaps: true })
    settings.open(JSON.stringify({ page: "appearance" }))
    waiter.when(() => settings.loaded && row() !== null, "Appearance opens, with the row", () => {
      const section = sectionOf(row())
      same(section ? [section.title, section.framed] : null, ["WINDOWS", true], "in a framed section of its own, WINDOWS")
      same([row().checked, row().detail], [true, ""], "on, as the state has it, with nothing under it")
      // What the toggle leaves behind once it has run: no borders.
      state({ theme: "white", windowBorders: false, windowGaps: true })
      row().clicked()
      same(row().checked, false, "a click shows it off at once")
      waiter.when(() => asked().length === 1 && idle(), "the toggle runs", turnedOff)
    })
  }

  function turnedOff() {
    same(asked(), ["nova-hyprland-toggle window-no-borders on"], "off is Nova's toggle for it, on")
    same(row().checked, false, "and read back, it stays off")
    state({ theme: "white", windowBorders: true, windowGaps: true })
    row().clicked()
    same(row().checked, true, "a second click shows it on at once")
    waiter.when(() => asked().length === 2 && idle(), "the toggle runs again", turnedOn)
  }

  function turnedOn() {
    same(asked()[1], "nova-hyprland-toggle window-no-borders off", "on again is the toggle, off")
    same(row().checked, true, "and read back, it stays on")
    // No gaps, from the menu or its keys, takes the borders away too.
    state({ theme: "white", windowBorders: true, windowGaps: false })
    settings.close()
    settings.open(JSON.stringify({ page: "appearance" }))
    waiter.when(() => idle() && row() !== null && row().detail !== "", "the state is read as it opens again", () => {
      same([row().checked, row().detail], [true, "Hidden while there are no gaps between windows"],
        "with no gaps it stays on, and says the borders are hidden")
      // A state that says nothing of them: an older nova-settings.
      state({ theme: "white" })
      settings.close()
      settings.open(JSON.stringify({ page: "appearance" }))
      waiter.when(() => idle() && row() !== null && row().detail === "", "read again", () => {
        same(row().checked, true, "a state that says nothing of them: on, Nova's default")
        same(asked().length, 2, "and opening runs no toggle")
        finish()
      })
    })
  }
}
