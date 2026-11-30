// stub: bin/nova-brightness-keyboard-mute record
import QtQuick
import Quickshell
import Quickshell.Io
import "plugins/services/keys" as Keys

// The microphone's mute light follows the default microphone however it is
// muted: lit at once for one that starts muted, dark when it is unmuted, and
// left alone with no microphone at all. Mutes in quick succession end on the
// last of them, and one made with its microphone sets the light once.
ShellRoot {
  id: test

  function check(ok, what) { console.log((ok ? "ok   " : "FAIL ") + what) }

  QtObject { id: mic; property bool muted: true }
  QtObject { id: other; property bool muted: true }
  QtObject { id: unmuted; property bool muted: false }

  // One made with its microphone already there, which asks for its level
  // as it is made and as the microphone is bound.
  Component { id: bornWith; Keys.MicLight { audio: unmuted } }

  Keys.MicLight { id: light; audio: null }

  FileView { id: callsFile; path: Quickshell.env("HOME") + "/stub-calls"; blockAllReads: true; printErrors: false }

  function calls() {
    callsFile.reload()
    const text = callsFile.text().trim()
    return text === "" ? [] : text.split("\n")
  }

  function last() {
    const all = calls()
    return all.length ? all[all.length - 1] : ""
  }

  // Each step waits for the light it should end on (5 s at most), and for
  // the lights to be quiet: a call starts at once as the level changes, or
  // as the one before ends with another level asked for meanwhile, so with
  // none running and none asked for, none more comes.
  property int step: 0
  property int before: 0
  property string want: ""
  property string what: ""
  property int tries: 0

  function expect(level, words) {
    want = level === "" ? "" : "nova-brightness-keyboard-mute " + level
    what = words
    tries = 0
    wait.start()
  }

  function next() {
    before = calls().length
    switch (step++) {
      case 0:
        expect("", "no microphone leaves the light alone")
        return
      case 1:
        light.audio = mic
        expect("on", "a microphone that starts muted lights the light at once")
        return
      case 2:
        mic.muted = false
        expect("off", "unmuted, it goes dark")
        return
      case 3:
        // Muted and unmuted from somewhere else while the light is still
        // being set: the second waits for the first, and is set after it.
        mic.muted = true
        mic.muted = false
        expect("off", "a run of mutes ends on the last of them")
        return
      case 4:
        light.audio = other
        expect("on", "another microphone becoming the default sets the light to its state")
        return
      case 5:
        light.audio = null
        expect("on", "a microphone gone leaves the light as it was")
        return
      case 6:
        born = bornWith.createObject(test)
        expect("off", "one made with its microphone sets the light once")
        return
      default:
        console.log("DONE")
        Qt.quit()
    }
  }

  property var born: null

  function quiet() {
    return [light, born].every(one => !one || (!one.busy && one.target === one.sent))
  }

  Timer {
    id: wait
    interval: 50
    repeat: true
    onTriggered: {
      if (!(test.last() === test.want && test.quiet()) && ++test.tries < 100) return
      stop()
      const all = test.calls()
      const added = all.length - test.before
      let ok = test.last() === test.want
      // One call a step, two for the run: its first, and the last after it.
      if (test.step === 1 || test.step === 6) ok = ok && added === 0
      else if (test.step === 4) ok = ok && added === 2
      else ok = ok && added === 1
      test.check(ok, test.what + (ok ? "" : " (calls: " + all.join(" | ") + ")"))
      test.next()
    }
  }

  Component.onCompleted: Qt.callLater(next)
}
