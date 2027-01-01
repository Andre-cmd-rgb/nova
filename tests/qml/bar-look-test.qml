// platform: wayland
// warns: HYPRLAND_INSTANCE_SIGNATURE
// warns: hyprland_focus_grab_v1
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.SystemTray
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "lib"
import "plugins/bar" as Parts
import "plugins/bar/widgets" as Widgets
import "plugins/notifications" as Notifications
import "plugins/panels/clock" as Clock

// The real bar, as full as it gets (ten workspaces, a very long title,
// fifteen tray icons), on every screen it may meet: the clock is in the
// exact middle, nothing is over anything else, and nothing past the edges.
// With text at twice its size and in a light theme too. CI keeps a picture
// of each.
ShellRoot {
  id: test

  readonly property string shots: "/tmp/nova-shots/bar"
  readonly property string home: Quickshell.env("HOME")

  function check(ok, what) {
    console.log((ok ? "ok   " : "FAIL ") + what)
  }

  Waiter {
    id: waiter
    seconds: 8
  }

  // ------------------------------------------------ what the widgets show

  property QtObject recorder: QtObject {
    property bool found: true
    function hold(copy) {}
    function release(copy) {}
  }
  property QtObject updates: QtObject {
    property int count: 23
    property string words: "A new Nova and 22 updates"
    function hold(copy) {}
    function release(copy) {}
  }
  property QtObject keyboard: QtObject {
    property bool several: true
    property string code: "US"
    property string keymap: "English (US)"
    function hold(copy) {}
    function release(copy) {}
  }

  // Workspace 9 asks for attention, and every third one is empty.
  readonly property var spaces: Array.from({ length: 10 }, (_, i) =>
    ({ id: i + 1, urgent: i === 8, toplevels: { values: i % 3 === 2 ? [] : [1] } }))
  property var trayItems: []

  Component {
    id: workspaces
    Widgets.Workspaces {
      hyprland: ({ monitors: { values: [] }, focusedWorkspace: test.spaces[1], workspaces: { values: test.spaces }, dispatch: () => {} })
    }
  }
  Component {
    id: title
    Widgets.ActiveWindow {
      window: ({ title: "Quarterly report, third draft with everyone's comments (read only).ods — LibreOffice Calc", appId: "calc" })
    }
  }
  Component { id: tray; Widgets.Tray { items: test.trayItems } }
  Component { id: indicators; Widgets.Indicators {} }
  Component { id: updateBadge; Widgets.SystemUpdate {} }
  Component { id: layoutCode; Widgets.KeyboardLayout {} }
  Component { id: clock; Clock.BarWidget {} }
  Component { id: bell; Notifications.Bell {} }

  // A stand-in for the widgets of the panels: an icon, and words beside it.
  Component {
    id: icon
    BarWidget {
      id: standIn
      implicitWidth: row.implicitWidth + (setting("text", "") === "" ? 0 : Style.space(6))
      implicitHeight: thickness
      Row {
        id: row
        BarIcon { bar: standIn.bar; glyph: standIn.setting("glyph", "") }
        BarButton { bar: standIn.bar; text: standIn.setting("text", ""); margin: 0 }
      }
    }
  }

  Parts.Bar {
    id: bar
    focusedScreen: "HEADLESS-1"
    shell: ({
      registry: null,
      serviceFor: id => ({
        "nova.indicators": test.recorder, "nova.system-update": test.updates, "nova.keyboard-layout": test.keyboard,
        "nova.nightlight": { enabled: false }, "nova.notifications": { doNotDisturb: true, waiting: true }, "nova.idle": { caffeine: false }
      })[id] ?? null
    })
    widgets: ({
      "nova.workspaces": { component: workspaces }, "nova.active-window": { component: title }, "nova.tray": { component: tray },
      "nova.indicators": { component: indicators }, "nova.clock": { component: clock }, "nova.system-update": { component: updateBadge },
      "nova.keyboard-layout": { component: layoutCode }, "nova.notifications": { component: bell }, icon: { component: icon }
    })
    config: ({
      centerAnchor: "nova.clock",
      layout: {
        left: [{ id: "icon", glyph: "\u{F1119}" }, { id: "nova.workspaces" }, { id: "nova.active-window" }],
        center: [{ id: "nova.indicators" }, { id: "nova.clock", format: "dddd HH:mm" }, { id: "nova.keyboard-layout" },
          { id: "icon", glyph: "\u{F0599}", text: "21°" }, { id: "nova.system-update" }],
        right: [{ id: "nova.tray" }, { id: "nova.notifications" }, { id: "icon", glyph: "\u{F00AF}" }, { id: "icon", glyph: "\u{F05A9}" },
          { id: "icon", glyph: "\u{F057E}" }, { id: "icon", glyph: "\u{F0079}", text: "87%" }]
      }
    })
  }

  // ------------------------------------------------------------ measured

  readonly property Item sections: bar.slots[0]?.sections ?? null

  function places() {
    return bar.slots.filter(slot => slot.drawn)
      .map(slot => ({ id: slot.key, x: slot.mapToItem(sections, 0, 0).x, width: slot.width }))
      .sort((a, b) => a.x - b.x)
  }

  // What is wrong with the bar as it stands, in words, or "".
  function wrong(centred) {
    const all = places()
    if (all.length === 0) return "the bar is not there"
    for (let i = 1; i < all.length; i++) {
      const over = all[i - 1].x + all[i - 1].width - all[i].x
      if (over > 0.5) return all[i].id + " is " + over + " px under " + all[i - 1].id
    }
    if (all[0].x < 0 || all[all.length - 1].x + all[all.length - 1].width > sections.width) return "past the edge: " + JSON.stringify(all)
    const middle = all.find(place => place.id === "nova.clock#1")
    if (!middle) return "the clock is gone"
    if (!all.some(place => place.id === "nova.indicators#1")) return "the light of a recording that runs is gone"
    const off = middle.x + middle.width / 2 - sections.width / 2
    if (centred && Math.abs(off) > 1) return "the clock is " + off + " px off the middle"
    const [bell, beside] = ["nova.notifications#1", "icon#3"].map(key => all.find(place => place.id === key))
    if (bell && beside && bell.width !== beside.width) return "the bell has " + bell.width + " px and the icon beside it " + beside.width
    const shown = bar.copiesOf("nova.tray")[0]
    if (shown.onBar.length * shown.slot > shown.width + 0.5) return "the tray's icons are over its room"
    const pictures = glyphs(shown).filter(glyph => !glyph.missing).map(glyph => glyph.children[0])
    if (pictures.some(picture => picture.status !== Image.Ready)) return "the apps' icons are not drawn"
    // The bar's own pixels, a whole number of them from its top.
    const scale = Math.round(sections.height * sizes[at][1]) / sections.height
    const between = v => Math.abs(v - Math.round(v)) > 0.01
    const blurred = pictures.map(picture => picture.mapToItem(null, 0, 0)).find(spot => between(spot.x * sizes[at][1]) || between(spot.y * scale))
    if (blurred || pictures.some(picture => picture.smooth)) return "an app's icon lies between the screen's pixels: " + blurred
    return ""
  }

  function glyphs(item) {
    return Array.from(item.children).reduce((all, child) => all.concat(child.missing !== undefined ? [child] : glyphs(child)), [])
  }

  // ------------------------------------------------------------ the sizes

  // [the screen's width, its scale, the text's size (12 as it comes), whether
  // the clock has to be in the middle, whether in a light theme]
  readonly property var sizes: [
    [1280, 1, 12, true], [1366, 1, 12, true], [1920, 1, 12, true], [1920, 1.25, 12, true], [1920, 1.5, 12, true], [2560, 1.6, 12, true],
    [2560, 2, 12, true], [3840, 2, 12, true], [3840, 1, 12, true], [1920, 2, 12, true], [1280, 2, 12, false], [1920, 1, 24, true], [1280, 1, 24, false],
    [1920, 1.5, 12, true, true]
  ]
  property int at: 0

  FileView {
    id: palette
    path: Quickshell.env("TEST_PLUGINS") + "/../../themes/catppuccin-latte/colors.toml"
    blockLoading: true
  }

  Process {
    id: command
    property var then: null
    function go(words, next) {
      then = next
      exec(words)
    }
    onExited: code => {
      if (code !== 0) test.check(false, command.command.join(" ") + " exits " + code)
      Qt.callLater(then)
    }
  }

  Component.onCompleted: {
    // Apps' icons, in the colours apps have; the last two send none.
    const drawn = []
    for (let i = 0; i < 13; i++) {
      const shape = i % 2 ? '<circle cx="16" cy="16" r="14"' : '<rect x="3" y="3" width="26" height="26" rx="7"'
      drawn.push('<svg xmlns="http://www.w3.org/2000/svg" width="32" height="32">' + shape + ' fill="' + Qt.hsva(i / 13, 0.65, 0.9, 1) + '"/></svg>')
    }
    command.go(["sh", "-c", 'mkdir -p "$0" && for icon; do i=$((i + 1)); printf %s "$icon" >"$HOME/app-$i.svg" || exit; done', shots].concat(drawn), () => {
      trayItems = Array.from({ length: 15 }, (_, i) => ({ id: "app" + (i + 10), title: "Messages " + i, tooltipTitle: "", status: Status.Active,
        icon: i < 13 ? home + "/app-" + (i + 1) + ".svg" : "" }))
      next()
    })
  }

  function next() {
    if (at === sizes.length) return restore()
    const [width, scale, text, , light] = sizes[at]
    if (light) Commons.Color.loadColors(palette.text())
    Commons.Color.loadShell("[font]\nbase-size = " + text + "\n")
    command.go(["swaymsg", "output HEADLESS-1 resolution " + width + "x400 scale " + scale], () =>
      waiter.when(() => sections && Math.abs(sections.width - width / scale) <= 1 && Style.font.baseSize === text && bar.slots.length === 14,
        "the screen is " + width + " at " + scale, measured))
  }

  function measured() {
    const [width, scale, text, centred, light] = sizes[at]
    const name = width + " at " + scale + (text === 12 ? "" : ", text at " + Math.round(text / 0.12) + "%") + (light ? ", in a light theme" : "")
    // Right for ten looks on end: on a screen that changes the bar is mapped
    // afresh (Remap), and its widgets' pictures come later.
    let looks = 0
    waiter.when(() => {
      const off = wrong(centred)
      looks = off ? 0 : looks + 1
      if (off) throw off
      return looks === 10
    }, name, () => {
      check(true, name + ": nothing over anything, nothing past the edge" + (centred ? ", the clock in the middle" : ""))
      // Until it is on the screen as it stays: two pictures the same, and
      // none of a black screen, which is a few hundred bytes.
      command.go(["sh", "-c", 'for try in $(seq 60); do grim -g "$1" "$2"; now=$(stat -c %s "$2"; md5sum <"$2"); [ "${now%%[!0-9]*}" -gt 2000 ] && [ "$now" = "$was" ] && exit; was=$now; sleep 0.05; done; exit 1',
        "sh", "0,0 " + Math.floor(width / scale) + "x" + bar.thickness * 2, shots + "/" + width + "@" + scale + (text === 12 ? "" : "-text-" + text) + (light ? "-light" : "") + ".png"], () => {
          at++
          next()
        })
    })
  }

  function restore() {
    command.go(["swaymsg", "output HEADLESS-1 resolution 1280x720 scale 1"], () => {
      console.log("DONE")
      Qt.quit()
    })
  }
}
