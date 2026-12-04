pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Services.Pipewire
import qs.Commons
import "Privacy.js" as Model

// Which apps use the camera, the microphone and the screen now, worked out
// here alone for the bar's privacy indicator (nova.privacy), the Microphone
// widget's light and Settings → Privacy, so that the three cannot give two
// answers.
//
// Two sources, both heard as they change, with no clock:
// - PipeWire, through the shell's own connection: a link that carries data
//   now from a microphone, a camera or a screen shared through the desktop
//   portal to an app's stream is a use, named by that stream. Only such
//   links and the nodes at their ends are bound (their state and properties
//   are then followed), never the rest of the graph.
// - nova-sessiond's camera-watch (src/session/daemon/src/camera.rs), for an
//   app that opens a camera's device itself, as a browser's video call does:
//   $XDG_RUNTIME_DIR/nova/camera, which it writes as a device is opened or
//   closed.
//
// It works only while something holds it (hold and release, or a
// ServiceHold): the bar's indicator does while it is on the bar, the
// Microphone widget, and Settings' page while it is shown.
//
// Nothing here changes what an app records: a stream's mute set here would
// be kept by WirePlumber for the app's next recordings too.
//
// using: { camera, microphone, screen }, each a list of rows, one for each
// app: { key, name, icon, entry, streams, muted } (Privacy.js's named()).
QtObject {
  id: privacy

  property int holds: 0
  readonly property bool active: holds > 0

  function hold(holder) { holds++ }
  function release(holder) { if (holds > 0) holds-- }

  // PipeWire's link groups, the default microphone and the desktop
  // entries, while held; a test sets its own.
  property var groups: active && Pipewire.linkGroups ? Pipewire.linkGroups.values : []
  property var defaultMic: active ? Pipewire.defaultAudioSource : null
  property var entries: active ? DesktopEntries.applications.values : []

  // The links that may be uses, by their ends' types, which are known
  // unbound.
  readonly property var watched: Array.prototype.filter.call(groups || [], group => !!group && Model.mayRecord(group.source, group.target))

  // Bound: the links, for whether data flows; their ends, for what they
  // are; the default microphone, for its mute.
  property PwObjectTracker tracker: PwObjectTracker {
    objects: {
      const out = privacy.defaultMic ? [privacy.defaultMic] : []
      for (const group of privacy.watched) out.push(group, group.source, group.target)
      return out
    }
  }

  // nova-sessiond's word on the apps holding a camera's device. The folder is
  // Wake's, made once as the shell starts.
  property var holders: []
  onActiveChanged: if (!active) holders = []

  property WatchedFile cameraFile: WatchedFile {
    path: privacy.active && Wake.watching ? Wake.folder + "/camera" : ""
    onLoaded: privacy.holders = Model.holders(text())
    onLoadFailed: privacy.holders = []
  }

  // The links and nodes as plain objects (Privacy.js reads no Quickshell
  // object), read again as a link starts or stops, or a node's properties
  // or mute change.
  function snapshot(node) {
    return {
      id: node.id,
      name: String(node.name || ""),
      description: String(node.description || ""),
      type: Number(node.type) || 0,
      ready: node.ready !== false,
      props: node.properties || {},
      muted: !!node.audio && node.audio.muted === true
    }
  }

  readonly property var found: {
    const nodes = []
    const links = []
    for (const group of watched) {
      nodes.push(snapshot(group.source), snapshot(group.target))
      links.push({ source: group.source.id, target: group.target.id, active: group.state === PwLinkState.Active })
    }
    return Model.uses(nodes, links, holders)
  }

  readonly property var using: Model.named(found, entries)

  readonly property bool cameraInUse: using.camera.length > 0
  readonly property bool microphoneInUse: using.microphone.length > 0
  readonly property bool screenInUse: using.screen.length > 0
  readonly property bool inUse: cameraInUse || microphoneInUse || screenInUse
  // A recording that is not muted.
  readonly property bool microphoneHeard: using.microphone.some(row => !row.muted)
  // The default microphone muted, or not there to say.
  readonly property bool defaultMicMuted: !defaultMic || !defaultMic.audio || defaultMic.audio.muted === true
  // The Microphone widget's light: a recording heard while the default
  // microphone is on. The bar's indicator leaves the microphone to the
  // widget only while it is lit, so that a recording is never hidden: one
  // muted, or from another microphone while the default one is muted.
  readonly property bool microphoneLit: microphoneHeard && !defaultMicMuted
  // The bar's tooltip: "Camera: Firefox", a line for each kind in use.
  readonly property string tip: Model.tip(using)

  // "Camera", "Microphone", "Screen Sharing"; "In use now by Firefox", or
  // "Not in use".
  function title(kind) { return Model.title(kind) }
  function idName(id) { return Model.idName(id) }
  function status(kind) { return Model.status(using[kind] || []) }
  // The apps that use a kind, by name: "Firefox and Discord".
  function names(kind) { return Model.names(using[kind] || []) }
}
