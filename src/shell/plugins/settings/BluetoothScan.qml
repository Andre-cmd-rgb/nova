import QtQuick
import Quickshell.Bluetooth

// Stops the scan Bluetooth's page asked for, once the page has gone. BlueZ
// confirms a scan some time after it is asked for, and a stop before that is
// not passed on: so this outlasts the page, and waits for the scan. Three
// tries, as another program may keep a scan of its own.
QtObject {
  id: scan

  // The page that scans is open.
  property bool wanted: false
  // It asked for a scan, which is not stopped yet.
  property bool owed: false
  readonly property var adapter: Bluetooth.defaultAdapter
  readonly property bool scanning: !!adapter && adapter.discovering
  onScanningChanged: if (!scanning) owed = false

  property Timer stopping: Timer {
    property int tries: 0
    interval: 1000
    repeat: true
    running: scan.owed && !scan.wanted && scan.scanning
    onRunningChanged: if (running) tries = 0
    onTriggered: {
      tries += 1
      if (tries > 3) scan.owed = false
      else scan.adapter.discovering = false
    }
  }

  Component.onDestruction: if (owed && scanning) adapter.discovering = false
}
