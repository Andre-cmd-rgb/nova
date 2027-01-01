import QtQuick
import Quickshell.Hyprland
import Quickshell.Networking
import "../../panels/network/Model.js" as Model

// The Wi-Fi key, and the airplane mode one. The kernel switches the radio at
// the press by itself, a moment later: this only says what came of it. Where
// that did not turn Wi-Fi over, as with it turned off in the network menu,
// NetworkManager is asked to.
GlobalShortcut {
  id: key

  required property var networking
  readonly property bool radio: networking.wifiEnabled === true
  // What the press is for: two in quick succession are for no change.
  property bool wanted: false
  signal told(string glyph, string words)

  appid: "nova"
  name: "wifi"
  description: "Wi-Fi on or off"
  onPressed: press()

  function press() {
    if (!Model.deviceOf(networking.devices ? networking.devices.values : [], DeviceType.Wifi)) return
    wanted = settling.running ? !wanted : !radio
    settling.restart()
  }

  function tell(on) {
    settling.stop()
    told(on ? "󰖩" : "󰖪", on ? "Wi-Fi on" : "Wi-Fi off")
  }

  onRadioChanged: if (settling.running && radio === wanted) tell(radio)

  property Timer settling: Timer {
    interval: 1000
    onTriggered: {
      if (key.networking.wifiHardwareEnabled === false) return key.tell(false)
      if (key.radio !== key.wanted) key.networking.wifiEnabled = key.wanted
      key.tell(key.wanted)
    }
  }
}
