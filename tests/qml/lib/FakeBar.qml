import QtQuick

// The bar as a widget or a panel has it (plugins/bar/Bar.qml), for a test that
// makes one of these alone. The shell's services are <services>, by their ids,
// and what the bar was told to run stays in <ran>.
QtObject {
  id: bar

  readonly property int thickness: 30
  readonly property string fontFamily: "monospace"
  property color textColour: "white"
  readonly property color urgent: "red"
  property bool textFades: false
  readonly property bool tucked: false
  readonly property var buttons: []
  property var popup: null
  property var services: ({})
  property var ran: []

  property QtObject tip: QtObject {
    function ask(button, text) {}
    function withdraw(button) {}
  }
  property QtObject shell: QtObject {
    function serviceFor(id) { return bar.services[id] ?? null }
    function updateEntryInline(id, entry) {}
  }

  function listButton(button, on) {}
  function claimPopup(key, open) { popup = open ? key : null }
  function inWindow(item, window) { return false }
  function nextPanel(owner, step) { return false }
  function run(command) { ran = ran.concat([command]) }
}
