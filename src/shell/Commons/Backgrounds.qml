pragma Singleton
import QtQuick
import Quickshell.Io
import qs.Commons as Commons
import "ThemeThumbnails.js" as ThemeThumbnails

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
// they are, their pictures loaded. Only a whole answer is taken: one from
// a nova-theme that failed, or was stopped, leaves the list as it was. A
// listing still running after `patience` is stopped (nova-theme gives each
// picture's decoder 10 s; this is for anything else that holds it), what it
// made kept, and one asked for meanwhile runs then.
//
// A thumbnail or a tile is taken only when it is nova-theme's own, a file in
// its thumbnails folder by the name it gives (ThemeThumbnails.js), as the
// tiles decode it as it is: any other path in a row is taken as none, and
// the tile then shows its name. nova-theme prints no path with a tab or a
// line break in it, but a row is not trusted to hold only what it should.
QtObject {
  id: backgrounds

  // {path, thumbnail, tile, nova, file} for each, in nova-theme's order:
  // the picture, its thumbnail (1536x864), its tile (640x360, the one a
  // tile shows; nova-theme from before tiles sends none, and the tile takes
  // the thumbnail), whether it is Nova's, and the file it is. A thumbnail
  // or a tile is "" for none.
  property var rows: []
  // Whether an answer has come, and how many have, the same or not.
  property bool known: false
  property int answers: 0
  property string text: ""
  // How long a listing may run, in ms: 43 thumbnails take about a second.
  property int patience: 60000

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
      const thumbnail = ThemeThumbnails.isThumbnail(parts[1], Commons.Color.stateHome) ? parts[1] : ""
      const tile = ThemeThumbnails.isTile(parts[4], Commons.Color.stateHome) ? parts[4] : thumbnail
      taken.push({ path: parts[0], thumbnail: thumbnail, tile: tile, nova: parts[2] === "nova", file: parts[3] })
    })
    backgrounds.text = answer
    rows = taken
    known = true
  }

  property Process listing: Process {
    property bool again: false
    command: ["nova-theme", "bg", "list", "--thumbnails"]
    // Read whole before exited is said (Quickshell's Process).
    stdout: StdioCollector {}
    // A process a signal ended has its number as its code, never 0.
    onRunningChanged: running ? backgrounds.overdue.restart() : backgrounds.overdue.stop()
    onExited: function (exitCode) {
      if (exitCode === 0) backgrounds.take(stdout.text)
      if (again) { again = false; running = true }
    }
  }

  property Timer overdue: Timer {
    interval: backgrounds.patience
    onTriggered: backgrounds.listing.running = false
  }
}
