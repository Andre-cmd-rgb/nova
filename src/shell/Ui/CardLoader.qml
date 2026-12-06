import QtQuick
import Quickshell

// A card's window (a PanelSurface, a BarPopup) made as it is <wanted> and
// let go once it is no longer wanted and has faded out (its window hidden).
// Every screen's bar has a copy of every widget, and a card kept between
// openings kept its window and all drawn in it, for each copy
// (docs/performance.md). The card is <item> while it lives, else null.
//
// Made at once as <wanted> turns true, once the widget is up (Quickshell
// readies a LazyLoader a turn after it is made). The card's own <visible>
// says when it has faded: it is read through a handler, not in <active>'s
// binding, which the card's coming and going would otherwise wake again
// while it is being set (a binding loop).
//
// The card is a component of its own: inside it a name is looked up among
// its ids, then the card's own properties (a PanelSurface's widget, host,
// open, keys, bar, close), and only then the file's. So `widget: widget`
// in a file whose root is `id: widget` names the card's own property, a
// loop, and a call of the file's close() must say whose.
// tests/qml/panel-contrast-test.qml opens every bar panel's card, and a
// warning there fails it.
//
// A card with <kept> set is made at login and kept, as before: one whose
// first frame would come later on a new window than on one made already
// (the clock's, the network's, the tray's menu; docs/performance.md has
// the times).
// tests/unit/shell/idle-work.bats lists it among the windows made at login.
LazyLoader {
  id: loader

  property bool wanted: false
  property bool kept: false
  // Kept from the opening until the card has faded out.
  property bool _kept: false

  active: kept || wanted || _kept

  onWantedChanged: {
    if (wanted) {
      _kept = true
    } else {
      letGoIfHidden()
      // A card made and shut in one turn is hidden before its window is
      // there to say so: looked at again a turn later.
      _again.restart()
    }
  }

  function letGoIfHidden() {
    if (!wanted && !(item?.visible ?? false)) _kept = false
  }

  property Timer _again: Timer {
    interval: 0
    onTriggered: loader.letGoIfHidden()
  }

  property Connections _fade: Connections {
    target: loader.item
    function onVisibleChanged() { loader.letGoIfHidden() }
  }
}
