// stub: bin/nova-audio-sink-availability answers
import QtQuick
import QtTest
import Quickshell
import "lib"
import "plugins/settings"

// Settings' Sound: without PipeWire it says so, and restarts it; an app's
// volume stays in the hand, and its mute under the keys, while others start
// and stop. The test sound leaves the keys on its button, here without a sound
// server to play on.
ShellRoot {
  id: root

  property var sent: []

  PageTest { id: test }

  component App: QtObject {
    property int id
    property string name
    property bool isSink: true
    property bool isStream: true
    property bool ready: true
    property var properties: ({ "application.name": name })
    readonly property QtObject audio: QtObject {
      property real volume: 0.5
      property bool muted: false
    }
  }
  App { id: music; name: "Music" }
  App { id: game; name: "Game" }
  App { id: call; name: "" }
  App { id: speakers; name: "speakers"; isStream: false }

  FloatingWindow {
    implicitWidth: 640
    implicitHeight: 900
    Item {
      anchors.fill: parent
      TestCase { id: hand; name: "hand"; when: false }
      SoundView {
        id: view
        width: 600
        run: argv => root.sent.push(argv.join(" "))
      }
    }
  }

  Component.onCompleted: {
    music.id = 41
    game.id = 42
    call.id = 43
    speakers.id = 44
    test.when(() => view.Window.window && view.Window.window.visible, "the page shows", silent)
  }

  function silent() {
    test.same(test.labels(view), ["Sound is not running"], "without PipeWire, the page says so, and not to plug in speakers")
    test.button(view, "Restart Sound").clicked()
    test.same(sent, ["nova-restart-audio"], "and restarts it")
    view.answers = true
    view.nodes = [music, game]
    test.when(() => test.row(view, "Game"), "the apps show", held)
  }

  function held() {
    view.Window.window.requestActivate()
    const slider = test.all(test.row(view, "Game"), item => typeof item.letGo === "function")[0]
    hand.mousePress(slider, slider.width / 2, slider.height / 2)
    view.nodes = [call, music, game]
    test.when(() => test.row(view, "Unnamed app"), "another app starts, one that gives no name", () => {
      test.same([slider.held, test.all(test.row(view, "Game"), item => item === slider).length], [true, 1], "the volume in the hand stays there")
      hand.mouseMove(slider, slider.width, slider.height / 2)
      hand.mouseRelease(slider, slider.width, slider.height / 2)
      test.same(game.audio.volume, 1.5, "and goes where the hand does")
      const mute = test.all(test.row(view, "Game"), item => item.tooltipText === "Mute")[0]
      mute.forceActiveFocus()
      view.nodes = [game, call]
      test.when(() => !test.row(view, "Music"), "one stops", () => {
        const place = () => slider.mapToItem(view, 0, 0).x
        const before = place()
        hand.keyClick(Qt.Key_Space)
        test.same([game.audio.muted, call.audio.muted], [true, false], "the keys are still on the app's own mute")
        test.same(place(), before, "and muted, its volume stays where it was")
        play()
      })
    })
  }

  function play() {
    view.selected = speakers
    const line = test.row(view, "Test sound")
    const button = test.button(line, "Play")
    button.forceActiveFocus()
    hand.keyClick(Qt.Key_Return)
    test.when(() => line.detail !== "", "the test sound says that it did not play", () => {
      test.same([button.text, button.activeFocus], ["Play", true], "and can be played again by the same key")
      test.done()
    })
  }
}
