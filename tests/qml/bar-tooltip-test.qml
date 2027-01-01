// platform: wayland
// warns: HYPRLAND_INSTANCE_SIGNATURE
import QtQuick
import Quickshell
import qs.Commons
import qs.Ui
import "lib"
import "plugins/bar" as Parts

// The real bar's tooltip: a card as a panel's tooltip has, in the bar's
// font, in a window as big as it, which goes as the pointer leaves, and a
// long line cut with an ellipsis.
ShellRoot {
  id: test

  function check(ok, what) {
    console.log((ok ? "ok   " : "FAIL ") + what)
  }

  Waiter { id: waiter }

  Component {
    id: pointedKind
    BarWidget {
      property bool pointedAt: true
      implicitWidth: 40
      implicitHeight: thickness
    }
  }

  Parts.Bar {
    id: real
    focusedScreen: ""
    widgets: ({ pointed: { component: pointedKind } })
    config: ({ layout: { left: [{ id: "pointed" }], center: [], right: [] } })
  }

  // A panel's tooltip with the same words, in the bar's font.
  PanelToolTip { id: panelTip; text: "Volume 40%\nHeadphones" }

  // What a card looks like.
  function face(card) {
    return JSON.stringify({
      width: card.implicitWidth, height: card.implicitHeight, radius: card.radius,
      inset: [card.inset.left, card.inset.top, card.inset.right, card.inset.bottom],
      edge: [card.edge.left, card.edge.top, card.edge.right, card.edge.bottom],
      color: String(card.color)
    })
  }

  Parts.ScreenBar {
    id: screenBar
    modelData: Quickshell.screens[0]
    bar: real
  }

  Component.onCompleted: waiter.when(() => real.copiesOf("pointed").length === 2, "the bar is up", start)

  // The copy on the test's own ScreenBar, whose tooltip it can look into.
  function start() {
    const widget = real.copiesOf("pointed").find(widget => real.inWindow(widget, screenBar.tipWindow.anchor.window))
    const window = screenBar.tipWindow, card = screenBar.tipCard
    real.tip.ask(widget, "Volume 40%\nHeadphones")
    check(!window.visible, "the tooltip waits for the pointer to rest")
    waiter.when(() => window.visible, "the tooltip shows", () => {
      check(card.text === "Volume 40%\nHeadphones" && card.fontFamily === real.fontFamily && card.horizontalAlignment === Text.AlignHCenter,
        "its card has the words, in the bar's font, the lines centred")
      panelTip.contentItem.fontFamily = real.fontFamily
      const same = face(card) === face(panelTip.contentItem)
      check(same, "and is a panel's tooltip's card" + (same ? "" : ": " + face(card) + ", not " + face(panelTip.contentItem)))
      check(window.implicitWidth === Math.ceil(card.implicitWidth) && window.implicitHeight === Math.ceil(card.implicitHeight), "the window is as big as the card")
      widget.pointedAt = false
      waiter.when(() => !window.visible && real.tip.target === null, "it goes once the pointer leaves", () => {
        widget.pointedAt = true
        real.tip.ask(widget, "A very long title ".repeat(40))
        waiter.when(() => window.visible, "a long one shows", () => {
          check(card.text.endsWith("…") && window.implicitWidth < 700, "a long line is cut with an ellipsis")
          real.claimPopup(widget, true)
          waiter.when(() => !window.visible, "a tooltip gives way to an open card", () => {
            check(true, "and gives way to an open card")
            console.log("DONE")
            Qt.quit()
          })
        })
      })
    })
  }
}
