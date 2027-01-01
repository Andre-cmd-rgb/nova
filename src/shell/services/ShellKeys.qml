import QtQuick
import Quickshell.Hyprland

// The shell's keys that open its menus and panels, deal with the
// notifications and steer the media player (data/hypr/keys/desktop.lua and
// media.lua). Hyprland hands each over as a global shortcut, nova:<name>,
// and the shell does what the key's command used to ask of it over IPC
// (`nova menu toggle <route>`, `nova-shell shell toggle <panel>`,
// `nova-shell notifications <verb>`, `nova-shell media <verb>`): the same
// call, with no process started for it.
//
// They are made with the shell's own IPC target, "shell" (shell.qml), and a
// service's are done by that service, found as the key is pressed, as the
// IPC found its target: while the shell is not there (starting, restarting,
// gone) or the service is not (switched off, not made yet), a key does
// nothing, as its command did, which had nothing to reach and said so
// where nobody saw it.
QtObject {
  id: keys

  // The shell, or a test's stand-in: toggle(), togglePanelAt() and
  // serviceFor().
  property var shell: null

  // A menu at <route>, toggled: `nova menu toggle <route>`.
  function menu(route) {
    if (keys.shell) keys.shell.toggle("nova.menu", JSON.stringify({ menu: route }))
  }

  // A panel, toggled: `nova-shell shell toggle <panel>`.
  function panel(id) {
    if (keys.shell) keys.shell.toggle(id, "{}")
  }

  // The panel of the bar's right section's <place>th widget with one:
  // `nova-shell shell togglePanelAt right <place>`.
  function panelAt(place) {
    if (keys.shell) keys.shell.togglePanelAt("right", place)
  }

  // <method>(<args>) of the service <id>, as its IPC handler calls it.
  function call(id, method, args) {
    var service = keys.shell ? keys.shell.serviceFor(id) : null
    if (service) service[method].apply(service, args || [])
  }

  // What each key does, by its name: what its command asked over IPC.
  readonly property var actions: ({
    "menu-root": () => keys.menu("root"),
    "menu-apps": () => keys.menu("apps"),
    "menu-system": () => keys.menu("system"),
    "menu-toggle": () => keys.menu("toggle"),
    "menu-background": () => keys.menu("background"),
    "menu-theme": () => keys.menu("theme"),

    "panel-emojis": () => keys.panel("nova.emojis"),
    "panel-audio": () => keys.panel("nova.audio"),
    "panel-bluetooth": () => keys.panel("nova.bluetooth"),
    "panel-network": () => keys.panel("nova.network"),
    "panel-power": () => keys.panel("nova.power"),
    // Settings' Displays where the bar has no widget of them, as it comes.
    "panel-monitor": () => keys.shell && (keys.shell.toggle("nova.monitor", "{}") || keys.shell.summon("nova.settings", '{"page":"displays"}')),
    "panel-weather": () => keys.panel("nova.weather"),

    "panel-right-1": () => keys.panelAt("1"),
    "panel-right-2": () => keys.panelAt("2"),
    "panel-right-3": () => keys.panelAt("3"),
    "panel-right-4": () => keys.panelAt("4"),
    "panel-right-5": () => keys.panelAt("5"),
    "panel-right-6": () => keys.panelAt("6"),
    "panel-right-7": () => keys.panelAt("7"),
    "panel-right-8": () => keys.panelAt("8"),
    "panel-right-9": () => keys.panelAt("9"),

    // `nova-shell notifications dismissOne`, dismissAll, invokeLast,
    // showHistory.
    "notification-dismiss": () => keys.call("nova.notifications", "dismissNewest"),
    "notification-dismiss-all": () => keys.call("nova.notifications", "dismissAll"),
    "notification-open": () => keys.call("nova.notifications", "invokeNewest"),
    "notification-history": () => keys.call("nova.notifications", "showHistory"),

    // `nova-shell media playPause`, next, previous, and sourceSwitch
    // (nova-audio-source-switch).
    "media-play-pause": () => keys.call("nova.media", "press", ["playPause"]),
    "media-next": () => keys.call("nova.media", "press", ["next"]),
    "media-previous": () => keys.call("nova.media", "press", ["previous"]),
    "media-next-player": () => keys.call("nova.media", "stepSource", [1])
  })

  // A key, pressed: what Hyprland hands over as nova:<name>.
  function press(name) {
    var action = keys.actions[name]
    if (action) action()
  }

  // The shortcuts, a line each: Hyprland's nova:<name>.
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
