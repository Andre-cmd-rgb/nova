.pragma library

// The welcome's pages, in order.
var pages = ["look", "keys", "done"]

// The keys it teaches, by their ids in data/hypr/keys.
var keys = [
  { id: "nova-menu", label: "Find anything", detail: "Apps, settings, a sum" },
  { id: "terminal", label: "Open a terminal", detail: "Windows share the screen by themselves" },
  { id: "float-or-tile", label: "Float a window", detail: "Press it again to put it back" },
  { id: "close-window", label: "Close a window", detail: "The one you are in" },
  { id: "lock-screen", label: "Lock the screen", detail: "Your password brings you back" }
]

// What each id's keys are called, until nova-shortcuts says what they are now.
var usual = {
  "nova-menu": ["Super", "Space"], "terminal": ["Super", "Return"], "float-or-tile": ["Super", "T"],
  "close-window": ["Super", "W"], "lock-screen": ["Super", "Ctrl", "L"],
  "search-shortcuts": ["Super", "K"], "system-menu": ["Super", "Esc"]
}

// The caps of each of those ids, from the answer of nova-shortcuts --json.
// One turned off, or no answer, leaves the usual ones.
function caps(text) {
  var found = Object.assign({}, usual)
  try {
    JSON.parse(text).shortcuts.forEach(function (s) {
      if (usual[s.id] && s.state !== "off" && s.caps.length > 0) found[s.id] = s.caps
    })
  } catch (e) {
    // The usual ones.
  }
  return found
}

// As data/hypr/rules.lua tags them, and the other desktops' own.
var terminals = /^(alacritty|kitty|com\.mitchellh\.ghostty|foot|org\.codeberg\.dnkl\.foot|(org\.wezfurlong\.)?wezterm|org\.nova\..*|org\.kde\.konsole|org\.gnome\.(console|terminal|ptyxis))$/i

// The key whose work an event of Hyprland's is, by its id, or "".
function tried(event, data) {
  data = String(data)
  switch (event) {
  case "openlayer": return data === "nova-menu" ? "nova-menu" : ""
  case "openwindow": return terminals.test(data.split(",")[2] || "") ? "terminal" : ""
  case "changefloatingmode": return "float-or-tile"
  case "closewindow": return "close-window"
  }
  return ""
}

// A theme's name as people write it: "Catppuccin Latte", "Rosé Pine".
function title(name) {
  return String(name).replace("rose-pine", "rosé-pine").split("-").map(function (word) { return word.charAt(0).toUpperCase() + word.slice(1) }).join(" ")
}

// The picture of a theme's own wallpaper, <theme>.jpg, among the backgrounds
// (Commons/Backgrounds.qml), or "".
function picture(rows, theme) {
  for (var i = 0; i < rows.length; i++)
    if (rows[i].nova && String(rows[i].path).split("/").pop().replace(/\.[^.]*$/, "") === theme) return rows[i].tile
  return ""
}

// How many of <count> tiles go across <width>, each at least <least> wide:
// four at the most, and no gap in the last row.
function across(width, least, gap, count) {
  for (var n = Math.min(4, Math.floor((width + gap) / (least + gap))); n > 1; n--)
    if (count % n === 0) return n
  return 1
}

// The screen of a monitor of Hyprland's, or the first while there is none.
function screen(screens, monitor) {
  return screens.find(function (one) { return monitor && one.name === monitor.name }) || screens[0]
}

// The other desktops' names as a sentence has them: "KDE Plasma and GNOME".
function listed(names) {
  return names.length < 2 ? names.join("") : names.slice(0, -1).join(", ") + " and " + names[names.length - 1]
}

// The wordmark's pixels from its text (theme/wordmark/nova.txt: two pixel
// rows to a line, ▀ the upper, ▄ the lower, █ both), as runs along each row:
// { columns, rows, runs: [{ x, y, length, spark }] }. The spark is the star
// right of where the letters end on the bottom row.
function wordmark(text) {
  var rows = []
  String(text || "").split("\n").forEach(function (line) {
    rows.push(Array.from(line, function (c) { return c === "▀" || c === "█" }),
      Array.from(line, function (c) { return c === "▄" || c === "█" }))
  })
  while (rows.length > 0 && rows[rows.length - 1].indexOf(true) < 0) rows.pop()
  var edge = rows.length > 0 ? rows[rows.length - 1].lastIndexOf(true) : 0
  var columns = 0, runs = []
  rows.forEach(function (row, y) {
    columns = Math.max(columns, row.lastIndexOf(true) + 1)
    row.forEach(function (on, x) {
      var last = runs[runs.length - 1]
      if (!on) return
      if (last && last.y === y && last.x + last.length === x) last.length++
      else runs.push({ x: x, y: y, length: 1, spark: x > edge })
    })
  })
  return { columns: columns, rows: rows.length, runs: runs }
}
