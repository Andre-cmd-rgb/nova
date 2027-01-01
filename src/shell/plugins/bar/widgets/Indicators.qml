import QtQuick
import qs.Commons
import qs.Ui

// Four switches: a screen recording, the night light, do not disturb and
// Caffeine. Those that are on are lit, nearest the clock. The others keep
// their room, so that nothing moves, and show faint while the pointer is on
// the bar's centre; they are the first to give way where room is short.
BarWidget {
  id: widget
  widgetId: "nova.indicators"
  sharedId: "nova.indicators"

  function service(id) {
    return bar?.shell?.serviceFor(id) ?? null
  }

  readonly property var nightLight: service("nova.nightlight")
  readonly property var notifications: service("nova.notifications")
  readonly property var idle: service("nova.idle")

  readonly property var lit: [shared?.found === true, nightLight?.enabled === true, notifications?.doNotDisturb === true, idle?.caffeine === true]
  readonly property bool peeks: pointer.hovered || bar?.peeks(widget) === true
  readonly property int slot: Style.bar.statusSlot
  readonly property real leastWidth: lit.filter(on => on).length * slot
  // The recording's light.
  readonly property bool vital: lit[0]

  implicitWidth: lit.length * slot
  implicitHeight: thickness

  HoverHandler {
    id: pointer
  }

  component Switch: BarIcon {
    id: light

    required property int index
    required property string name
    readonly property bool on: widget.lit[index]
    // How many of them stand between this one and the clock.
    readonly property int behind: widget.lit.filter((lit, i) => on ? lit && i > index : lit || i > index).length

    bar: widget.bar
    slot: widget.slot
    fontSize: Style.font.caption
    x: widget.width - (behind + 1) * slot
    veiled: !on && !(widget.peeks && x >= 0)
    pressable: !veiled
    opacity: veiled ? 0 : on || lit ? 1 : Style.disabledOpacity

    Accessible.role: Accessible.CheckBox
    Accessible.name: name
    Accessible.checked: on
    Accessible.onToggleAction: click(Qt.LeftButton)

    Behavior on x {
      NumberAnimation { duration: Style.motion.quick; easing.type: Easing.OutCubic }
    }
  }

  Switch {
    index: 0
    name: "Screen recording"
    glyph: "\u{F0EC2}"
    tip: on ? "Stop recording" : "Record the screen"
    // It stops the one that runs, else asks what to record.
    onClicked: widget.bar.run("nova-capture-screenrecording")
  }

  Switch {
    index: 1
    name: "Night light"
    glyph: "\u{F050E}"
    tip: on ? "Night light on" : "Night light"
    onClicked: widget.nightLight?.setNightlight(!on)
  }

  Switch {
    index: 2
    name: "Do Not Disturb"
    glyph: "\u{F009B}"
    tip: on ? "Do Not Disturb on" : "Do Not Disturb"
    onClicked: widget.notifications?.setDoNotDisturb(!on)
  }

  Switch {
    index: 3
    name: "Caffeine"
    glyph: "\u{F0176}"
    tip: !on ? "Caffeine: keep the screen on"
      : Charge.present ? "Caffeine on: the screen stays on, and a closed lid locks it" : "Caffeine on: the screen stays on"
    onClicked: widget.bar.run("nova-caffeine toggle")
  }
}
