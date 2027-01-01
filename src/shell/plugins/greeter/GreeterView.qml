import QtQuick
import Quickshell
import Quickshell.Services.UPower
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "../lock"
import "../panels/power/Model.js" as Battery

// The login screen on one display: the lock screen's view, and around its card
// who can log in, which desktop to start, the keyboard's layout, the battery and
// the power buttons, each only where there is something to choose or to know.
//
// The password's field has the keys from the start. Whatever else has them, a
// letter typed still goes to the field; Left and Right pick a person while it is
// empty.
Item {
  id: view

  required property var greeter
  signal drawn()

  readonly property real margin: Style.space(24)

  function step(by) {
    const people = greeter.people
    const at = people.indexOf(greeter.person)
    if (people.length > 1) greeter.pick(people[(at + by + people.length) % people.length])
  }

  Keys.onPressed: event => {
    const plain = !(event.modifiers & (Qt.ControlModifier | Qt.AltModifier | Qt.MetaModifier))
    if (event.key === Qt.Key_Escape) lock.focusField()
    else if (greeter.typed === "" && event.key === Qt.Key_Left) step(-1)
    else if (greeter.typed === "" && event.key === Qt.Key_Right) step(1)
    else if (plain && event.text >= " " && event.text !== "\x7f" && !greeter.checking && !greeter.leaving) {
      greeter.typed += event.text
      lock.focusField()
    } else return
    event.accepted = true
  }

  LockView {
    id: lock
    anchors.fill: parent
    backdrop: view.greeter.person ? view.greeter.person.look + "/backdrop.ppm" : ""
    picture: view.greeter.person ? view.greeter.person.picture : ""
    fadeIn: true
    takesInput: !view.greeter.leaving
    typed: view.greeter.typed
    checking: view.greeter.checking
    failure: view.greeter.failure
    onEdited: text => view.greeter.typed = text
    onSubmitted: text => view.greeter.enter(text)
    onFailureSeen: view.greeter.seen()
  }

  Connections {
    target: view.Window.window
    function onFrameSwapped() { view.drawn() }
  }

  Item {
    anchors.fill: parent
    opacity: lock.shown
    enabled: !view.greeter.leaving

    // Over the card, which the lock's view keeps in the middle.
    Plate {
      id: people
      anchors.horizontalCenter: parent.horizontalCenter
      y: Math.round(parent.height / 2 - Style.space(67) / 2 - Style.space(16) - height)

      Repeater {
        model: view.greeter.people

        Person {
          required property var modelData
          person: ({ name: modelData.name, face: modelData.face, chosen: modelData === view.greeter.person })
          several: view.greeter.people.length > 1
          onPicked: {
            view.greeter.pick(modelData)
            lock.focusField()
          }
        }
      }
    }

    Plate {
      visible: view.greeter.desktops.length > 1
      anchors.horizontalCenter: parent.horizontalCenter
      y: Math.round(parent.height / 2 + Style.space(67) / 2 + Style.space(16))

      Dropdown {
        foreground: Commons.Color.lock.text
        value: view.greeter.desktop ? view.greeter.desktop.id : ""
        options: view.greeter.desktops.map(desktop => ({ value: desktop.id, label: desktop.name }))
        onChanged: id => {
          view.greeter.desktop = view.greeter.desktops.find(desktop => desktop.id === id)
          lock.focusField()
        }
      }
    }

    Plate {
      visible: battery.device.isPresent || layout.text !== ""
      anchors { top: parent.top; right: parent.right; margins: view.margin }

      Button {
        id: layout
        visible: text !== ""
        text: view.greeter.layouts.label
        tooltipText: "Keyboard layout"
        tabStop: true
        foreground: Commons.Color.lock.text
        onClicked: view.greeter.layouts.next()
      }

      Text {
        id: battery
        readonly property var device: UPower.displayDevice
        readonly property string charging: device.state === UPowerDeviceState.Charging ? "charging"
          : device.state === UPowerDeviceState.FullyCharged ? "full"
          : device.state === UPowerDeviceState.PendingCharge ? "pending" : ""
        visible: device.isPresent
        height: Style.spacing.controlHeight
        leftPadding: Style.spacing.md
        rightPadding: Style.spacing.md
        verticalAlignment: Text.AlignVCenter
        text: Battery.icon(Battery.flow(device, UPower.onBattery, charging, device.percentage, false), device.percentage)
          + " " + Math.round(device.percentage * 100) + "%"
        textFormat: Text.PlainText
        color: Commons.Color.lock.text
        font.family: Style.font.family
        font.pixelSize: Style.font.body
      }
    }

    Plate {
      anchors { bottom: parent.bottom; right: parent.right; margins: view.margin }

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
          foreground: Commons.Color.lock.text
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
