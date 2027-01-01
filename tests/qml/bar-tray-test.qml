// platform: wayland
// bus: session
// stub: bin/nova-tray-quit nova-tray-quit
// stub: bin/dbus-app dbus-app
// warns: HYPRLAND_INSTANCE_SIGNATURE
// warns: XDG_CURRENT_DESKTOP sucks
// warns: Unable to create pixmap for tray icon
import QtQuick
import QtTest
import Quickshell
import Quickshell.Io
import Quickshell.Services.SystemTray
import qs.Commons
import qs.Ui
import "lib"
import "plugins/bar" as Parts
import "plugins/bar/widgets" as Widgets

// The tray on the real bar: each click and turn of the wheel does what the
// app expects, an icon with nothing but a menu opens it, the icons past the
// room are behind a chevron, the keys alone reach them all, and a real app on
// the bus that answers no click (as libappindicator's) has its menu opened by
// one; and two of Electron's, which have one id and say late where their icons
// are, show them.
ShellRoot {
  id: test

  readonly property string shots: "/tmp/nova-shots/bar"

  function check(ok, what) {
    console.log((ok ? "ok   " : "FAIL ") + what)
  }

  function same(got, want, what) {
    const ok = JSON.stringify(got) === JSON.stringify(want)
    check(ok, what + (ok ? "" : ": got " + JSON.stringify(got) + ", want " + JSON.stringify(want)))
  }

  Waiter {
    id: waiter
    seconds: 8
  }

  TestCase {
    id: input
    name: "input"
    when: false
  }

  Process {
    id: command
    property var then: null
    function go(words, next) {
      then = next
      exec(words)
    }
    onExited: Qt.callLater(then)
  }

  // ------------------------------------------------------------ the tray

  // What the apps were told.
  property var told: []

  function app(name, more) {
    const tell = what => (...words) => { told = told.concat([[name, what].concat(words)]) }
    return Object.assign({
      id: name, title: name.toUpperCase(), tooltipTitle: "", icon: "", status: Status.Active, onlyMenu: false, menu: null,
      activate: tell("activate"), secondaryActivate: tell("middle"), scroll: tell("scroll")
    }, more || {})
  }

  property bool live: false
  property var fakes: [app("discord"), app("indicator", { onlyMenu: true }), app("steam"), app("zoom"), app("asleep", { status: Status.Passive })]

  Component { id: tray; Widgets.Tray { items: test.live ? SystemTray.items.values : test.fakes } }
  Component {
    id: wide
    BarWidget {
      implicitWidth: 1150
      implicitHeight: thickness
    }
  }

  function config(settings, more) {
    return { layout: { left: [], center: [], right: [Object.assign({ id: "nova.tray" }, settings)].concat(more || []) } }
  }

  Parts.Bar {
    id: bar
    focusedScreen: ""
    widgets: ({ "nova.tray": { component: tray }, wide: { component: wide } })
    config: test.config({})
  }

  readonly property Widgets.Tray widget: bar.copiesOf("nova.tray")[0] ?? null
  readonly property var card: widget?.card ?? null

  // Every item under <item> for which <keep> holds.
  function all(item, keep) {
    let out = []
    for (const child of item.contentItem ? [item.contentItem] : item.children) {
      if (keep(child)) out.push(child)
      out = out.concat(all(child, keep))
    }
    return out
  }

  // The icon of an app on the bar, its tile; or the chevron.
  function tile(name) {
    return all(widget, item => item.visible && item.modelData?.id === name)[0]
  }

  function chevron() {
    return all(widget, item => item.glyph !== undefined && item.visible && item.slot !== undefined)[0]
  }

  function rows() {
    return all(card, item => item.words !== undefined && item.visible && !item.line)
  }

  function click(item, button) {
    input.mouseClick(item, item.width / 2, item.height / 2, button ?? Qt.LeftButton)
  }

  // The card once it is there, for CI's pictures.
  function picture(name, then, surface) {
    const face = all(surface ?? card, item => item.shown !== undefined && item.verticalInset !== undefined)[0]
    waiter.when(() => face.opacity === 1, "the card is drawn", () =>
      command.go(["grim", "-g", "0,0 1280x300", shots + "/" + name + ".png"], then))
  }

  // How far the middle of the bar's mark is from that of <item>.
  function markOff(item) {
    const slot = bar.slots.find(slot => slot.widget === widget)
    const line = slot.children.find(child => child.under !== undefined)
    return line.shown ? Math.abs(line.x + line.width / 2 - item.mapToItem(slot, item.width / 2, 0).x) : -1
  }

  FileView {
    id: quitAnswer
    path: Quickshell.env("HOME") + "/tray-quit"
    printErrors: false
    blockWrites: true
  }

  // ----------------------------------------------------------- the steps

  Component.onCompleted: {
    quitAnswer.setText("Discord\n")
    command.go(["mkdir", "-p", shots], () => waiter.when(() => tile("zoom")?.width > 0, "the tray is up", clicks))
  }

  function clicks() {
    same(widget.onBar.map(item => item.id), ["discord", "indicator", "steam", "zoom"], "an icon for each app, but for one that hides its own")
    click(tile("steam"), Qt.MiddleButton)
    input.mouseWheel(tile("zoom"), 5, 5, 0, -120)
    same(told, [["steam", "middle"], ["zoom", "scroll", -120, false]], "a middle click and the wheel are the app's")
    told = []
    for (let i = 0; i < 10; i++) input.mouseWheel(tile("zoom"), 5, 5, 0, 15)
    same(told, [["zoom", "scroll", 120, false]], "a touchpad's many small turns are a step for each notch")
    told = []
    click(tile("discord"))
    waiter.when(() => told.length > 0, "a click reaches the app", () => {
      same([told, widget.menuOpen], [[["discord", "activate"]], false], "a click is too, and opens no menu")
      same(widget.deaf, {}, "  and one that could not be asked what it does with a click is asked again the next time")
      menus()
    })
  }

  function menus() {
    click(tile("discord"), Qt.RightButton)
    waiter.when(() => card.visible && rows().length === 1, "a right click opens the menu", () => {
      same(rows().map(row => row.words), ["Quit Discord"], "a right click opens the icon's menu, with Quit last")
      click(tile("discord"), Qt.RightButton)
      check(!widget.menuOpen, "and again closes it")
      waiter.when(() => !card.visible, "it is closed", () => {
        told = []
        click(tile("indicator"))
        waiter.when(() => card.visible, "the menu of an icon with nothing else opens on a click", () => {
          check(told.length === 0, "a click opens the menu of an icon that has nothing else")
          widget.close()
          waiter.when(() => !card.visible, "closed", again)
        })
      })
    })
  }

  // A menu that is open, and the click that only puts it away.
  function again() {
    told = []
    click(tile("steam"), Qt.RightButton)
    waiter.when(() => card.visible, "steam's menu", () => {
      click(tile("steam"))
      same([widget.menuOpen, told], [false, []], "a click on an icon whose menu is open closes it, and is not the app's")
      waiter.when(() => !card.visible, "closed again", () => {
        click(tile("steam"), Qt.RightButton)
        waiter.when(() => card.visible, "steam's menu again", () => {
          fakes = fakes.filter(item => item.id !== "steam")
          check(!widget.menuOpen, "an app that goes takes its open menu along")
          fakes = fakes.concat([app("steam")])
          waiter.when(() => !card.visible && tile("steam")?.width > 0, "steam is back", overflow)
        })
      })
    })
  }

  function overflow() {
    bar.config = config({ hidden: ["zoom"] }, [{ id: "wide" }])
    fakes = fakes.concat([app("telegram"), app("viber", { title: "Viber: 2 new messages" })])
    waiter.when(() => widget.width < 120 && tile("discord")?.width > 0 && chevron(), "the tray gives way", () => {
      const names = widget.onBar.concat(widget.rest).map(item => item.id)
      same(names, ["discord", "indicator", "steam", "telegram", "viber"], "no icon is lost, but the one Settings hides")
      check(widget.rest.length > 0 && (widget.onBar.length + 1) * widget.slot <= widget.width, "those past the room are behind a chevron")
      click(chevron())
      waiter.when(() => card.visible && rows().length === widget.rest.length, "the chevron opens the list", () => {
        same(rows().map(row => row.words), widget.rest.map(item => item.title), "which lists them by name")
        check(!card.marked && card.pictured, "  with room for their icons, and none for ticks")
        check(markOff(chevron()) >= 0 && markOff(chevron()) <= 1, "  and the bar marks the chevron, not the whole tray")
        picture("tray-more", () => {
          told = []
          click(rows()[rows().length - 1])
          waiter.when(() => !card.visible && told.length > 0, "the list closes", () => {
            same(told, [["viber", "activate"]], "a click there is the app's too")
            byKeys()
          })
        })
      })
    })
  }

  // Super+B, which starts at the tray, and no pointer.
  function byKeys() {
    const walk = bar.keys.data.find(child => child.host === bar.keys)
    const press = (surface, ...keys) => {
      input.parent = surface.contentItem
      keys.forEach(key => input.keyClick(key))
    }
    const start = then => {
      bar.keys.open()
      waiter.when(() => walk.keys.activeFocus, "the bar has the keys", then)
    }
    const menuOf = (item, then) => waiter.when(() => card.open && card.keys.activeFocus && card.item === item, "the card has the keys", then)
    const behind = widget.rest[0], first = widget.onBar[0]
    start(() => picture("bar-keys", () => {
      press(walk, Qt.Key_Return)
      menuOf(null, () => {
        press(card, Qt.Key_Down)
        same([card.overflow, card.current?.words], [true, behind.title], "by the keys, Return on the chevron opens its list")
        press(card, Qt.Key_Right)
        menuOf(behind, () => {
          same(rows().map(row => row.words), ["Quit Discord"], "  where Right opens an icon's menu")
          press(card, Qt.Key_Escape)
          same([widget.menuOpen, bar.popup], [false, null], "  which Escape closes")
          start(() => {
            press(walk, Qt.Key_Right, Qt.Key_Down)
            same([card.open, bar.keys.opened], [false, true], "Down on an icon asks for its menu, and the bar has the keys until it is there")
            press(walk, Qt.Key_Down)
            menuOf(first, () => {
              check(markOff(tile(first.id)) >= 0 && markOff(tile(first.id)) <= 1, "  which opens under the icon")
              check(!bar.keys.opened, "  in the place of the bar's own card")
              press(card, Qt.Key_Escape)
              told = []
              start(() => {
                press(walk, Qt.Key_Right, Qt.Key_Return)
                waiter.when(() => told.length > 0, "Return reaches the app", () => {
                  same([told, widget.menuOpen], [[[first.id, "activate"]], false], "and Return is a click on it")
                  onTheBus()
                })
              })
            })
          })
        })
      })
    }, walk))
  }

  // A program each: of one with several icons Quickshell 0.3.2 keeps all but
  // the last when it ends.
  Variants {
    id: onBus
    model: [
      "nm-applet||menu:16x16:3584e4ff|menu:16x16:e01b24ff|menu:16x16:33d17aff",
      "chrome_status_icon_1||tip:Mail|later:/tmp/nova-tray-mail:33d17aff",
      "chrome_status_icon_1||tip:Calls|later:/tmp/nova-tray-calls:3584e4ff"
    ]

    Process {
      required property string modelData
      command: ["dbus-app", "tray"].concat(modelData.split("|"))
    }
  }

  function onTheBus() {
    bar.config = config({})
    live = true
    for (const app of onBus.instances) app.running = true
    waiter.when(() => widget.onBar.length === 3 && tile("nm-applet")?.width > 0, "the apps' icons come from the bus", () => {
      click(tile("nm-applet"))
      waiter.when(() => card.visible && rows().length >= 3, "a click on an app that answers none opens its menu", () => {
        check(true, "a click on an app that answers none opens its menu")
        check(Object.keys(widget.deaf).some(name => name.startsWith("nm-applet") && widget.deaf[name]), "  which is known from then on")
        const glyph = all(tile("nm-applet"), item => item.missing !== undefined)[0]
        check(glyph.missing && all(glyph, item => item.visible && item.text === "N").length === 1, "one with no picture shows its initial")
        widget.close()
        waiter.when(() => !card.visible && electrons().filter(([, missing]) => !missing).length === 2, "the icons that come later are there", () => {
          same(electrons(), [["Calls", false, "/tmp/nova-tray-calls"], ["Mail", false, "/tmp/nova-tray-mail"]],
            "an icon whose folder the app names later is shown, each of two apps with one id its own")
          click(tile("nm-applet"))
          waiter.when(() => card.visible, "it opens again", () => picture("tray-menu", goes))
        })
      })
    })
  }

  // The name, whether a letter stands in, and the folder of each of theirs.
  function electrons() {
    return widget.onBar.filter(item => item.id === "chrome_status_icon_1").map(item => {
      const at = all(widget, one => one.visible && one.modelData === item)[0]
      const glyph = at ? all(at, one => one.missing !== undefined)[0] : null
      return [item.tooltipTitle, glyph?.missing ?? true, decodeURIComponent(glyph?.url.split("?path=")[1] || "")]
    })
  }

  function goes() {
    widget.close()
    for (const app of onBus.instances) app.signal(9)
    waiter.when(() => widget.icons.length === 0 && !card.visible && !widget.visible, "the icon goes with its app", () => {
      check(true, "the icon goes with its app, and the tray with its last icon")
      console.log("DONE")
      Qt.quit()
    })
  }
}
