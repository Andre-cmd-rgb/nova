// stub: bin/nova-theme backgrounds
import QtQuick
import Quickshell
import "plugins/settings" as Settings
import "lib"

// Settings' own pages, each given what nova-settings says: what they show
// of it, and the command each of their controls runs, with what it sets.
ShellRoot {
  id: test

  property var ran: []
  readonly property var run: (argv, changes) => { test.ran = [argv.join(" "), changes] }

  function same(got, want, what) {
    const ok = JSON.stringify(got) === JSON.stringify(want)
    console.log((ok ? "ok   " : "FAIL ") + what + (ok ? "" : ": got " + JSON.stringify(got) + ", want " + JSON.stringify(want)))
  }

  function all(item, match) {
    let found = match(item) ? [item] : []
    for (const child of item.children) found = found.concat(all(child, match))
    return found
  }

  // The row with this label that shows, and the control in it.
  function row(view, label) {
    return all(view, item => item.label === label && item.settingsRow === true && item.visible)[0] || null
  }

  function control(view, label) {
    return all(row(view, label), item => item.options !== undefined)[0]
  }

  FloatingWindow {
    implicitWidth: 600
    implicitHeight: 900

    Item { id: over; width: 560; height: 600 }

    Column {
      width: 560

      Settings.AppearanceView {
        id: appearance
        width: parent.width
        run: test.run
        info: ({ theme: "nord", fonts: ["Hack", "Inter"], font: "Hack", textSize: 13, windowBorders: true, windowGaps: false, reduceMotion: false })
      }
      Settings.BarView {
        id: bar
        width: parent.width
        run: test.run
        info: ({ transparent: true, widgets: [{ id: "nova.cpu", name: "CPU" }, { id: "nova.weather", name: "Weather" }], shown: ["nova.clock", "nova.weather"] })
      }
      Settings.LockView {
        id: lock
        width: parent.width
        run: test.run
        overlayParent: over
        info: ({ seconds: 300, screenOff: 300, screenOffOnBattery: 60, fingerprint: false })
      }
      Settings.AppsView {
        id: apps
        width: parent.width
        run: test.run
        info: ({ browser: "org.example.Browser.desktop", browsers: ["firefox", "org.example.Browser.desktop Example Browser"], editor: "zed", editors: ["code", "zed"], terminal: "foot", terminals: [] })
      }
      Settings.AboutView {
        id: about
        width: parent.width
        info: ({
          version: "2.0.0rc.1", packages: { hyprland: "0.57.2", quickshell: "0.3.2" }, system: "CachyOS", updated: "2026-12-30", kernel: "7.0.1-1-cachyos",
          computer: "Lenovo ThinkPad X1", cpu: "Intel Core i7", gpu: ["Intel Iris Xe Graphics"], memory: 33285996544, disk: { size: 1000204886016, free: 5e11 }, hostname: "sundial"
        })
      }
    }
  }

  Component.onCompleted: Qt.callLater(check)

  function check() {
    same([row(appearance, "Gaps between windows").checked, row(appearance, "Window borders").checked], [false, true], "Appearance: gaps off, borders on")
    same(row(appearance, "Window borders").detail, "Hidden while there are no gaps", "no gaps take the borders with them, and that is said")
    same(all(appearance, item => item.cell !== undefined)[0].Accessible.name, "Theme", "the themes are said to be themes")
    row(appearance, "Window borders").clicked()
    same(test.ran, ["nova-hyprland-toggle window-no-borders on", { windowBorders: false }], "borders off is Hyprland's toggle on")
    control(appearance, "Font").changed("Inter")
    same(test.ran, ["nova-font-set Inter", { font: "Inter" }], "a font")
    row(appearance, "Reduce motion").clicked()
    same(test.ran, ["nova-hyprland-toggle reduce-motion on", { reduceMotion: true }], "less motion")
    same([row(appearance, "Light or dark"), row(appearance, "Accent")], [null, null], "no choice the theme does not have")
    appearance.info = { theme: "adaptive", adaptive: "daylight", accent: "#e62d42" }
    same(row(appearance, "Light or dark").detail, "Light by day, dark by night", "the adaptive theme's")
    control(appearance, "Light or dark").changed("dark")
    same(test.ran, ["nova-theme adaptive dark", { adaptive: "dark" }], "is set")
    const swatches = all(row(appearance, "Accent"), item => item.choices !== undefined)[0]
    same([row(appearance, "Accent").detail, swatches.choices.length], ["Red", 10], "the accent in use, among the theme's own and nine")
    swatches.at = 6
    const dots = all(swatches, item => item.chosen !== undefined)
    same([swatches.Accessible.name, dots.filter(one => one.Accessible.focused).map(one => one.Accessible.name)], ["Accent", ["Red"]], "said by name, and the one the arrows are at")
    swatches.picked("theme")
    same(test.ran, ["nova-theme accent theme", { accent: "theme" }], "and back to the theme's own")
    appearance.info = { theme: "nord", accent: "#ff6020" }
    same([row(appearance, "Accent").detail, swatches.choices.length, swatches.choices[10].value], ["#ff6020", 11, "#ff6020"], "one of somebody's own is the last")
    appearance.info = { theme: "nord", accent: "theme" }
    same([row(appearance, "Accent").detail, swatches.choices.length], ["The theme's own", 10], "and gone with the next")

    row(bar, "CPU").clicked()
    same(test.ran, ["nova-bar put nova.cpu", { shown: ["nova.clock", "nova.weather", "nova.cpu"] }], "Bar: a widget on")
    row(bar, "Weather").clicked()
    same(test.ran, ["nova-bar remove nova.weather", { shown: ["nova.clock"] }], "and off")
    row(bar, "Transparent").clicked()
    same(test.ran, ["nova-bar transparent false", { transparent: false }], "the bar solid")

    const dark = () => all(lock, item => item.label === "Turn off the screen after" && item.settingsRow === true && item.visible)
    same(dark().map(one => one.detail), [""], "Lock screen: one time to dark without a battery")
    lock.sections = { has: { battery: true } }
    same(dark().map(one => one.detail), ["Plugged in", "On battery"], "and two with one")
    const battery = all(dark()[1], item => item.options !== undefined)[0]
    same([battery.value, battery.name], ["1", "Turn off the screen after, on battery"], "the one on battery as it is set, and told apart by a screen reader")
    battery.changed("never")
    same(test.ran, ["nova-idle-screen-off battery never", { screenOffOnBattery: 0 }], "which is set apart")
    const sleep = () => all(lock, item => item.label === "Sleep after" && item.settingsRow === true && item.visible).map(one => all(one, item => item.options !== undefined)[0])[0]
    same([sleep().value, sleep().options.map(one => one.label)], ["15", ["5 min", "15 min", "30 min", "60 min", "Never"]], "the computer then sleeps after a quarter of an hour")
    sleep().changed("30")
    same(test.ran, ["nova-idle-sleep 30", { sleepOnBattery: 1800 }], "or the time chosen")
    lock.info = { seconds: 300, screenOff: 300, screenOffOnBattery: 0 }
    same(sleep(), undefined, "and is not asked for where the screen stays on")
    const sheets = () => all(over, item => item.opened === true).length
    same(sheets(), 0, "no sheet is up")
    lock.args = { page: "lock", sheet: "password" }
    same(sheets(), 1, "opened for the password, its sheet is")

    same(control(apps, "Editor").options.map(one => one.label), ["VS Code", "Zed"], "Default apps: the editors by name, Zed once")
    same([control(apps, "Editor").value, control(apps, "Terminal").options.map(one => one.label)], ["zed", ["Foot"]], "and the one set, listed or not")
    same([control(apps, "Web browser").currentLabel(), control(apps, "Web browser").options.map(one => one.label)], ["Example Browser", ["Firefox", "Example Browser"]],
      "a browser Nova has no name for, by its own")
    apps.info = { browsers: [], terminals: ["foot"] }
    same([control(apps, "Web browser").currentLabel(), control(apps, "Terminal").currentLabel()], ["None installed", "Not set"], "or that there is none")
    test.ran = []
    control(apps, "Terminal").changed("")
    same(test.ran, [], "which sets nothing")

    same([about.nova, about.memory(33285996544), about.disk(1000204886016)], ["2.0.0-rc.1", "32 GB", "1.0 TB"], "About: a release by its name, sizes as the box has them")
    const details = about.details()
    same([/Hyprland|hyprland 0\.57\.2/.test(details), /ThinkPad X1/.test(details), /updated 2026-12-30/.test(details)], [true, true, true], "Copy details has the versions and the computer")
    same(details.indexOf("sundial"), -1, "and not its name")
    console.log("DONE")
    Qt.quit()
  }
}
