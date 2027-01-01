import QtQuick
import Quickshell.Io

// One user's command (BarModel.commands), for its widget on every screen.
// Each line it prints is what the widget shows next; once it has ended it
// runs again only if its entry sets an <interval>.
Item {
  id: run

  required property string job
  readonly property var words: JSON.parse(job)

  signal printed(key: string, line: string)

  Process {
    id: program
    command: ["bash", "-lc", run.words[1]]
    running: true
    stdout: SplitParser {
      onRead: line => run.printed(run.words[0], line)
    }
    onRunningChanged: if (!running && run.words[2] > 0) again.restart()
  }

  Timer {
    id: again
    // At most what a Timer can count to, 24 days.
    interval: Math.min(2147483, Math.max(1, run.words[2])) * 1000
    onTriggered: program.running = true
  }
}
