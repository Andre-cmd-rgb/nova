import QtQuick
import QtTest
import Quickshell
import qs.Commons
import qs.Ui
import "lib"

// What scrolls shows how far down it is, whoever moves it, two fingers too:
// by a thin bar at its edge, which the pointer makes wider and drags to either
// end. A moment later it is gone, and what all fits never has one.
ShellRoot {
  id: test

  function check(ok, what) { console.log((ok ? "ok   " : "FAIL ") + what) }

  TestCase { id: input; name: "input"; when: false }
  Waiter { id: waiter }

  FloatingWindow {
    id: window
    implicitWidth: 400
    implicitHeight: 300
    color: "black"

    Flickable {
      id: view
      width: 200
      height: 200
      topMargin: 10
      contentHeight: 990
      TouchpadScroll { id: fingers; flickable: view }
    }

    ListView {
      id: whole
      x: 200
      width: 200
      height: 200
      model: 3
      delegate: Item { width: 200; height: 20 }
      TouchpadScroll { id: fewer; flickable: whole }
    }
  }

  function barOf(view) { return Array.from(view.children).find(child => child.view === view) }

  Component.onCompleted: waiter.when(() => window.visible && view.height === 200, "the window opens", () => {
    input.mouseMove(whole, 100, 290)
    waiter.when(() => !barOf(view).visible, "at rest there is no bar", moved)
  })

  function moved() {
    const bar = barOf(view)
    view.contentY = -10
    fingers.scrollBy(-20, 0)
    fewer.scrollBy(-20, 0)
    waiter.when(() => bar.opacity === 1, "two fingers bring the bar", () => {
      const thumb = bar.contentItem
      check(bar.x + bar.width === view.width && thumb.width === Style.space(4), "a thin one, at the edge: " + thumb.width)
      check(!barOf(whole).visible, "and none where all is in sight")
      waiter.when(() => !bar.visible, "a moment after, it is gone", () => drag(bar, thumb))
    })
  }

  function drag(bar, thumb) {
    fingers.scrollBy(1000, 2000)
    waiter.when(() => bar.opacity === 1, "it comes back", () => {
      input.mouseMove(bar, 6, 20)
      waiter.when(() => thumb.width === Style.space(8), "the pointer makes it wider", () => {
        waiter.stays(() => bar.opacity === 1, "and keeps it there", () => {
          input.mousePress(bar, 6, 20)
          for (let y = 20; y <= 100; y += 10) input.mouseMove(bar, 6, y, -1, Qt.LeftButton)
          const half = view.contentY
          input.mouseMove(bar, 6, 290, -1, Qt.LeftButton)
          const end = view.contentY
          input.mouseMove(bar, 6, 0, -1, Qt.LeftButton)
          check(half > 300 && half < 500 && end === 790 && view.contentY === -10, "dragged, the view goes along, to either end: " + [half, end, view.contentY])
          input.mouseRelease(bar, 6, 0)
          input.mouseMove(whole, 100, 290)
          waiter.when(() => !bar.visible, "let go, it is gone again", () => {
            console.log("DONE")
            Qt.quit()
          })
        })
      })
    })
  }
}
