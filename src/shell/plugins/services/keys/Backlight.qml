import QtQuick
import Quickshell.Io
import "KeysModel.js" as Model

// The brightness of the laptop's own panel. What a display's light has, here
// as in DdcDisplay: its <level> in percent (-1 unread), press() for a key,
// set() for a slider, and shown() for what the OSD is to say.
QtObject {
  id: light

  property string device: ""
  property string folder: "/sys/class/backlight/" + device
  property int max: 0
  property int level: -1
  readonly property bool reachable: true

  signal shown(int percent)

  // The file's level as last seen. A panel of few levels rounds a percent
  // off: the one asked for stands until something else moves it.
  property int seen: -1

  function read() {
    if (device === "" || setter.busy()) return
    const raw = now()
    if (raw === seen) return
    seen = raw
    level = Model.percentOf(raw, max)
  }

  // Whether a held key has further to go.
  function press(key) {
    read()
    if (level < 0) return false
    set(Model.brightnessStep(level, key))
    shown(level)
    return Model.brightnessMore(level, key)
  }

  function set(percent) {
    if (device === "") return
    level = percent
    setter.set(Model.rawOf(percent, max))
  }

  function now() {
    file.reload()
    const raw = parseInt(file.text(), 10)
    return isNaN(raw) ? -1 : raw
  }

  property FileView file: FileView {
    path: light.device !== "" ? light.folder + "/brightness" : ""
    blockAllReads: true
    printErrors: false
  }

  property Setter setter: Setter {
    device: light.device
    onRunningChanged: if (!busy()) light.seen = light.now()
  }
}
