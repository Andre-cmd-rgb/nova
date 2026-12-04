import QtQuick
import Quickshell.Io
import qs.Commons
import qs.Ui
import "PrivacyModel.js" as PrivacyModel

// Settings → Privacy: which apps use the camera, the microphone and the
// screen now, what uses this computer's location, and what the sandboxed
// (Flatpak) apps have been allowed.
//
// What is in use now is Commons/Privacy.qml's, which the bar's privacy
// indicator shows too, held while the page is shown. Those rows only say
// what is in use: nothing stops an app's camera, recording or screen share
// short of the app itself, and a stream muted from here would stay muted
// for the app's next recordings (WirePlumber keeps it), so the page offers
// nothing for those.
//
// The answers are the desktop portal's permission store's, read and changed
// through `nova-privacy` as the page opens and after each change; a change
// shows at once. An app installed from Arch's packages is not sandboxed: the
// store has nothing of it, and the page says so in one line.
Column {
  id: root
  spacing: Style.space(22)

  property var shell: null
  // Settings' state's nightlight (shell.json's): where it follows the sun,
  // it uses a place.
  property var nightlight: ({})
  // What nova-privacy --json said last, or a change made since; a test
  // sets its own.
  property var listing: ({})
  property bool listed: false
  // What went wrong: reading the answers, which the next read clears, or
  // the last change, which the next change does.
  property string readFailure: ""
  property string changeFailure: ""
  readonly property string failure: changeFailure || readFailure

  readonly property var apps: shell && shell.appLibrary ? shell.appLibrary : null
  readonly property bool weatherOn: !shell || !!shell.serviceFor("nova.weather")
  readonly property var location: listing.location || ({})

  ServiceHold {
    service: Privacy
    holder: root
  }

  // An app's name and icon by its desktop entry, a Flatpak's by its id,
  // among the entries Privacy reads while the page holds it, by their ids:
  // so a row follows the menu's apps as one comes or goes.
  readonly property var entriesById: {
    // No prototype: an id such as "toString" finds nothing.
    const out = Object.create(null)
    const entries = Privacy.entries || []
    for (let i = 0; i < entries.length; i++)
      if (entries[i]) out[String(entries[i].id)] = entries[i]
    return out
  }
  function entryOf(id) {
    return entriesById[String(id)] || null
  }

  // An app installed while the page is open (a Flatpak) brings its entry:
  // the answers are read again, so that it is listed. Not as the page opens,
  // which reads them anyway.
  Connections {
    target: Privacy
    function onEntriesChanged() {
      if (root.listed && root.visible) root.load()
    }
  }
  // An app with no entry (or none named) by its id's last part
  // (Privacy.idName): "Discord", not "com.discordapp.Discord".
  function nameOf(id) {
    const entry = entryOf(id)
    return entry && entry.name ? entry.name : Privacy.idName(id)
  }
  function iconOf(icon) {
    return apps && icon ? apps.iconSource(icon) : ""
  }
  function appIcon(id) {
    const entry = entryOf(id)
    return entry ? iconOf(entry.icon) : ""
  }

  // ---- nova-privacy ---------------------------------------------------------

  Component.onCompleted: load()

  property bool readAgain: false

  function load() {
    if (reader.running) readAgain = true
    else reader.running = true
  }

  // A read that a change overtook is left: the change shows already, and
  // the page reads again after it.
  function read(text, code) {
    if (changer.running || queue.length > 0) return
    try {
      const parsed = JSON.parse(text)
      if (!parsed || typeof parsed !== "object" || !Array.isArray(parsed.apps)) throw new Error("no apps")
      listing = parsed
      listed = true
      readFailure = parsed.store === false ? "Could not reach the permission store." : ""
    } catch (e) {
      readFailure = "Could not read the permissions."
    }
  }

  // A read that could not start is never heard to exit, only to stop.
  property bool heard: false

  property Process reader: Process {
    command: ["nova-privacy", "--json"]
    stdout: StdioCollector { id: readOut }
    onExited: function (code) {
      root.heard = true
      root.read(readOut.text, code)
    }
    onRunningChanged: {
      if (running) {
        root.heard = false
        return
      }
      if (!root.heard) root.readFailure = "Could not read the permissions."
      if (!root.readAgain) return
      root.readAgain = false
      running = true
    }
  }

  // Changes run one at a time, in order; the listing is read again after
  // the last.
  property var queue: []

  function change(argv, shown) {
    changeFailure = ""
    listing = shown
    queue = queue.concat([argv])
    next()
  }

  function next() {
    if (changer.running || queue.length === 0) return
    changer.command = queue[0]
    queue = queue.slice(1)
    changer.running = true
  }

  property bool changeTaken: false

  // A change nova-privacy refused says its reason; one that could not
  // start, the page's own words.
  property Process changer: Process {
    stderr: StdioCollector { id: changeErrors }
    onExited: function (code) {
      root.changeTaken = code === 0
      if (code !== 0) root.changeFailure = Util.failureText(changeErrors.text, "Could not change the permission.")
    }
    onRunningChanged: {
      if (running) {
        root.changeTaken = false
        return
      }
      if (!root.changeTaken && root.changeFailure === "") root.changeFailure = "Could not change the permission."
      if (root.queue.length > 0) root.next()
      else root.load()
    }
  }

  function setAnswer(app, permission, allow) {
    change(["nova-privacy", allow ? "allow" : "deny", app, permission],
      PrivacyModel.changed(listing, app, permission, allow ? "yes" : "no"))
  }

  function reset(app) {
    change(["nova-privacy", "reset", app], PrivacyModel.changed(listing, app, "", null))
  }

  // ---- what is in use now ---------------------------------------------------

  // A kind's apps in use now, a row each, and the sandboxed apps' switches
  // for it.
  component Kind: Section {
    id: kind
    property string kindName: ""
    property string permission: ""
    readonly property var rows: Privacy.using[kindName] || []

    Repeater {
      model: kind.rows
      delegate: Line {
        required property var modelData
        icon: root.iconOf(modelData.icon)
        app: true
        label: modelData.name
        detail: modelData.muted ? "In use now, muted" : "In use now"
      }
    }

    Line {
      visible: kind.rows.length === 0
      label: "Not in use"
    }

    readonly property var answers: permission !== "" ? PrivacyModel.answered(root.listing, permission, root.nameOf) : []

    Block {
      visible: kind.answers.length > 0
      Caption {
        width: parent.width
        text: "Sandboxed apps that asked:"
      }
    }

    Repeater {
      model: kind.answers
      delegate: Toggle {
        required property var modelData
        width: parent.width
        icon: root.appIcon(modelData.id)
        app: true
        label: modelData.name
        detail: PrivacyModel.answerText(modelData.answer)
        checked: modelData.answer === "yes"
        onClicked: root.setAnswer(modelData.id, kind.permission, !checked)
      }
    }
  }

  Kind {
    title: "CAMERA"
    kindName: "camera"
    permission: "camera"
  }

  Kind {
    title: "MICROPHONE"
    kindName: "microphone"
    permission: "microphone"
  }

  Kind {
    title: "SCREEN SHARING"
    kindName: "screen"
  }

  // ---- location -------------------------------------------------------------

  Section {
    id: locationSection
    title: "LOCATION"

    Line {
      label: "Location services"
      detail: PrivacyModel.serviceText(root.location)
    }

    Line {
      visible: root.weatherOn
      label: "Weather"
      detail: PrivacyModel.weatherText(root.location)
    }

    Line {
      visible: root.nightlight.schedule === "sunset"
      label: "Night light"
      detail: PrivacyModel.nightlightText(root.location)
    }

    Block {
      visible: locationAnswers.count > 0
      Caption {
        width: parent.width
        text: "Sandboxed apps that asked:"
      }
    }

    Repeater {
      id: locationAnswers
      model: PrivacyModel.answered(root.listing, "location", root.nameOf)
      delegate: Toggle {
        required property var modelData
        width: parent.width
        icon: root.appIcon(modelData.id)
        app: true
        label: modelData.name
        detail: PrivacyModel.answerText(modelData.answer)
        checked: modelData.answer === "yes"
        onClicked: root.setAnswer(modelData.id, "location", !checked)
      }
    }
  }

  // ---- the other answers ----------------------------------------------------

  Repeater {
    model: ["screenshot", "background", "notifications", "wallpaper"]

    delegate: Section {
      id: other
      required property string modelData
      readonly property var rows: PrivacyModel.answered(root.listing, modelData, root.nameOf)
      title: PrivacyModel.title(modelData)
      visible: rows.length > 0

      Repeater {
        model: other.rows
        delegate: Toggle {
          required property var modelData
          width: parent.width
          icon: root.appIcon(modelData.id)
          app: true
          label: modelData.name
          detail: PrivacyModel.answerText(modelData.answer)
          checked: modelData.answer === "yes"
          onClicked: root.setAnswer(modelData.id, other.modelData, !checked)
        }
      }
    }
  }

  // ---- the sandboxed apps ---------------------------------------------------

  Section {
    title: "SANDBOXED APPS"

    Repeater {
      model: PrivacyModel.sandboxed(root.listing, root.nameOf)
      delegate: Line {
        id: app
        required property var modelData
        icon: root.appIcon(modelData.id)
        app: true
        label: modelData.name
        detail: modelData.detail

        Button {
          text: "Reset"
          bordered: true
          enabled: app.modelData.answers > 0
          onClicked: root.reset(app.modelData.id)
        }
      }
    }

    footer: [
      Caption {
        width: parent.width
        text: "Apps installed from Arch's packages are not sandboxed: they can use the camera, the microphone and the screen without asking."
      },
      Caption {
        width: parent.width
        visible: text !== ""
        text: root.failure
      }
    ]
  }
}
