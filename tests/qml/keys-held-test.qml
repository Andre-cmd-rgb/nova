// stub: bin/brightnessctl record
// stub: bin/nova-brightness-keyboard record
// warns: Failed to create wl_display
// warns: $HYPRLAND_INSTANCE_SIGNATURE is unset. Cannot connect to hyprland.
// warns: The active compositor does not support hyprland_global_shortcuts_v1.
// warns: GlobalShortcut will not work.
import QtQuick
import Quickshell
import "lib"
import "plugins/services/keys" as Keys

// The volume keys' service with outputs of its own: one step is one step and
// unmutes, and a key still held as the headphones are pulled out goes on from
// the speakers' own volume, not from how loud the headphones were. The mute key
// takes a bounce for one press, but works on once the clock is set back.
ShellRoot {
  id: test

  function check(ok, what) {
    console.log((ok ? "ok   " : "FAIL ") + what)
  }

  Waiter { id: waiter }

  component Output: QtObject {
    id: output
    property string name
    property bool ready: true
    // Every volume set, in percent.
    property var heard: []
    readonly property QtObject audio: QtObject {
      property real volume: 0.5
      property bool muted: false
      onVolumeChanged: output.heard = output.heard.concat([Math.round(volume * 100)])
    }
  }

  Output { id: headphones; name: "alsa_output.headphones" }
  Output { id: speakers; name: "alsa_output.speakers" }

  property var shown: []

  Keys.Service {
    id: keys
    volumeSink: headphones
    shell: QtObject {
      function summon(id, fields) { test.shown = test.shown.concat([JSON.parse(fields).value]) }
    }
  }

  // A turn later: Quickshell takes Qt.quit() only once the shell is up.
  Component.onCompleted: Qt.callLater(start)

  function start() {
    headphones.audio.muted = true
    keys.stepVolume(5)
    check(headphones.heard.join() === "55" && !headphones.audio.muted && shown.join() === "55", "a step is one step, seen and heard: " + headphones.heard)
    waiter.stays(() => headphones.heard.length === 1, "and no more come of it", () => {
      speakers.audio.volume = 0.2
      speakers.heard = []
      speakers.ready = false
      keys.pressVolume(5)
      waiter.when(() => headphones.heard.length >= 4, "a held key goes on", pulled)
    })
  }

  function pulled() {
    keys.volumeSink = speakers
    waiter.stays(() => speakers.heard.length === 0, "the headphones pulled out: nothing until the speakers' volume is known", () => {
      speakers.ready = true
      waiter.when(() => speakers.heard.length > 0, "the key goes on with the speakers", () => {
        check(speakers.heard[0] === 25, "from their own volume: " + speakers.heard)
        keys.stepVolume(-5)
        keys.toggleMute()
        keys.toggleMute()
        check(speakers.audio.muted, "two presses of mute at once are one")
        keys.lastPress = { mute: Date.now() + 3600000 }
        keys.toggleMute()
        check(!speakers.audio.muted, "the clock set back an hour: the key still works")
        console.log("DONE")
        Qt.quit()
      })
    })
  }
}
