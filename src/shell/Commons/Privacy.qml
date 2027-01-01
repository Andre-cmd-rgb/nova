pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Services.Pipewire
import qs.Commons
import "Privacy.js" as Model

// Which apps use the camera, the microphone and the screen now, for the bar's
// indicator and Settings, heard as they change while something holds this:
//
// - PipeWire's links that carry data from a microphone, a camera or a shared
//   screen to an app's stream; only those and their ends are bound;
// - nova-sessiond's $XDG_RUNTIME_DIR/nova/camera, for an app that opens a
//   camera's device itself, and its shares, for who was let share the screen.
//
// using: { camera, microphone, screen }, each a list of { key, name, icon, entry,
// streams, muted }, one for each app.
// recent: who stopped while something held this, the latest first, each
// { kind, key, name, icon, until }, until in seconds.
QtObject {
  id: privacy

  property int holds: 0
  readonly property bool active: holds > 0

  function hold(holder) { holds++ }
  function release(holder) { if (holds > 0) holds-- }

  // A test sets its own.
  property var groups: active && Pipewire.linkGroups ? Pipewire.linkGroups.values : []
  property var defaultMic: active ? Pipewire.defaultAudioSource : null
  property var entries: null

  // The installed apps. Whoever keeps this list gets a whole new one at each app
  // that comes or goes, so it is read only to name somebody.
  function apps() { return entries || DesktopEntries.applications.values }
  function named(found) { return Model.named(found, Model.any(found) ? apps() : []) }

  readonly property var watched: Array.prototype.filter.call(groups || [], group => !!group && Model.mayRecord(group.source, group.target))

  property PwObjectTracker tracker: PwObjectTracker {
    objects: {
      const out = privacy.defaultMic ? [privacy.defaultMic] : []
      for (const group of privacy.watched) out.push(group, group.source, group.target)
      return out
    }
  }

  // The folder is Wake's, made as the shell starts.
  property var holders: []
  // Those of the screen's that nova-sessiond can end.
  property var shares: []
  onActiveChanged: if (!active) holders = shares = []

  property WatchedFile cameraFile: WatchedFile {
    path: privacy.active && Wake.watching ? Wake.folder + "/camera" : ""
    onLoaded: privacy.holders = Model.fromFile(text())
    onLoadFailed: privacy.holders = []
  }

  property WatchedFile sharesFile: WatchedFile {
    path: privacy.active && Wake.watching ? Wake.folder + "/shares" : ""
    onLoaded: privacy.shares = Model.fromFile(text())
    onLoadFailed: privacy.shares = []
  }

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
    return Model.uses(nodes, links, holders, shares)
  }

  readonly property var using: named(found)

  property var recent: []
  property var _before: null
  // Both are named by the entries of now: an app has not stopped because its
  // entry was read.
  onFoundChanged: {
    if (active && _before)
      recent = Model.stopped(recent, named(_before), named(found), Math.round(Date.now() / 1000))
    _before = active ? found : null
  }

  readonly property bool cameraInUse: using.camera.length > 0
  readonly property bool microphoneInUse: using.microphone.length > 0
  readonly property bool screenInUse: using.screen.length > 0
  readonly property bool microphoneHeard: using.microphone.some(row => !row.muted)
  // Muted, or not there to say.
  readonly property bool defaultMicMuted: !defaultMic || !defaultMic.audio || defaultMic.audio.muted === true
  // The Microphone widget's light. The bar's indicator leaves the microphone to the
  // widget only while it is lit, so that a recording is never hidden.
  readonly property bool microphoneLit: microphoneHeard && !defaultMicMuted
  readonly property string tip: Model.tip(using)

  function title(kind) { return Model.title(kind) }
  function idName(id) { return Model.idName(id) }
  function status(kind) { return Model.status(using[kind] || []) }
  function names(kind) { return Model.names(using[kind] || []) }
}
