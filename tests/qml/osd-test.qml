import QtQuick
import Quickshell
import "plugins/osd/OsdModel.js" as Face

// What the OSD makes of a request: a level and its readout, a message, and
// how long it stays, from the strings nova-osd sends and the numbers the
// shell's keys and panels do; and where each piece goes on the pill.
ShellRoot {
  function check(ok, what) {
    console.log((ok ? "ok   " : "FAIL ") + what)
  }

  // A turn later: Quickshell takes Qt.quit() only once the shell is up.
  Component.onCompleted: Qt.callLater(run)

  function run() {
    var keys = Face.parse({ icon: "volume", value: 40 })
    check(keys.level && keys.fill === 0.4 && keys.words === "40%" && keys.duration === 1200
      && keys.glyph === Face.glyphFor("volume-high", 40), "a level from the keys: its readout, the speaker, 1.2 s")

    var cli = Face.parse({ icon: "", message: "", value: "20", progressText: "20%", max: "100", duration: "" })
    check(cli.level && cli.fill === 0.2 && cli.words === "20%" && cli.glyph === Face.glyphFor("volume-low", 20),
      "nova-osd -p 20: every field a string, no icon, the speaker with one wave")

    check(Face.parse({ value: 150, max: 100 }).fill === 1 && Face.parse({ value: -5 }).fill === 0
      && Face.parse({ value: 3, max: 4, progressText: "3 of 4" }).words === "3 of 4",
      "a level is kept within 0 and its maximum, its readout as given")

    var message = Face.parse({ icon: "microphone-muted", message: "Microphone muted", value: 30 })
    check(!message.level && message.fill === 0 && message.words === "Microphone muted", "a message wins over a level")

    check(Face.parse({ duration: 0 }).duration === 0 && Face.parse({ duration: "abc" }).duration === 1200
      && Face.parse({ duration: -9 }).duration === 0, "0 stays until closed, a duration that is no number is the default")

    check(Face.parse({ icon: "" }).glyph === Face.glyphFor("volume-muted", -1) && Face.parse({ icon: "constructor" }).glyph === "constructor",
      "a name the OSD does not know is shown as it is, one Object has too")

    check(Face.parse({ icon: "Media-Play" }).glyph === Face.glyphFor("media-play"),
      "the icon's name is matched whatever its case")

    const waves = [0, 1, 33, 34, 66, 67, 100].map(v => Face.parse({ value: v }).glyph)
    const icons = Face.ICONS
    check(JSON.stringify(waves) === JSON.stringify([icons["volume-muted"], icons["volume-low"], icons["volume-low"], icons["volume-medium"],
      icons["volume-medium"], icons["volume-high"], icons["volume-high"]]), "the speaker's waves: none at 0, then one to a third, two to two thirds, three")

    // As the pill sets them out: one gap between every two pieces.
    var sizes = { ink: 20.4, widestInk: 25.2, readout: 40.5, words: 30, gap: 9, bar: 110, wordsMax: 420 }
    var level = Face.layout(keys, sizes)
    check(level.ink === 21 && level.column === 26 && level.barX === 35 && level.textX === 154 && level.textWidth === 41
      && level.width === 195, "a level: the icon's column as wide as the widest icon, a gap, the level, a gap, the readout")
    sizes.words = 500
    var long = Face.layout(message, sizes)
    check(long.column === 21 && long.textX === 30 && long.textWidth === 420 && long.width === 450,
      "words a gap after the icon, cut at their room")
    check(Face.layout(Face.parse({ icon: "keyboard", message: "" }), sizes).width === 21, "an icon alone: its ink")
    check(Face.layout(Face.parse({ icon: "media-play", message: "Song" }), sizes).textX === long.textX,
      "a player's words start where any notice's do")

    // The window keeps one size, so no face is wider than the room: an icon's
    // ink stops at inkMax, and a level's readout is the widest readout's.
    check(Face.layout(keys, sizes).textWidth === 41, "a level's readout as wide as the widest, whatever it says")
    sizes.inkMax = 24
    sizes.ink = 40
    check(Face.layout(message, sizes).column === 24 && Face.layout(keys, sizes).column === 24,
      "an icon's ink no wider than its most")
    var pill = { inkMax: 28, gap: 9, bar: 110, readout: 40.5, wordsMax: 420 }
    check(Face.room(pill) === 457 && Face.room(Object.assign({}, pill, { bar: 600 })) === 687,
      "the room is the wider of the widest notice and the widest level")
    sizes = { ink: 20, widestInk: 25, inkMax: 28, readout: 40.5, words: 9999, gap: 9, bar: 110, wordsMax: 420 }
    check(Face.layout(message, sizes).width <= Face.room(pill) && Face.layout(keys, sizes).width <= Face.room(pill),
      "no face is wider than the room")
    console.log("DONE")
    Qt.quit()
  }
}
