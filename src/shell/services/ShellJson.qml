import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import "Layout.js" as Layout

// shell.json, the two of it: Nova's, in $NOVA_PATH/default, and the user's,
// in ~/.config/nova. The config in effect is the user's when it is an object
// with version 1, else Nova's when that is one, else the fallback below;
// they are never merged, but for the bar: a config without one has Nova's,
// which is the bar drawn, and so the one the verbs change. It is worked out
// once both files have been read (or found missing or unreadable), and again
// each time one is read anew. The CLI works it out the same way
// (nova-shell-config's in_effect), including what an older file says the way
// it no longer is said (Screen Time's entry in the bar, a plugin or an idle
// time Nova no longer has: Layout.upgraded), and a widget Nova's bar gained
// since that a bar of one's own lacks, written so at the next save by either
// side.
QtObject {
  id: shellJson

  // Not read-only, for tests/qml/shell-json-test.qml.
  property string defaultsPath: Quickshell.env("NOVA_PATH") + "/default/shell.json"
  readonly property string userPath: Quickshell.env("HOME") + "/.config/nova/shell.json"

  // What the shell has when Nova's shell.json cannot be read: enough for a
  // working bar, no more. The idle times are their defaults without it
  // (Commons/IdleTimes.js).
  readonly property var fallback: ({
    version: 1,
    bar: {
      transparent: false,
      centerAnchor: "nova.clock",
      layout: {
        left: [{ id: "nova.menu" }, { id: "nova.workspaces" }],
        center: [{ id: "nova.clock", format: "dddd HH:mm" }],
        right: [{ id: "nova.audio" }]
      }
    },
    plugins: []
  })

  // Nova's shell.json, or the fallback.
  property var defaults: fallback
  // The config in effect: a new object each time it is worked out or
  // saved, even one that reads the same.
  property var current: fallback
  // Set for good once the config in effect has first been worked out from
  // both files.
  property bool ready: false

  property bool defaultsSeen: false
  property bool userSeen: false
  // The user's file has something in it that is not a config Nova reads (a
  // trailing comma, a version other than 1): the shell runs on Nova's, and
  // saves nothing, since a save would write Nova's over the user's for good.
  property bool userBroken: false
  // Why a change is refused, or "" while the shell may save.
  readonly property string blocked: userBroken
    ? "~/.config/nova/shell.json is not a config Nova can read; fix it, or move it away, first" : ""

  // Reads the user's shell.json again.
  function reload() {
    userFile.reload()
  }

  // Calls change(draft) with a copy of the config in effect to change in
  // place, and saves the draft, unless change answers false. Whether it
  // saved.
  function edit(change) {
    if (blocked) {
      console.warn("shell.json not saved: " + blocked)
      return false
    }
    var draft = JSON.parse(JSON.stringify(current || fallback))
    if (change(draft) === false) return false
    save(draft)
    return true
  }

  // Makes <config>, at version 1, the config in effect, and writes it to
  // the user's shell.json.
  function save(config) {
    if (blocked) return
    var saved = withBar(JSON.parse(JSON.stringify(config)))
    saved.version = 1
    // The bar is always at the top: an edge an older config names is dropped.
    delete saved.bar.position
    current = saved
    userFile.setText(JSON.stringify(saved, null, 2) + "\n")
  }

  // <config>, or a copy of it with Nova's bar where it has none.
  function withBar(config) {
    if (isObject(config.bar)) return config
    var bar = isObject(defaults.bar) ? defaults.bar : fallback.bar
    return Object.assign({}, config, { bar: JSON.parse(JSON.stringify(bar)) })
  }

  function readDefaults(text) {
    var parsed = null
    var trimmed = String(text || "").trim()
    if (trimmed !== "") {
      try {
        parsed = JSON.parse(trimmed)
      } catch (e) {
        console.warn("default shell.json parse failed, using builtin: " + e)
      }
    }
    defaults = isConfig(parsed) ? parsed : fallback
    defaultsSeen = true
    settle()
  }

  function readUser() {
    userSeen = true
    settle()
  }

  function settle() {
    if (!defaultsSeen || !userSeen) return
    current = withBar(Layout.upgraded(chosen(), defaults))
    ready = true
  }

  // The user's config when it is one, else Nova's. A user's file that is
  // JSON but not an object (null, a list) falls back without a word.
  function chosen() {
    var text = userFile.text() || ""
    userBroken = false
    if (!text.trim()) return defaults
    var user
    try {
      user = JSON.parse(text)
    } catch (e) {
      console.warn("shell.json parse failed, using defaults until it is fixed: " + e)
      userBroken = true
      return defaults
    }
    if (isConfig(user)) return user
    if (isObject(user)) console.warn("shell.json missing version: 1, using defaults until it is fixed")
    userBroken = true
    return defaults
  }

  function isObject(value) {
    return !!value && typeof value === "object" && !Array.isArray(value)
  }

  function isConfig(value) {
    return isObject(value) && value.version === 1
  }

  property FileView defaultsFile: WatchedFile {
    path: shellJson.defaultsPath
    onLoaded: shellJson.readDefaults(text())
    onLoadFailed: function(error) {
      console.warn("default shell.json load failed: " + error + " path=" + shellJson.defaultsPath)
      shellJson.readDefaults("")
    }
  }

  // A WatchedFile, as a plain FileView misses a change that lands while it
  // reads (Commons/WatchedFile.qml): a `nova bar` write landing then would
  // be lost to the shell's next save.
  property FileView userFile: WatchedFile {
    path: shellJson.userPath
    atomicWrites: true
    onLoaded: shellJson.readUser()
    onLoadFailed: shellJson.readUser()
  }
}
