import QtQuick
import Quickshell.Io
import "Readout.js" as Readout

// Performance's live readout: what Nova's power governor has set and
// what the computer is doing under it, read every two seconds while the page
// is open. It is `nova power status --json`, the figures `nova power status
// -v` prints, and it hides where the governor does not run. Where it never
// runs (any computer but the P1: governed false) it is read once, not every
// two seconds for nothing to show.
Section {
  id: root
  title: "RIGHT NOW"
  // `info`, not `data`: `data` is QQuickItem's default property.
  property var info: ({})
  visible: !!info.governor

  Process {
    id: readProc
    command: ["nova-power", "status", "--json"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        try {
          var parsed = JSON.parse(String(text))
          if (parsed && typeof parsed === "object") root.info = parsed
        } catch (e) {
          // A torn read keeps the last figures for two seconds.
        }
      }
    }
  }

  // What reads it; tests/qml/power-readout-test.qml sees it stop.
  property Timer clock: Timer {
    interval: 2000
    repeat: true
    running: root.info.governed !== false
    triggeredOnStart: true
    onTriggered: if (!readProc.running) readProc.running = true
  }

  Line { label: "Processor"; detail: Readout.processor(root.info) }
  Line { label: "Limits"; detail: Readout.limits(root.info) }
  Line { label: "Fans"; detail: Readout.fans(root.info); visible: detail.length > 0 }
  Line { label: "Draw"; detail: Readout.battery(root.info); visible: detail.length > 0 }
}
