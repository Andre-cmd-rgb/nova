import QtQuick
import Quickshell
import Quickshell.Hyprland

// The keys that open the shell's menus and panels, deal with notifications and
// steer the media player, as global shortcuts nova:<name> (data/hypr/keys), with
// no process started. A key does nothing while its service is not there.
QtObject {
  id: keys

  // toggle(), summon(), togglePanelAt(), serviceFor() and the bar.
  property var shell: null
  property var hyprland: Quickshell.env("HYPRLAND_INSTANCE_SIGNATURE") ? Hyprland : null

  function menu(route) {
    if (keys.shell) keys.shell.toggle("nova.menu", JSON.stringify({ menu: route }))
  }

  function panel(id) {
    if (keys.shell) keys.shell.toggle(id, "{}")
  }

  // Hyprland keeps what is pressed next for the card that a key puts under the
  // bar (data/hypr/typing.lua). For none, where <toggle> opened none.
  function card(toggle) {
    toggle()
    if (!keys.shell?.bar?.popup) keys.hyprland?.dispatch("nova.drop_keys")
  }

  // A panel of the bar's, or Settings' <page> of the same where the bar has
  // none to open: its widget was taken off, or there is no battery.
  function barPanel(id, page) {
    keys.card(() => {
      if (keys.shell && !keys.shell.toggle(id, "{}")) keys.shell.summon("nova.settings", JSON.stringify({ page: page }))
    })
  }

  // The panel of the <place>th widget with one on the bar's right.
  function panelAt(place) {
    keys.card(() => keys.shell?.togglePanelAt("right", place))
  }

  function call(id, method, args) {
    var service = keys.shell ? keys.shell.serviceFor(id) : null
    if (service) service[method].apply(service, args || [])
  }

  readonly property var actions: ({
    "menu-root": () => keys.menu("root"),
    "menu-apps": () => keys.menu("apps"),
    "menu-system": () => keys.menu("system"),
    "menu-toggle": () => keys.menu("toggle"),
    "menu-background": () => keys.menu("background"),
    "menu-theme": () => keys.menu("theme"),

    "panel-emojis": () => keys.panel("nova.emojis"),
    "panel-audio": () => keys.barPanel("nova.audio", "sound"),
    "panel-bluetooth": () => keys.barPanel("nova.bluetooth", "bluetooth"),
    "panel-network": () => keys.barPanel("nova.network", "wifi"),
    "panel-power": () => keys.barPanel("nova.power", "battery"),
    // The bar comes without the displays' widget.
    "panel-monitor": () => keys.barPanel("nova.monitor", "displays"),
    // Settings has no page of the weather, but where its widget is turned on.
    "panel-weather": () => keys.barPanel("nova.weather", "bar"),

    "bar-keys": () => keys.card(() => keys.shell?.bar?.keys.toggle()),
    "panel-right-1": () => keys.panelAt("1"),
    "panel-right-2": () => keys.panelAt("2"),
    "panel-right-3": () => keys.panelAt("3"),
    "panel-right-4": () => keys.panelAt("4"),
    "panel-right-5": () => keys.panelAt("5"),
    "panel-right-6": () => keys.panelAt("6"),
    "panel-right-7": () => keys.panelAt("7"),
    "panel-right-8": () => keys.panelAt("8"),
    "panel-right-9": () => keys.panelAt("9"),

    "notification-dismiss": () => keys.call("nova.notifications", "dismissNewest"),
    "notification-dismiss-all": () => keys.call("nova.notifications", "dismissAll"),
    "notification-open": () => keys.call("nova.notifications", "invokeNewest"),
    "notification-history": () => keys.card(() => keys.call("nova.notifications", "showHistory")),

    "media-play-pause": () => keys.call("nova.media", "press", ["playPause"]),
    "media-next": () => keys.call("nova.media", "press", ["next"]),
    "media-previous": () => keys.call("nova.media", "press", ["previous"]),
    "media-next-player": () => keys.call("nova.media", "stepSource", [1])
  })

  function press(name) {
    var action = keys.actions[name]
    if (action) action()
  }

  // A line each, in this form: tests/unit/shell/keys.bats reads them.
  readonly property list<QtObject> shortcuts: [
    GlobalShortcut { appid: "nova"; name: "menu-root"; description: "Nova menu"; onPressed: keys.press(name) },
    GlobalShortcut { appid: "nova"; name: "menu-apps"; description: "Apps menu"; onPressed: keys.press(name) },
    GlobalShortcut { appid: "nova"; name: "menu-system"; description: "System menu"; onPressed: keys.press(name) },
    GlobalShortcut { appid: "nova"; name: "menu-toggle"; description: "Toggle menu"; onPressed: keys.press(name) },
    GlobalShortcut { appid: "nova"; name: "menu-background"; description: "Background picker"; onPressed: keys.press(name) },
    GlobalShortcut { appid: "nova"; name: "menu-theme"; description: "Theme picker"; onPressed: keys.press(name) },

    GlobalShortcut { appid: "nova"; name: "panel-emojis"; description: "Emoji"; onPressed: keys.press(name) },
    GlobalShortcut { appid: "nova"; name: "panel-audio"; description: "Sound panel"; onPressed: keys.press(name) },
    GlobalShortcut { appid: "nova"; name: "panel-bluetooth"; description: "Bluetooth panel"; onPressed: keys.press(name) },
    GlobalShortcut { appid: "nova"; name: "panel-network"; description: "Network panel"; onPressed: keys.press(name) },
    GlobalShortcut { appid: "nova"; name: "panel-power"; description: "Power panel"; onPressed: keys.press(name) },
    GlobalShortcut { appid: "nova"; name: "panel-monitor"; description: "Display panel"; onPressed: keys.press(name) },
    GlobalShortcut { appid: "nova"; name: "panel-weather"; description: "Weather"; onPressed: keys.press(name) },

    GlobalShortcut { appid: "nova"; name: "bar-keys"; description: "Go to the bar"; onPressed: keys.press(name) },
    GlobalShortcut { appid: "nova"; name: "panel-right-1"; description: "Panel 1 on the bar's right"; onPressed: keys.press(name) },
    GlobalShortcut { appid: "nova"; name: "panel-right-2"; description: "Panel 2 on the bar's right"; onPressed: keys.press(name) },
    GlobalShortcut { appid: "nova"; name: "panel-right-3"; description: "Panel 3 on the bar's right"; onPressed: keys.press(name) },
    GlobalShortcut { appid: "nova"; name: "panel-right-4"; description: "Panel 4 on the bar's right"; onPressed: keys.press(name) },
    GlobalShortcut { appid: "nova"; name: "panel-right-5"; description: "Panel 5 on the bar's right"; onPressed: keys.press(name) },
    GlobalShortcut { appid: "nova"; name: "panel-right-6"; description: "Panel 6 on the bar's right"; onPressed: keys.press(name) },
    GlobalShortcut { appid: "nova"; name: "panel-right-7"; description: "Panel 7 on the bar's right"; onPressed: keys.press(name) },
    GlobalShortcut { appid: "nova"; name: "panel-right-8"; description: "Panel 8 on the bar's right"; onPressed: keys.press(name) },
    GlobalShortcut { appid: "nova"; name: "panel-right-9"; description: "Panel 9 on the bar's right"; onPressed: keys.press(name) },

    GlobalShortcut { appid: "nova"; name: "notification-dismiss"; description: "Dismiss last notification"; onPressed: keys.press(name) },
    GlobalShortcut { appid: "nova"; name: "notification-dismiss-all"; description: "Dismiss all notifications"; onPressed: keys.press(name) },
    GlobalShortcut { appid: "nova"; name: "notification-open"; description: "Open last notification"; onPressed: keys.press(name) },
    GlobalShortcut { appid: "nova"; name: "notification-history"; description: "Notification history"; onPressed: keys.press(name) },

    GlobalShortcut { appid: "nova"; name: "media-play-pause"; description: "Play or pause"; onPressed: keys.press(name) },
    GlobalShortcut { appid: "nova"; name: "media-next"; description: "Next track"; onPressed: keys.press(name) },
    GlobalShortcut { appid: "nova"; name: "media-previous"; description: "Previous track"; onPressed: keys.press(name) },
    GlobalShortcut { appid: "nova"; name: "media-next-player"; description: "Next media player"; onPressed: keys.press(name) }
  ]
}
