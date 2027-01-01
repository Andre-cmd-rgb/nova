// stub: bin/nova-battery record
// stub: bin/nova-power-profile record
// stub: bin/nova-hibernation-available refusing
import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons as Commons
import "plugins/settings"

// Settings' Battery page from a made-up record: what it says of now, the
// chart by pointer and keys, the apps, and what each choice asks for. Its
// pictures go to /tmp/nova-shots/battery.
ShellRoot {
  id: test

  property var asked: []

  function check(ok, what) { console.log((ok ? "ok   " : "FAIL ") + what) }

  readonly property var record: ({
    present: true,
    now: { state: "discharging", percent: 62, plugged: false, watts: 7.2, left: 11520, toFull: null },
    stretch: { start: 1796290000, percent: 96, awake: 6000 },
    usual: { watts: 7.1, seconds: 19800 },
    health: 74, cycles: [144], fullWh: 40.5, designWh: 54.7,
    today: {
      awake: 9000, watts: 7.2, used: 44.4, asleep: 2.1,
      hours: [null, null, null, null, null, null, null].concat([
        { percent: 71, plugged: true, awake: 0, watts: 0, used: 0, asleep: 0 },
        { percent: 96, plugged: true, awake: 0, watts: 0, used: 0, asleep: 0 },
        { percent: 82, plugged: false, awake: 3400, watts: 6.1, used: 14, asleep: 0 },
        { percent: 80, plugged: false, awake: 0, watts: 0, used: 2.1, asleep: 2.1 },
        { percent: 62, plugged: false, awake: 3200, watts: 8.4, used: 18, asleep: 0 }]),
      apps: [{ id: "firefox", share: 41 }, { id: ".desktop", share: 12 }, { id: "org.example.Gone", share: 3 }]
    },
    week: {
      days: [0, 1, 2, 3, 4, 5, 6].map(day => ({
        date: "2026-12-0" + (day + 1), awake: day === 2 ? 0 : 3600 * (day + 1), watts: day === 2 ? 0 : 6.8, used: day * 17, asleep: 0.4 })),
      apps: [{ id: "firefox", share: 38 }]
    }
  })

  // The stand-ins' answers; the run takes them away with the others.
  component Tool: FileView { blockWrites: true; atomicWrites: false; printErrors: false }
  readonly property string bin: Quickshell.env("PATH").split(":")[0]
  Tool { id: battery; path: test.bin + "/nova-battery" }
  Tool { id: modes; path: test.bin + "/nova-power-profile" }
  Component.onCompleted: {
    battery.setText("#!/bin/sh\necho '" + JSON.stringify(record) + "'\n")
    modes.setText(`#!/bin/sh
echo "$*" >>"$HOME/stub-calls"
[ "$*" != default ] || printf 'battery\\tpower-saver\\nplugged-in\\tperformance\\n'
[ "$1" != list ] || printf 'power-saver\\t0\\nbalanced\\t1\\nperformance\\t0\\n'
`)
    page.active = true
  }

  FileView { id: callsFile; path: Quickshell.env("HOME") + "/stub-calls"; blockAllReads: true; printErrors: false }

  FloatingWindow {
    implicitWidth: 720
    implicitHeight: 2400
    color: Commons.Color.background

    Rectangle {
      id: paper
      width: page.width + 56
      height: page.height + 56
      color: Commons.Color.background

      // Settings at its narrowest, and wider once it shows the week.
      Loader {
        id: page
        active: false
        focus: true
        x: 28
        y: 28
        width: 495
        property int lowest: 50
        property int highest: 99
        property bool limited: true
        sourceComponent: BatteryLifeView {
          width: page.width
          info: ({ present: true, limit: { kind: "threshold", limit: page.limited ? 85 : 100, on: page.limited, start: page.limited ? 75 : null, lowest: page.lowest, highest: page.highest }, lid: "sleep", powerButton: "menu" })
          run: (argv, changes) => test.asked = test.asked.concat([{ argv: argv, changes: changes }])
        }
      }
    }
  }

  function all(item, found) {
    for (const child of item.children) {
      if (!child.visible) continue
      found.push(child)
      all(child, found)
    }
    return found
  }

  function items() { return all(page.item, []) }
  function shows(words) { return items().some(item => item.text === words) }
  function find(test) { return items().find(test) }
  function group(value) { return find(item => item.options !== undefined && typeof item.changed === "function" && item.options.some(option => option.value === value)) }

  Timer {
    interval: 50
    repeat: true
    running: true
    property int waited: 0
    onTriggered: {
      const there = page.item && page.item.record.present && page.item.modes.battery && Commons.PowerModes.active !== ""
      if (!there && ++waited < 100) return
      running = false
      test.check(!test.shows("Balanced for now"), "another mode in use is not said at once: one being set is another for a moment")
      test.picture("today", () => test.shows("Balanced for now"), test.look)
    }
  }

  Process { running: true; command: ["mkdir", "-p", "/tmp/nova-shots/battery"] }

  // A picture once <ready> and the page has come to rest, then what comes next.
  function picture(name, ready, then) {
    rest.ready = ready
    rest.looks = 0
    rest.then = () => paper.grabToImage(image => {
      image.saveToFile("/tmp/nova-shots/battery/" + name + ".png")
      then()
    })
    rest.start()
  }

  Timer {
    id: rest
    interval: 50
    repeat: true
    property var ready
    property var then
    property string last
    property int looks
    onTriggered: {
      const heights = test.items().map(item => item.height).join()
      const still = heights === last
      last = heights
      if (!(still && ready()) && ++looks < 100) return
      stop()
      then()
    }
  }

  function look() {
    check(shows("62%") && shows("3h 12m left"), "the charge, and the time left")
    check(shows("7.2 W  ·  1h 40m since 96%"), "the draw, and since when")
    check(shows("5h 30m") && shows("At your usual 7.1 W"), "how long a full charge lasts")
    check(shows("2h 30m on battery") && shows("44% of a charge at 7.2 W, 2% while asleep"), "today in a line")

    const chart = find(item => item.columns !== undefined && item.peak !== undefined)
    check(chart.columns.length === 24 && chart.words(9).join() === "09:00  ·  82%,57m on battery at 6.1 W", "an hour, read out")
    check(chart.words(8)[1] === "Plugged in" && chart.words(10)[1] === "Asleep or off" && chart.words(3)[0] === "03:00", "what else an hour may be")
    check(chart.activeFocusOnTab && chart.Accessible.name.indexOf("Today: 2h 30m on battery, 44%") === 0, "the chart is a Tab stop, and says what it shows")

    check((shows("Firefox") || shows("firefox")) && shows("41%") && shows("Nova") && shows("org.example.Gone"), "what used it")
    check(shows("74%") && shows("40.5 Wh, 54.7 when new") && shows("144"), "health and cycles")
    check(shows("Worn: a charge would last 35% longer with a new battery."), "  and what a worn one costs")
    check(shows("Hibernates at 3%"), "what it does nearly empty")

    const modes = group("performance")
    check(modes.value === "power-saver" && items().filter(item => item.options !== undefined && item.options.length === 3 && item.value === "performance").length === 1,
      "each power source's mode")
    check(shows("Balanced for now"), "  and another one in use for now")
    modes.changed("balanced")
    check(modes.value === "balanced", "  another shows at once")

    const limit = group("85")
    check(limit.options.map(option => option.value).join() === "60,70,80,85,90,100", "a limit KDE set stands among Nova's")
    page.lowest = page.highest = 80
    check(limit.options.map(option => option.value).join() === "80,85,100", "  and only those the battery takes are offered")
    page.lowest = 50
    page.highest = 99
    const why = "A battery that is not charged to full each time wears more slowly."
    check(!shows(why), "what a limit is for is not said to who has one")
    page.limited = false
    check(shows(why) && limit.value === "100", "  but without one it is")
    page.limited = true
    limit.changed("80")
    check(JSON.stringify(asked[0].argv) === '["nova-battery-limit","80"]' && asked[0].changes["limit.limit"] === 80, "another limit")
    group("lock").changed("lock")
    check(JSON.stringify(asked[1]) === '{"argv":["nova-power-lid","lock"],"changes":{"lid":"lock"}}', "the lid")

    group("week").changed("week")
    const week = find(item => item.columns !== undefined && item.peak !== undefined)
    check(week.columns.length === 7 && week.words(2).join() === "Thursday,Not on battery", "the week, a column a day")
    check(shows("25h on battery") && shows("60% of a charge a day on battery"), "  the days plugged in all day count for none")
    check(!shows("Nova") && shows("38%"), "  and what used it then")
    page.width = 700
    picture("week", () => true, light)
  }

  function light() {
    Commons.Color.loadColors('background = "#ffffff"\nforeground = "#1a1a1a"\naccent = "#2f6fde"\n')
    group("today").changed("today")
    picture("light", () => shows("Balanced for now"), large)
  }

  // Text at 200%, on a screen 1280 wide.
  function large() {
    page.width = 670
    Commons.Color.shellValues = Object.assign({}, Commons.Color.shellValues, { "font.base-size": "24" })
    picture("large", () => true, end)
  }

  function end() {
    const cut = items().filter(item => item.truncated === true).map(item => item.text)
    check(cut.length === 0, "with text at twice its size nothing is cut off" + (cut.length ? ": " + cut.join(" | ") : ""))
    callsFile.reload()
    check(callsFile.text().indexOf("default battery balanced\n") >= 0, "the mode set is the battery's own")
    console.log("DONE")
    Qt.quit()
  }
}
