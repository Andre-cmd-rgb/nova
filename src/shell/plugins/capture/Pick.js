.pragma library

// The screen picker's rules, apart from its windows: what is offered, what is
// under the pointer, what is drawn, where the keys go, and which pixels of
// which screen that is. A region is { x, y, w, h } in Hyprland's logical
// pixels, across every screen; a screen is a region with its name, its ratio,
// how many of its own pixels one of those is (1.6, say), and the number of its
// still.

function read(text) {
  try {
    const list = JSON.parse(text)
    return Array.isArray(list) ? list : []
  } catch (e) {
    return []
  }
}

// The windows to be seen on every screen, the topmost first, as
// `hyprctl monitors -j` and `hyprctl clients -j` tell them: those of each
// screen's workspace and of a special one open over it. Over a full-screen
// window there is only what is pinned.
function windows(monitors, clients) {
  const open = {}, over = {}
  for (const m of read(monitors)) {
    if (m.activeWorkspace) open[m.activeWorkspace.id] = true
    if (m.specialWorkspace && m.specialWorkspace.id) over[m.specialWorkspace.id] = true
  }
  const found = []
  for (const c of read(clients)) {
    const space = c.workspace ? c.workspace.id : 0
    if (c.mapped === false || c.hidden || !(open[space] || over[space] || c.pinned)) continue
    if (!Array.isArray(c.at) || !Array.isArray(c.size) || !(c.size[0] > 0 && c.size[1] > 0)) continue
    found.push({
      x: c.at[0], y: c.at[1], w: c.size[0], h: c.size[1], name: String(c.title || c.class || ""),
      depth: over[space] ? 0 : c.pinned ? 1 : c.fullscreen ? 2 : c.floating ? 3 : 4, used: c.focusHistoryID || 0
    })
  }
  return found.sort((a, b) => a.depth - b.depth || a.used - b.used)
}

function contains(r, x, y) {
  return x >= r.x && x < r.x + r.w && y >= r.y && y < r.y + r.h
}

// The first of <regions> the point is in, or null.
function under(x, y, regions) {
  return regions.find(r => contains(r, x, y)) || null
}

function same(a, b) {
  return !!a && !!b && a.x === b.x && a.y === b.y && a.w === b.w && a.h === b.h
}

// The part of <r> on <screen>, or null.
function clip(r, screen) {
  if (!r || !screen) return null
  const x = Math.max(r.x, screen.x), y = Math.max(r.y, screen.y)
  const right = Math.min(r.x + r.w, screen.x + screen.w), bottom = Math.min(r.y + r.h, screen.y + screen.h)
  return right > x && bottom > y ? { x: x, y: y, w: right - x, h: bottom - y } : null
}

// The smallest region every one of <regions> is in.
function around(regions) {
  const x = Math.min(...regions.map(r => r.x)), y = Math.min(...regions.map(r => r.y))
  return { x: x, y: y, w: Math.max(...regions.map(r => r.x + r.w)) - x, h: Math.max(...regions.map(r => r.y + r.h)) - y }
}

function drawn(from, to) {
  return { x: Math.min(from.x, to.x), y: Math.min(from.y, to.y), w: Math.abs(to.x - from.x), h: Math.abs(to.y - from.y) }
}

// A press and a release this near are a click, not a region.
function isClick(from, to) {
  return Math.abs(to.x - from.x) < 4 && Math.abs(to.y - from.y) < 4
}

// A pointer at the last pixel of a screen means its edge, which it cannot
// reach.
function reach(x, y, screen) {
  return {
    x: x >= screen.x + screen.w - 1 && x < screen.x + screen.w ? screen.x + screen.w : x,
    y: y >= screen.y + screen.h - 1 && y < screen.y + screen.h ? screen.y + screen.h : y
  }
}

// ---- pixels -------------------------------------------------------------------

// The part of <r> on <screen> in that screen's own pixels, from its corner,
// or null.
function pixels(r, screen) {
  const part = clip(r, screen)
  if (!part) return null
  const at = v => Math.round(v * screen.ratio)
  const x = at(part.x - screen.x), y = at(part.y - screen.y)
  const w = at(part.x + part.w - screen.x) - x, h = at(part.y + part.h - screen.y) - y
  return w > 0 && h > 0 ? { x: x, y: y, w: w, h: h } : null
}

// "X,Y WxH", in whole pixels.
function format(r) {
  const x = Math.round(r.x), y = Math.round(r.y)
  return x + "," + y + " " + (Math.round(r.x + r.w) - x) + "x" + (Math.round(r.y + r.h) - y)
}

// What a command is told of <r>, or null off every screen: its size in
// pixels, those of the finest screen it is on; the screen most of it is on and
// where, in <logical> pixels, "" for the whole of it; and its <parts>, one a screen,
// each its still, where it is in that, how much wider and higher it is made,
// and where in the picture it goes.
function target(r, screens) {
  const on = screens.filter(s => pixels(r, s))
  if (on.length === 0) return null
  // Every part's edges are on the finest screen's own pixels, so that two
  // parts that meet on the desktop meet in the picture.
  const finest = on.reduce((a, b) => b.ratio > a.ratio ? b : a)
  const placed = part => {
    const at = v => Math.round(v * finest.ratio)
    const x = at(part.x - finest.x), y = at(part.y - finest.y)
    return { x: x, y: y, w: at(part.x + part.w - finest.x) - x, h: at(part.y + part.h - finest.y) - y }
  }
  const all = placed(clip(r, around(on)))
  const parts = on.map(s => {
    const p = pixels(r, s), to = placed(clip(r, s))
    return [s.still, p.x, p.y, p.w, p.h, to.w / p.w, to.h / p.h, to.x - all.x, to.y - all.y]
  }).filter(part => part[5] > 0 && part[6] > 0)
  const seen = s => clip(r, s).w * clip(r, s).h
  const most = on.reduce((a, b) => seen(b) > seen(a) ? b : a)
  return {
    w: all.w,
    h: all.h,
    screen: most.name,
    logical: same(pixels(r, most), pixels(most, most)) ? "" : format(clip(r, most)),
    parts: parts
  }
}

// ---- the keys -------------------------------------------------------------------

// Whether some of <r> is not covered by the windows over it: one of a few
// points across it is its own.
function uncovered(r, windows) {
  for (let i = 1; i < 12; i++)
    for (let j = 1; j < 12; j++)
      if (under(r.x + r.w * i / 12, r.y + r.h * j / 12, windows) === r) return true
  return false
}

// The window the highlight goes to from <current> (a window, or null), <from>
// the pointer: "next" and "prev" go round them in reading order; "left",
// "right", "up" and "down" to the nearest whose middle is that way, a step
// aside counting double. Null where there is none.
function step(windows, current, from, way) {
  const order = windows.filter(r => uncovered(r, windows)).sort((a, b) => a.y - b.y || a.x - b.x)
  if (order.length === 0) return null
  const at = order.findIndex(r => same(r, current))
  if (way === "next") return order[(at + 1) % order.length]
  if (way === "prev") return order[((at < 0 ? 0 : at) - 1 + order.length) % order.length]
  const along = { left: [-1, 0], right: [1, 0], up: [0, -1], down: [0, 1] }[way]
  const start = at < 0 ? from : { x: current.x + current.w / 2, y: current.y + current.h / 2 }
  let best = null, least = Infinity
  for (const r of order) {
    const dx = r.x + r.w / 2 - start.x, dy = r.y + r.h / 2 - start.y
    const ahead = along[0] * dx + along[1] * dy, aside = Math.abs(along[1] * dx) + Math.abs(along[0] * dy)
    if (ahead <= 0 || ahead + 2 * aside >= least) continue
    least = ahead + 2 * aside
    best = r
  }
  return best
}
