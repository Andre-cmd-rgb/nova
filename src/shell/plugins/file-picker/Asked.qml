import QtQuick
import Quickshell.Io

// A question asked of a command: answered() says what it printed, unless
// another was asked since or it was dropped. The command runs under a shell
// that touches no disk, so that one stuck on a drive that does not answer ends
// with its question (setpriv), and the next is not kept waiting.
Process {
  id: asked

  signal answered(string text, int code)

  property var next: null
  property bool wanted: false
  // What the command is given to read.
  property string input: ""

  // The question is no longer wanted: its answer is not said.
  function drop() {
    next = null
    wanted = false
    running = false
  }

  function ask(words) {
    next = words
    wanted = true
    if (running) running = false
    else begin()
  }

  function begin() {
    command = ["sh", "-c", "setpriv --pdeathsig KILL -- \"$@\"; exit $?", "nova-folder-ask"].concat(next)
    next = null
    stdinEnabled = input !== ""
    running = true
  }

  onStarted: {
    if (input === "") return
    write(input)
    stdinEnabled = false
  }

  stdout: StdioCollector { id: said }
  onExited: code => {
    if (next) begin()
    else if (wanted) answered(said.text, code)
  }
}
