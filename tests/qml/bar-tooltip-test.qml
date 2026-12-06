// platform: wayland
import QtQuick
import Quickshell
import qs.Commons
import qs.Ui
import "lib"
import "plugins/bar" as Bar

// The bar's tooltip is a panel's tooltip's card (Ui/ToolTipFace.qml), alone
// in a window of its own: the real ScreenBar, on a stub bar with no
// widgets, shows a tooltip for a widget, and its window holds a
// ToolTipFace, of the size, corner, padding, frame and fill of a panel's
// tooltip's card with the same words, in the bar's font, its lines centred;
// the window is as big as the card, and goes when the pointer leaves. The
// overlay a dragged widget is drawn on is made for the drag alone.
ShellRoot {
  id: test

  function check(ok, what) {
    console.log((ok ? "ok   " : "FAIL ") + what)
  }

  Waiter { id: waiter }

  // What ScreenBar reads of its bar, with no widgets on it.
  Item {
    id: stubBar

    readonly property int thickness: Style.bar.sizeHorizontal
    readonly property bool tucked: false
    readonly property bool transparent: false
    readonly property color background: "#202020"
    readonly property color textColour: "#ffffff"
    readonly property color shadeColour: "#000000"
    readonly property real shadeStrength: 0
    readonly property string fontFamily: Style.font.family
    readonly property var layout: ({ left: [], center: [], right: [] })
    readonly property string anchor: ""
    property alias tip: tipItem
    property alias widgetDrag: drag

    function inWindow(item, window) { return item !== null }
    function pointerOnBar(on) {}
    function pointerOnCentre(on) {}

    Bar.Tip { id: tipItem }
    Bar.WidgetDrag { id: drag; bar: stubBar }
  }

  Bar.ScreenBar {
    id: screenBar
    modelData: Quickshell.screens[0]
    bar: stubBar
  }

  // The widget the tooltip is for: an item in the bar's window, with the
  // pointer on it.
  Item {
    id: widget
    property bool pointedAt: true
    width: 40
    height: 20
  }

  // The place of a widget dragged.
  Item {
    id: slot
    property Item widget: widget
  }

  // A panel's tooltip with the same words, in the bar's font.
  PanelToolTip { id: panelTip; text: "Volume 40%\nHeadphones" }

  // The tooltip's window and card are made only while it shows.
  function bubbleWindow() { return screenBar.tipWindow }
  function bubble() { return screenBar.tipCard }
  function strip() { return screenBar.barWindow }

  function face(card) {
    return JSON.stringify({
      width: card.implicitWidth, height: card.implicitHeight, radius: card.radius,
      inset: [card.inset.left, card.inset.top, card.inset.right, card.inset.bottom],
      edge: [card.edge.left, card.edge.top, card.edge.right, card.edge.bottom],
      color: String(card.color)
    })
  }

  // A turn later: Quickshell takes Qt.quit() only once the shell is up.
  Component.onCompleted: Qt.callLater(start)

  // A widget dragged on this screen: the overlay is made for the drag, and
  // goes with it.
  function dragged() {
    check(screenBar.dragWindow === null, "no drag overlay is made before a widget is dragged")
    drag.screen = screenBar.screen
    drag.slot = slot
    waiter.when(() => !!screenBar.dragWindow && screenBar.dragWindow.visible, "a widget dragged shows on an overlay", () => {
      check(true, "a widget dragged shows on an overlay")
      drag.slot = null
      waiter.when(() => screenBar.dragWindow === null, "the overlay goes once the drag ends", () => {
        check(true, "the overlay goes once the drag ends")
        console.log("DONE")
        Qt.quit()
      })
    })
  }

  function start() {
    // As after the boot's lock: the bar is held back until then.
    BootLock.pending = false
    waiter.when(() => strip().visible, "the bar's window is up", () => {
      widget.parent = strip().contentItem
      check(bubbleWindow() === null, "no tooltip window is made before a tooltip shows")
      tipItem.ask(widget, "Volume 40%\nHeadphones")
      waiter.when(() => !!bubbleWindow() && bubbleWindow().visible, "the tooltip shows, in a window of its own", () => {
        check(true, "the tooltip shows, in a window of its own")
        const card = bubble()
        check(card.text === "Volume 40%\nHeadphones" && card.fontFamily === stubBar.fontFamily
          && card.horizontalAlignment === Text.AlignHCenter, "its card has the words, in the bar's font, the lines centred")
        panelTip.contentItem.fontFamily = stubBar.fontFamily
        const same = face(card) === face(panelTip.contentItem)
        check(same, "and is a panel's tooltip's card" + (same ? "" : ": " + face(card) + ", not " + face(panelTip.contentItem)))
        check(bubbleWindow().implicitWidth === Math.ceil(card.implicitWidth)
          && bubbleWindow().implicitHeight === Math.ceil(card.implicitHeight), "the window is as big as the card")
        check(bubbleWindow().anchor.window === strip(), "it pops out of the bar's window")
        widget.pointedAt = false
        tipItem.withdraw(widget)
        waiter.when(() => bubbleWindow() === null, "it goes once the pointer leaves, and its window with it", () => {
          check(true, "it goes once the pointer leaves, and its window with it")
          dragged()
        })
      })
    })
  }
}
