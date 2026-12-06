pragma Singleton
import QtQuick
import Quickshell.Io

// The backgrounds offered, as Settings › Appearance and the welcome show
// them: `nova-theme bg list --thumbnails`, read here and kept for the
// shell's life, so that a page made again (Settings makes its page each time
// it opens) shows its tiles at once, in place, rather than an empty section
// that fills and pushes the rest down once nova-theme answers.
//
// read() asks again: each page as it is made and as the theme, the
// background or their number changes, and the background as a new one comes
// (plugins/background/Background.qml), which has nova-theme make what is
// missing ahead of the page (a picture added, Nova's wallpapers after an
// update, the first login): about a second for 43 thumbnails, and nothing
// once they are made. Asked while it reads, it reads once more after. An
// answer the same as the last changes nothing, so the tiles shown stay as
// they are, their pictures loaded.
QtObject {
  id: backgrounds

  // {path, thumbnail, tile, nova, file} for each, in nova-theme's order:
  // the picture, its thumbnail (1536x864), its tile's (640x360, the one a
  // tile shows; nova-theme from before tiles sends none, and the tile takes
  // the thumbnail), whether it is Nova's, and the file it is.
  property var rows: []
  // Whether an answer has come, and how many have, the same or not.
  property bool known: false
  property int answers: 0
  property string text: ""

  function read() {
    if (listing.running) listing.again = true
    else listing.running = true
  }

  function take(text) {
    const answer = String(text || "")
    answers++
    if (known && answer === backgrounds.text) return
    const taken = []
    answer.split("\n").forEach(function (line) {
      const parts = line.split("\t")
      if (parts.length < 4 || !parts[0]) return
      taken.push({ path: parts[0], thumbnail: parts[1], tile: parts[4] || parts[1], nova: parts[2] === "nova", file: parts[3] })
    })
    backgrounds.text = answer
    rows = taken
    known = true
  }

  property Process listing: Process {
    property bool again: false
    command: ["nova-theme", "bg", "list", "--thumbnails"]
    stdout: StdioCollector {
      onStreamFinished: backgrounds.take(text)
    }
    onExited: if (again) { again = false; running = true }
  }
}
