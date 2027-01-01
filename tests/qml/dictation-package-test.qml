// platform: wayland
import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import "services"
import "lib"

// Dictation's package coming and going while the shell runs: what answers its
// key, and its pill, with it.
ShellRoot {
  id: test

  readonly property string home: Quickshell.env("HOME")

  function check(ok, what) {
    console.log((ok ? "ok   " : "FAIL ") + what)
  }

  property PluginRegistry registry: PluginRegistry {
    settings: QtObject {
      readonly property var current: ({ version: 1, bar: { layout: { left: [], center: [], right: [] } }, plugins: [] })
      readonly property var defaults: current
    }
    onUpdated: services.sync()
  }
  property PluginServices services: PluginServices {
    registry: test.registry
    // A test has no compositor to take the key from.
    shell: null
  }

  Waiter { id: waiter; seconds: 5 }

  Process {
    id: pacman
    property var then: null
    onExited: then()
  }
  function run(script, then) {
    pacman.then = then
    pacman.command = ["sh", "-c", script]
    pacman.running = true
  }

  function dictation() { return services.serviceFor("nova.dictation") }

  Component.onCompleted: Qt.callLater(() => run(
    'cd "$HOME" && mkdir plugins && echo "[]" >plugins/index.json && ln -s "$TEST_PLUGINS/dictation" plugins/dictation', absent))

  function absent() {
    registry.pluginsDir = home + "/plugins"
    waiter.when(() => registry.ready, "the shell starts without the package", () => {
      check(!dictation(), "and nothing of it runs")
      installed()
    })
  }

  function installed() {
    run('cp "$TEST_PLUGINS/with-dictation.json" "$HOME/plugins/"', () => {
      waiter.when(() => dictation(), "installed, it runs", () => {
        dictation().say("󰍬", "Nothing heard")
        check(Bottom.holder === "dictation", "its pill has the bottom of the screen")
        removed()
      })
    })
  }

  function removed() {
    run('rm "$HOME/plugins/with-dictation.json"', () => {
      waiter.when(() => !dictation(), "removed, it no longer runs", () => {
        waiter.when(() => Bottom.holder === "", "its pill leaves the bottom of the screen", () => {
          run('cp "$TEST_PLUGINS/with-dictation.json" "$HOME/plugins/"', () => {
            waiter.when(() => dictation(), "installed again, it is back", () => {
              console.log("DONE")
              Qt.quit()
            })
          })
        })
      })
    })
  }
}
