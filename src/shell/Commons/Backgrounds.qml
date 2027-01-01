pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons as Commons
import "ThemeThumbnails.js" as ThemeThumbnails

// The backgrounds offered (`nova-theme bg list --thumbnails`), kept for the
// shell's life, so that a page made again shows its tiles at once. read() asks
// again; nova-theme makes what thumbnails are missing, as far as a few seconds
// go: with one missing it is asked again as long as its answers change, so that
// a folder of thousands is listed at once. An answer the same as the last, or
// from a run that failed, changes nothing.
QtObject {
  id: backgrounds

  readonly property string share: Quickshell.env("NOVA_PATH") || ""

  // { path, thumbnail (1536x864), tile (640x360), nova, file }, in nova-theme's
  // order. A thumbnail or tile is "" unless it is a file nova-theme made, as the
  // tiles decode it as it is.
  property var rows: []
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
      const thumbnail = ThemeThumbnails.isThumbnail(parts[1], Commons.Color.stateHome, share) ? parts[1] : ""
      const tile = ThemeThumbnails.isTile(parts[4], Commons.Color.stateHome, share) ? parts[4] : thumbnail
      taken.push({ path: parts[0], thumbnail: thumbnail, tile: tile, nova: parts[2] === "nova", file: parts[3] })
    })
    backgrounds.text = answer
    rows = taken
    known = true
    if (taken.some(row => row.thumbnail === "")) listing.again = true
  }

  property Process listing: Process {
    property bool again: false
    command: ["nova-theme", "bg", "list", "--thumbnails"]
    stdout: StdioCollector {}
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
