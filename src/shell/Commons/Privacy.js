.pragma library
.import "Pictures.js" as Pictures

// Which apps use the camera, the microphone and the screen now, from PipeWire's
// nodes and links as plain objects (Privacy.qml's) and nova-sessiond's lists of
// the apps that hold a camera's device and of those that are sent the screen.
//
// A node: { id, name, description, type, ready, props, muted }. A link:
// { source, target, active }: one to a paused stream is no use.

// Quickshell's PwNodeType flags.
var AUDIO = 1
var VIDEO = 2
var STREAM = 4
var SOURCE = 8

var KINDS = ["camera", "microphone", "screen"]

// What an app recording from this source uses: "camera" (v4l2 or libcamera),
// "screen" (Hyprland's portal: PipeWire 1.6 names its stream for the program,
// and xdph-streaming-N is what the stream says it carries), "microphone" or "".
function sourceKind(node) {
  if (!node) return ""
  var type = Number(node.type) || 0
  if (type & STREAM) return ""
  var props = node.props || {}
  var name = String(node.name || "")
  if ((type & VIDEO) && (type & SOURCE)) {
    var api = String(props["device.api"] || "")
    if (props["media.role"] === "Camera" || api === "v4l2" || api === "libcamera"
        || /^(v4l2|libcamera)_input\./.test(name))
      return "camera"
    if ([name, props["media.name"]].some(function (said) { return /^(xdph-streaming|xdg-desktop-portal)/.test(String(said || "")) }))
      return "screen"
    return ""
  }
  if ((type & AUDIO) && (type & SOURCE)) return "microphone"
  return ""
}

// Whether a node is an app's stream that records: not hardware, a level meter
// (stream.monitor) or a filter's input (node.passive).
function isRecorder(node) {
  if (!node || node.ready === false) return false
  var type = Number(node.type) || 0
  // A video stream is the one Quickshell has no type for.
  if (!(type & STREAM) && type !== 0) return false
  var props = node.props || {}
  if (props["stream.monitor"] === "true" || props["stream.monitor"] === true) return false
  if (props["node.passive"] === "true" || props["node.passive"] === true) return false
  var category = String(props["media.category"] || "")
  return category !== "Monitor" && category !== "Manager"
}

// The names to find its desktop entry by, the surest first: the Flatpak's id
// from the portal, then what the app says of itself.
function streamNames(node) {
  var props = node.props || {}
  var names = [props["pipewire.access.portal.app_id"], props["application.id"],
    props["application.process.binary"], props["application.icon-name"],
    props["application.name"], node.name]
  var out = []
  names.forEach(function (n) {
    var name = String(n || "").trim()
    if (name !== "" && out.indexOf(name) < 0) out.push(name)
  })
  return out
}

// A name in an icon theme only: a path may be a pipe.
function iconName(value) {
  var name = String(value || "").trim()
  return Pictures.isIconName(name) ? name : ""
}

// For each kind a list of { names, label, icon, entry, streams, muted }, one for
// each recording node, each app holding a camera's device ({ entry, command,
// pids }) and each share of the screen ({ name, entry, nodes }), whose own nodes
// it stands for. <muted>: its stream or the device it records from is.
function uses(nodes, links, holders, shares) {
  var byId = {}
  ;(nodes || []).forEach(function (node) { if (node) byId[node.id] = node })
  var out = { camera: [], microphone: [], screen: [] }
  var seen = {}
  var shareOf = {}
  ;(Array.isArray(shares) ? shares : []).forEach(function (share) {
    var entry = String(share.entry || "")
    var name = String(share.name || "")
    var use = { names: [entry, name].filter(String), label: name, icon: "", entry: entry, streams: [], muted: false }
    ;(Array.isArray(share.nodes) ? share.nodes : []).forEach(function (id) { shareOf[id] = use })
    out.screen.push(use)
  })
  ;(links || []).forEach(function (link) {
    if (!link || !link.active) return
    var kind = sourceKind(byId[link.source])
    var target = byId[link.target]
    if (kind === "" || !isRecorder(target)) return
    var share = kind === "screen" ? shareOf[link.source] : null
    if (share) {
      // A program from a terminal has no name but the one it gives here.
      if (share.names.length === 0) share.names = streamNames(target)
      return
    }
    var key = kind + ":" + target.id
    if (seen[key]) return
    seen[key] = true
    var props = target.props || {}
    out[kind].push({
      names: streamNames(target),
      label: String(props["application.name"] || target.description || target.name || ""),
      icon: iconName(props["application.icon-name"]),
      entry: "",
      streams: [target.id],
      muted: target.muted === true || byId[link.source].muted === true
    })
  })
  ;(Array.isArray(holders) ? holders : []).forEach(function (holder) {
    if (!holder || typeof holder !== "object") return
    var command = String(holder.command || "")
    var entry = String(holder.entry || "")
    if (command === "" && entry === "") return
    // By its entry's id, not by the program, which names itself.
    out.camera.push({ names: [entry, command].filter(String), label: entry ? idName(entry) : command, icon: "", entry: entry, streams: [], muted: false })
  })
  return out
}

// "Discord" for com.discordapp.Discord; anything else (python3.12) as it is.
function idName(id) {
  var text = String(id || "")
  return /^[A-Za-z][A-Za-z0-9_-]*(\.[A-Za-z0-9_-]+){2,}$/.test(text) ? text.slice(text.lastIndexOf(".") + 1) : text
}

// The desktop entry one of <names> names: by its id, its StartupWMClass, the last
// part of a reverse-DNS id, or its program. The first name that names one wins.
function findEntry(names, entries) {
  var list = entries || []
  for (var n = 0; n < names.length; n++) {
    var name = String(names[n] || "")
    var lower = name.toLowerCase()
    if (lower === "") continue
    var tests = [
      function (e) { return String(e.id || "") === name },
      function (e) { return String(e.id || "").toLowerCase() === lower },
      function (e) { return String(e.startupClass || "").toLowerCase() === lower },
      function (e) { var id = String(e.id || "").toLowerCase(); return id.slice(id.lastIndexOf(".") + 1) === lower && id.indexOf(".") >= 0 },
      function (e) {
        var command = e.command && e.command.length ? String(e.command[0]) : ""
        return command !== "" && command.slice(command.lastIndexOf("/") + 1).toLowerCase() === lower
      }
    ]
    for (var t = 0; t < tests.length; t++) {
      for (var i = 0; i < list.length; i++) {
        if (list[i] && tests[t](list[i])) return list[i]
      }
    }
  }
  return null
}

// Whether uses() found anybody.
function any(found) {
  return KINDS.some(function (kind) { return found[kind].length > 0 })
}

// uses() with each named by its app, { key, name, icon, entry, streams, muted }:
// one row an app, muted when all its streams are.
function named(found, entries) {
  var out = { camera: [], microphone: [], screen: [] }
  KINDS.forEach(function (kind) {
    ;((found || {})[kind] || []).forEach(function (use) {
      var entry = findEntry(use.entry ? [use.entry] : use.names, entries)
      var name = entry ? String(entry.name || idName(entry.id)) : (use.label || use.names[0] || "An app")
      var key = entry ? "entry:" + entry.id : "name:" + name
      var row = out[kind].find(function (r) { return r.key === key })
      if (row) {
        row.streams = row.streams.concat(use.streams)
        row.muted = row.muted && use.muted
        return
      }
      out[kind].push({
        key: key,
        name: name,
        icon: entry ? String(entry.icon || "") : use.icon,
        entry: entry ? String(entry.id || "") : "",
        streams: use.streams.slice(),
        muted: use.muted
      })
    })
  })
  return out
}

// "Firefox", "Firefox and Discord", "Firefox, Discord and Zoom".
function list(names) {
  if (names.length <= 1) return names.join("")
  return names.slice(0, -1).join(", ") + " and " + names[names.length - 1]
}

function title(kind) {
  return ({ camera: "Camera", microphone: "Microphone", screen: "Screen sharing" })[kind] || ""
}

// "Firefox and Discord (muted)".
function names(rows) {
  return list((rows || []).map(function (r) { return r.name + (r.muted ? " (muted)" : "") }))
}

function status(rows) {
  if (!rows || rows.length === 0) return "Not in use"
  return "In use now by " + names(rows)
}

// The bar's tooltip, a line for each kind in use.
function tip(using) {
  return KINDS.filter(function (kind) { return ((using || {})[kind] || []).length > 0 })
    .map(function (kind) { return title(kind) + ": " + names(using[kind]) })
    .join("\n")
}

// <recent>, rows of { kind, key, name, icon, until }, with who <before> names
// and <now> no longer does put first, as of <at>: one row for each app and
// kind, fifty at most.
function stopped(recent, before, now, at) {
  var gone = []
  KINDS.forEach(function (kind) {
    before[kind].forEach(function (row) {
      if (now[kind].some(function (one) { return one.key === row.key })) return
      gone.push({ kind: kind, key: row.key, name: row.name, icon: row.icon, until: at })
    })
  })
  if (gone.length === 0) return recent
  return gone.concat(recent.filter(function (old) {
    return !gone.some(function (one) { return one.kind === old.kind && one.key === old.key })
  })).slice(0, 50)
}

// Whether a link may be a use by its ends' types alone: such ends are bound, to
// learn whether data flows and what records.
function mayRecord(source, target) {
  if (!source || !target) return false
  var type = Number(source.type) || 0
  var targetType = Number(target.type) || 0
  return !(type & STREAM) && !!(type & SOURCE) && (!!(targetType & STREAM) || targetType === 0)
}

// The rows of nova-sessiond's camera or shares file; [] for anything else.
function fromFile(text) {
  try {
    var parsed = JSON.parse(String(text || ""))
    return Array.isArray(parsed) ? parsed.filter(function (h) { return h && typeof h === "object" }) : []
  } catch (e) {
    return []
  }
}
