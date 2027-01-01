import QtQuick
import QtQuick.Shapes
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "Fingerprints.js" as Fingerprints

// Adds a finger: which one, then a ring that fills with each touch. fprintd
// asks for the password itself.
SettingsSheet {
  id: root

  property var enrolled: []
  // How many touches the reader wants; 0 where it does not say.
  property int stages: 0
  property string finger: ""
  property int touches: 0
  property bool enrolling: false
  property bool completed: false
  property string hint: ""
  property string error: ""
  readonly property var available: Fingerprints.FINGERS.filter(finger => enrolled.indexOf(finger) < 0)
  signal saved()

  function open() {
    if (enrollProc.running) return
    finger = available[0] || ""
    touches = 0
    completed = false
    hint = ""
    error = ""
    opened = true
    go.forceActiveFocus()
  }

  // A pipe would hold fprintd's words back until it ends.
  function commandFor(finger) {
    return ["stdbuf", "-oL", "fprintd-enroll", "-f", finger]
  }

  function start() {
    if (enrolling || enrollProc.running || finger === "") return
    touches = 0
    completed = false
    hint = "Touch the reader"
    error = ""
    enrolling = true
    enrollProc.command = commandFor(finger)
    enrollProc.running = true
  }

  function cancel() {
    opened = false
    enrolling = false
    enrollProc.running = false
  }

  function hear(line) {
    const said = enrolling ? Fingerprints.heard(line) : null
    if (!said) return
    if (said.passed) touches += 1
    hint = said.hint || ""
    error = said.error || ""
    if (!said.done && !said.error) return
    enrolling = false
    completed = said.done === true
    if (completed) saved()
  }

  onCanceled: cancel()
  Component.onDestruction: cancel()

  Process {
    id: enrollProc
    environment: ({ LC_ALL: "C" })
    stdout: SplitParser { onRead: line => root.hear(line) }
    stderr: SplitParser { onRead: line => root.hear(line) }
    onRunningChanged: {
      if (running || !root.enrolling) return
      root.enrolling = false
      root.hint = ""
      root.error = "The finger could not be added. Try again."
    }
  }

  component Ring: ShapePath {
    id: ring
    property real share: 1
    fillColor: "transparent"
    strokeWidth: Style.space(6)
    capStyle: ShapePath.RoundCap
    PathAngleArc {
      centerX: dial.width / 2
      centerY: dial.height / 2
      radiusX: dial.width / 2 - Style.space(3)
      radiusY: radiusX
      startAngle: -90
      sweepAngle: 360 * ring.share
    }
  }

  Text {
    width: parent.width
    text: root.completed ? Fingerprints.label(root.finger) + " added" : root.enrolling ? Fingerprints.label(root.finger) : "Add a finger"
    textFormat: Text.PlainText
    color: Commons.Color.foreground
    font.family: Style.font.family
    font.pixelSize: Style.font.title
  }

  Item {
    id: dial
    visible: root.enrolling || root.completed
    anchors.horizontalCenter: parent.horizontalCenter
    width: Style.space(112)
    height: width
    Accessible.role: Accessible.ProgressBar
    Accessible.name: root.hint

    // Where the ring is drawn up to, on its way to where the touches have it.
    property real share: root.completed ? 1 : Fingerprints.share(root.touches, root.stages)
    Behavior on share { NumberAnimation { duration: Style.motion.pop; easing.type: Easing.OutCubic } }

    Shape {
      anchors.fill: parent
      preferredRendererType: Shape.CurveRenderer
      Ring { strokeColor: Qt.alpha(Commons.Color.foreground, 0.12) }
      Ring {
        strokeColor: dial.share > 0 ? Commons.Color.accent : "transparent"
        share: dial.share
      }
    }
    Text {
      anchors.centerIn: parent
      text: root.completed ? "󰄬" : "󰈷"
      textFormat: Text.PlainText
      color: root.completed ? Commons.Color.accent : Commons.Color.foreground
      font.family: Style.font.family
      font.pixelSize: Style.font.heroGlyph
    }
  }
  Caption {
    visible: root.enrolling
    width: parent.width
    horizontalAlignment: Text.AlignHCenter
    text: root.hint
    color: Commons.Color.foreground
  }

  Dropdown {
    width: parent.width
    visible: !root.enrolling && !root.completed
    options: root.available.map(finger => ({ value: finger, label: Fingerprints.label(finger) }))
    value: root.finger
    onChanged: value => root.finger = value
  }
  Caption {
    width: parent.width
    visible: !root.enrolling && !root.completed
    text: root.error || "You will touch the reader several times. Move the finger a little each time."
    color: root.error !== "" ? Commons.Color.urgent : Commons.Color.quieter(Commons.Color.foreground, Commons.Color.background, 0.6)
  }

  Row {
    anchors.right: parent.right
    spacing: Style.space(8)
    Button {
      text: "Add another…"
      visible: root.completed && root.available.length > 0
      bordered: true
      tabStop: true
      onClicked: root.open()
    }
    Button {
      text: root.completed ? "Done" : "Cancel"
      bordered: true
      selected: root.completed
      tabStop: true
      onClicked: root.cancel()
    }
    Button {
      id: go
      text: root.error !== "" ? "Try again" : "Start"
      visible: !root.enrolling && !root.completed
      bordered: true
      selected: true
      tabStop: true
      onClicked: root.start()
    }
  }
}
