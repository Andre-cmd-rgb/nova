.pragma library
.import "../../../Commons/AudioNodes.js" as AudioNodes

// The sound menu's rules, apart from its items: which of PipeWire's nodes are
// outputs and applications' streams, what each is shown as, and which media
// player a stream is. Inputs and devices' names are Commons/AudioNodes.js's.

// PipeWire's nodes, from its QML list, that <test> keeps; none of those gone,
// which the list holds as null for a moment.
function nodesWhere(nodes, test) {
  return Array.from(nodes).filter(node => !!node && test(node))
}

function sinks(nodes) {
  return nodesWhere(nodes, node => node.isSink && !node.isStream)
}

// The applications' streams with a volume to set: those that play, which take
// sound in, as a sink does.
function streams(nodes) {
  return nodesWhere(nodes, node => node.isStream && !!node.audio && (node.isSink === true || /Output|AudioOutStream/.test(String(node.type || ""))))
}

// <list> with <node>, the default, first when it is not in it already.
function withDefault(list, node) {
  return node && list.indexOf(node) < 0 ? [node].concat(list) : list
}

// ---------------------------------------------------------------- devices

// What a node says of itself, lower-cased, from its names and the
// properties <keys>.
function aboutNode(node, keys) {
  var p = AudioNodes.propsOf(node)
  var parts = [node.name, node.description, node.nickname]
  keys.forEach(function(k) { parts.push(p[k] || "") })
  return String(parts.join(" ")).toLowerCase()
}

// Headphones, as a node's names and these of its properties say.
var HEADPHONES = [/headphone|headset|earbud|earphone|airpod/, "󰋋", ["device.icon-name", "device.product.name", "node.description", "node.nick"]]

function headphones(node) {
  return HEADPHONES[0].test(aboutNode(node, HEADPHONES[2]))
}

// The glyph of the first of <kinds>, each [what its names match, its glyph,
// the properties read with them], that <node> is; <otherwise> for none.
function glyphOf(node, kinds, otherwise) {
  const kind = node ? kinds.find(([pattern, glyph, keys]) => pattern.test(aboutNode(node, keys))) : null
  return kind ? kind[1] : otherwise
}

function sinkIcon(node) {
  const keys = ["device.icon-name", "device.product.name"]
  return glyphOf(node, [HEADPHONES, [/bluetooth/, "󰂯", keys], [/hdmi|display/, "󰍹", keys]], "󰓃")
}

function sourceIcon(node) {
  const keys = ["device.icon-name"]
  return glyphOf(node, [[/headset/, "󰋋", keys], [/bluetooth/, "󰂯", keys], [/webcam|camera/, "󰄀", keys]], "󰍬")
}

// The bar's and the menu's icon, by the volume; headphones for headphones, struck
// through when muted or silent, as the speaker is; none without an output.
function speakerIcon(sink, muted, volume) {
  if (!sink || !sink.audio) return ""
  if (headphones(sink)) return muted || !(volume > 0) ? "󰟎" : "󰋋"
  if (muted) return ""
  if (volume >= 0.67) return ""
  if (volume >= 0.34) return ""
  if (volume > 0) return ""
  return ""
}

// ---------------------------------------------------------------- streams

// What an application says, as one line.
function plain(label) {
  return String(label || "").slice(0, 400).replace(/\s+/g, " ").trim()
}

// A name its makers write another way.
function appName(label) {
  return plain(label) === "spotify" ? "Spotify" : plain(label)
}

// Spotify's stream, and some others', is called just "audio-src".
function generic(label) {
  return plain(label).toLowerCase() === "audio-src"
}

function rawName(node) {
  const facts = AudioNodes.propsOf(node)
  return plain(facts["application.name"] || node.description || facts["media.name"] || facts["node.name"] || node.name)
}

function playerName(player) {
  return player ? appName(player.identity || player.desktopEntry) : ""
}

// A stream's name and a player's are the same application when either holds
// the other.
function sameApp(one, other) {
  const a = plain(one).toLowerCase(), b = plain(other).toLowerCase()
  return a !== "" && b !== "" && (a.includes(b) || b.includes(a))
}

// A stream's name in the list. One that does not say is the one player that no
// other stream of <all> is, the one playing if there are more.
function streamName(node, players, all) {
  if (!generic(rawName(node))) return appName(rawName(node)) || "Unnamed app"
  const named = all.map(rawName).filter(label => !generic(label))
  const left = Array.from(players).filter(player => player && !/playerctld/i.test(player.dbusName) &&
    playerName(player) !== "" && !named.some(label => sameApp(label, playerName(player))))
  const playing = left.filter(player => player.isPlaying)
  const one = playing.length === 1 ? playing[0] : left.length === 1 ? left[0] : null
  return one ? playerName(one) : "Unnamed app"
}
