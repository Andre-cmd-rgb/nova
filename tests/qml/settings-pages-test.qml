// stub: bin/nova-theme backgrounds
import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import "plugins/settings" as Settings
import "lib"

// Settings' own pages with all they can show, which CI's session has not: a
// theme with its backgrounds, a battery, a hidden tray icon, a change that
// failed. In the narrowest window, a wide one, the widest and with text twice
// as big no word is cut off, and nothing stands out of the page. Pictures of
// each go beside the installed tree, in nova-shots/settings-core, which CI
// keeps: dark, and light with the big text.
ShellRoot {
  id: test

  readonly property string plugins: Quickshell.env("TEST_PLUGINS")
  readonly property string wallpapers: plugins + "/../../wallpapers"
  readonly property string shots: plugins + "/../../../../../../nova-shots/settings-core"

  readonly property var info: ({
    has: { battery: true, dictation: false },
    appearance: {
      theme: "adaptive", adaptive: "daylight", accent: "#3a944a", background: wallpapers + "/adaptive.jpg",
      themes: [["adaptive", "#0e1116", "#d5dae1", "#8ab4f8"], ["catppuccin-latte", "#eff1f5", "#4c4f69", "#1e66f5"], ["flexoki-light", "#fffcf0", "#100f0f", "#205ea6"],
        ["gruvbox", "#282828", "#d4be98", "#7daea3"], ["nord", "#2e3440", "#d8dee9", "#81a1c1"], ["tokyo-night", "#1a1b26", "#a9b1d6", "#7aa2f7"]]
        .map(([name, background, foreground, accent]) => ({ name, background, foreground, accent })),
      font: "JetBrainsMono Nerd Font", fonts: ["JetBrainsMono Nerd Font"], textSize: 12, windowBorders: true, windowGaps: false, reduceMotion: false
    },
    bar: {
      transparent: true, widgets: [{ id: "nova.clock", name: "Clock" }, { id: "nova.cpu", name: "CPU" }, { id: "nova.weather", name: "Weather" }],
      shown: ["nova.clock", "nova.weather"], hiddenTray: ["dropbox"], hiddenTrayNames: { dropbox: "Dropbox" }
    },
    lock: { seconds: 300, screenOff: 300, screenOffOnBattery: 60, fingerprint: false },
    apps: { browser: "firefox", browsers: ["firefox", "chromium"], editor: "code", editors: ["code"], terminal: "", terminals: [] },
    about: {
      version: "2.0.0", packages: { hyprland: "0.57.2", quickshell: "0.3.2", "qt6-base": "6.12.1" }, system: "CachyOS", updated: "2026-12-30", kernel: "7.0.1-1-cachyos",
      computer: "Lenovo ThinkPad P1 Gen 7", cpu: "Intel Core Ultra 7 155H", gpu: ["Intel Arc Graphics", "NVIDIA GeForce RTX 4070 Max-Q / Mobile"],
      memory: 33285996544, disk: { size: 1000204886016, free: 5e11 }, hostname: "sundial"
    }
  })
  readonly property var scenes: [
    { name: "appearance", page: "appearance" },
    { name: "bar", page: "bar" },
    { name: "failed", page: "bar", failure: "The bar's settings could not be written: the disk is full." },
    { name: "lock", page: "lock" },
    { name: "apps", page: "apps" },
    { name: "about", page: "about" },
    { name: "dictation", page: "get-dictation" }
  ]
  property int at: -1

  function same(got, want, what) {
    const ok = JSON.stringify(got) === JSON.stringify(want)
    console.log((ok ? "ok   " : "FAIL ") + what + (ok ? "" : ": got " + JSON.stringify(got) + ", want " + JSON.stringify(want)))
  }

  function all(item, match) {
    if (!item.visible) return []
    let found = match(item) ? [item] : []
    for (const child of item.children) found = found.concat(all(child, match))
    return found
  }

  // The words cut off, and those out of the page's column.
  function cut() {
    return all(page, item => item.truncated === true || (item.text && item.font !== undefined && out(item))).map(text => text.text)
  }
  function out(item) {
    const at = item.mapToItem(page, 0, 0).x
    return at < page.side - 0.5 || at + item.width > page.width - page.side + 0.5
  }
  function pictures() { return all(page, item => item.sourceSize !== undefined && String(item.source) !== "") }

  Waiter { id: waiter; seconds: 10 }
  FileView { id: list; path: test.plugins + "/settings/pages.json"; blockLoading: true }
  Settings.SettingsState { id: held }

  // Nova's wallpapers as nova-theme lists them, each its own thumbnail, and
  // one as the user's.
  Process {
    running: true
    command: ["sh", "-c", `
      mkdir -p "$2" "$3"
      i=0
      row() { i=$((i + 1)); tile=$(printf %s/%016x.tile.jpg "$3" "$i"); cp "$1" "$tile"; printf '%s\\t\\t%s\\t%s\\t%s\\n' "$4" "$2" "$4" "$tile"; }
      for design in "" +folds +horizon +reeds; do file=$1/adaptive$design.jpg; row "$file" nova "$3" "$file"; done >"$HOME/bg-list"
      row "$1/nord+folds.jpg" user "$3" "/p/Lake at dusk.jpg" >>"$HOME/bg-list"`,
      "sh", test.wallpapers, test.shots, Commons.Color.stateHome + "/nova/thumbnails"]
    onExited: {
      held.read = test.info
      test.next()
    }
  }

  FloatingWindow {
    implicitWidth: 820
    implicitHeight: 2400
    Rectangle {
      id: paper
      width: page.width
      height: page.height
      color: Commons.Color.background
      Settings.SettingsPage { id: page; settings: held }
    }
  }

  readonly property var dark: ({ background: "#101315", foreground: "#cacccc", _accent: "#cacccc", _urgent: "#a55555" })
  readonly property var light: ({ background: "#eff1f5", foreground: "#4c4f69", _accent: "#1e66f5", _urgent: "#d20f39" })
  property var values: null

  // The page <width> wide, with its text as big as <size>, once it stands.
  function look(width, size, what, then) {
    if (!values) values = Commons.Color.shellValues
    Object.assign(Commons.Color, size === 24 ? light : dark)
    Commons.Color.shellValues = Object.assign({}, values, { "font.base-size": String(size) })
    page.width = width
    waiter.stays(() => true, what, () => {
      same(cut(), [], "and fits it")
      waiter.when(() => pictures().every(picture => picture.status === Image.Ready), "its pictures are there", then)
    })
  }

  function picture(name, then) {
    paper.grabToImage(result => {
      same(result.saveToFile(shots + "/" + name + ".png"), true, "a picture of it")
      then()
    })
  }

  function next() {
    at++
    held.failure = ""
    page.entry = null
    if (at === scenes.length) {
      console.log("DONE")
      return Qt.quit()
    }
    const scene = scenes[at]
    page.width = 820
    page.entry = JSON.parse(list.text()).find(one => one.id === scene.page)
    if (scene.failure) {
      held.failedAt = page.sectionOf(all(page, item => item.label === "CPU")[0])
      held.failure = scene.failure
    }
    // Five backgrounds, and the theme whose own is among them.
    waiter.when(() => page.views.length === 1 && page.views[0] && (scene.page !== "appearance" || pictures().length === 6)
      && pictures().every(picture => picture.status === Image.Ready), scene.name + " is there", () => {
      look(479, 12, scene.name + " in the narrowest window", () => picture(scene.name + "-narrow",
        () => look(1700, 12, "in the widest",
          () => look(831, 24, "with big text on a small screen", () => picture(scene.name + "-big",
            () => look(820, 12, "and as it opens", () => picture(scene.name, next)))))))
    })
  }
}
