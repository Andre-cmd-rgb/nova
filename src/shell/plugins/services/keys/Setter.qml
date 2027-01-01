import Quickshell.Io

// One light's brightnessctl at a time, which asks logind, as its file in /sys
// is root's to write: a level asked for while one runs is set after it, and
// only the last of them.
Process {
  property string device: ""
  // The level last asked for, which its file has once busy() is over.
  property int target: -1
  property bool queued: false

  // A function: Process says it runs only once it has started, and a press
  // can come before that.
  function busy() {
    return running || queued
  }

  function set(raw) {
    target = raw
    if (running) {
      queued = true
      return
    }
    command = ["brightnessctl", "-q", "-d", device, "set", String(raw)]
    running = true
  }

  onExited: {
    if (!queued) return
    queued = false
    set(target)
  }
}
