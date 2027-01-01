import QtQuick
import QtQuick.Controls
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "PrivacyModel.js" as Model

// Privacy: who uses the camera, the microphone and the screen, now and lately
// (Commons/Privacy.qml's word, as the bar's indicator has it), what knows
// where the computer is, and what each app may use (`nova privacy`).
Column {
  id: root
  spacing: Style.space(22)

  // The night light's settings: where it follows the sun, it uses a place.
  property var info: ({})
  property var shell: null
  property Item overlayParent: null

  // Who uses what, and who did; a test has its own.
  property var using: Privacy.using
  property var recent: Privacy["recent"]
  // `nova privacy --json`, with the changes made since laid over it.
  property var listing: ({})
  property bool unread: false
  property string failure: ""
  // The app whose sheet is open.
  property string chosen: ""
  property var changes: []
  readonly property var app: (listing.apps || []).find(one => one.id === chosen) || null
  readonly property var location: listing.location || ({})
  // Who uses a place: the weather, the night light, and the automatic time
  // zone, which asks the web while no place is set.
  readonly property bool forecast: !shell || !!shell.serviceFor("nova.weather")
  readonly property bool sunset: info.schedule === "sunset"
  readonly property bool zoned: !!shell && forecast && !location.weather && shell.shellConfig?.timeZone?.automatic === true
  readonly property var library: shell && shell.appLibrary ? shell.appLibrary : null

  // An app that was just used may have asked for something.
  readonly property bool front: Window.active
  onFrontChanged: if (front) next()
  Component.onCompleted: next()

  ServiceHold {
    service: Privacy
    holder: root
  }

  function entryOf(id) {
    return Array.from(Privacy.entries || []).find(entry => entry && entry.id === id) || null
  }
  function nameOf(id) {
    const entry = entryOf(id)
    return entry && entry.name ? entry.name : Privacy.idName(id)
  }
  function picture(icon) {
    return library && icon ? library.iconSource(icon) : ""
  }

  // Kept until it is done, when the page is left (README.md).
  readonly property bool changing: changer.running || changes.length > 0

  // One at a time; the listing is read again after the last.
  function change(words, shown) {
    failure = ""
    listing = shown
    changes = changes.concat([words])
    next()
  }
  function next() {
    if (changer.running) return
    if (changes.length === 0) {
      reader.running = true
      return
    }
    changer.command = ["nova-privacy"].concat(changes[0])
    changer.running = true
    changes = changes.slice(1)
  }
  function allow(name, on) {
    change([on ? "allow" : "deny", chosen, name], Model.changed(listing, chosen, name, on))
  }
  function reset(id) {
    chosen = ""
    change(["reset", id], listing)
  }

  WallClock { id: clock }

  Process {
    id: reader
    command: ["nova-privacy", "--json"]
    stdout: StdioCollector {
      onStreamFinished: {
        if (changer.running || root.changes.length > 0) return
        try {
          const read = JSON.parse(text)
          root.unread = !Array.isArray(read.apps)
          if (!root.unread) root.listing = read
        } catch (none) {
          root.unread = true
        }
      }
    }
  }
  Process {
    id: changer
    stderr: StdioCollector { id: complaint }
    onExited: code => { if (code !== 0) root.failure = Util.failureText(complaint.text, "The change was not made. Try again.") }
    onRunningChanged: if (!running) Qt.callLater(root.next)
  }

  Section {
    title: "CAMERA, MICROPHONE AND SCREEN"
    Repeater {
      id: uses
      model: ScriptModel {
        values: Model.uses(root.using, root.recent, clock.date.getTime() / 1000)
        objectProp: "key"
      }
      ListRow {
        id: use
        required property var modelData
        icon: root.picture(modelData.icon)
        app: true
        label: modelData.name
        detail: modelData.detail
        Row {
          spacing: Style.space(6)
          Rectangle {
            visible: use.modelData.now
            anchors.verticalCenter: parent.verticalCenter
            width: Style.space(6)
            height: width
            radius: width / 2
            color: Commons.Color.accent
          }
          Caption { text: use.modelData.when }
        }
      }
    }
    ListRow {
      visible: uses.count === 0
      label: "Not in use"
    }
  }

  Section {
    title: "LOCATION"
    visible: root.forecast || root.sunset || root.zoned || root.location.service === true
    ListRow {
      visible: root.forecast
      label: "Weather"
      detail: root.location.weather ? root.location.weather : "Uses your time zone's city; nobody is asked where you are"
    }
    ListRow {
      visible: root.zoned
      label: "Time zone"
      detail: "Set by your internet address, which a web service is asked about"
    }
    ListRow {
      visible: root.sunset
      label: "Night light"
      detail: root.location.nightlight ? "Sunset and sunrise in " + root.location.nightlight
        : "Needs a place. Set your town in the weather on the bar."
    }
    ListRow {
      visible: root.location.service === true
      label: "Location service"
      detail: "Apps can ask it where you are. The ones listed below ask you first."
    }
  }

  Section {
    title: "WHAT APPS MAY USE"
    // A row stays itself as its app changes: its button has the keys again
    // after the sheet.
    Repeater {
      model: ScriptModel {
        values: Model.rows(root.listing, root.nameOf, id => root.entryOf(id) !== null)
        objectProp: "id"
      }
      ListRow {
        id: row
        required property var modelData
        readonly property var entry: root.entryOf(modelData.id)
        icon: entry ? root.picture(entry.icon) : ""
        app: true
        label: modelData.name
        detail: modelData.detail
        Button {
          text: row.modelData.gone ? "Forget" : "Change…"
          bordered: true
          tabStop: true
          onClicked: {
            root.failure = ""
            if (row.modelData.gone) root.reset(row.modelData.id)
            else root.chosen = row.modelData.id
          }
        }
      }
    }
    footer: [
      Failure { text: root.app ? "" : root.failure || (root.unread ? "What the apps may use could not be read. Open this page again." : "") },
      Caption {
        width: parent.width
        text: "An app from Flathub can use only what is listed with it. Every other app is part of the system, and can use all of it without asking."
      }
    ]
  }

  SettingsSheet {
    id: sheet
    parent: root.overlayParent
    anchors.fill: parent
    z: 100
    opened: root.app !== null
    onCanceled: root.chosen = ""
    onOpenedChanged: if (opened) done.forceActiveFocus()

    Text {
      width: parent.width
      text: root.chosen !== "" ? root.nameOf(root.chosen) : ""
      textFormat: Text.PlainText
      elide: Text.ElideRight
      color: Commons.Color.foreground
      font.family: Style.font.family
      font.pixelSize: Style.font.title
    }

    Flickable {
      id: scroller
      width: parent.width
      height: Math.min(permissions.height, sheet.height - Style.space(200))
      contentHeight: permissions.height
      boundsBehavior: Flickable.StopAtBounds
      clip: true
      ScrollBar.vertical: ScrollBar {}
      TouchpadScroll { flickable: scroller }

      Column {
        id: permissions
        width: parent.width
        spacing: Style.space(14)

        Permissions {
          title: "ASKED FOR"
          switches: Model.asked(root.app)
        }
        Permissions {
          id: without
          title: "WITHOUT ASKING"
          switches: Model.direct(root.app)
          footer: Caption {
            width: parent.width
            visible: without.visible
            text: "A change counts from the next time the app is opened."
          }
        }
        Caption {
          width: parent.width
          visible: Model.asked(root.app).length + Model.direct(root.app).length === 0
          text: "It has asked for nothing yet. What it asks for is listed here, to change your answer."
        }
      }
    }

    Failure { text: root.failure }

    Item {
      width: parent.width
      height: done.height
      Button {
        text: "Reset"
        bordered: true
        tabStop: true
        tooltipText: "As it was installed: it asks again"
        onClicked: root.reset(root.chosen)
      }
      Button {
        id: done
        anchors.right: parent.right
        text: "Done"
        bordered: true
        selected: true
        tabStop: true
        onClicked: root.chosen = ""
      }
    }
  }

  // Names as the model, so that a switch keeps the focus as it turns.
  component Permissions: Section {
    id: group
    property var switches: []
    readonly property string names: switches.map(one => one.name).join(" ")
    visible: switches.length > 0
    Repeater {
      model: group.names === "" ? [] : group.names.split(" ")
      Toggle {
        required property string modelData
        readonly property var answer: group.switches.find(one => one.name === modelData) || ({})
        width: parent ? parent.width : 0
        label: answer.label || ""
        detail: answer.detail || ""
        checked: answer.on === true
        onClicked: root.allow(modelData, !checked)
      }
    }
  }
}
