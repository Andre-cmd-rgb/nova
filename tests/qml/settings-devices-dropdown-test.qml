import QtQuick
import QtTest
import Quickshell
import qs.Ui
import "lib"

// A list of devices open as one is plugged in or taken away: the row under the
// keys stays the same device, so that Return chooses the one that was lit.
ShellRoot {
  id: root

  property var chosen: []

  PageTest { id: test }

  function device(name) { return { value: name, label: "The " + name } }

  FloatingWindow {
    implicitWidth: 640
    implicitHeight: 600
    Item {
      anchors.fill: parent
      TestCase { id: hand; name: "hand"; when: false }
      Dropdown {
        id: outputs
        width: 300
        options: [root.device("speakers"), root.device("television"), root.device("headset")]
        value: "television"
        onChanged: value => root.chosen.push(value)
      }
    }
  }

  function list() {
    return test.all(outputs.Window.window.contentItem, item => item.currentIndex !== undefined && item.count !== undefined)[0] || null
  }

  Component.onCompleted: test.when(() => outputs.Window.window && outputs.Window.window.visible, "the field shows", () => {
    outputs.Window.window.requestActivate()
    outputs.open()
    test.when(() => list() && list().currentIndex === 1, "the list opens on the one in use", plugged)
  })

  function plugged() {
    outputs.options = [device("dock"), device("speakers"), device("television"), device("headset")]
    test.when(() => list().count === 4, "a dock is plugged in", () => {
      hand.keyClick(Qt.Key_Down)
      hand.keyClick(Qt.Key_Return)
      test.same(chosen, ["headset"], "Down from the one that was lit, and Return: the headset")
      test.done()
    })
  }
}
