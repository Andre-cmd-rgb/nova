// stub: bin/nova apps
// stub: bin/nova-apps-catalog apps
// stub: bin/nova-apps-installed apps
// stub: bin/nova-apps-refresh apps
// stub: bin/nova-apps-autoupdate apps
// stub: bin/nova-apps-job apps
// stub: bin/nova-apps-shots apps
// stub: bin/nova-apps-facts apps
// stub: bin/nova-apps-open apps
// warns: propagateSizeHints
import QtQuick
import Quickshell
import qs.Commons
import qs.Commons as Commons
import "lib"
import "plugins/store" as Store

// The App Center's other pages: what is installed, what has an update, and
// what it says while something is missing here.
ShellRoot {
  Store.Panel {
    id: store
    property string summoned: ""
    shell: ({ summon: (id, payload) => { store.summoned = id + " " + payload }, hide: () => {} })
  }
  StoreScene {
    id: scene
    store: store
  }

  function row(name) {
    return scene.all(item => item.line !== undefined && item.app && item.app.name === name)[0]
  }

  Component.onCompleted: {
    store.open('{"page":"installed"}')
    store.room = Qt.size(960, 640)
    scene.play([
      ["what is installed, by name", () => scene.listed().join() === "Firefox,Foot,Inkscape,Obsidian", () => {
        scene.check(row("Foot").line === "CachyOS · 1.24.0-1 · Part of Nova" && row("Foot").st.kept !== "", "one that is Nova's stays")
      }],
      scene.picture("installed"),
      ["two updates of Flathub's, and it says so beside Updates", () => store.updates && scene.says("2"), () => store.choose("updates")],
      ["with the system: CachyOS's", () => scene.says("Firefox, Foot, and 2 other packages."), () => {
        scene.check(scene.says("Google Chrome. After the system, built on this computer.") && scene.button("Update in a terminal…"), "apart from it: the AUR's, and how they are updated")
        scene.check(scene.says("1.4 → 1.4.2 · 110 MB") && scene.says("1.8 · 92 MB") && scene.button("Update all"), "on their own: Flathub's")
      }],
      scene.picture("updates"),
      ["", () => true, () => scene.press("Open Software update")],
      ["the system's are Settings'", () => store.summoned === 'nova.settings {"page":"updates"}', () => scene.press("Update all")],
      ["all of Flathub's at once", () => scene.called("nova-apps-job update org.inkscape.Inkscape Inkscape flathub org.inkscape.Inkscape") && scene.called("nova-apps-job update md.obsidian.Obsidian Obsidian flathub md.obsidian.Obsidian"), null],
      ["one updated is no longer listed", () => scene.listed().length === 0 && !scene.says("From Flathub"), () => scene.press("Check again")],
      ["asked anew for whoever wants it", () => scene.called("nova update check --json --refresh") && !store.checking, () => {
        scene.all(item => item.label === "Update Flathub's apps automatically")[0].clicked()
      }],
      ["Flathub's apps by themselves, once switched on", () => scene.called("nova-apps-autoupdate on") && store.autoUpdate, () => scene.sh("echo '{\"error\":null,\"updates\":[]}' >\"$HOME/updates.json\"")],
      ["", () => scene.ran, () => store.checkUpdates()],
      ["nothing to update", () => scene.says("Everything is up to date."), null],
      scene.picture("updates-none"),
      ["", () => true, () => scene.sh("echo '{\"error\":\"The package servers did not answer.\",\"updates\":[]}' >\"$HOME/updates.json\"")],
      ["", () => scene.ran, () => store.checkUpdates()],
      ["a check that failed says why", () => scene.says("The package servers did not answer."), () => store.open('{"app":"foot"}')],

      // A repository's app on a system behind its lists.
      ["", () => store.shownId === "foot" && scene.says("Part of Nova"), () => store.show(store.catalog.byId["org.videolan.VLC"])],
      ["", () => scene.button("Get"), () => scene.press("Get")],
      ["never half an upgrade: the system's update first", () => scene.says("This computer is behind its package lists. Update the system first, then try again.") && scene.button("Open Software update"), () => {
        var said = scene.all(item => String(item.text).startsWith("This computer is behind"))[0]
        scene.check(Util.contrast(said.color, Commons.Color.background) >= 4.5, "in a red that reads on any theme")
      }],
      scene.picture("app-behind"),

      // A computer without Flatpak, or a list of the repositories' apps.
      ["", () => true, () => scene.sh("echo '{\"flatpak\":[],\"missing\":[\"flatpak\",\"list\"]}' >\"$HOME/installed.json\"")],
      ["", () => scene.ran, () => store.open("{}")],
      ["what is missing can be set up", () => scene.says("Set up the App Center") && scene.button("Set up"), null],
      scene.picture("setup"),
      ["", () => true, () => scene.press("Set up")],
      ["with one click", () => scene.called("nova-apps-job setup") && scene.says("Downloading 30%"), () => store.run(["sh", "-c", "echo 'nova: no room left' >&2; exit 1"])],
      ["a command that fails is heard of", () => store.failure !== "" && scene.button("Dismiss"), () => scene.press("Dismiss")],
      ["", () => store.failure === "", null]
    ])
  }
}
