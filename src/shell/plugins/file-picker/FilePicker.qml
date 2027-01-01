import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import "../../Commons/ClockFormat.js" as ClockFormat
import "FilePickerModel.js" as Model

// Nova's file picker: the window an app gets when it asks the desktop portal
// for a file to open, a name to save under or a folder to choose. The portal's
// backend (nova-sessiond) connects to $XDG_RUNTIME_DIR/nova/file-picker.sock;
// a connection is a pick: its first line is the request, the window's one line
// the answer (FilePickerModel.js), and one it closes first is over.
//
// Each pick has a window of its own (Picker.qml), there only while it is
// answered, and the commands that read its folder end with it.
Item {
  id: root

  property var shell: null
  property var manifest: null

  readonly property string folder: Quickshell.env("XDG_RUNTIME_DIR") + "/nova"

  // The connections with a request, oldest first.
  property var picks: []
  // Their windows, and the oldest's, for a test to look at.
  readonly property var windows: Array.from(each.instances)
  readonly property var window: windows[0] || null

  function heard(pick, line) {
    if (pick.request) return
    var request = Model.parse(line)
    if (!request) {
      pick.connected = false
      return
    }
    pick.request = request
    picks = picks.concat([pick])
  }

  function drop(pick) {
    if (picks.indexOf(pick) >= 0) picks = picks.filter(function (p) { return p !== pick })
  }

  // The window's answer: the line goes, and the connection ends.
  function finished(pick, line) {
    if (picks.indexOf(pick) < 0) return
    pick.write(line)
    pick.flush()
    drop(pick)
    pick.connected = false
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
    path: root.folder + "/file-picker.sock"

    handler: Socket {
      id: pick

      property var request: null

      parser: SplitParser {
        onRead: data => root.heard(pick, data)
      }
      onConnectedChanged: {
        if (!connected) root.drop(pick)
      }
    }
  }

  Variants {
    id: each
    model: root.picks

    Picker {
      required property var modelData
      request: modelData ? modelData.request : null
      twentyFour: ClockFormat.twentyFourIn(root.shell ? root.shell.shellConfig : null)
      onFinished: line => root.finished(modelData, line)
    }
  }
}
