import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Wayland
import qs.Commons
import "Popups.js" as Popups

// Where a bar panel opens: a card off its bar widget, <widget>, open while its
// <host> (the panel: bar, opened, close()) is. <wantWidth> and <wantHeight> are
// what the content would like, fitted to the screen and to <tallest>; <centred>
// puts the card in the middle of the bar; <keys> is the item that has the
// keyboard while it is open, mostly the PanelKeys round the content.
//
// It is a layer surface over the whole screen, not a popup of the bar: a popup
// opened by a key binding hears no keys.
PanelWindow {
  id: surface
  contentItem { x: Style.nudge; y: Style.nudge }

  required property Item host
  required property Item widget
  property bool open: host && host.opened === true
  property bool centred: false
  property Item keys: null
  property real wantWidth: Style.spacing.panelWidth
  property real wantHeight: 0
  property real tallest: 0

  property alias padding: card.padding
  default property alias content: card.content

  readonly property QtObject bar: host ? host.bar : null

  readonly property var _barWindow: widget ? widget.QsWindow.window : null
  readonly property size _screen: screen ? Qt.size(screen.width, screen.height) : Qt.size(0, 0)
  readonly property rect _barRect: Qt.rect(0, 0, _barWindow ? _barWindow.width : _screen.width, _barWindow ? _barWindow.height : 0)
  // How deep a click from the top still lands on the bar.
  readonly property real _barDepth: bar ? Math.max(bar.thickness, _barRect.height) + Style.gapsOut : 0
  // The widget's place in the bar's window; the watcher sees it move.
  readonly property point _widgetAt: {
    widgetMoves.transform
    return widget && _barWindow ? widget.mapToItem(_barWindow.contentItem, 0, 0) : Qt.point(0, 0)
  }

  readonly property real _cardWidth: Popups.cardWidth(wantWidth, Popups.room(_screen.width, Style.gapsOut, Style.gapsOut))
  readonly property real _cardHeight: Style.onPixel(Popups.cardHeight(wantHeight, card.verticalInset,
    Popups.room(_screen.height, _barRect.height + Style.gapsOut, Style.gapsOut), tallest), devicePixelRatio)

  // A gap past the bar, centred on the widget, a gap from every edge; on whole
  // pixels of the screen, or all that is in it is smeared at 125% and 150%.
  readonly property point _cardAt: {
    const gap = Style.gapsOut
    if (!widget || !bar) return Qt.point(gap, gap)
    const w = _cardWidth, h = _cardHeight
    const x = (centred ? _screen.width / 2 : _widgetAt.x + widget.width / 2) - w / 2
    const y = _barRect.bottom + gap
    return Qt.point(Style.onPixel(Popups.within(x, w, _screen.width, gap), devicePixelRatio),
      Style.onPixel(Popups.within(y, h, _screen.height, gap), devicePixelRatio))
  }

  property bool _settled: false
  // Opened in another panel's place: the card is there at once, its content
  // fades in.
  property bool _takingOver: false
  // Closed for another to open in its place: it goes at once.
  property bool _handingOver: false
  // Yet it keeps the keyboard, unseen, until that one has it: what is pressed
  // in between would go to the window below. PanelKeys passes it on.
  property bool _lending: false
  readonly property bool _takesKeys: open || host?.handingOver === true
    || _lending && !!bar?.popup && !bar.popupSurface?.hasKeys
  on_TakesKeysChanged: if (!_takesKeys) _settled = false

  // Whether it has the keyboard; a test, on a screen with none, says it. What
  // was pressed since the key that opened it, which Hyprland has kept
  // (data/hypr/typing.lua), can come then.
  property bool hasKeys: card.Window.active
  property var hyprland: Quickshell.env("HYPRLAND_INSTANCE_SIGNATURE") ? Hyprland : null
  onHasKeysChanged: if (hasKeys && open) hyprland?.dispatch("nova.give_keys")

  function close() {
    Popups.dismiss(surface)
  }

  function _onBar(y) {
    return y <= _barDepth
  }

  // Hands a click to the bar button under it; false when there is none.
  function _clickBar(x, y, button) {
    if (button !== Qt.LeftButton && button !== Qt.RightButton && button !== Qt.MiddleButton) return false
    const win = _barWindow
    if (!win || !win.contentItem || !bar) return false
    // The room past the outermost buttons is theirs, as on the bar itself.
    const edge = bar.edge ?? 0
    const spotX = Math.max(edge, Math.min(win.width - edge, x - _barRect.x)), spotY = y - _barRect.y
    const under = bar.buttons.filter(b => b.click && b.visible !== false && b.enabled !== false && b.opacity !== 0 && b.mapToItem && bar.inWindow(b, win))
      .filter(b => {
        const at = win.itemPosition(b)
        return spotX >= at.x && spotX <= at.x + b.width && spotY >= at.y && spotY <= at.y + b.height
      })
    if (under.length === 0) return false
    under[under.length - 1].click(button)
    return true
  }

  screen: _barWindow ? _barWindow.screen : null
  visible: _takesKeys || card.opacity > 0 || _takingOver
  color: "transparent"
  exclusionMode: ExclusionMode.Ignore
  anchors { left: true; right: true; top: true; bottom: true }
  mask: Region { width: surface._screen.width; height: surface._screen.height }

  WlrLayershell.namespace: "nova-keyboard-panel"
  WlrLayershell.layer: WlrLayer.Overlay
  // None the moment it closes, not after the fade. Exclusive at first, as
  // Hyprland gives an OnDemand surface the focus only when it maps; then
  // OnDemand, as Exclusive takes the pointer of every other monitor too.
  WlrLayershell.keyboardFocus: !_takesKeys ? WlrKeyboardFocus.None : _settled ? WlrKeyboardFocus.OnDemand : WlrKeyboardFocus.Exclusive

  // The bar has one panel open at a time.
  onOpenChanged: {
    if (open && keys) Qt.callLater(() => { if (surface.open && surface.keys) surface.keys.forceActiveFocus() })
    if (!bar) return
    const key = host || surface
    _handingOver = !open && !!host && host.handingOver === true
    _lending = _handingOver
    _takingOver = open && !!bar.popup && bar.popup !== key
    bar.claimPopup(key, open, surface)
  }

  TransformWatcher {
    id: widgetMoves
    a: surface._barWindow ? surface._barWindow.contentItem : null
    b: surface.widget
  }

  Timer {
    interval: 75
    running: surface.open && surface.backingWindowVisible && !surface._settled
    onTriggered: surface._settled = true
  }

  Timer {
    interval: 150
    running: surface._takingOver
    onTriggered: surface._takingOver = false
  }

  // Not for long, should that one not come.
  Timer {
    interval: 1000
    running: surface._lending
    onTriggered: surface._lending = false
  }

  Timer {
    interval: 1
    running: surface._handingOver
    onTriggered: surface._handingOver = false
  }

  // A click outside the card closes it; on the bar, it is the button's under it.
  MouseArea {
    property bool overBar: false

    anchors.fill: parent
    enabled: surface.open
    hoverEnabled: true
    acceptedButtons: Qt.AllButtons
    cursorShape: overBar ? Qt.PointingHandCursor : Qt.ArrowCursor

    onPositionChanged: mouse => overBar = surface._onBar(mouse.y)
    onExited: overBar = false
    // While still Exclusive, a click may be another monitor's, moved over.
    onClicked: mouse => {
      if (!(surface._settled && surface._onBar(mouse.y) && surface._clickBar(mouse.x, mouse.y, mouse.button)))
        surface.close()
    }
  }

  // Clicks on the card are the card's.
  MouseArea {
    anchors.fill: card
    acceptedButtons: Qt.AllButtons
  }

  // Every other monitor gets a clear surface that closes the card on a press:
  // one there never reaches this surface.
  Variants {
    model: surface.open ? Quickshell.screens : []

    PanelWindow {
      required property var modelData

      screen: modelData
      visible: surface.open && !!surface.screen && modelData.name !== surface.screen.name
      color: "transparent"
      exclusionMode: ExclusionMode.Ignore
      anchors { left: true; right: true; top: true; bottom: true }
      WlrLayershell.namespace: "nova-panel-elsewhere"
      WlrLayershell.layer: WlrLayer.Overlay
      WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

      MouseArea {
        anchors.fill: parent
        acceptedButtons: Qt.AllButtons
        onPressed: surface.close()
      }
    }
  }

  PopupFace {
    id: card
    x: surface._cardAt.x
    y: surface._cardAt.y
    width: surface._cardWidth
    height: surface._cardHeight
    shown: surface.open || surface._takingOver
    fades: !surface._takingOver && !surface._handingOver
    contentShown: surface.open || !surface._takingOver
    contentFades: surface._takingOver
  }
}
