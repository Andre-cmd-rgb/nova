import QtQml
import Quickshell
import Quickshell.Io
import "Model.js" as Model

// The VPNs there are profiles for (WireGuard's, OpenVPN's and the like; made
// elsewhere, imported or by an app), turned on and off with nmcli:
// Quickshell knows nothing of them. They are read as the menu opens and
// after each thing done here.
Scope {
  id: vpn

  property bool looking: false
  // { uuid, name, active }, by name.
  property var profiles: []
  // The one being turned on or off, and { uuid, why, detail } of the last
  // failure.
  property string busy: ""
  property var failure: null
  // The one a secret is asked for, and the secret's name in nmcli's words.
  property string asking: ""
  property string wanted: ""
  // As Wireless.qml's.
  property bool elsewhere: false
  property var _given: ({})
  signal refused()

  // nmcli's words untranslated, and names whole.
  readonly property var _english: ({ LC_ALL: "C.UTF-8", LANGUAGE: "" })

  onLookingChanged: {
    if (looking) {
      failure = null
      read()
    } else {
      putAway()
    }
  }

  function read() {
    if (reader.running) reader.again = true
    else reader.running = true
  }

  function named(uuid) {
    return profiles.find(one => one.uuid === uuid) || null
  }

  function toggle(uuid) {
    const one = named(uuid)
    if (!one || busy !== "") return
    if (asking === uuid) return putAway()
    putAway()
    _run(uuid, !one.active)
  }

  // The secret typed for the one asked about.
  function answer(secret) {
    if (busy !== "" || asking === "") return
    _given = Object.assign({}, _given, { [wanted]: secret })
    _run(asking, true)
  }

  function putAway() {
    asking = ""
    wanted = ""
    _given = ({})
  }

  function _run(uuid, up) {
    busy = uuid
    failure = null
    const given = up && Object.keys(_given).length > 0
    runner.input = given ? Model.secretFile(_given) : ""
    runner.command = ["nmcli", "connection", up ? "up" : "down", "uuid", uuid].concat(given ? ["passwd-file", "/dev/stdin"] : [])
    runner.said = ""
    runner.stdinEnabled = true
    runner.running = true
  }

  function _ended(code, said) {
    const uuid = busy
    busy = ""
    read()
    if (code === 0) return putAway()
    // One asked for and given, and still missing, was wrong; so was one that
    // the server did not take ("Invalid secrets"), a saved one too.
    const refusal = /Invalid secrets/.test(said)
    const missing = Model.missingSecret(said) || (refusal ? wanted || "vpn.secrets.password" : "")
    if (missing !== "" && looking && elsewhere) {
      failure = { uuid: uuid, why: "Password needed", detail: "" }
      return
    }
    if (missing !== "" && looking) {
      const wrong = refusal || _given[missing] !== undefined
      asking = uuid
      wanted = missing
      if (wrong) {
        failure = { uuid: uuid, why: "Wrong password", detail: "" }
        refused()
      }
      return
    }
    const detail = Model.trouble(said)
    failure = { uuid: uuid, why: "Could not connect", detail: detail }
    if (asking === uuid) refused()
    if (looking) return
    const one = named(uuid)
    Quickshell.execDetached(["nova-notification-send", "-u", "normal", "-g", "󰖂", "--", "Could not connect to " + (one ? one.name : "the VPN"), detail])
  }

  Process {
    id: reader
    property bool again: false
    command: ["nmcli", "-t", "-e", "no", "-f", "UUID,TYPE,ACTIVE,NAME", "connection", "show"]
    environment: vpn._english
    stdout: StdioCollector { onStreamFinished: vpn.profiles = Model.vpns(text) }
    onExited: if (again) {
      again = false
      Qt.callLater(vpn.read)
    }
  }

  Process {
    id: runner
    property string input: ""
    property string said: ""
    environment: vpn._english
    stdinEnabled: true
    stderr: SplitParser { onRead: line => runner.said += line + "\n" }
    onStarted: {
      if (input !== "") write(input)
      input = ""
      stdinEnabled = false
    }
    onExited: code => vpn._ended(code, said)
    // No nmcli to start: it only stops running.
    onRunningChanged: if (!running && vpn.busy !== "") Qt.callLater(() => { if (!running && vpn.busy !== "") vpn._ended(1, "") })
  }
}
