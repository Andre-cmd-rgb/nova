// platform: wayland
// stub: bin/nova-theme record
// warns: Module path contains invalid characters for a module name
import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "lib"
import "plugins/background"
import "plugins/image-picker" as Picker

// The desktop on a 1920x1200 screen, and the picture picker over it with
// Nova's wallpapers, in a dark and a light theme: every slice shown has its
// picture. What they look like is kept for whoever looks at CI's pictures.
ShellRoot {
  id: test

  readonly property string nova: Quickshell.env("TEST_PLUGINS") + "/../.."
  readonly property var designs: ["", "+folds", "+horizon", "+rings", "+reeds", "+ridges"]
  property var themes: ["catppuccin", "flexoki-light"]

  function check(ok, what) { console.log((ok ? "ok   " : "FAIL ") + what) }

  Waiter {
    id: waiter
    seconds: 20
  }

  AnimationClock { }

  Background {
    id: background
  }

  Picker.ImagePicker {
    id: picker
    shell: ({ serviceFor: () => null })
  }

  FileView {
    id: colors
    blockAllReads: true
  }

  Process {
    id: shell
    property var then: null
    function run(script, then) {
      shell.then = then
      command = ["sh", "-c", script]
      running = true
    }
    onExited: then()
  }

  function images(item) {
    const own = item.sourceSize !== undefined && item.fillMode !== undefined ? [item] : []
    return Array.from(item.children).reduce((all, child) => all.concat(images(child)), own)
  }

  function shot(name, then) {
    shell.run("mkdir -p /tmp/nova-shots/look && sleep 0.5 && grim /tmp/nova-shots/look/" + name + ".png", then)
  }

  Component.onCompleted: {
    BootLock.pending = false
    shell.run("swaymsg output HEADLESS-1 resolution 1920x1200 >/dev/null", () =>
      waiter.when(() => Quickshell.screens[0].width === 1920, "a 1920x1200 screen", look))
  }

  function look() {
    if (themes.length === 0) {
      shell.run("swaymsg output HEADLESS-1 resolution 1280x720 >/dev/null", () => {
        console.log("DONE")
        Qt.quit()
      })
      return
    }
    const theme = themes[0]
    themes = themes.slice(1)
    colors.path = nova + "/themes/" + theme + "/colors.toml"
    Commons.Color.loadColors(colors.text())
    picker.adaptive = "auto"
    const wallpapers = [].concat(...[theme, "nord", "gruvbox"].map(name => designs.map(design => nova + "/wallpapers/" + name + design + ".jpg")))
    const swatch = { ground: String(Commons.Color.background), ink: String(Commons.Color.foreground),
      hues: ["accent", "red", "orange", "yellow", "green", "cyan", "blue", "magenta"].map(hue => String(Commons.Color.hue(hue))) }
    picker.given = wallpapers.reduce((given, path) => Object.assign(given, { [path]: swatch }), {})
    background.bring(wallpapers[1], {})
    const desktop = background.desktops.instances[0]
    waiter.when(() => String(desktop.shown) === String(background.picture) && !desktop.fading && !desktop.needed, theme + ": the desktop at rest", () =>
      shot("desktop-" + theme, () => pick(theme, wallpapers)))
  }

  function pick(theme, wallpapers) {
    picker.start("", wallpapers.join("\n"), wallpapers[7], "", "", false, false)
    const surface = Array.from(picker.data).find(part => part && part.contentItem !== undefined)
    waiter.when(() => {
      const list = images(surface.contentItem)
      return surface.width === 1920 && list.length >= 8 && list.every(image => image.status === Image.Ready)
    }, theme + ": every slice has its picture", () => {
      check(true, theme + ": every slice has its picture")
      shot("picker-" + theme, () => {
        picker.close()
        look()
      })
    })
  }
}
