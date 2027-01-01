import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.Greetd
import Quickshell.Services.UPower
import Quickshell.Wayland
import qs.Commons
import qs.Commons as Commons
import "../../Commons/ClockFormat.js" as ClockFormat
import "../../Commons/IdleTimes.js" as IdleTimes

// The login screen: on every display the lock screen's view, with who can log
// in, which desktop to start, and the computer's own controls around it.
//
// nova-greeter-session runs it, and gives it a folder (NOVA_GREETER) with
// greeter.json, what there is to show (src/login/nova-greeter-list), and a pipe,
// `say`, for a word: "ready" once it shows, and, which ends it, "failed" or,
// once greetd has taken a desktop to start and the screen is faded out, "launched".
// What the person chose goes to `choice` there.
Scope {
  id: root

  readonly property string folder: Quickshell.env("NOVA_GREETER") || ""
  property var greetd: Greetd

  readonly property var people: found.people || []
  readonly property var desktops: found.desktops || []
  property var found: ({})

  property var person: null
  property var desktop: null
  property bool twentyFour: true

  // The field as typed, and why a power button did nothing.
  property string typed: ""
  property string trouble: ""
  readonly property bool checking: login.checking
  readonly property string failure: login.failure || trouble
  // An account without a password: Return alone is enough.
  readonly property bool blank: person !== null && person.blank === true
  // On the way out the screen fades to one colour, as the desktop will begin:
  // the person's own for Nova (data/hypr/login.lua), else black.
  property bool leaving: false
  property color ahead: "black"

  readonly property alias layouts: keyboards

  function pick(id) {
    const chosen = people.find(known => known.id === id)
    if (!chosen || checking || leaving) return
    // Color read the first one's as it was made (NOVA_THEME_DIR).
    if (person && person !== chosen) {
      Commons.Color.loadColors(read(chosen.look + "/colors.toml"))
      Commons.Color.loadShell(read(chosen.look + "/shell.toml"))
    }
    twentyFour = ClockFormat.twentyFourIn(json(chosen.look + "/clock.json"))
    person = chosen
    typed = ""
    desktop = desktops.find(known => known.id === chosen.desktop) || desktops[0] || null
    keyboards.pick(chosen.keyboard, chosen.layout)
    login.failure = chosen.ended && desktop ? desktop.name + " stopped as soon as it started" : ""
    trouble = ""
  }

  function enter(password) {
    if (!person || !desktop || leaving) return
    trouble = ""
    login.enter(person.id, password)
  }

  function seen() {
    login.failure = ""
    trouble = ""
  }

  // Sleep, restart or shut down, as systemctl calls them.
  function power(verb, label) {
    if (checking || systemctl.running) return
    trouble = ""
    systemctl.label = label
    systemctl.command = ["systemctl", verb]
    systemctl.running = true
    leaving = verb !== "suspend"
  }

  // The first frame is up: nova-greeter-session stops counting the seconds, and
  // the pointer is the view's to hide.
  function drawn() {
    if (told || folder === "") return
    told = true
    say("ready")
    Quickshell.execDetached(["hyprctl", "eval", "hl.config({ cursor = { invisible = false } })"])
  }
  property bool told: false

  function say(word) {
    Quickshell.execDetached(["sh", "-c", 'echo "$1" >"$2/say"', "sh", word, folder])
  }

  function read(path) {
    file.path = path
    const text = file.text()
    file.path = ""
    return text
  }

  // null for what is not there, or is no JSON.
  function json(path) {
    try {
      return JSON.parse(read(path))
    } catch (e) {
      return null
    }
  }

  FileView {
    id: file
    blockLoading: true
    printErrors: false
  }

  FileView {
    id: choice
    path: root.folder ? root.folder + "/choice" : ""
    preload: false
    blockWrites: true
    atomicWrites: false
  }

  Login {
    id: login
    greetd: root.greetd

    onWelcome: {
      choice.setText([root.person.id, root.desktop.id, keyboards.at].join("\t") + "\n")
      root.ahead = root.desktop.id === "wayland-sessions/nova" ? root.person.ground : "black"
      root.leaving = true
      start(["/usr/lib/nova/nova-greeter-run", root.desktop.id], root.desktop.environment)
    }
    onStarted: gone.start()
    onFailureChanged: if (failure !== "") root.leaving = false
  }

  // The fade, and then the desktop's turn.
  Timer {
    id: gone
    interval: Style.motion.quick
    onTriggered: root.say("launched")
  }

  Layouts { id: keyboards }

  Process {
    id: systemctl
    property string label: ""
    onExited: code => {
      if (code === 0) return
      root.leaving = false
      root.trouble = label + " did not work"
    }
  }

  // The displays go dark as they do under the lock, and a laptop nobody logs in
  // to goes to sleep rather than flat. Any key or move brings them back.
  component Idle: IdleMonitor {
    property var act
    onIsIdleChanged: if (isIdle) Quickshell.execDetached(act)
  }
  readonly property var dark: ["hyprctl", "dispatch", 'hl.dsp.dpms({ action = "disable" })']
  Idle { act: root.dark; enabled: !UPower.onBattery; timeout: IdleTimes.screenOff({}, false) }
  Idle { act: root.dark; enabled: UPower.onBattery; timeout: IdleTimes.screenOff({}, true) }
  Idle { act: ["systemctl", "suspend"]; enabled: UPower.onBattery; timeout: 900 }

  readonly property alias displays: screens

  Variants {
    id: screens
    model: Quickshell.screens

    PanelWindow {
      required property ShellScreen modelData
      contentItem { x: Style.nudge; y: Style.nudge }

      screen: modelData
      anchors { left: true; right: true; top: true; bottom: true }
      exclusionMode: ExclusionMode.Ignore
      // The view fades in over Hyprland's own screen.
      color: "transparent"
      WlrLayershell.namespace: "nova-greeter"
      WlrLayershell.layer: WlrLayer.Overlay
      WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive

      GreeterView {
        anchors.fill: parent
        greeter: root
        onDrawn: root.drawn()
      }
    }
  }

  Component.onCompleted: {
    found = json(folder + "/greeter.json") || {}
    pick(found.last)
    // Nobody to log in, or nothing to start: a text login can do more.
    if (!person || !desktop) say("failed")
    // No display yet: nothing will be drawn, and nothing is wrong.
    else if (Quickshell.screens.length === 0) drawn()
  }
}
