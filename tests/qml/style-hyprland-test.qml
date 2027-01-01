// stub: bin/hyprctl hyprctl
import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import "lib"

// What Style asks Hyprland, hyprctl a stub that answers $HOME/options.json:
// the corners, the gap and whether anything moves, in one call as the shell
// starts and one more for however many changes come together. With Hyprland's
// animations off every length is 0 but that of what goes round.
ShellRoot {
  id: test

  readonly property string home: Quickshell.env("HOME")

  function check(name, got, want) {
    const same = JSON.stringify(got) === JSON.stringify(want)
    console.log((same ? "ok   " : "FAIL ") + name + (same ? "" : ": got " + JSON.stringify(got) + ", want " + JSON.stringify(want)))
  }

  function asked() {
    calls.reload()
    return calls.text().split("\n").filter(line => line.includes("getoption")).length
  }

  function answer(rounding, gaps, animations) {
    return '{"option": "decoration:rounding", "int": ' + rounding + ', "set": true }\n\n\n{"option": "general:gaps_out", "css": "' + gaps + '", "set": true }\n\n\n'
      + '{"option": "animations:enabled", "bool": ' + animations + ', "set": true }\n'
  }

  FileView {
    id: calls
    path: test.home + "/stub-calls"
    blockAllReads: true
    printErrors: false
  }

  // Style is made as it is first read, after this.
  FileView {
    id: options
    property bool again: false
    path: test.home + "/options.json"
    preload: false
    printErrors: false
    onSaved: again ? test.changed() : test.first()
  }

  Waiter { id: waiter }

  Component.onCompleted: options.setText(answer(12, "20 20 20 20", true))

  function first() {
    waiter.when(() => Style.cornerRadius === 12 && Style.gapsOut === 10, "the corners and half the gap are Hyprland's", () => {
      check("the corners and half the gap are Hyprland's, in one call", asked(), 1)
      check("what moves does", [Style.motion.reduced, Style.motion.enter, Style.motion.leave], [false, 200, 130])
      options.again = true
      options.setText(answer(0, "0 0 0 0", false))
    })
  }

  function changed() {
    Style.refresh()
    Style.refresh()
    Style.refresh()
    waiter.when(() => Style.motion.reduced && Style.cornerRadius === 0, "a change is read", () => {
      const m = Style.motion
      check("with animations off nothing moves", [m.follow, m.quick, m.enter, m.leave, m.pop, m.fade, Style.smallRadius], [0, 0, 0, 0, 0, 0, 0])
      check("  and what goes round would not spin", m.beat > 0, true)
      check("with no font chosen it is Nova's own", Style.font.family, "JetBrainsMono Nerd Font")
      Commons.Color.loadShell('[font]\nfamily = "Iosevka Term"\nbase-size = 18\n')
      check("the font chosen, and its size, are there at once", [Style.font.family, Style.font.menuFamily, Style.font.body], ["Iosevka Term", "Iosevka Term", 18])
      waiter.stays(() => asked() <= 3, "changes that come together are asked for together", () => {
        console.log("DONE")
        Qt.quit()
      })
    })
  }
}
