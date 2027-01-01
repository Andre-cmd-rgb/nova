import QtQuick
import Quickshell.Io

// The files of some pictures on the web, once nova-apps-shots has them: the
// shell itself never reaches the network.
Process {
  id: shots

  property var urls: []
  // { url: file }, and whether it is the answer.
  property var files: ({})
  property bool done: false
  property string asked: ""

  function fetch() {
    var wanted = urls.join(" ")
    if (running || wanted === "" || wanted === asked) return
    asked = wanted
    done = false
    command = ["nova-apps-shots"].concat(urls)
    running = true
  }

  onUrlsChanged: fetch()
  onExited: fetch()
  stdout: StdioCollector {
    onStreamFinished: {
      var files = {}
      text.split("\n").forEach(line => {
        var tab = line.indexOf("\t")
        if (tab > 0) files[line.slice(0, tab)] = line.slice(tab + 1)
      })
      shots.files = files
      shots.done = true
    }
  }
}
