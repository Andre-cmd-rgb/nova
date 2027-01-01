import QtQuick
import Quickshell

// The nova-menu-select that waits on the chooser, if one does: it reads one
// line from its FIFO, the pick, or an empty one for none. Every one is
// answered, or it would wait for as long as the shell runs.
QtObject {
  property string reply: ""

  function begin(fifo) {
    finish("")
    reply = fifo
  }

  function finish(pick) {
    if (!reply) return
    // Opened for both ends, which never waits for a reader that has gone.
    Quickshell.execDetached(["bash", "-c", '[[ ! -p $2 ]] || printf "%s\\n" "$1" 1<>"$2"', "bash", pick, reply])
    reply = ""
  }
}
