import QtQuick
import qs.Commons as Commons

// A bar widget with a panel of its own: audio, network, the clock. It keeps
// whether the panel is <opened>; the plugin brings the button, the card
// (a PanelSurface, given as <surface>) and the keys. A plugin with more to
// do as its panel opens or closes writes open() or close() of its own, and
// sets <opened> in it.
//
// The card is made as the panel opens and let go once it has closed and
// faded out (<surfaceItem> is it while it lives, else null; CardLoader.qml
// says why). So what outlives a closing lives on the widget, and the card
// only shows it; what the widget reaches in the card goes through
// <surfaceItem>.
BarWidget {
  id: widget

  property bool opened: false
  // True while the panel closes for another to open in its place, so that
  // its card goes at once rather than fading.
  property bool handingOver: false

  // The panel's card: a PanelSurface, made from this as the panel opens,
  // or at login and kept when <kept> is set (CardLoader.qml says when).
  property Component surface: null
  property bool kept: false
  // The card while it is made: from the opening until it has faded out.
  readonly property var surfaceItem: surfaceLoader.item

  // The bar's text as drawn: over a see-through bar it is picked for the
  // wallpaper behind, so it is for the bar alone.
  readonly property color textColour: bar ? bar.textColour : Commons.Color.foreground
  // The text on the panel's card, whose face is the popups' background.
  readonly property color ink: Commons.Color.popups.text

  function open() { opened = true }
  function close() { opened = false }
  function toggle() { opened ? close() : open() }

  function handOver() {
    handingOver = true
    close()
    Qt.callLater(() => widget.handingOver = false)
  }

  // On to the panel beside this one on the bar, in <direction>.
  function switchPanel(direction) {
    return !!bar && bar.nextPanel(widget, direction)
  }

  // Made at once as <opened> turns true, so that what open() does after it
  // finds the card; kept while the card shows, through its fade out.
  CardLoader {
    id: surfaceLoader
    component: widget.surface
    kept: !!widget.surface && widget.kept
    wanted: !!widget.surface && widget.opened
  }
}
