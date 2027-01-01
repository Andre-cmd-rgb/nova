import QtQuick
import Quickshell
import "plugins/settings/DisplaysModel.js" as Model

// Displays' choices from `nova monitor list --json`, and its arrangement: drawn
// small, and where a display dragged or moved by the arrow keys lands.
ShellRoot {
  function check(ok, what) {
    console.log((ok ? "ok   " : "FAIL ") + what)
  }

  function same(got, want, what) {
    const sorted = value => JSON.stringify(value, (key, one) => one && typeof one === "object" && !Array.isArray(one) ? Object.keys(one).sort().reduce((all, name) => { all[name] = one[name]; return all }, {}) : one)
    check(sorted(got) === sorted(want), what + (sorted(got) === sorted(want) ? "" : ": got " + sorted(got)))
  }

  // A turn later: Quickshell takes Qt.quit() only once the shell is up.
  Component.onCompleted: Qt.callLater(run)

  function run() {
    var modes = [
      { width: 2560, height: 1440, refresh: 120, mode: "2560x1440@120.00" },
      { width: 2560, height: 1440, refresh: 59.95, mode: "2560x1440@59.95" },
      { width: 1920, height: 1080, refresh: 60, mode: "1920x1080@60.00" }
    ]
    check(JSON.stringify(Model.resolutions(modes)) === JSON.stringify([
      { value: "2560x1440", label: "2560 × 1440" }, { value: "1920x1080", label: "1920 × 1080" }]), "each resolution once, widest first")
    check(JSON.stringify(Model.rates(modes, "2560x1440").map(function (r) { return r.label })) === '["120 Hz","59.95 Hz"]', "its rates, fastest first, 59.95 not rounded to 60")
    check(Model.hz(59.999) === "60 Hz" && Model.hz(143.97) === "143.97 Hz", "a rate a hair off a whole number is that number")
    check(Model.rateValue(modes, "2560x1440", 59.951) === "2560x1440@59.95", "the rate Hyprland reports picks its mode")
    check(Model.rateValue(modes, "2560x1440", 75) === "", "a rate the display has no mode for picks none")
    check(Model.modeAt(modes, "2560x1440", 59.951) === "2560x1440@59.95", "a resolution keeps the rate it has there")
    check(Model.modeAt(modes, "1920x1080", 120) === "1920x1080@60.00", "else takes the fastest there is")
    check(Model.modeAt(modes, "800x600", 60) === "", "and a resolution not offered asks for nothing")

    check(Model.percent(1) === "100%" && Model.percent(1.6) === "160%" && Model.percent(4 / 3) === "133%", "scales in percent")
    check(JSON.stringify(Model.scaleOptions([1, 1.25, 2], 1.25).map(function (o) { return o.label })) === '["100%","125%","200%"]', "the scales offered")
    check(Model.scaleValue([1, 1.25, 2], 1.25) === "1.25" && Model.scaleValue([1, 2], 2.0000001) === "2", "the one the display is at")
    check(JSON.stringify(Model.scaleOptions([1, 2], 1.5).map(function (o) { return o.value })) === '["1","1.5","2"]'
      && Model.scaleValue([1, 2], 1.5) === "1.5", "a scale from monitors.lua the page has not got is offered too, in its place")

    check(Model.rotation(0) === "0" && Model.rotation(1) === "90" && Model.rotation(3) === "270", "Hyprland's turns as degrees")
    check(Model.rotation(4) === "", "a flipped display is none of the page's rotations")

    const panel = { name: "eDP-1", label: "Built-in Display", enabled: true, focused: true, x: 0, y: 0, logicalWidth: 1920, logicalHeight: 1200 }
    const dell = { name: "DP-2", label: "Dell Inc. DELL U2724D", enabled: true, focused: false, x: 1920, y: 0, logicalWidth: 2560, logicalHeight: 1440 }
    check(Model.pick([panel, dell], "DP-2") === dell && Model.pick([dell, panel], "") === panel && Model.pick([], "x") === null, "the display chosen, else the one in use")

    same(["Dell Inc. DELL U2724D", "Lenovo Group Limited L27h-4A", "Samsung Electric Company S34J55x", "LG Electronics LG ULTRAFINE", "Built-in Display"].map(Model.shortName),
      ["Dell U2724D", "Lenovo L27h-4A", "Samsung S34J55x", "LG ULTRAFINE", "Built-in Display"], "a display by the name on its box")
    same(Model.labels([panel, dell, { name: "DP-3", label: dell.label }]), { "eDP-1": "Built-in Display", "DP-2": "Dell U2724D (DP-2)", "DP-3": "Dell U2724D (DP-3)" },
      "two of one model told apart by their connectors")
    const uses = more => Model.uses([panel, dell, { name: "DP-3", enabled: false }], Object.assign({}, dell, more), { "eDP-1": "Built-in Display" }).map(one => one.value)
    same([uses({}), uses({ main: true }), uses({ mirror: "eDP-1" })], [["main", "off", "eDP-1"], ["main", "eDP-1"], ["off", "eDP-1"]],
      "it can be made the main one or mirror another that is on; the main one stays that until another is, and one that mirrors shows its own first")

    const two = Model.arranged([panel, dell, { name: "HDMI-A-1", enabled: false, logicalWidth: 0, logicalHeight: 0, x: 0, y: 0 }])
    same(two.map(one => one.name), ["eDP-1", "DP-2"], "only the displays that are on are arranged")
    same(Model.arranged([panel, Object.assign({}, dell, { mirrorOf: "0" })]).length, 1, "and not one that shows another's picture")
    same(Model.fit(two, 704, 288), { scale: 0.1, x: 128, y: 72 }, "drawn to scale and centred, with room at each side")
    same(Model.fit(two, 960, 432, "DP-2"), { scale: 0.1, x: 256, y: 144 }, "and more while one is held, for all of it to land there")
    same([Model.fit([], 100, 100).scale, Model.fit(two, 0, 100).scale], [0, 0], "nothing to draw, or nowhere to draw it")

    const at = landing => landing && landing.places
    same(at(Model.land(two, "DP-2", -2500, 30, true)), { "eDP-1": { x: 2560, y: 0 }, "DP-2": { x: 0, y: 0 } }, "dragged to the other side, it lands edge to edge, in line with the top")
    same(at(Model.land(two, "DP-2", 1930, 10, true)), null, "let go about where it was, nothing changes")
    same(at(Model.land(two, "DP-2", 1920, 600, true)), { "eDP-1": { x: 0, y: 0 }, "DP-2": { x: 1920, y: 600 } }, "lower down the edge, it stays there")
    same(at(Model.land(two, "DP-2", 1920, 600, false)), null, "but where only edges in line can be set")
    same(at(Model.land(two, "DP-2", 1920, 5000, true)), { "eDP-1": { x: 0, y: 0 }, "DP-2": { x: 1440, y: 1200 } }, "never so far along that the two hardly touch")
    same(at(Model.land(two, "DP-2", 60, 1100, true)), { "eDP-1": { x: 0, y: 0 }, "DP-2": { x: 0, y: 1200 } }, "let go over the other, it lands beside it")
    same(Model.land([two[0]], "eDP-1", 5, 5, true), null, "one alone has nowhere to go")

    const row = ["A", "B", "C"].map((name, i) => ({ name: name, x: i * 100, y: 0, w: 100, h: 100 }))
    const last = Model.land(row, "B", 300, 0, true)
    same([last.places, last.x], [{ A: { x: 0, y: 0 }, C: { x: 100, y: 0 }, B: { x: 200, y: 0 } }, 300], "taken out from between two, they close up, and it is drawn beside the one it joins")
    same(row.map(one => one.x), [0, 100, 200], "and the boxes given stay as they were")
    same([Model.moved(two, "DP-2", "left-of", true), Model.moved(two, "DP-2", "below", false)].map(at),
      [{ "eDP-1": { x: 2560, y: 0 }, "DP-2": { x: 0, y: 0 } }, { "eDP-1": { x: 0, y: 0 }, "DP-2": { x: 0, y: 1200 } }], "the arrow keys move it to that side of the one beside it")
    same(Model.moved(two, "DP-2", "right-of", true).places, null, "where it is already: nothing")

    same([two, [two[0], Object.assign({}, two[1], { x: 1919 })]].map(Model.anyOver), [false, true], "edge to edge is not over each other; a pixel over is")
    check(["monitoradded", "monitoraddedv2", "monitorremoved", "monitorremovedv2", "configreloaded"].every(function (n) { return Model.displaysEvent(n, "") })
      && Model.displaysEvent("custom", "nova-displays"), "the events that mean the displays are read again")
    check(!Model.displaysEvent("workspace", "2") && !Model.displaysEvent("custom", "other") && !Model.displaysEvent("focusedmon", "DP-5,2"), "and not others")

    check(Model.secondsLeft(1000, 990000) === 10 && Model.secondsLeft(1000, 999500) === 1 && Model.secondsLeft(1000, 1002000) === 0, "the clock in whole seconds")
    check(Model.countdown(12) === "Going back in 12 seconds." && Model.countdown(1) === "Going back in 1 second." && Model.countdown(0) === "Going back…", "and in words")

    console.log("DONE")
    Qt.quit()
  }
}
