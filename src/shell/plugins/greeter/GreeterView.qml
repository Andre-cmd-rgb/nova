import QtQuick
import Quickshell
import Quickshell.Services.UPower
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "../lock"
import "../panels/power/Model.js" as Battery

// The login screen on one display: the lock screen's view, and on it who can log
// in, which desktop to start, the keyboard's layout, the battery and the power
// buttons, each only where there is something to choose or to know.
//
// The password's field has the keys from the start. Whatever else has them, a
// letter typed still goes to the field; Left and Right pick a person while it is
// empty.
Item {
  id: view

  required property var greeter
  signal drawn()

  readonly property real margin: Style.space(24)
  readonly property bool several: greeter.people.length > 1
  // Half of the lock's card, which is in the middle of the screen.
  readonly property real half: Style.space(24)

  function focusField() {
    if (locks.count > 0) locks.itemAt(0).focusField()
  }

  function step(by) {
    const people = greeter.people
    if (several) greeter.pick(people[(people.indexOf(greeter.person) + by + people.length) % people.length].id)
  }

  Keys.onPressed: event => {
    const plain = !(event.modifiers & (Qt.ControlModifier | Qt.AltModifier | Qt.MetaModifier))
    if (event.key === Qt.Key_Escape) focusField()
    else if (greeter.typed === "" && event.key === Qt.Key_Left) step(-1)
    else if (greeter.typed === "" && event.key === Qt.Key_Right) step(1)
    else if (plain && event.text >= " " && event.text !== "\x7f" && !greeter.leaving) {
      greeter.typed += event.text
      focusField()
    } else return
    event.accepted = true
  }

  // Made anew for each person, whose background it reads as it is made.
  Repeater {
    id: locks
    model: view.greeter.person ? [view.greeter.person] : []

    LockView {
      required property var modelData

      anchors.fill: parent
      backdrop: modelData.backdrop
      name: view.several ? "" : modelData.name
      twentyFour: view.greeter.twentyFour
      fadeIn: !view.greeter.told
      takesInput: !view.greeter.leaving
      typed: view.greeter.typed
      checking: view.greeter.checking
      failure: view.greeter.failure
      onEdited: text => view.greeter.typed = text
      onSubmitted: text => view.greeter.enter(text)
      onFailureSeen: view.greeter.seen()
    }
  }

  Connections {
    target: view.Window.window
    function onFrameSwapped() { view.drawn() }
  }

  Item {
    anchors.fill: parent
    enabled: !view.greeter.leaving
    opacity: view.greeter.told ? 1 : 0
    Behavior on opacity {
      NumberAnimation { duration: Style.motion.pop; easing.type: Easing.OutCubic }
    }

    // In the place of the one name; more than fit keep the chosen one in view.
    Flickable {
      visible: view.several
      anchors.horizontalCenter: parent.horizontalCenter
      y: Math.round(parent.height / 2 - view.half - Style.space(16) - height)
      width: Math.min(contentWidth, parent.width - 2 * view.margin)
      height: people.height
      contentWidth: people.width
      contentX: {
        const at = view.greeter.people.indexOf(view.greeter.person)
        const chosen = at < 0 ? null : tiles.itemAt(at)
        return chosen ? Math.max(0, Math.min(contentWidth - width, chosen.x + chosen.width / 2 - width / 2)) : 0
      }
      clip: contentWidth > width
      interactive: false

      Row {
        id: people
        spacing: Style.spacing.rowGap

        Repeater {
          id: tiles
          model: view.several ? view.greeter.people : []

          Person {
            required property var modelData
            name: modelData.name
            face: modelData.face
            current: modelData.id === view.greeter.person.id
            onPicked: {
              view.greeter.pick(modelData.id)
              view.focusField()
            }
          }
        }
      }
    }

    // Clear of what the lock's view says below its card.
    Dropdown {
      visible: view.greeter.desktops.length > 1
      anchors.horizontalCenter: parent.horizontalCenter
      y: Math.round(parent.height / 2 + view.half + Style.space(72))
      foreground: Commons.Color.foreground
      value: view.greeter.desktop ? view.greeter.desktop.id : ""
      options: view.greeter.desktops.map(desktop => ({ value: desktop.id, label: desktop.name }))
      onChanged: id => {
        view.greeter.desktop = view.greeter.desktops.find(desktop => desktop.id === id)
        view.focusField()
      }
    }

    Row {
      anchors { top: parent.top; right: parent.right; margins: view.margin }
      spacing: Style.spacing.rowGap

      Button {
        visible: text !== ""
        iconText: "\u{F030C}"
        text: view.greeter.layouts.label
        tooltipText: "Keyboard layout"
        tabStop: true
        onClicked: view.greeter.layouts.next()
      }

      Text {
        readonly property var device: UPower.displayDevice
        readonly property string charging: device.state === UPowerDeviceState.Charging ? "charging"
          : device.state === UPowerDeviceState.FullyCharged ? "full"
          : device.state === UPowerDeviceState.PendingCharge ? "pending" : ""
        visible: device.isPresent
        height: Style.spacing.controlHeight
        verticalAlignment: Text.AlignVCenter
        text: Battery.icon(Battery.flow(device, UPower.onBattery, charging, device.percentage, false), device.percentage)
          + " " + Math.round(device.percentage * 100) + "%"
        textFormat: Text.PlainText
        color: Commons.Color.foreground
        font.family: Style.font.family
        font.pixelSize: Style.font.body
      }
    }

    Row {
      anchors { bottom: parent.bottom; right: parent.right; margins: view.margin }
      spacing: Style.spacing.rowGap

      Repeater {
        model: [
          { label: "Sleep", icon: "\u{F0904}", verb: "suspend" },
          { label: "Restart", icon: "\u{F0709}", verb: "reboot" },
          { label: "Shut Down", icon: "\u{F0425}", verb: "poweroff" }
        ]

        Button {
          required property var modelData
          iconText: modelData.icon
          text: modelData.label
          tabStop: true
          onClicked: view.greeter.power(modelData.verb, modelData.label)
        }
      }
    }
  }

  // The pointer lies in the middle of the card at first: hidden, until moved.
  MouseArea {
    property point first: Qt.point(-1, -1)
    anchors.fill: parent
    acceptedButtons: Qt.NoButton
    hoverEnabled: true
    cursorShape: Qt.BlankCursor
    onPositionChanged: mouse => {
      if (first.x < 0) first = Qt.point(mouse.x, mouse.y)
      else if (Math.abs(mouse.x - first.x) + Math.abs(mouse.y - first.y) > 4) visible = false
    }
  }

  Rectangle {
    anchors.fill: parent
    color: "black"
    opacity: view.greeter.leaving ? 1 : 0
    visible: opacity > 0
    Behavior on opacity {
      NumberAnimation { duration: Style.motion.quick; easing.type: Easing.OutCubic }
    }
  }
}
