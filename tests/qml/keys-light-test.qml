// stub: bin/brightnessctl record
// stub: bin/nova-brightness-keyboard answers
// stub: bin/nova-brightness-keyboard-mute record
// warns: Failed to create wl_display
// warns: $HYPRLAND_INSTANCE_SIGNATURE is unset. Cannot connect to hyprland.
// warns: The active compositor does not support hyprland_global_shortcuts_v1.
// warns: GlobalShortcut will not work.
import QtQuick
import Quickshell
import Quickshell.Io
import "lib"
import "plugins/services/keys" as Keys

// A keyboard light the laptop steps by itself, which sends no key: the kernel
// touches brightness_hw_changed, and the level is shown. Not as the shell
// starts, nor for a level something else sets.
ShellRoot {
  id: test

  readonly property string home: Quickshell.env("HOME")
  readonly property string light: home + "/leds/tpacpi::kbd_backlight"
  property var shown: []
  property var keys: null

  Item { id: stage }
  Waiter { id: waiter }

  function sh(script, then) {
    const run = command.createObject(test, { command: ["sh", "-c", script, "sh", light] })
    run.exited.connect(() => Qt.callLater(then))
    run.running = true
  }

  Component { id: command; Process {} }

  Component {
    id: made
    Keys.Service {
      leds: test.home + "/leds"
      shell: QtObject {
        function summon(id, fields) { test.shown = test.shown.concat([JSON.parse(fields)]) }
      }
    }
  }

  function asked() {
    calls.reload()
    return calls.text().includes("nova-brightness-keyboard device")
  }

  FileView { id: calls; path: test.home + "/stub-calls"; blockAllReads: true; printErrors: false }

  Component.onCompleted: sh('mkdir -p "$1" && cd "$1" && echo 0 >brightness && echo 2 >max_brightness && echo 0 >brightness_hw_changed && echo "${1##*/}" >"$HOME/nova-brightness-keyboard.device"', () => {
    keys = made.createObject(stage)
    waiter.when(asked, "the shell asks for the keyboard's light", () => {
      waiter.stays(() => shown.length === 0, "nothing is shown as the shell starts", () => {
        sh('echo 2 >"$1/brightness"', () => waiter.stays(() => shown.length === 0, "nor for a level set by something else", pressed))
      })
    })
  })

  function pressed() {
    sh('echo 1 >"$1/brightness"; echo 1 >"$1/brightness_hw_changed"', () => {
      waiter.when(() => shown.length > 0, "the laptop's own key shows the light", () => {
        const last = shown[shown.length - 1]
        console.log((last.icon === "keyboard" && last.value === 50 ? "ok   " : "FAIL ") + "at its level: " + JSON.stringify(last))
        console.log("DONE")
        Qt.quit()
      })
    })
  }
}
