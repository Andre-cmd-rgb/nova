// platform: wayland
import QtQuick
import Quickshell
import Quickshell.Networking
import "plugins/panels/network"
import "plugins/services/network" as Portal

// The network panel, the real Panel.qml on a fake bar, with a stand-in for
// NetworkManager's connectivity. Between changes NetworkManager checks the
// connection once an hour (30-nova-connectivity.conf): the panel asks it to
// check again as it opens, whatever it last said, so that a sign-in made
// meanwhile does not still read "Sign in required", nor a portal come back
// read online. With the check off it asks nothing. Then the portal's
// service, on a stand-in of its own: behind a portal it asks every minute
// (every tenth of a second here), and online or offline not at all.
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

  QtObject {
    id: portalNetworking
    property int connectivity: NetworkConnectivity.Full
    property var devices: ({ values: [] })
    property bool canCheckConnectivity: true
    property int checks: 0
    function checkConnectivity() { checks++ }
  }

  Portal.Service {
    id: portal
    networking: portalNetworking
    function notifyPortal(name) {}
  }

  // <then> once <ready> holds, looked at every 50 ms; <what> fails after 5 s.
  function when(ready, what, then) {
    waiter.ready = ready
    waiter.what = what
    waiter.then = then
    waiter.left = 100
    waiter.restart()
  }

  Timer {
    id: waiter
    property var ready: null
    property var then: null
    property string what: ""
    property int left: 0
    interval: 50
    repeat: true
    onTriggered: {
      if (ready()) {
        stop()
        then()
      } else if (--left <= 0) {
        stop()
        test.check(what, false, true)
        test.finish()
      }
    }
  }

  function finish() {
    console.log("DONE")
    Qt.quit()
  }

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
    check("online, opened: asked to check again, as a portal may be back", opening(), 1)
    networking.connectivity = NetworkConnectivity.None
    check("offline, opened: asked to check again", opening(), 1)
    networking.connectivity = NetworkConnectivity.Portal
    networking.canCheckConnectivity = false
    check("with the check off, opened: nothing is asked", opening(), 0)
    portalRuns()
  }

  function portalRuns() {
    check("the portal's service asks every minute", portal.recheckEvery, 60000)
    check("online: the service asks nothing", [portal.recheck.running, portalNetworking.checks], [false, 0])
    portal.recheckEvery = 100
    portalNetworking.connectivity = NetworkConnectivity.Portal
    when(() => portalNetworking.checks >= 2, "behind a portal: asked again and again", () => {
      portalNetworking.connectivity = NetworkConnectivity.Full
      const checks = portalNetworking.checks
      check("signed in: no longer asked", [portal.recheck.running, portalNetworking.checks], [false, checks])
      portalNetworking.connectivity = NetworkConnectivity.None
      check("offline: not asked", portal.recheck.running, false)
      portalNetworking.connectivity = NetworkConnectivity.Portal
      portalNetworking.canCheckConnectivity = false
      check("behind a portal with the check off: not asked", portal.recheck.running, false)
      finish()
    })
  }
}
