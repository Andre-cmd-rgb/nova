// stub: bin/nova-shortcuts nova-shortcuts
import QtQuick
import Quickshell
import Quickshell.Io
import "plugins/settings" as Settings
import "plugins/settings/ShortcutsModel.js" as Model

// Settings' Keyboard Shortcuts against a stub of nova-shortcuts: the list and
// the search in it, keys recorded as Hyprland writes them, a clash named before
// anything changes and the keys taken over, a refusal said on its row, and the
// switch and the ways back to the defaults.
ShellRoot {
  id: test

  readonly property string home: Quickshell.env("HOME")

  function check(ok, what) { console.log((ok ? "ok   " : "FAIL ") + what) }
  function same(got, want, what) {
    const equal = JSON.stringify(got) === JSON.stringify(want)
    console.log((equal ? "ok   " : "FAIL ") + what + (equal ? "" : ": got " + JSON.stringify(got) + ", want " + JSON.stringify(want)))
  }

  Item {
    width: 700
    height: 900
    Settings.ShortcutsView { id: page; width: 700 }
  }

  FileView { id: ranFile; path: test.home + "/sc-ran"; blockAllReads: true; printErrors: false; onSaved: test.saved() }
  FileView { id: refuseFile; path: test.home + "/sc-refuse"; printErrors: false; onSaved: test.saved() }

  property var then: null
  function write(file, text, next) {
    then = next
    file.setText(text)
  }
  function saved() {
    const next = then
    then = null
    if (next) next()
  }

  function ran() {
    ranFile.reload()
    return ranFile.text().trim().split("\n").filter(line => line !== "")
  }

  function restoreAll() {
    return all(page, item => item.text === "Restore All Defaults" && typeof item.clicked === "function")[0]
  }

  function all(item, test) {
    let found = []
    const below = item.contentItem ? [item.contentItem] : item.children
    for (const child of below) {
      if (test(child)) found.push(child)
      found = found.concat(all(child, test))
    }
    return found
  }

  // The row (a ListRow) of the shortcut named <label>.
  function row(label) {
    return all(page, item => item.label === label && item.detail !== undefined)[0]
  }
  function capsOf(line) {
    return all(line, item => item.lit !== undefined && item.faded !== undefined && item.visible).map(cap => cap.text)
  }
  function button(line, text) {
    return all(line, item => item.text === text && typeof item.clicked === "function" && item.visible)[0]
  }
  function switchOf(line) {
    return all(line, item => typeof item.toggled === "function" && item.checked !== undefined)[0]
  }
  function restoreOf(line) {
    return all(line, item => item.tooltipText === "Restore Default")[0]
  }

  // A key press as Qt gives it.
  function press(key, modifiers, scanCode) {
    const event = { key: key, modifiers: modifiers, nativeScanCode: scanCode, accepted: false }
    page.pressed(event)
    return event.accepted
  }

  // The steps, one after another: a function to run, or { until, what }.
  property var steps: []
  function go(list) {
    steps = list
    advance()
  }
  function advance() {
    if (steps.length === 0) {
      console.log("DONE")
      Qt.quit()
      return
    }
    const step = steps.shift()
    if (typeof step === "function") {
      step()
      Qt.callLater(advance)
    } else {
      waiter.step = step
      waiter.tries = 0
      waiter.restart()
    }
  }

  Timer {
    id: waiter
    property var step: null
    property int tries: 0
    interval: 50
    repeat: true
    onTriggered: {
      if (step.until()) {
        stop()
        advance()
      } else if (++tries > 100) {
        stop()
        test.check(false, step.what)
        steps = []
        console.log("DONE")
        Qt.quit()
      }
    }
  }

  function until(cond, what) { return { until: cond, what: what } }

  readonly property int meta: 0x10000000
  readonly property int shift: 0x02000000
  readonly property int ctrl: 0x04000000
  readonly property int alt: 0x08000000

  Component.onCompleted: go([
    until(() => page.loaded, "the page reads the shortcuts"),
    () => {
      same(page.sections.map(s => s.name), ["Windows", "Apps", "System"], "the sections, in the list's order")
      same(all(page, item => item.title !== undefined && item.visible && typeof item.title === "string" && item.title !== "").map(s => s.title),
        ["WINDOWS", "APPS", "SYSTEM", "YOUR OWN"], "each a section of Settings, and the user's own keys last")
      same(capsOf(row("Close window")), ["Super", "Q"], "a shortcut's keys as key caps")
      same(row("Close window").detail, "Default: Super + W", "one changed says the keys it comes with")
      check(capsOf(row("Browser")).length === 3 && all(row("Browser"), item => item.faded === true).length === 3, "the keys of one turned off are dimmed")
      same(row("Float or tile window").detail, "", "one as Nova has it says nothing")
      same(row("Editor").detail, "Hyprland has not taken these keys", "one whose keys Hyprland did not take says so")
      same([restoreOf(row("Close window")).enabled, restoreOf(row("Browser")).enabled, restoreOf(row("Terminal")).enabled],
        [true, true, false], "Restore Default only where it is not as Nova has it")
      same([switchOf(row("Close window")).checked, switchOf(row("Browser")).checked], [true, false], "the switch shows whether it is on")
      same(capsOf(row("SSH")), ["Super", "Shift", "R"], "the user's own keys are listed")
      same(row("SSH").detail, "In your Hyprland config", "as the config's")

      // Found as it is typed.
      const search = all(page, item => item.placeholderText === "Search shortcuts")[0]
      const found = typed => {
        search.text = typed
        return all(page, item => item.label !== undefined && item.settingsRow === true && item.visible).map(line => line.label)
      }
      same(found("close"), ["Close window"], "a shortcut is found by its name")
      same(found("super+q"), ["Close window"], "by its keys")
      same(found("apps"), ["Terminal", "Browser", "Editor"], "by its section")
      same(found("ssh"), ["SSH"], "and so are the user's own")
      same([found("zzz"), all(page, item => item.text === "No shortcuts found")[0].visible], [[], true], "nothing found says so")
      search.text = ""

      // Recording: a modifier alone is waited on, then the key is sent.
      page.record("close-window")
      same(capsOf(row("Close window")), ["…"], "a click waits for the new keys")
      check(press(0x01000022, meta, 133), "Super alone is taken")
      same(capsOf(row("Close window")), ["Super", "…"], "and shown, waiting for its key")
      check(press(0x51, meta | shift, 24), "the key with it is taken")
      same(page.recording, "", "and the recording ends")
    },
    until(() => ran().length === 1, "the new keys are sent"),
    () => {
      same(ran(), ["set close-window SUPER + SHIFT + Q"], "as Hyprland writes them, for the shortcut's id")
      // Escape alone stops, and sends nothing.
      page.record("float-or-tile")
      press(0x01000000, 0, 9)
      same(page.recording, "", "Escape stops the recording")
      // Keys another shortcut has.
      page.record("float-or-tile")
      press(0x4b, meta, 45)
      const line = row("Float or tile window")
      same([line.detail, capsOf(line)], ["Used by “Search keyboard shortcuts”", ["Super", "K"]], "keys another has are said to be, before anything changes")
      button(line, "Cancel").clicked()
      same([line.detail, capsOf(line), ran().length], ["", ["Super", "T"], 1], "Cancel leaves both as they were")
      page.record("float-or-tile")
      press(0x52, meta | shift, 27)
      same([line.detail, ran().length], ["Super + Shift + R is already used for “SSH” in your config.", 1], "the user's own keys are theirs")
      // K's key with the Greek layout on, a Kappa there.
      page.record("float-or-tile")
      press(0x39a, meta, 45)
      button(line, "Replace").clicked()
    },
    until(() => ran().length === 3, "Replace runs"),
    () => {
      same(ran().slice(1), ["off search-shortcuts", "set float-or-tile SUPER + K"], "Replace takes the keys from the other, and gives them")
      write(refuseFile, "nova-shortcuts: Super + Comma is already used for “Terminal”.\n", () => page.change("float-or-tile", [["set", "float-or-tile", "SUPER + code:59"]]))
    },
    until(() => page.clash !== null, "a clash only the command knows comes back"),
    () => {
      same(page.clash.other.id, "terminal", "and can be settled the same way")
      write(refuseFile, "nova-shortcuts: Keys without Super are for typing. Add Super.\n", () => {
        page.record("float-or-tile")
        press(0x42, 0, 56)
      })
    },
    until(() => !!page.refusals["float-or-tile"], "a refusal comes back"),
    () => {
      same(row("Float or tile window").detail, "Keys without Super are for typing. Add Super.", "a refusal is said on the row, without the command's name")
      write(ranFile, "", () => write(refuseFile, "", () => switchOf(row("Terminal")).toggled()))
    },
    until(() => ran().length === 1, "the switch runs"),
    () => {
      same(ran()[0], "off terminal", "turning one off")
      switchOf(row("Browser")).toggled()
    },
    until(() => ran().length === 2, "the switch of one turned off runs"),
    () => {
      same(ran()[1], "reset browser", "turning it on again puts it back on its keys")
      restoreOf(row("Close window")).clicked()
    },
    until(() => ran().length === 3, "Restore Default runs"),
    () => {
      same(ran()[2], "reset close-window", "Restore Default")
      write(refuseFile, "nova-shortcuts: could not write /home/test/.config/nova/hypr/shortcuts.lua: Permission denied\n", () => {
        restoreAll().clicked()
      })
    },
    until(() => ran().length === 4 && !!page.refusals[""], "Restore All Defaults runs"),
    () => {
      same(ran()[3], "reset --all", "Restore All Defaults")
      check(all(page, item => item.text === "Could not write /home/test/.config/nova/hypr/shortcuts.lua: Permission denied." && item.visible === true).length === 1,
        "its refusal is said under the title")
      check(restoreAll().enabled, "Restore All Defaults is there while anything is to restore")
      same([Model.restorable({ shortcuts: [{ state: "default" }], changes: false, problem: "" }),
        Model.restorable({ shortcuts: [{ state: "default" }], changes: true, problem: "" }),
        Model.restorable({ shortcuts: [], changes: false, problem: "has a mistake in it" }),
        Model.restorable({ shortcuts: [{ state: "off" }], changes: false, problem: "" })],
        [false, true, true, true], "anything to restore: a change, a file of changes (one with a mistake too), or a problem")
      const drag = all(row("Move window"), item => item.cursorShape !== undefined && item.hoverEnabled === true)[0]
      same(drag.enabled, false, "one done with the mouse takes no keys")

      // Keys as Hyprland writes them.
      same(Model.keysOf(0x41, meta, 38), "SUPER + A", "a letter by its name")
      const us = { 24: "Q", 38: "A" }
      same([Model.keysOf(0x41, meta, 24, us), Model.keysOf(0x4d, meta, 47, us)], ["SUPER + Q", "SUPER + code:47"],
        "with French on over a US layout, the key pressed and not the one of that letter on the US one: what Hyprland goes by")
      same(Model.keysOf(0x31, meta, 10), "SUPER + code:10", "the number row by its place, as Nova binds it")
      same(Model.keysOf(0x3c, meta | shift, 59), "SUPER + SHIFT + code:59", "punctuation by its place, whatever Shift makes of it")
      same(Model.keysOf(0x01000002, alt | shift, 23), "SHIFT + ALT + TAB", "Shift + Tab is Tab")
      same(Model.keysOf(0x01000012, meta | ctrl, 113), "SUPER + CTRL + LEFT", "the arrows by name")
      same(Model.keysOf(0x01000072, 0, 123), "code:123", "a media key by its place")
      same(Model.keysOf(0x01000031, meta, 68), "SUPER + F2", "F2 by name")
      same(Model.keysOf(0x01000020, shift, 50), "", "a modifier alone is no shortcut")
    },
  ])
}
