// platform: wayland
// stub: bin/curl record
// stub: bin/nova-weather-location record
import QtQuick
import Quickshell
import Quickshell.Io
import "plugins/panels/weather" as Weather

// The weather's bar widget with its panel, the real BarWidget.qml and
// Panel.qml on a fake bar, and the plugin's service, the real Forecast.qml,
// with no forecast: curl and the location helper are stubs that answer
// nothing, so that no request leaves the machine. The widget is then hidden,
// and its panel opens and closes all the same, with its keys and the click
// that sends the weather as a notification. The service asks only while a
// copy of the widget holds it, and two copies, as on two screens, share it.
ShellRoot {
  id: test

  property Item stage: Item {}
  property var weather: null
  property Weather.Forecast forecast: Weather.Forecast {}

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
    property var summoned: []
    property var ran: []
    property QtObject tip: QtObject {
      function ask(button, text) {}
      function withdraw(button) {}
    }
    property QtObject shell: QtObject {
      function serviceFor(id) { return id === "nova.weather" ? test.forecast : null }
      function summon(id, argument) { test.fakeBar.summoned = test.fakeBar.summoned.concat([id]) }
      function updateEntryInline(id, entry) {}
    }
    function listButton(button, on) {}
    function copiesOf(id) { return [] }
    function claimPopup(key, open) { popup = open ? key : null }
    function inWindow(item, window) { return false }
    function nextPanel(owner, step) { return false }
    function run(command) { ran = ran.concat([command]) }
  }

  function check(name, got, want) {
    const same = JSON.stringify(got) === JSON.stringify(want)
    console.log((same ? "ok   " : "FAIL ") + name + (same ? "" : ": got " + JSON.stringify(got) + ", want " + JSON.stringify(want)))
  }

  // The first Item under <item>, the surface's content included, for which
  // <test> holds, or null.
  function find(item, test) {
    const below = item.contentItem ? [item.contentItem] : item.children
    for (const child of below) {
      if (test(child)) return child
      const deeper = find(child, test)
      if (deeper) return deeper
    }
    return null
  }

  // <host>'s PanelSurface while it is made: from its opening until it has
  // faded out (Ui/Panel.qml).
  function surfaceOf(host) {
    return host.surfaceItem
  }

  function headerOf(host) {
    return find(surfaceOf(host), item => item.title !== undefined && item.note !== undefined)
  }

  function finish() {
    console.log("DONE")
    Qt.quit()
  }

  Component {
    id: made
    Weather.BarWidget { bar: test.fakeBar }
  }

  function button() {
    return find(weather, item => typeof item.click === "function" && item.slot !== undefined)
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

  Component.onCompleted: Qt.callLater(run)

  function run() {
    check("held by no copy, the forecast rests", forecast.wanted, false)
    weather = made.createObject(stage)
    const second = made.createObject(stage)
    check("two copies hold the one forecast", [weather.forecast === forecast, second.forecast === forecast, forecast.holders.length, forecast.wanted], [true, true, 2, true])
    second.destroy()
    check("with no forecast the widget is out of the bar", weather.visible, false)
    check("closed at first", weather.opened, false)
    // The card is made as the panel opens (Ui/CardLoader.qml), once the
    // widget is up: Quickshell readies its loader a turn after the widget is
    // made, as in the bar it is long before a click.
    weather.open()
    when(() => surfaceOf(weather) !== null, "opened: the card is made", opened)
  }

  function opened() {
    check("opened: the surface is up", surfaceOf(weather).open, true)
    check("opened: the bar knows it is the panel open", test.fakeBar.popup === weather, true)
    const keys = surfaceOf(weather).keys
    check("the panel has its keys", keys !== null, true)
    keys.stepped(0, 1)
    keys.stepped(1, 0)
    keys.stepped(0, -1)
    keys.stepped(-1, 0)
    keys.activated(Qt.Key_Return)
    check("the cursor and Return leave the panel open", weather.opened, true)
    surfaceOf(weather).close()
    check("the surface's close closes the panel", weather.opened, false)
    button().click(Qt.RightButton)
    check("a right click sends the weather as a notification", test.fakeBar.ran, ["nova-notification-send -- \"$(nova-weather-status)\" \"\""])
    button().click(Qt.LeftButton)
    check("a click opens the panel", weather.opened, true)
    button().click(Qt.LeftButton)
    check("a second click closes it", weather.opened, false)
    weather.edit()
    check("edit opens the panel", weather.opened, true)
    weather.close()
    check("close closes it", weather.opened, false)
    weather.destroy()
    // Gone at the end of the turn, each copy lets go as it goes.
    when(() => forecast.holders.length === 0, "the copies gone let the forecast go, and it rests", () => {
      check("the copies gone let the forecast go, and it rests", [forecast.holders.length, forecast.wanted], [0, false])
      finish()
    })
  }
}
