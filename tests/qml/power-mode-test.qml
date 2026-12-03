import QtQuick
import Quickshell
import "Commons/PowerMode.js" as PowerMode

// A power mode's name and icon, which Settings, the menu, the bar's battery
// panel and Battery Life take from Commons/PowerMode.js:
// power-profiles-daemon's three by the names GNOME shows, and one it does
// not know in words all the same; the heading over them, plugged in or on
// battery, the same in the panel and Settings. And the list of them as
// nova-power-profile prints it, which Commons/PowerModes.qml reads for them
// all.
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

    const read = PowerMode.list("power-saver\t0\nbalanced\t1\nperformance\t0\n")
    check(JSON.stringify(read) === JSON.stringify({ names: ["power-saver", "balanced", "performance"], active: "balanced" }),
      "the list, in its order, and the one in use")
    check(JSON.stringify(PowerMode.list("power-saver\t0\n\npower-saver\t1\nbalanced\n")) === JSON.stringify({ names: ["power-saver", "balanced"], active: "" }),
      "a blank line is none, a mode named twice is taken once, and none in use is none")
    check(JSON.stringify(PowerMode.list("")) === JSON.stringify({ names: [], active: "" })
      && JSON.stringify(PowerMode.list(undefined)) === JSON.stringify({ names: [], active: "" }),
      "nothing is none")
    check(PowerMode.title(true) === "POWER MODE, PLUGGED IN" && PowerMode.title(false) === "POWER MODE, ON BATTERY",
      "the heading says whose mode it is, plugged in or on battery")

    console.log("DONE")
    Qt.quit()
  }
}
