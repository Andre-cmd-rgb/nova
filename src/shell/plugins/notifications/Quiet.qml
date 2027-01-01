import QtQuick
import Quickshell
import Quickshell.Services.Mpris
import Quickshell.Wayland
import qs.Commons
import qs.Ui

// Why toasts are held back now, <reason>: "locked", under the lock; "on",
// Do Not Disturb; "sharing", an app records the screen; "watching", a game, a
// film or a presentation has the whole screen; "" when they are not. The last
// two are by itself, unless shell.json's doNotDisturb says automatic: false.
Item {
  id: quiet

  property bool locked: false
  property bool dnd: false
  property bool automatic: true

  // A test sets its own.
  property var window: automatic ? ToplevelManager.activeToplevel : null
  property bool sharing: automatic && Privacy.screenInUse
  property var players: automatic ? Mpris.players.values : []

  readonly property bool watching: !!window && window.fullscreen === true && isShow(String(window.appId || ""))
  readonly property string reason: locked ? "locked" : dnd ? "on" : sharing ? "sharing" : watching ? "watching" : ""

  // Whether an app in full screen shows something to watch: by its name, by
  // what its desktop entry says it is, or as it plays now (a browser's film).
  function isShow(app) {
    if (/^(steam_app_|gamescope)|\.exe$/i.test(app)) return true
    const entry = DesktopEntries.heuristicLookup(app)
    const kinds = entry ? Array.prototype.slice.call(entry.categories) : []
    if (kinds.some(kind => ["Game", "Video", "TV", "Player", "Presentation"].includes(kind))) return true
    const names = [app, entry ? entry.id : ""].map(name => name.toLowerCase()).filter(Boolean)
    return Array.prototype.some.call(players, player => player.isPlaying
      && [player.desktopEntry, player.identity].some(name => names.includes(String(name || "").toLowerCase())))
  }

  ServiceHold {
    service: quiet.automatic ? Privacy : null
    holder: quiet
  }
}
