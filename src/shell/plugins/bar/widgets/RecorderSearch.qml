import QtQuick
import Quickshell.Io
import qs.Ui

// Whether a screen recording runs (gpu-screen-recorder), for the indicators
// and the menu: looked for at the start and when the recorder's script says
// so (nova-shell nova.indicators refresh). One that runs is waited on, so
// that the light goes out with it however it ends.
BarWidgetService {
  id: recorder

  // Whether one runs, and whether that is known yet.
  property bool found: false
  property bool looked: false
  // Prints the recorder's process ids; a test has its own.
  property var finder: ["nova-session-pgrep", "-f", "^gpu-screen-recorder .*/nova/recordings/"]

  // Asked while a look runs, it looks once more after.
  function look() {
    if (wanted) search.running = true
  }

  function heard(running) {
    found = running
    looked = true
  }

  onWantedChanged: {
    looked = false
    search.running = wanted
  }

  Process {
    id: search
    command: ["bash", "-c", 'pids=$("$@") || exit 1; echo running; waitpid -e $pids 2>/dev/null || sleep 4', "bash"].concat(recorder.finder)
    stdout: SplitParser { onRead: recorder.heard(true) }
    onExited: code => {
      if (code === 0) recorder.look()
      else if (recorder.wanted) recorder.heard(false)
    }
  }

  IpcHandler {
    target: "nova.indicators"
    function refresh(): void { recorder.look() }
  }
}
