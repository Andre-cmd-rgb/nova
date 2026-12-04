// platform: wayland
import QtQuick
import Quickshell
import Quickshell.Networking
import "plugins/panels/network"

// The network panel, the real Panel.qml on a fake bar, with a stand-in for
// NetworkManager's connectivity. Between changes NetworkManager checks the
// connection once an hour (30-nova-connectivity.conf): behind a portal, or
// online in part, the panel asks it to check again as it opens, so that a
// sign-in made meanwhile does not still read "Sign in required". Online, or
// with the check off, it asks nothing.
ShellRoot {
  id: test

  property QtObject fakeBar: QtObject {
    readonly property int thickness: 30
    readonly property string fontFamily: "monospace"
    readonly property color foreground: "white"
    readonly property color background: "black"
    readonly property color textColour: "white"
    readonly property color urgent: "red"
    readonly property bool textFades: false
    readonly property bool peek: false
    property var popup: null
    property var buttons: []
    property QtObject tip: QtObject {
      function ask(button, text) {}
      function withdraw(button) {}
    }
    property QtObject shell: QtObject {
      function serviceFor(id) { return null }
    }
    function listButton(button, on) {}
    function claimPopup(key, open) { popup = open ? key : null }
    function inWindow(item, window) { return false }
    function nextPanel(owner, step) { return false }
    function run(command) {}
  }

  QtObject {
    id: networking
    property int backend: NetworkBackendType.NetworkManager
    property var devices: ({ values: [] })
    property int connectivity: NetworkConnectivity.Portal
    property bool wifiEnabled: true
    property bool canCheckConnectivity: true
    property int checks: 0
    function checkConnectivity() { checks++ }
  }

  property Panel panel: Panel { bar: test.fakeBar; networking: networking }

  function check(name, got, want) {
    const same = JSON.stringify(got) === JSON.stringify(want)
    console.log((same ? "ok   " : "FAIL ") + name + (same ? "" : ": got " + JSON.stringify(got) + ", want " + JSON.stringify(want)))
  }

  // Opened and closed again: the checks asked meanwhile.
  function opening() {
    const before = networking.checks
    panel.open()
    panel.close()
    return networking.checks - before
  }

  Component.onCompleted: Qt.callLater(run)

  function run() {
    check("not opened: nothing is asked", networking.checks, 0)
    check("behind a portal, opened: asked to check again", opening(), 1)
    networking.connectivity = NetworkConnectivity.Limited
    check("online in part, opened: asked to check again", opening(), 1)
    networking.connectivity = NetworkConnectivity.Full
    check("online, opened: nothing is asked", opening(), 0)
    networking.connectivity = NetworkConnectivity.None
    check("offline, opened: nothing is asked", opening(), 0)
    networking.connectivity = NetworkConnectivity.Portal
    networking.canCheckConnectivity = false
    check("with the check off, opened: nothing is asked", opening(), 0)
    console.log("DONE")
    Qt.quit()
  }
}
