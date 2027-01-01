import QtQuick
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "PrintersModel.js" as Model

// Add printer: the printers on the network and plugged in, then a name and a
// driver for the one chosen, the one CUPS recommends unless another is
// picked.
SettingsSheet {
  id: sheet

  // The ones there are already.
  property var printers: []
  signal added(string name, string uri, string driver)

  property var devices: []
  property bool searched: false
  // The one chosen; null while there is none, and the list shows.
  property var device: null
  property alias name: nameField.text
  property var driver: null
  property var drivers: []
  property string failure: ""
  readonly property var fresh: Model.newDevices(devices, printers)
  property bool looksForDriver: false
  readonly property bool ready: device !== null && driver !== null && Model.validName(name)

  property alias driverSheet: driverSheet

  function open() {
    device = null
    devices = []
    searched = false
    failure = ""
    opened = true
    discover.running = true
    list.forceActiveFocus()
  }

  function choose(chosen) {
    device = chosen
    failure = ""
    name = Model.suggestName(chosen, printers.map(one => one.name))
    driver = chosen.driverless ? Model.recommended(chosen, []) : null
    nameField.forceActiveFocus()
    lookUp()
  }

  // The driver that fits the make and model best comes first; for a device
  // that says neither there is none to look up.
  function lookUp() {
    const model = device && !device.driverless ? String(device.model || device.info || "") : ""
    looksForDriver = model !== ""
    if (!looksForDriver || modelDrivers.running) return
    modelDrivers.device = device
    modelDrivers.command = ["nova-printers", "drivers", model]
    modelDrivers.running = true
  }

  function add() {
    if (!ready) return
    opened = false
    added(name, device.uri, driver.id)
  }

  function parsed(text, key) {
    try {
      return JSON.parse(text)[key] || []
    } catch (none) {
      return []
    }
  }

  onCanceled: opened = false

  Process {
    id: discover
    command: ["nova-printers", "discover"]
    stdout: StdioCollector { id: discovered }
    stderr: StdioCollector { id: discoverErrors }
    onExited: code => {
      sheet.devices = sheet.parsed(discovered.text, "devices")
      sheet.searched = true
      if (code !== 0) sheet.failure = Util.failureText(discoverErrors.text, "Could not look for printers. Close this and try again.")
    }
  }

  Process {
    id: modelDrivers
    // The one it looks for, which may not be the one chosen any more.
    property var device: null
    stdout: StdioCollector { id: fitting }
    stderr: StdioCollector { id: fittingErrors }
    onExited: code => {
      if (device !== sheet.device) {
        Qt.callLater(sheet.lookUp)
        return
      }
      sheet.looksForDriver = false
      if (!sheet.driver) sheet.driver = Model.recommended(device, sheet.parsed(fitting.text, "drivers"))
      if (code !== 0) sheet.failure = Util.failureText(fittingErrors.text, "Could not look for a driver. Choose one from the list.")
    }
  }

  Process {
    id: everyDriver
    property string failure: ""
    command: ["nova-printers", "drivers"]
    stdout: StdioCollector { id: every }
    stderr: StdioCollector { id: everyErrors }
    onExited: code => {
      sheet.drivers = sheet.parsed(every.text, "drivers").map(one => ({ value: one.id, name: one.name }))
      failure = code === 0 ? "No drivers found" : Util.failureText(everyErrors.text, "Could not list the drivers. Close this and try again.")
    }
  }

  PickSheet {
    id: driverSheet
    parent: sheet.parent
    anchors.fill: parent
    z: sheet.z + 1
    title: "Choose a driver"
    choices: sheet.drivers
    emptyText: everyDriver.running ? "Loading drivers…" : everyDriver.failure
    nothingText: "No drivers found"
    match: (choices, typed) => Model.matchingDrivers(choices, typed, 200)
    onPicked: value => sheet.driver = { id: value, name: sheet.drivers.find(one => one.value === value).name }
  }

  Text {
    width: parent.width
    text: sheet.device ? "Add “" + (sheet.device.info || sheet.device.uri) + "”" : "Add printer"
    textFormat: Text.PlainText
    elide: Text.ElideRight
    color: Commons.Color.foreground
    font.family: Style.font.family
    font.pixelSize: Style.font.title
  }

  ListView {
    id: list
    width: parent.width
    height: Style.space(240)
    visible: sheet.device === null
    activeFocusOnTab: true
    clip: true
    boundsBehavior: Flickable.StopAtBounds
    TouchpadScroll { flickable: list }
    model: sheet.fresh
    Keys.onReturnPressed: if (currentIndex >= 0) sheet.choose(sheet.fresh[currentIndex])
    Keys.onEnterPressed: if (currentIndex >= 0) sheet.choose(sheet.fresh[currentIndex])

    delegate: Rectangle {
      id: option
      required property var modelData
      required property int index
      width: list.width
      height: about.height + Style.space(16)
      radius: Style.cornerRadius
      color: ListView.isCurrentItem ? Style.selectedFill : "transparent"
      Accessible.role: Accessible.ListItem
      Accessible.name: title.text
      HoverHandler { onHoveredChanged: if (hovered) list.currentIndex = option.index }
      TapHandler { onTapped: sheet.choose(option.modelData) }

      Column {
        id: about
        anchors.verticalCenter: parent.verticalCenter
        x: Style.space(10)
        width: parent.width - 2 * x
        spacing: Style.space(2)
        Text {
          id: title
          width: parent.width
          text: option.modelData.info || option.modelData.model || option.modelData.uri
          textFormat: Text.PlainText
          elide: Text.ElideRight
          color: Commons.Color.foreground
          font.family: Style.font.family
          font.pixelSize: Style.font.body
        }
        Caption {
          width: parent.width
          text: Model.deviceText(option.modelData)
          elide: Text.ElideRight
          wrapMode: Text.NoWrap
        }
      }
    }

    Caption {
      anchors.centerIn: parent
      visible: list.count === 0
      text: sheet.searched ? "No printers found" : "Looking for printers…"
    }
  }

  Section {
    visible: sheet.device !== null

    ListRow {
      label: "Name"
      TextField {
        id: nameField
        width: Style.space(220)
        onAccepted: sheet.add()
      }
    }
    ListRow {
      objectName: "driver"
      label: "Driver"
      detail: sheet.driver ? sheet.driver.name : sheet.looksForDriver ? "Looking for a driver…" : "No driver found"
      Button {
        text: "Choose…"
        bordered: true
        tabStop: true
        onClicked: {
          if (sheet.drivers.length === 0) everyDriver.running = true
          driverSheet.open(sheet.driver ? sheet.driver.id : "")
        }
      }
    }

    footer: Caption {
      width: parent.width
      visible: nameField.text !== "" && !Model.validName(nameField.text)
      text: "A name cannot have spaces, slashes or number signs."
      color: Commons.Color.urgent
    }
  }

  Failure { text: sheet.failure }

  Row {
    anchors.right: parent.right
    spacing: Style.space(8)
    Button {
      text: "Back"
      visible: sheet.device !== null
      bordered: true
      tabStop: true
      onClicked: {
        sheet.device = null
        list.forceActiveFocus()
      }
    }
    Button { text: "Cancel"; bordered: true; tabStop: true; onClicked: sheet.opened = false }
    Button {
      text: "Add"
      visible: sheet.device !== null
      bordered: true
      tabStop: true
      enabled: sheet.ready
      opacity: enabled ? 1 : 0.5
      onClicked: sheet.add()
    }
  }
}
