pragma Singleton
import QtQuick
import qs.Commons as Commons
import "ColorText.js" as ColorText

// Borders, as specs that Ui/BorderSurface draws: { color, widths: { top,
// right, bottom, left }, gradient: { colors, angle, enabled } }, the same
// width on every side.
//
// A surface's border is <token> in its section of shell.toml: a colour, a
// gradient as Hyprland writes one ("<colour> <colour> ... <n>deg"), or the
// name of another key ("borders.focused"); <token>-alpha is its opacity.
QtObject {
  function _spec(colors, angle, width) {
    const px = Math.max(0, Number(width) || 0)
    return {
      color: colors[0] ?? "transparent",
      widths: { top: px, right: px, bottom: px, left: px },
      gradient: { colors: colors, angle: angle, enabled: colors.length > 1 }
    }
  }

  function flat(color, width) { return _spec([color || "transparent"], 0, width) }
  function none() { return flat(null, 0) }

  function top(spec) { return spec?.widths?.top ?? 0 }
  function right(spec) { return top(spec) }
  function bottom(spec) { return top(spec) }
  function left(spec) { return top(spec) }

  function surfaceSpec(section, token, fallback, width, alphaKey) {
    const words = Commons.Color.valueOf(section + "." + token).split(/\s+/).filter(word => word !== "")
    const given = words.filter(word => !ColorText.isAngle(word))
    if (!given.length) return flat(fallback, width)
    const alpha = Commons.Color.alphaOf(section, alphaKey || token + "-alpha", 1)
    const colors = given.map(word => {
      const color = Commons.Color.named(word, fallback)
      return Util.alpha(color, color.a * alpha)
    })
    return _spec(colors, parseFloat(words.find(ColorText.isAngle)) || 0, width)
  }

  // A popup's: the theme's, or a plain one in a colour of its own.
  function popupSpec(color, width) {
    if (!Qt.colorEqual(color, Commons.Color.popups.border)) return flat(color, width)
    return surfaceSpec("popups", "border", color, width)
  }

  // ---------------------------------------------------------------- controls

  // The keyboard's place is a ring in the accent, which no other state has.
  function edge(state, ink) {
    if (state === "focus") return Commons.Color.accent
    return Util.alpha(ink || Commons.Color.foreground, state === "hover-cursor" ? 0.45 : 0.3)
  }

  function controlSpec(state, ink) {
    if (state === "selected" || state === "") return none()
    return flat(edge(state, ink), state === "focus" ? Style.focusBorderWidth : Style.normalBorderWidth)
  }
}
