import QtQuick
import Quickshell
import "plugins/panels/monitor/Model.js" as Model

// The display menu's rules: the displays Hyprland tells of, the scales it
// takes, the stops of a slider, and the call that turns a display off or on.
ShellRoot {
  function check(ok, what) {
    console.log((ok ? "ok   " : "FAIL ") + what)
  }

  // JSON leaves out what is undefined, and so does the test's answer.
  function same(one, other) {
    return JSON.stringify(one === undefined ? null : one) === JSON.stringify(other)
  }

  // A turn later: Quickshell takes Qt.quit() only once the shell is up.
  Component.onCompleted: Qt.callLater(run)

  function run() {
    check(same(Model.readDisplays(JSON.stringify([
      { name: "eDP-1", model: "0x1234", disabled: false, focused: true, width: 1920, height: 1200, scale: 1.25 },
      { name: "DP-3", model: "DELL U2723QE", disabled: true, focused: false, width: 3840, height: 2160, scale: 1.5 },
      { name: "HDMI-A-1", model: " ", width: 0 }, { name: "" }, null])), [
      { name: "eDP-1", label: "Built-in display", enabled: true, focused: true, width: 1920, height: 1200, scale: "1.25" },
      { name: "DP-3", label: "DELL U2723QE", enabled: false, focused: false, width: 3840, height: 2160, scale: "1.5" },
      { name: "HDMI-A-1", label: "HDMI-A-1", enabled: true, focused: false, width: 0, height: 0, scale: "" }]), "the displays, by what people call them")
    check(same(["", "null", "5", "{}", "garbage", undefined].map(text => Model.readDisplays(text)), [[],[],[],[],[],[]]), "none for anything else")
    check(same([0, 1, 2, 5].map(Model.screensIcon), ["󰍹","󰍹","󰍺","󰍺"]), "one display or more, as an icon")
    check(same([1, 1.25, "1.333333", 2, "2.0", 0, "", null, undefined, "x", "1.5x", 1.005, " 1.2 ", 0.004].map(s => Model.scaleText(s)), ["1","1.25","1.33","2","2","","","","","","1.5","1","1.2","0"]), "a scale as text")
    check(same([[1, 1920, 1080], [1.25, 1920, 1080], [1.3, 1920, 1080], [1.5, 2560, 1600], [1.6, 2560, 1600], [2, 3840, 2160], [1.15, 1366, 768], [3, 100, 100], [0, 1920, 1080], [1, 0, 1080], ["x", 1920, 1080], [1.25, 1920.5, 1080], [-1, 1920, 1080]].map(([s, w, h]) => Model.snapScale(s, w, h)), ["1","1.25","1.33","1.6","1.6","2","2","3.13","","","","0.5",""]), "the scale Hyprland gives")
    check(same([[12, 8], [8, 12], [7, 3], [0, 5], [5, 0], [230400, 129600]].map(([a, b]) => Model.gcd(a, b)), [4,4,1,5,5,14400]), "the greatest common divisor")
    check(same([Model.scalesFor(["1", "1.25", "1.5", "1.75", "2"], 1920, 1080), Model.scalesFor(["1", "1.25", "1.5", "1.6", "2"], 2560, 1600), Model.scalesFor(["1", "1.1", "1.15", "1.2"], 1366, 768), Model.scalesFor(["1", "2"], 0, 1080), Model.scalesFor(["x", "1"], 1920, 1080), Model.scalesFor([], 1920, 1080), Model.scalesFor(["2", "1"], 1920, 1080)], [["1","1.25","1.5","1.75","2"],["1","1.25","1.6","2"],["1","1.2"],["1","2"],["1"],[],["2","1"]]), "the presets a display takes")
    check(same([Model.roomyScales(["1", "1.25", "1.5", "1.6", "2", "2.5", "3"], 1920, 1200), Model.roomyScales(["1", "1.25", "1.5", "1.6", "2", "2.5", "3"], 3840, 2400), Model.roomyScales(["1", "1.25", "2"], 1366, 768), Model.roomyScales(["1", "2"], 0, 1080), Model.roomyScales(["x", "1"], 1920, 1080)], [["1","1.25","1.5","1.6"],["1","1.25","1.5","1.6","2","2.5","3"],["1"],["1","2"],["1"]]), "the presets that leave 720 lines, as Settings offers them")
    check(same([Model.scaleIndex(["1", "1.25", "1.5", "2"], 1.25, 1920, 1080), Model.scaleIndex(["1", "1.25", "1.5", "2"], 1.33, 1920, 1080), Model.scaleIndex(["1", "1.25", "1.5", "2"], "x", 1920, 1080), Model.scaleIndex(["1.3", "1.25"], 1.25, 1920, 1080), Model.scaleIndex([], 1, 1920, 1080), Model.scaleIndex(["1", "1"], 1, 1920, 1080)], [1,-1,-1,1,-1,0]), "which one it is at")
    check(same([[[0, 50, 100], 60], [[0, 50, 100], 75], [[0, 50, 100], -20], [[0, 50, 100], 1000], [[], 5], [[10, 10], 10], [[0, 40, 60], 50]].map(([s, p]) => Model.nearestStop(s, p)), [1,1,0,2,0,0,1]), "the nearest stop")
    check(same([Model.displayCall("eDP-1", true), Model.displayCall("DP-3", false), Model.displayCall("we\"ird\\name", true)], ["if nova and nova.displays and nova.displays.switch then nova.displays.switch(\"eDP-1\", false) else hl.monitor({ output = \"eDP-1\", disabled = true }) end","if nova and nova.displays and nova.displays.switch then nova.displays.switch(\"DP-3\", true) else hl.monitor({ output = \"DP-3\", disabled = false, mode = \"preferred\", position = \"auto\", scale = \"auto\" }) end","if nova and nova.displays and nova.displays.switch then nova.displays.switch(\"we\\\"ird\\\\name\", false) else hl.monitor({ output = \"we\\\"ird\\\\name\", disabled = true }) end"]), "the call that turns a display off or on, through Nova's switch where its config is loaded")

    console.log("DONE")
    Qt.quit()
  }
}
