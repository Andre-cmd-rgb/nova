// stub: bin/nova apps
// stub: bin/nova-apps-catalog apps
// stub: bin/nova-apps-installed apps
// stub: bin/nova-apps-refresh apps
// stub: bin/nova-apps-autoupdate apps
// stub: bin/nova-apps-job apps
// stub: bin/nova-apps-shots apps
// stub: bin/nova-apps-facts apps
// stub: bin/nova-apps-aur apps
// stub: bin/nova-apps-open apps
// stub: bin/nova-launch-browser record
// stub: home/.config/nova/there record
// warns: propagateSizeHints
import QtQuick
import Quickshell
import qs.Commons
import "lib"
import "plugins/store" as Store

// The App Center's window, from the front page to an app got, opened and
// removed, with the keyboard alone where a person could.
ShellRoot {
  Store.Panel { id: store }
  StoreScene {
    id: scene
    store: store
  }

  function focused() { return scene.window().contentItem.Window.activeFocusItem }
  function at() {
    var item = focused()
    return item && item.app ? item.app.name : item && item.text !== undefined ? item.text : ""
  }

  function front() {
    return scene.all(item => item.spotlight !== undefined)[0]
  }

  // Whether each text and button is inside the page, and no button over a text.
  function fits() {
    var inButton = item => { for (var i = item; i; i = i.parent) if (i.clicked !== undefined) return true; return false }
    var box = item => { var at = item.mapToItem(scene.window().contentItem, 0, 0); return { left: at.x, top: at.y, right: at.x + item.width, bottom: at.y + item.height, item: item } }
    var buttons = scene.all(item => item.clicked !== undefined && item.text !== undefined).map(box)
    var texts = scene.all(item => item.textFormat !== undefined && item.text !== "" && !inButton(item)).map(box)
    var out = buttons.concat(texts).filter(one => one.right > scene.window().width + 1)
    var over = buttons.filter(button => texts.some(text => text.left < button.right - 1 && text.right > button.left + 1 && text.top < button.bottom - 1 && text.bottom > button.top + 1))
    return out.length === 0 && over.length === 0
  }

  Component.onCompleted: {
    store.open("{}")
    // As wide as on a laptop; the test's screen is smaller.
    store.room = Qt.size(960, 640)
    scene.play([
      ["the window opens on its front page", () => scene.window().visible && scene.cards().length === 3 && store.installed && store.page === "discover" && scene.listed().length > 0, () => {
        scene.check(scene.listed().join() === "Firefox,Steam,LibreOffice,GIMP,VLC,Blender,GIMP,Inkscape,LibreOffice,Obsidian,Steam,SuperTuxKart,Firefox,VLC", "the best-known, then whole rows of each kind: " + scene.listed().join())
        scene.check(scene.all(item => item.text === "See all" && item.clicked).length === 5, "and the way to all of a kind")
      }],
      scene.picture("discover"),

      ["", () => true, () => { store.query = "paint" }],
      ["a search, while one types", () => scene.listed().join() === "GIMP,Krita", () => store.focusPage()],
      ["Down goes into what it found", () => at() === "GIMP", () => scene.key(Qt.Key_Right)],
      ["the arrows go through it", () => at() === "Krita", () => scene.key(Qt.Key_Left)],
      ["", () => at() === "GIMP", () => scene.press("Search the AUR")],
      ["the AUR is asked for whoever wants it", () => scene.says("gimp-git") && scene.all(item => item.text === "Build…" && item.clicked).length === 2, null],
      scene.picture("search"),
      ["", () => true, () => scene.press("Build…")],
      ["a package of its is built by the user's helper", () => scene.called("nova-apps-aur install gimp-git"), () => { store.query = "nothing" }],
      ["a search that finds nothing says so", () => scene.says("No app is called that, or says it in its summary.") && store.searched === "nothing", () => scene.press("Search the AUR")],
      ["", () => scene.says("The AUR has nothing for this."), () => { store.query = "offline" }],
      ["", () => store.searched === "offline" && scene.button("Search the AUR"), () => scene.press("Search the AUR")],
      ["an AUR that does not answer says what to do", () => scene.says("The AUR could not be asked. Check the connection and try again."), () => { store.query = "paint" }],
      ["", () => store.searched === "paint" && scene.listed().length === 2, () => {
        store.focusPage()
        scene.key(Qt.Key_Return)
      }],

      ["Return opens an app's page", () => store.shownId === "org.gimp.GIMP" && scene.says("Verified by its developer") === false && scene.says("From its extra repository"), () => {
        scene.check(scene.button("Get") && !scene.button("Open") && scene.button("Search"), "Get, and the way back to the search")
      }],
      ["what one should know first", () => ["152 MB", "41 MB to download", "Not sandboxed", "Can use all your files", "Open source", "The GIMP team"].every(scene.says), null],
      scene.picture("app"),
      ["", () => true, () => scene.press("Flathub")],
      ["another source, other facts", () => ["Verified by its developer", "1.2 GB", "Sandboxed", "Can use some of your folders"].every(scene.says), () => {
        scene.sh("touch \"$HOME/hold\"")
      }],
      ["", () => scene.ran, () => {
        scene.button("Get").forceActiveFocus()
        scene.key(Qt.Key_Return)
      }],
      ["an install says how far it is, and can be stopped", () => scene.says("Downloading 40%") && scene.button("Stop"), null],
      ["the button that went has not kept the keys", () => focused() && focused().visible, null],
      scene.picture("app-busy"),
      ["", () => true, () => scene.sh("rm \"$HOME/hold\"")],
      ["then there is Open and Remove", () => scene.button("Open") && scene.button("Remove…") && !scene.button("Flathub"), () => {
        scene.check(scene.called("nova-apps-job install org.gimp.GIMP GIMP flathub org.gimp.GIMP"), "installed from where it was picked")
        scene.press("Open")
      }],
      ["Open opens it", () => scene.called("nova-apps-open flathub org.gimp.GIMP"), () => scene.press("Remove…")],
      ["Remove asks first, and says what goes", () => scene.says("Its data goes with it.") && at() === "Cancel", null],
      scene.picture("app-remove"),
      ["", () => true, () => scene.key(Qt.Key_Return)],
      ["", () => at() === "Remove…" && scene.button("Remove…"), () => scene.press("Remove…")],
      ["", () => scene.button("Cancel"), () => scene.press("Remove")],
      ["and removes it", () => scene.called("nova-apps-job remove org.gimp.GIMP GIMP flathub org.gimp.GIMP") && scene.button("Get"), () => scene.press("Website")],
      ["its website opens in the browser", () => scene.called("nova-launch-browser https://gimp.test/"), () => {
        scene.all(item => item.looked !== undefined)[0].looked(0)
        scene.key(Qt.Key_Return)
      }],
      ["a picture is shown large", () => scene.says("1 of 3 · A new picture"), () => scene.key(Qt.Key_Right)],
      ["", () => scene.says("2 of 3 · The tools, arranged for a small screen"), null],
      scene.picture("viewer"),
      ["", () => true, () => scene.key(Qt.Key_Escape)],
      ["Escape closes it, and the page stays", () => scene.button("Get") && !scene.button("Close"), () => scene.key(Qt.Key_Escape)],
      ["then goes back to the search, where one was", () => store.shownId === "" && at() === "GIMP", () => scene.key(Qt.Key_Escape)],
      ["then ends the search", () => store.searched === "" && store.page === "discover", () => store.open('{"app":"appstream://com.google.Chrome"}')],

      ["a link opens its app's page; one of the AUR warns", () => store.shownId === "com.google.Chrome" && scene.says("Nobody checks it") && scene.button("Build…"), null],
      scene.picture("aur"),
      ["", () => true, () => scene.sh("echo '{\"flatpak\":[],\"pacman\":{},\"helper\":\"\",\"browser\":false}' >\"$HOME/installed.json\"")],
      ["", () => scene.ran, () => store.readInstalled()],
      ["without a helper, the way to one", () => scene.button("Install paru") && !scene.button("Build…"), () => scene.press("Install paru")],
      ["which can need the system's update first", () => scene.button("Open Software update") && scene.called("nova-apps-job install paru paru repo paru base-devel"), () => store.open('{"app":"org.kde.krita"}')],
      ["a page that cannot be read still offers the app", () => store.shownId === "org.kde.krita" && scene.button("Get") && scene.says("Sandboxed"), () => store.open('{"app":"no-such-app"}')],
      ["an app nobody knows is searched for", () => store.searched === "no-such-app" && store.shownId === "", () => store.open('{"page":"create"}')],
      ["opened at a page", () => store.page === "create" && store.searched === "" && scene.listed().join() === "GIMP,Inkscape,Blender,Krita", null],
      scene.picture("create"),
      // Blender's.
      ["", () => true, () => scene.all(item => item.text === "Get" && item.clicked)[2].clicked()],
      ["why an app could not be got, and what to do, is read to its end in the list", () => scene.all(item => item.text === "Update the system first: newer versions are out." && !item.truncated).length === 1, null],
      scene.picture("create-failed"),

      ["", () => true, () => store.open("{}")],
      ["where there is no browser, some to choose from first", () => scene.says("Choose a web browser") && scene.listed().join().startsWith("Firefox,Google Chrome,Steam,"), null],
      scene.picture("browser"),
      ["", () => true, () => scene.press("Get…")],
      ["one that only the AUR has is got from its page, which warns", () => store.shownId === "com.google.Chrome" && scene.says("Nobody checks it") && !scene.called("nova-apps-aur install google-chrome"), () => store.choose("discover")],
      ["", () => front() && scene.says("Choose a web browser"), null],
      ["", () => true, () => scene.sh("echo '{\"flatpak\":[],\"pacman\":{\"firefox\":\"145.0-1\"},\"browser\":true}' >\"$HOME/installed.json\"")],
      ["", () => scene.ran, () => store.readInstalled()],
      ["the one got stays there, to be opened", () => store.installed.browser && scene.says("Choose a web browser") && scene.button("Open"), () => store.choose("create")],
      ["", () => store.page === "create" && !front(), () => store.choose("discover")],
      ["and the next time there is nothing to choose", () => front() && scene.listed()[1] === "Steam" && !scene.says("Choose a web browser"), null],
      ["", () => front() && front().contentHeight > front().height + 300, () => {
        front().contentY = 300
        store.show(store.catalog.byId["org.gimp.GIMP"])
      }],
      ["", () => !front() && scene.button("Discover"), () => scene.press("Discover")],
      ["Back is where one was", () => front() && front().contentY === 300 && front().contentHeight > front().height, null],

      // Twice the text, in the smallest window.
      ["", () => true, () => scene.sh("mkdir -p \"$HOME/.config/nova\" && printf '[font]\\nbase-size = 24\\n' >\"$HOME/.config/nova/shell.toml\"")],
      ["", () => scene.ran && Style.fontBaseSize === 24, () => {
        store.room = Qt.size(960, 640)
        store.choose("discover")
        front().contentY = 0
      }],
      scene.picture("discover-200"),
      ["", () => true, () => store.show(store.catalog.byId["org.gimp.GIMP"])],
      ["", () => scene.says("152 MB"), null],
      scene.picture("app-200"),
      // Installed, as a package with other apps in it, and one with a long name.
      ["", () => true, () => scene.sh(`jq -c '.apps[0].name = "Donaudampfschifffahrtsgesellschaftskapitänswörterbuch" | .apps[1].sources = [{kind: "repo", package: "suite"}] | .apps[2].sources = .apps[1].sources | .apps[3].sources = .apps[1].sources' "$HOME/list.json" >"$HOME/list.new" && mv "$HOME/list.new" "$HOME/list.json"; echo '{"flatpak":[],"pacman":{"gimp":"3.0.4-1","suite":"1-1"},"leaves":["gimp","suite"]}' >"$HOME/installed.json"`)],
      ["", () => scene.ran && store.catalog.apps[0].name.length > 50, () => store.readInstalled()],
      ["", () => scene.button("Remove…"), () => scene.press("Remove…")],
      ["a long name breaks, nothing stands out of the window, and the page scrolls to the question", () => {
        var cancel = scene.button("Cancel")
        return cancel && fits() && cancel.mapToItem(scene.window().contentItem, 0, cancel.height).y <= scene.window().height
      }, null],
      scene.picture("app-long-200"),
      ["", () => true, () => store.choose("installed")],
      ["", () => scene.listed().length === 4, null],
      scene.picture("installed-200"),
      ["", () => true, () => scene.press("Remove…")],
      ["before one goes, the others of its package are named", () => scene.says("Inkscape and Krita go with it. Your files stay.") && scene.button("Cancel"), () => {
        scene.check(fits(), "the buttons stand beside a name or under it, never over it")
      }],
      scene.picture("installed-remove-200")
    ])
  }
}
