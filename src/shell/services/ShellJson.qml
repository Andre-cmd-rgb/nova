import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons

// shell.json, the two of it: Nova's, in $NOVA_PATH/default, and the user's, in
// ~/.config/nova. The config in effect is the user's when it is an object
// with version 1, else Nova's, else the fallback below; they are never merged,
// but that a config without a bar has Nova's. It is worked out once both have
// been read or found missing, and again each time one is read anew.
// nova-shell-config (in_effect) works it out the same way.
QtObject {
  id: shellJson

  property string defaultsPath: Quickshell.env("NOVA_PATH") + "/default/shell.json"
  readonly property string userPath: Quickshell.env("HOME") + "/.config/nova/shell.json"

  // When Nova's shell.json cannot be read: enough for a working bar.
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

  property var defaults: fallback
  // The config in effect: a new object each time.
  property var current: fallback
  // For good, once both files have been read.
  property bool ready: false

  property bool defaultsSeen: false
  property bool userSeen: false
  // The user's file is not a config (a trailing comma, another version): the
  // shell runs on Nova's and saves nothing, or that would be the end of it.
  property bool userBroken: false
  // Why a change is refused, or "" while the shell may save.
  readonly property string blocked: userBroken
    ? "~/.config/nova/shell.json is not a config Nova can read; fix it, or move it away, first" : ""

  function reload() { userFile.reload() }

  // Calls change(draft) with a copy of the config in effect, and saves the
  // draft unless that answers false. Whether it saved.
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
    current = withBar(chosen())
    ready = true
  }

  // The user's config when it is one, else Nova's.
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

  function isObject(value) { return Util.isPlainObject(value) }

  function isConfig(value) {
    return isObject(value) && value.version === 1
  }

  // Read before the first frame, so that the bar is drawn once.
  Component.onCompleted: {
    defaultsFile.waitForJob()
    userFile.waitForJob()
  }

  property FileView defaultsFile: WatchedFile {
    path: shellJson.defaultsPath
    onLoaded: shellJson.readDefaults(text())
    onLoadFailed: function(error) {
      console.warn("default shell.json load failed: " + error + " path=" + shellJson.defaultsPath)
      shellJson.readDefaults("")
    }
  }

  property FileView userFile: WatchedFile {
    path: shellJson.userPath
    atomicWrites: true
    onLoaded: shellJson.readUser()
    onLoadFailed: shellJson.readUser()
    // A file made read-only, a full disk: the config in effect is again the
    // one on disk, not one that is gone at the next start.
    onSaveFailed: {
      console.warn("shell.json not saved: " + path + " cannot be written")
      again.restart()
    }
  }
}
