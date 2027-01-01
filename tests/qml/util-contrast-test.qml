import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// Text reads in every theme Nova brings: 4.5:1 or better for the text, its
// quiet shades, the accent and the urgent colour, on a window, on a group's
// fill, and in a row that is lit or chosen. So do the kit's own words on what
// they are drawn on: a row's detail, a button's label under the pointer, and
// what a field says while it is empty.
ShellRoot {
  id: test

  ListRow { id: lit; clickable: true; found: true; detail: "Detail" }
  ListRow { id: chosen; current: true; detail: "Detail" }
  Button { id: primary; text: "Install"; primary: true }
  Button { id: danger; text: "Remove"; danger: true; hasCursor: true }
  TextField { id: field; placeholderText: "Address" }

  function colourOf(item, words) {
    for (const child of Array.from(item.children)) {
      const found = child.text === words ? child.color : colourOf(child, words)
      if (found) return found
    }
    return null
  }

  function check(ok, what) { console.log((ok ? "ok   " : "FAIL ") + what) }

  Process {
    running: true
    command: ["sh", "-c", "for f in \"$0\"/*/colors.toml; do printf '=== %s\\n' \"$f\"; cat \"$f\"; done", Quickshell.env("TEST_PLUGINS") + "/../../themes"]
    stdout: StdioCollector { onStreamFinished: test.run(text) }
  }

  function run(text) {
    const themes = text.split("=== ").slice(1)
    check(themes.length >= 10, themes.length + " themes")
    for (const theme of themes) {
      Commons.Color.loadColors(theme)
      const paper = Commons.Color.background, ink = Commons.Color.foreground
      const on = state => Qt.tint(paper, Style.fill(state, ink))
      const pairs = {
        "text": [ink, on("selected")], "quiet text": [Commons.Color.mutedText, on("normal")], "a detail": [Commons.Color.quieter(ink, paper, 0.6), on("normal")],
        "the accent": [Commons.Color.accent, on("normal")], "the urgent colour": [Commons.Color.urgent, on("normal")], "a primary button": [paper, Commons.Color.accent],
        "a lit row's detail": [colourOf(lit, "Detail"), on("hover-cursor")], "a chosen row's detail": [colourOf(chosen, "Detail"), on("selected")],
        "a primary button under the pointer": [colourOf(primary, "Install"), primary._shaded(0.12)],
        "a primary button pressed": [colourOf(primary, "Install"), primary._shaded(0.25)],
        "a danger button under the pointer": [colourOf(danger, "Remove"), Qt.tint(paper, Style.fill(danger.fillState, Commons.Color.urgent))],
        "an empty field's words": [field.placeholderTextColor, on("focus")]
      }
      const poor = Object.keys(pairs).map(name => [name, Util.contrast(pairs[name][0], pairs[name][1])]).filter(pair => pair[1] < 4.5)
      check(poor.length === 0, theme.split("\n")[0].split("/").slice(-2)[0] + " reads" + poor.map(pair => ": " + pair[0] + " " + pair[1].toFixed(2)).join(""))
    }
    console.log("DONE")
    Qt.quit()
  }
}
