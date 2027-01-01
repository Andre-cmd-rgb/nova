import QtQuick
import qs.Commons
import qs.Ui
import "../../Commons/IdleTimes.js" as IdleTimes

// Settings' Lock screen: the password and the fingers that open it, when it
// locks, when the screen goes dark under the lock, and when the computer then
// sleeps. `{"sheet": "password"}` opens it at the password.
Column {
  id: root

  property var info: ({})
  property var sections: ({})
  property var run: null
  property var args: ({})
  property Item overlayParent: null

  readonly property bool battery: (sections.has || {}).battery === true
  onArgsChanged: if (args.sheet === "password") passwordSheet.open()

  spacing: Style.spacing.huge

  // One of the lock's times to dark: <key> of the state's, <side> for the
  // command that sets it.
  component ScreenOff: ButtonGroup {
    required property string key
    required property string side
    // Two rows have the same words.
    name: "Turn off the screen after" + (root.battery ? side === "battery" ? ", on battery" : ", plugged in" : "")
    readonly property int seconds: IdleTimes.seconds(root.info[key], key)
    options: IdleTimes.choices([1, 2, 5, 10], seconds)
    value: IdleTimes.chosen(seconds)
    onChanged: value => root.run(["nova-idle-screen-off", side, value], { [key]: value === "never" ? 0 : Number(value) * 60 })
  }

  PasswordSheet {
    id: passwordSheet
    parent: root.overlayParent
    z: 100
    onChanged: saved.restart()
  }

  Section {
    ListRow {
      label: "Password"
      detail: saved.running ? "Changed" : ""
      Button {
        text: "Change…"
        bordered: true
        tabStop: true
        onClicked: passwordSheet.open()
      }
      Timer { id: saved; interval: 3000 }
    }
  }

  FingerprintSettings {
    visible: root.info.fingerprint === true
    overlayParent: root.overlayParent
  }

  Section {
    ListRow {
      label: "Lock when unused for"
      ButtonGroup {
        id: after
        // No more than the narrowest window has room for, one set by hand with them.
        readonly property int seconds: IdleTimes.seconds(root.info.seconds, "lock")
        options: IdleTimes.choices([1, 5, 10, 30], seconds)
        value: IdleTimes.chosen(seconds)
        onChanged: value => root.run(["nova-idle-lock", value], { seconds: value === "never" ? 0 : Number(value) * 60 })
      }
    }
    footer: Caption {
      width: parent.width
      visible: after.seconds <= 0
      text: "The screen stays on until you lock it."
    }
  }

  Section {
    title: "WHEN LOCKED"
    ListRow {
      label: "Turn off the screen after"
      detail: root.battery ? "Plugged in" : ""
      ScreenOff { key: "screenOff"; side: "plugged-in" }
    }
    ListRow {
      visible: root.battery
      label: "Turn off the screen after"
      detail: "On battery"
      ScreenOff { id: dark; key: "screenOffOnBattery"; side: "battery" }
    }
    // It counts from the dark screen, which never comes where that is off.
    ListRow {
      id: sleep
      visible: root.battery && dark.seconds > 0
      label: "Sleep after"
      detail: "On battery"
      ButtonGroup {
        readonly property int seconds: IdleTimes.seconds(root.info.sleepOnBattery, "sleepOnBattery")
        options: IdleTimes.choices([5, 15, 30, 60], seconds)
        value: IdleTimes.chosen(seconds)
        onChanged: value => root.run(["nova-idle-sleep", value], { sleepOnBattery: value === "never" ? 0 : Number(value) * 60 })
      }
    }
    footer: Caption {
      width: parent.width
      visible: sleep.visible
      text: "Sleep is counted from when the screen turns off. Caffeine, sound, a shared screen, an app at work or a login over the network keeps the computer awake."
    }
  }
}
