import QtQuick
import Quickshell
import "Commons/PowerMode.js" as PowerMode

// A power mode's name and icon, which Settings and the menu take from
// Commons/PowerMode.js (the bar's battery panel and Battery Life are still
// to move onto it): power-profiles-daemon's three by the names GNOME
// shows, and one it does not know in words all the same.
ShellRoot {
  function check(ok, what) {
    console.log((ok ? "ok   " : "FAIL ") + what)
  }

  // A turn later: Quickshell takes Qt.quit() only once the shell is up.
  Component.onCompleted: Qt.callLater(run)

  function run() {
    check(["power-saver", "balanced", "performance"].map(PowerMode.name).join("|") === "Power Saver|Balanced|Performance",
      "power-profiles-daemon's three by their names")
    check(PowerMode.name("low-power") === "Low Power" && PowerMode.name("turbo_boost") === "Turbo Boost",
      "one it does not know, in words")
    check(PowerMode.name("") === "" && PowerMode.name(undefined) === "" && PowerMode.name("toString") === "ToString",
      "none is no name, and a name objects have is a mode like another")
    check(["power-saver", "balanced", "performance", "other", "constructor"].map(PowerMode.icon).join("") === "󰌪󰊚󰓅󰂄󰂄",
      "the icons, and a plug for one it does not know")

    console.log("DONE")
    Qt.quit()
  }
}
