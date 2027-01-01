import QtQuick
import Quickshell.Io

// A question asked of a command: answered() says what it printed, unless
// another was asked since. The command runs under a shell that touches no disk,
// so that one stuck on a drive that does not answer ends with its question
// (setpriv), and the next is not kept waiting.
Process {
  id: asked

  signal answered(string text, int code)

  property var next: null

  function ask(words) {
    next = words
    if (running) running = false
    else begin()
  }

  function begin() {
    command = ["sh", "-c", "setpriv --pdeathsig KILL -- \"$@\"; exit $?", "nova-folder-ask"].concat(next)
    next = null
    running = true
  }

  stdout: StdioCollector { id: said }
  onExited: code => {
    if (next) begin()
    else answered(said.text, code)
  }
}
