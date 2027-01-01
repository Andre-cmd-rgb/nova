.pragma library

// The display menu's rules, apart from its items: the displays Hyprland tells
// of, the scales it will take for one, and the call that turns one off.

// `hyprctl monitors all -j`, as { name, label, enabled, focused, width,
// height, scale }; anything but a list is none.
function readDisplays(json) {
  var list
  try {
    list = JSON.parse(json)
  } catch (e) {
    return []
  }
  return (Array.isArray(list) ? list : []).filter(display => display && display.name).map(display => ({
    name: display.name,
    label: /^(eDP|LVDS|DSI)-/.test(display.name) ? "Built-in display" : String(display.model || "").trim() || display.name,
    enabled: !display.disabled,
    focused: !!display.focused,
    width: display.width || 0,
    height: display.height || 0,
    scale: scaleText(display.scale)
  }))
}

// The icon of one display, and of two or more.
function screensIcon(count) {
  return count > 1 ? "󰍺" : "󰍹"
}

// A scale as the panel writes it, to two places at most ("1.25", "2");
// empty for anything not a number.
function scaleText(scale) {
  const value = scale ? parseFloat(String(scale)) : NaN
  return isFinite(value) ? String(Math.round(value * 100) / 100) : ""
}

// The greatest whole number that divides both, by Euclid's steps.
function gcd(a, b) {
  return b ? gcd(b, a % b) : a
}

// The scale Hyprland gives a <width> by <height> mode when <scale> is asked
// for. It counts in 120ths and takes only a scale that divides both sides
// into whole pixels, so the nearest such one at or above the one asked
// for. Empty when any of the three is not a number above 0.
function snapScale(scale, width, height) {
  var s = Number(scale)
  var w = Number(width)
  var h = Number(height)
  if (!(isFinite(s) && isFinite(w) && isFinite(h) && s > 0 && w > 0 && h > 0)) return ""
  var whole = gcd(Math.round(w * 120), Math.round(h * 120))
  var units = Math.min(Math.round(s * 120), whole)
  while (whole % units !== 0) units++
  return scaleText(units / 120)
}

// The presets that leave a display of <width> by <height> room to work in,
// as Settings → Displays offers them (nova-monitor): 1 always, above it only
// those whose scale, as the display takes it, keeps 720 logical lines or
// more. All of them when the size is not known.
function roomyScales(presets, width, height) {
  const lines = Math.min(Number(width), Number(height))
  if (!(lines > 0)) return presets
  return presets.filter(preset => {
    const given = Number(snapScale(preset, width, height))
    return Number(preset) === 1 || (given > 0 && lines / given >= 720)
  })
}

// <presets> as a display of <width> by <height> takes them: each scale it
// ends up at once, by the preset closest to it, in the presets' order.
function scalesFor(presets, width, height) {
  if (Number(width) <= 0 || Number(height) <= 0) return presets
  const closest = new Map()
  presets.forEach((preset, index) => {
    const asked = Number(preset)
    const given = Number(snapScale(asked, width, height))
    if (!isFinite(asked) || !isFinite(given)) return
    const off = Math.abs(asked - given)
    const key = scaleText(given)
    if (!closest.has(key) || off < closest.get(key).off) closest.set(key, { value: String(preset), index, off })
  })
  return Array.from(closest.values()).sort((one, other) => one.index - other.index).map(pick => pick.value)
}

// Which of <scales> the display is at: of those that land on <current>,
// the closest; -1 for none.
function scaleIndex(scales, current, width, height) {
  const now = Number(current)
  const lands = scale => snapScale(scale, width, height) === scaleText(now)
  return isFinite(now) ? nearestIndex(scales, scale => lands(scale) ? Math.abs(Number(scale) - now) : NaN, -1) : -1
}

// The index of the item of <list> nearest by <offOf>, the first on a tie;
// an item it gives NaN for is not in the running, and <none> is for none.
function nearestIndex(list, offOf, none) {
  return list.reduce((best, item, index) => {
    const off = offOf(item)
    return off < best.off ? { index, off } : best
  }, { index: none, off: Infinity }).index
}

// The index of the stop in <stops> nearest <px>, the first on a tie; the
// first for none.
function nearestStop(stops, px) {
  return nearestIndex(stops, stop => Math.abs(stop - px), 0)
}

// What hyprctl eval takes to turn the display <name> off (<on>, it is on
// now) or back on: Nova's switch (data/hypr/displays.lua), off by a rule for
// that display alone, by its make, model and serial, so a display plugged
// into its port later is not off too, and back on as its own rules have it,
// at its best refresh and scale; a plain rule where Nova's config is not
// loaded.
function displayCall(name, on) {
  var output = '"' + name.replace(/[\\"]/g, "\\$&") + '"'
  var plain = on
    ? 'hl.monitor({ output = ' + output + ', disabled = true })'
    : 'hl.monitor({ output = ' + output + ', disabled = false, mode = "preferred", position = "auto", scale = "auto" })'
  return 'if nova and nova.displays and nova.displays.switch then nova.displays.switch(' + output + ', ' +
    (on ? 'false' : 'true') + ') else ' + plain + ' end'
}
