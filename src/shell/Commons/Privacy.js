.pragma library
.import "Pictures.js" as Pictures

// Which apps use the camera, the microphone and the screen now, worked out
// apart from Qt so that the tests reach it: Privacy.qml hands it PipeWire's
// nodes and links as plain objects, and nova-sessiond's list of the apps that
// hold a camera's device ($XDG_RUNTIME_DIR/nova/camera, camera.rs).
//
// A node: { id, name, description, type, ready, props, muted }, <type>
// Quickshell's PwNodeType flags, <ready> whether it is bound, <props> its
// properties once it is ({} before), <muted> whether its audio is muted. A
// link: { source, target, active }, the ids of the nodes it joins and
// whether data flows through it now (PwLinkState.Active): a link to a
// stream that is paused, or to a filter with nothing recording from it, is
// no use.

// Quickshell's PwNodeType flags.
var AUDIO = 1
var VIDEO = 2
var STREAM = 4
var SOURCE = 8
var SINK = 16

var KINDS = ["camera", "microphone", "screen"]

// What a source node is a use of when an app records from it: "camera", a
// camera's (v4l2 or libcamera, through WirePlumber); "screen", a screen
// shared through the desktop portal (xdg-desktop-portal-hyprland's
// xdph-streaming-N); "microphone", a source of sound (a microphone, a
// headset's, a filter in front of one); else "".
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
    if (/^xdph-streaming/.test(name) || /xdg-desktop-portal/.test(String(props["application.name"] || "")))
      return "screen"
    return ""
  }
  if ((type & AUDIO) && (type & SOURCE)) return "microphone"
  return ""
}

// Whether a node fed by a source is an app's stream that records, not a part
// of the sound system (and bound, so that its properties say which): a
// hardware node (a microphone played back on the speakers) is not, nor a
// level meter (stream.monitor, as Quickshell's own and pavucontrol's are),
// nor a filter's input, which runs only while something records from the
// filter (node.passive).
function isRecorder(node) {
  if (!node || node.ready === false) return false
  var type = Number(node.type) || 0
  // Quickshell has no type for a video stream (Stream/Input/Video): it is
  // the one untyped.
  if (!(type & STREAM) && type !== 0) return false
  var props = node.props || {}
  if (props["stream.monitor"] === "true" || props["stream.monitor"] === true) return false
  if (props["node.passive"] === "true" || props["node.passive"] === true) return false
  var category = String(props["media.category"] || "")
  return category !== "Monitor" && category !== "Manager"
}

// The names an app's stream may go by, for finding its desktop entry, the
// surest first: the Flatpak's id the portal gives it (which an app in the
// sandbox cannot change), then what the app says of itself: its id, its
// program, its icon's name, its name, the node's name.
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

// An icon's name a stream gives, as an icon theme names its icons
// (Pictures.isIconName); "" for anything else. A path or a URL is none: the
// app names the file, which may be a pipe that would stall every picture
// the shell loads.
function iconName(value) {
  var name = String(value || "").trim()
  return Pictures.isIconName(name) ? name : ""
}

// Who uses each kind now, before their names are looked up: for each kind a
// list of { names, label, icon, entry, streams, muted }, one for each node
// that records from a source of that kind (its stream's ids in <streams>;
// <muted> whether it records silence, its stream muted or the device it
// records from: the bar's click, a mic-mute key), and one for each app
// nova-sessiond says holds a camera's device (<holders>: [{ entry, command,
// pids }]).
function uses(nodes, links, holders) {
  var byId = {}
  ;(nodes || []).forEach(function (node) { if (node) byId[node.id] = node })
  var out = { camera: [], microphone: [], screen: [] }
  var seen = {}
  ;(links || []).forEach(function (link) {
    if (!link || !link.active) return
    var kind = sourceKind(byId[link.source])
    var target = byId[link.target]
    if (kind === "" || !isRecorder(target)) return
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
    // Named by its entry's id where it has one (a Flatpak's, by its
    // sandbox), not by the program, which names itself.
    out.camera.push({ names: [entry, command].filter(String), label: entry ? idName(entry) : command, icon: "", entry: entry, streams: [], muted: false })
  })
  return out
}

// What to call an app known by its id alone, as a Flatpak's is
// (com.discordapp.Discord): its last part, "Discord", for its row's name and
// letter. Anything else, a program's name too (python3.12), as it is.
function idName(id) {
  var text = String(id || "")
  return /^[A-Za-z][A-Za-z0-9_-]*(\.[A-Za-z0-9_-]+){2,}$/.test(text) ? text.slice(text.lastIndexOf(".") + 1) : text
}

// The desktop entry among <entries> (DesktopEntries' own, or a test's plain
// objects with id, name, icon, startupClass, command) that one of <names>
// names: by its id, as it is or in small letters; by its StartupWMClass; by
// the last part of a reverse-DNS id (org.gnome.Snapshot for snapshot); by its
// program. The first name that names one wins.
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

// <found> (uses()) with each named by its app: { key, name, icon, entry,
// streams, muted } in a list for each kind, one row for each app (two
// streams of one app are one row, muted when all its streams are), in the
// order they came. An app with no entry is named as its stream or program
// names itself.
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

// The plain words for a kind: "Camera", "Microphone", "Screen Sharing".
function title(kind) {
  return ({ camera: "Camera", microphone: "Microphone", screen: "Screen Sharing" })[kind] || ""
}

// The apps of <rows> by name, a muted recording said so: "Firefox and
// Discord (muted)".
function names(rows) {
  return list((rows || []).map(function (r) { return r.name + (r.muted ? " (muted)" : "") }))
}

// What a kind's row says: "In use now by Firefox", or "Not in use". A muted
// recording says so: "In use now by Discord (muted)".
function status(rows) {
  if (!rows || rows.length === 0) return "Not in use"
  return "In use now by " + names(rows)
}

// The bar's tooltip: each kind in use on a line of its own,
// "Camera: Firefox".
function tip(using) {
  return KINDS.filter(function (kind) { return ((using || {})[kind] || []).length > 0 })
    .map(function (kind) { return title(kind) + ": " + names(using[kind]) })
    .join("\n")
}

// Whether a link from <source> to <target> may be a use, by what is known of
// the two before they are bound (their types): from a source that is no
// stream to a stream, or to a node with no type (a video stream). Such links
// and the nodes at their ends are bound, to learn whether data flows and
// what records.
function mayRecord(source, target) {
  if (!source || !target) return false
  var type = Number(source.type) || 0
  var targetType = Number(target.type) || 0
  return !(type & STREAM) && !!(type & SOURCE) && (!!(targetType & STREAM) || targetType === 0)
}

// nova-sessiond's camera file as a list of { entry, command, pids }; [] for
// anything else.
function holders(text) {
  try {
    var parsed = JSON.parse(String(text || ""))
    return Array.isArray(parsed) ? parsed.filter(function (h) { return h && typeof h === "object" }) : []
  } catch (e) {
    return []
  }
}
