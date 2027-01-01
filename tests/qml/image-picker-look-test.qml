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
// picture; on a small screen with twice the text, no words over others; and at
// 125% and 150% the card under them is on whole pixels, with its buttons. What
// they look like is kept for whoever looks at CI's pictures.
ShellRoot {
  id: test

  readonly property string nova: Quickshell.env("TEST_PLUGINS") + "/../.."
  readonly property var designs: ["", "+folds", "+horizon", "+reeds"]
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
    shell.run("swaymsg output HEADLESS-1 resolution 1920x1200 >/dev/null", () =>
      waiter.when(() => Quickshell.screens[0].width === 1920, "a 1920x1200 screen", look))
  }

  function look() {
    if (themes.length === 0) return large()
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

  // Words and buttons: what has a text and shows it.
  function texts(item) {
    if (!item.visible) return []
    const own = item.text && item.font && item.paintedWidth > 0 ? [item] : []
    return Array.from(item.children).reduce((all, child) => all.concat(texts(child)), own)
  }

  function large() {
    Commons.Color._loadUserShell("[font]\nbase-size = 24\n")
    shell.run("swaymsg output HEADLESS-1 resolution 1280x800 >/dev/null", () => {
      const pictures = designs.map(design => nova + "/wallpapers/nord" + design + ".jpg")
      const surface = Array.from(picker.data).find(part => part && part.contentItem !== undefined)
      waiter.when(() => Style.fontBaseSize === 24, "twice the text", () => {
        picker.start("", pictures.map(path => path + "\t" + path + "\tHoliday Pictures").join("\n"), pictures[2], "", "", false, false)
        waiter.when(() => surface.width === 1280 && texts(surface.contentItem).length >= 4
          && images(surface.contentItem).some(image => image.status === Image.Ready), "the picker with twice the text", () => {
          const boxes = texts(surface.contentItem).map(text => text.mapToItem(surface.contentItem, 0, 0, text.width, text.height))
          check(boxes.every((one, i) => one.x >= 0 && one.x + one.width <= 1280 && one.y + one.height <= 800
            && boxes.every((other, j) => i === j || one.x >= other.x + other.width || other.x >= one.x + one.width
              || one.y >= other.y + other.height || other.y >= one.y + one.height)),
            "with twice the text on a small screen, no words over others: " + boxes.map(box => [box.x, box.y, box.width, box.height].map(Math.round)).join("  "))
          shot("picker-200", fraction)
        })
      })
    })
  }

  // <item>'s card, and its buttons.
  function faces(item) {
    if (!item.visible) return []
    if (item.edgeState !== undefined) return [item]
    return Array.from(item.children).reduce((all, child) => all.concat(faces(child)), item.frame !== undefined ? [item] : [])
  }

  function fraction() {
    picker.close()
    Commons.Color._loadUserShell("[font]\nbase-size = 12\n")
    waiter.when(() => Style.fontBaseSize === 12, "the text as it was", () => sharp([1.25, 1.5]))
  }

  function sharp([scale, ...others]) {
    shell.run("swaymsg output HEADLESS-1 resolution 1920x1200 scale " + scale + " >/dev/null", () => {
      const pictures = designs.map(design => nova + "/wallpapers/nord" + design + ".jpg")
      const surface = Array.from(picker.data).find(part => part && part.contentItem !== undefined)
      const what = "at " + scale + " the card and its buttons are on whole pixels"
      picker.start("", pictures.map(path => path + "\t" + path + "\tHoliday Pictures").join("\n"), pictures[2], "", "", false, false)
      waiter.when(() => {
        if (surface.width !== 1920 / scale || surface.devicePixelRatio !== scale) return false
        const found = faces(surface.contentItem)
        const off = found.find(face => {
          const at = face.mapToItem(null, 0, 0)
          return [at.x, at.y, at.x + face.width, at.y + face.height].some(side => Math.abs(side * scale - Math.round(side * scale)) > 0.02)
        })
        if (off) throw new Error((off.text || "the card") + " at " + off.mapToItem(null, 0, 0) + ", " + off.width + " by " + off.height)
        return found.length >= 2
      }, what, () => {
        check(true, what)
        picker.close()
        if (others.length > 0) return sharp(others)
        shell.run("swaymsg output HEADLESS-1 resolution 1280x720 scale 1 >/dev/null", () => {
          console.log("DONE")
          Qt.quit()
        })
      })
    })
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
