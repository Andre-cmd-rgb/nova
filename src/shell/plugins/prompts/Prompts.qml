import QtQuick
import Quickshell
import Quickshell.Io
import "PromptsModel.js" as Model

// What nova-sessiond needs from the person at the computer, asked on Nova's
// card: an encrypted drive's passphrase, a Bluetooth pairing's code, a
// keyring's password, a screen to share. A duty connects to
// $XDG_RUNTIME_DIR/nova/prompts.sock, in the user's private runtime folder,
// and one connection is one dialog (PromptsModel.js has its lines). A second
// dialog waits for the first to end.
Item {
  id: root

  // Injected by the shell.
  property var shell: null

  // The dialogs with a question, oldest first; the card is the first's.
  property var dialogs: []
  readonly property var current: dialogs.length > 0 ? dialogs[0] : null
  readonly property alias card: card

  readonly property string folder: Quickshell.env("XDG_RUNTIME_DIR") + "/nova"

  onCurrentChanged: {
    if (current) card.show(current.question)
    else card.leave()
  }

  function heard(dialog, line) {
    const said = Model.parse(line)
    if (!said) return
    if (said.type === "ask") {
      dialog.question = said.question
      if (!dialogs.includes(dialog)) dialogs = dialogs.concat([dialog])
      else if (dialog === current) card.show(said.question)
    } else if (said.type === "wrong") {
      if (dialog === current) card.refuse(said.text)
    } else {
      end(dialog)
    }
  }

  function say(line) {
    current.write(line)
    current.flush()
  }

  function end(dialog) {
    dialogs = dialogs.filter(other => other !== dialog)
    dialog.connected = false
  }

  PromptCard {
    id: card
    onAnswered: texts => root.say(Model.answerLine(ask, texts, chosenId, toggleStates))
    onCancelled: {
      root.say(Model.cancelLine)
      root.end(root.current)
    }
  }

  // The runtime folder may not be there yet as the shell starts.
  Process {
    command: ["mkdir", "-p", "-m", "700", root.folder]
    running: true
    onExited: server.active = true
  }

  SocketServer {
    id: server
    active: false
    path: root.folder + "/prompts.sock"

    handler: Socket {
      id: dialog

      property var question: null

      parser: SplitParser {
        onRead: line => root.heard(dialog, line)
      }
      onConnectedChanged: if (!connected && root.dialogs.includes(dialog)) root.end(dialog)
    }
  }
}
