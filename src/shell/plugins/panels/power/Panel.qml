import QtQuick
import Quickshell.Io
import Quickshell.Services.UPower
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "Model.js" as Model

// The battery on the bar: its charge as an icon, and the percentage beside it
// once a right click (or `nova-shell nova.power togglePercentage`) asks for
// it. A click opens the panel: the charge, a bar of it, the figures
// nova-battery-info gives, and the power modes nova-power-profile offers,
// picked with the pointer or the keys. With no battery there is no widget.
Panel {
  id: power
  widgetId: "nova.power"

  visible: present
  implicitWidth: present ? button.implicitWidth : 0
  implicitHeight: present ? button.implicitHeight : 0

  // ------------------------------------------------------------ the battery

  readonly property var device: UPower.displayDevice
  readonly property bool present: !!(device && device.isPresent)
  readonly property bool unplugged: present && UPower.onBattery
  // The battery's power modes are offered while its policy holds, which on a
  // P1 a USB-C charger leaves it (Commons.PowerSource).
  readonly property bool modesOffered: present && Commons.PowerSource.battery
  // The charge as every widget shows it, 0 to 1 (Charge.qml).
  readonly property real level: Commons.Charge.level
  // UPower's state in the rules' words.
  readonly property string upowerState: {
    switch (device?.state) {
    case UPowerDeviceState.Charging: return "charging"
    case UPowerDeviceState.FullyCharged: return "full"
    case UPowerDeviceState.PendingCharge: return "pending"
    }
    return ""
  }
  readonly property string flow: Model.flow(device, unplugged, upowerState, level, Commons.Charge.limited)
  readonly property string glyph: Model.icon(flow, level)

  readonly property bool percentShown: setting("showPercentage") === true
  readonly property bool numbered: percentShown
  // The percentage widens the button past an icon's slot, so the open-panel
  // mark takes the width painted rather than a share of the slot.
  readonly property real markLength: numbered ? button.inkWidth : 0

  function togglePercentage() {
    const entry = Object.assign({}, settings, { showPercentage: !percentShown })
    settings = entry
    bar?.shell?.updateEntryInline(widgetId, entry)
  }

  // ------------------------------------------------- the figures and modes

  // What nova-battery-info printed last, by field; the modes, and the one
  // in use.
  property var facts: ({})
  property var modes: []
  property string liveMode: ""
  readonly property var figures: Model.figures(facts, flow, unplugged)
  // The mode the keys are on, shown once a key or the pointer moves it.
  property int cursor: 0
  property bool cursorShown: false

  // Without a battery there is nothing to open. Each opening reads both
  // again and puts the cursor, hidden, on the mode in use.
  function open() {
    if (opened || !present) return
    refresh()
    cursor = Math.max(0, modes.indexOf(liveMode))
    cursorShown = false
    opened = true
  }

  function refresh() {
    if (!present) return
    battery.ask()
    profiles.ask()
  }

  // An answer that comes back empty, as one can around plugging in, keeps
  // what is shown, so the panel does not fold up for a moment.
  function takeFacts(text) {
    const read = Model.fields(text)
    if (Object.keys(read).length > 0) facts = read
  }

  // Until it is shown, the cursor waits on the mode in use. Plugged in
  // there are none to choose (nova-power-profile list offers nothing then),
  // and an answer asked for on battery that lands after the plug is put
  // away with them; on battery, an empty answer keeps what is shown.
  function takeModes(text) {
    if (!modesOffered) {
      modes = []
      liveMode = ""
      return
    }
    const read = Model.modes(text)
    if (read.names.length === 0) return
    modes = read.names
    liveMode = read.active
    const live = modes.indexOf(liveMode)
    cursor = opened && !cursorShown && live >= 0 ? live : Model.within(cursor, modes.length)
  }

  // The first move only shows the cursor; the next ones step it, either way.
  function nudge(dx, dy) {
    if (!cursorShown) cursorShown = true
    else cursor = Model.within(cursor + (dx || dy), modes.length)
  }

  function pointAt(index) {
    cursorShown = true
    cursor = index
  }

  function useMode(name) {
    if (name && !switcher.running) switcher.exec(["nova-power-profile", "set", name])
  }

  onPresentChanged: if (!present) close()

  // The battery service puts back the mode kept for the new power source;
  // it is read a moment after the plug comes or goes, once it has landed.
  // The plug takes the battery's modes away at once.
  onUnpluggedChanged: if (opened) settle.restart()
  onModesOfferedChanged: {
    if (!modesOffered) takeModes("")
    if (opened) settle.restart()
  }

  Timer { id: settle; interval: 600; onTriggered: power.refresh() }
  Timer { interval: 5000; running: power.opened; repeat: true; onTriggered: power.refresh() }

  Reader {
    id: battery
    command: ["nova-battery-info", "--shell"]
    onAnswered: text => power.takeFacts(text)
  }

  Reader {
    id: profiles
    command: ["nova-power-profile", "list", "--active-state"]
    onAnswered: text => power.takeModes(text)
  }

  Process {
    id: switcher
    onExited: power.refresh()
  }

  // ---------------------------------------------------------------- the bar

  BarIcon {
    id: button
    anchors.fill: parent
    bar: power.bar
    glyph: power.numbered ? Math.round(power.level * 100) + "% " + power.glyph : power.glyph
    slot: Style.bar.iconSlot * (power.numbered ? 2 : 1)
    onClicked: which => {
      if (which === Qt.RightButton) power.togglePercentage()
      else power.toggle()
    }
  }

  // -------------------------------------------------------------- the panel

  PanelSurface {
    id: popup
    widget: button
    host: power
    keys: keys
    wantWidth: Style.space(380)
    wantHeight: sheet.implicitHeight

    PanelKeys {
      id: keys
      anchors.fill: parent
      panel: power
      onStepped: (dx, dy) => power.nudge(dx, dy)
      onActivated: if (power.cursorShown) power.useMode(power.modes[power.cursor])

      Column {
        id: sheet
        anchors { left: parent.left; right: parent.right; top: parent.top }
        spacing: Style.space(14)

        // The icon, "Battery" over the line that says what it does, and
        // the percentage.
        Item {
          width: parent.width
          implicitHeight: Math.max(bigGlyph.implicitHeight, heading.implicitHeight, percent.implicitHeight)

          Big {
            id: bigGlyph
            anchors.left: parent.left
            text: power.glyph
            font.pixelSize: Style.font.display
          }

          Column {
            id: heading
            anchors {
              left: bigGlyph.right; leftMargin: Style.space(14)
              right: percent.left; rightMargin: Style.space(10)
              verticalCenter: parent.verticalCenter
            }
            spacing: Style.space(2)

            Text {
              width: parent.width
              text: "Battery"
              color: power.ink
              font { family: power.bar.fontFamily; pixelSize: Style.font.title; bold: true }
              elide: Text.ElideRight
            }

            Saying { width: parent.width }
          }

          Big {
            id: percent
            anchors.right: parent.right
            text: power.facts.percentage || "—"
            font { pixelSize: Style.font.displayLarge; bold: true }
          }
        }

        // The charge, which breathes while it charges.
        Rectangle {
          id: track
          width: parent.width
          height: Style.space(8)
          radius: height / 2
          color: Util.alpha(power.ink, 0.12)

          Rectangle {
            anchors { top: parent.top; bottom: parent.bottom }
            width: Math.max(track.height, track.width * power.level)
            radius: height / 2
            color: power.ink

            Behavior on width { NumberAnimation { duration: 320; easing.type: Easing.OutCubic } }
            Behavior on color { ColorAnimation { duration: 220 } }

            SequentialAnimation on opacity {
              running: power.flow === "charging" && power.opened
              loops: Animation.Infinite
              alwaysRunToEnd: true
              NumberAnimation { from: 1.0; to: 0.55; duration: 950; easing.type: Easing.InOutSine }
              NumberAnimation { from: 0.55; to: 1.0; duration: 950; easing.type: Easing.InOutSine }
            }
          }
        }

        // The figures, once any have been read. They stay through the moment
        // UPower calls a battery above its limit's start full on plugging in.
        Grid {
          visible: power.facts.percentage !== undefined
          width: parent.width
          columns: 2
          columnSpacing: Style.space(20)
          rowSpacing: Style.spacing.labelGap

          Figure { pair: power.figures[0] }
          Figure { pair: power.figures[1] }
          Figure { pair: power.figures[2] }
          Figure { pair: power.figures[3] }
        }

        // The power modes, when power-profiles-daemon offers any.
        PanelSeparator {
          visible: power.modes.length > 0
          foreground: power.ink
        }

        Column {
          visible: power.modes.length > 0
          width: parent.width
          spacing: Style.space(10)

          PanelSectionHeader {
            text: "POWER PROFILE"
            foreground: power.ink
            fontFamily: power.bar.fontFamily
          }

          Row {
            id: choices
            width: parent.width
            spacing: Style.space(6)

            Repeater {
              model: power.modes

              Button {
                required property string modelData
                required property int index

                width: (choices.width - choices.spacing * (power.modes.length - 1)) / power.modes.length
                iconText: Model.modeIcon(modelData)
                iconSize: Style.font.title
                text: modelData.charAt(0).toUpperCase() + modelData.slice(1)
                fontSize: Style.font.bodySmall
                foreground: power.ink
                fontFamily: power.bar.fontFamily
                padY: Style.spacing.controlPaddingY + Style.space(2)
                bordered: true
                lit: modelData === power.liveMode
                hasCursor: power.cursorShown && index === power.cursor
                onClicked: power.useMode(modelData)
                onHovered: on => { if (on) power.pointAt(index) }
              }
            }
          }
        }
      }
    }
  }

  // A command whose whole output is its answer. Asked again while it runs,
  // it answers once.
  component Reader: Process {
    id: reader
    signal answered(string text)
    function ask() { if (!running) running = true }
    stdout: StdioCollector { waitForEnd: true; onStreamFinished: reader.answered(text) }
  }

  // The hero's large text, the icon and the percentage, in the card's
  // colour, which it follows in a fade.
  component Big: Text {
    anchors.verticalCenter: parent.verticalCenter
    textFormat: Text.PlainText
    color: power.ink
    font.family: power.bar.fontFamily
    Behavior on color { ColorAnimation { duration: 200 } }
  }

  // The line under "Battery": charging, on battery, full.
  component Saying: Text {
    textFormat: Text.PlainText
    text: Model.line(power.flow).toUpperCase()
    color: Commons.Color.quieter(power.ink, Commons.Color.popups.background, 0.71)
    font { family: power.bar.fontFamily; pixelSize: Style.font.caption; bold: true; letterSpacing: 1.2 }
    elide: Text.ElideRight
  }

  // A figure under the charge bar, a column wide: its name, dimmed, at the
  // left and its value at the right, or after the name where it is too long.
  component Figure: Item {
    property var pair: ["", ""]
    readonly property real gap: Style.space(8)

    width: (parent.width - Style.space(20)) / 2
    implicitHeight: Math.max(name.implicitHeight, amount.implicitHeight)

    Text {
      id: name
      textFormat: Text.PlainText
      text: parent.pair[0]
      color: Commons.Color.quieter(power.ink, Commons.Color.popups.background, 0.6)
      font { family: power.bar.fontFamily; pixelSize: Style.font.bodySmall }
    }

    Text {
      id: amount
      x: parent.width - name.implicitWidth - implicitWidth > 2 * parent.gap ? parent.width - implicitWidth : name.implicitWidth + parent.gap
      textFormat: Text.PlainText
      text: parent.pair[1]
      color: power.ink
      font { family: power.bar.fontFamily; pixelSize: Style.font.bodySmall }
    }
  }
}
