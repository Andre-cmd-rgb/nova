import QtQuick
import QtTest
import Quickshell
import qs.Ui
import "lib"

// A button that deletes asks first, in its own place or in that of the one
// beside it: a double click gets the question and not its answer, and a click
// after that deletes.
ShellRoot {
  id: test

  property int removed: 0

  function check(ok, what) { console.log((ok ? "ok   " : "FAIL ") + what) }

  // A beat longer than a double click may take.
  Waiter { id: waiter; beatLooks: 12 }

  FloatingWindow {
    implicitWidth: 400
    implicitHeight: 200

    Item {
      anchors.fill: parent
      TestCase { id: hand; name: "hand"; when: false }

      Button {
        id: own
        property bool asked: false
        text: asked ? "Remove" : "Remove account"
        danger: true
        onClicked: asked ? test.removed++ : asked = true
      }
      Item {
        id: place
        property bool asked: false
        y: 100
        width: 100
        height: 28
        Button { anchors.fill: parent; visible: !place.asked; text: "Remove…"; onClicked: place.asked = true }
        Button { id: answer; anchors.fill: parent; visible: place.asked; text: "Remove"; danger: true; onClicked: test.removed++ }
      }
    }
  }

  Component.onCompleted: waiter.when(() => own.Window.window && own.Window.window.visible, "the window shows", () => {
    waiter.stays(() => true, "the buttons have stood a while", () => {
      hand.mouseDoubleClickSequence(own)
      check(own.asked && removed === 0, "a double click on it asks")
      hand.mouseDoubleClickSequence(place)
      check(place.asked && removed === 0, "and where another button takes its place")
      waiter.stays(() => removed === 0, "nothing is deleted after", () => {
        hand.mouseClick(own)
        hand.mouseClick(answer)
        check(removed === 2, "a click on the question's answer deletes")
        console.log("DONE")
        Qt.quit()
      })
    })
  })
}
