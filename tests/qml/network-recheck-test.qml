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
// (every tenth of a second here), online in part every five minutes (a
// tenth of a second too), and online or offline not at all. Nor
// under the lock or with the screens dark, the lock service a stand-in with
// its locked and darkened, which the service finds by the shell's
// serviceFor: as they go, it asks once at once.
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

  QtObject {
    id: lock
    property bool locked: false
    property bool darkened: false
  }

  Portal.Service {
    id: portal
    networking: portalNetworking
    shell: QtObject {
      function serviceFor(id) { return id === "nova.lock" ? lock : null }
    }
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
    check("online in part, every five minutes", portal.limitedRecheckEvery, 300000)
    check("online: the service asks nothing", [portal.recheck.running, portalNetworking.checks], [false, 0])
    portal.recheckEvery = 100
    portalNetworking.connectivity = NetworkConnectivity.Portal
    when(() => portalNetworking.checks >= 2, "behind a portal: asked again and again", locked)
  }

  // Under the lock, and with the screens dark, it is not asked, however
  // long; as each goes, once at once, and then every minute again (every
  // three seconds by then, so that what comes within one is the ask at once).
  // What it would ask every minute it would ask every tenth of a second here.
  function locked() {
    lock.locked = true
    away("locked", () => { lock.locked = false }, "unlocked", darkened)
  }

  function darkened() {
    lock.darkened = true
    away("the screens dark", () => { lock.darkened = false }, "lit again", limited)
  }

  // Online in part, NetworkManager's own backoff would say Limited for up
  // to an hour after the internet is back: asked every five minutes (a
  // tenth of a second, and every minute two tenths), and not under the lock
  // either.
  function limited() {
    portal.limitedRecheckEvery = 100
    portal.recheckEvery = 200
    portalNetworking.connectivity = NetworkConnectivity.Limited
    const checks = portalNetworking.checks
    when(() => portalNetworking.checks >= checks + 2, "online in part: asked again and again", () => {
      check("online in part: asked every five minutes, not every minute", portal.recheck.interval, 100)
      lock.locked = true
      away("online in part, locked", () => { lock.locked = false }, "online in part, unlocked", signedIn)
    })
  }

  function away(name, back, what, then) {
    portal.recheckEvery = 100
    portal.limitedRecheckEvery = 100
    const checks = portalNetworking.checks
    const at = Date.now()
    check(name + ": not asked", portal.recheck.running, false)
    when(() => Date.now() - at >= 400, name + " for four of its minutes", () => {
      check(name + " for four of its minutes: not asked once", portalNetworking.checks, checks)
      portal.recheckEvery = 3000
      portal.limitedRecheckEvery = 3000
      const backAt = Date.now()
      back()
      when(() => portalNetworking.checks > checks, what + ": asked at once", () => {
        check(what + ": asked once, at once, and every minute again",
          [portalNetworking.checks - checks, Date.now() - backAt < 1000, portal.recheck.running], [1, true, true])
        then()
      })
    })
  }

  function signedIn() {
    portalNetworking.connectivity = NetworkConnectivity.Full
    const checks = portalNetworking.checks
    check("signed in: no longer asked", [portal.recheck.running, portalNetworking.checks], [false, checks])
    lock.locked = true
    lock.locked = false
    // The unlock's ask comes once the bindings have followed, if at all.
    Qt.callLater(() => {
      check("signed in, unlocked: not asked", portalNetworking.checks, checks)
      portalNetworking.connectivity = NetworkConnectivity.None
      check("offline: not asked", portal.recheck.running, false)
      portalNetworking.connectivity = NetworkConnectivity.Portal
      portalNetworking.canCheckConnectivity = false
      check("behind a portal with the check off: not asked", portal.recheck.running, false)
      finish()
    })
  }
}
