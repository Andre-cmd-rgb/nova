import QtQuick
import qs.Commons
import qs.Commons as Commons

// A button on the bar: <text>, in the urgent colour while <urgent>, a click from
// any button, the wheel, and a tooltip, <tip>. It is as thick as the bar and as
// long as its text and <margin> at each end; one that draws its own content says
// <hasContent> and sets its size. With nothing to show it is gone, unless it
// <holdsPlace>; a <veiled> one is unseen and keeps its place.
//
// The bar lists its buttons, so that a click on the bar under an open panel's
// surface still reaches the one there.
Item {
  id: button

  property var bar: null
  property string text: ""
  property string tip: ""
  property bool urgent: false
  property color foreground: bar ? bar.textColour : Commons.Color.foreground
  property real fontSize: Style.font.body
  property bool hasContent: text !== ""
  property bool holdsPlace: false
  property bool veiled: false
  property bool pressable: true
  property real margin: 8.5
  // The click that opens its menu, where it has one: Down's, on the bar's keys.
  property int menuClick: 0

  readonly property int thickness: bar ? bar.thickness : Style.bar.sizeHorizontal
  readonly property string fontFamily: bar ? bar.fontFamily : Style.font.family
  // The bar shows the tooltip of a button that is pointed at, shown and
  // pressable.
  readonly property bool pointedAt: visible && pressable && !veiled && hand.containsMouse
  // The keys' cursor is on it (BarKeys).
  readonly property bool lit: !!bar && bar.keys?.lit === button
  // The text's own width, for marks lined up with the words rather than
  // the button.
  readonly property real textWidth: words.implicitWidth
  // What the text, or a glyph drawn in its place, is drawn in.
  property color ink: urgent ? (bar ? bar.urgent : Commons.Color.urgent) : foreground

  signal clicked(int which)
  signal scrolled(int delta)
  // The pointer came onto the button or left it; the tooltip has been asked
  // for or taken back already.
  signal crossed(bool over)

  // A click, from the pointer or passed on by the bar: the tooltip goes
  // first, and another widget's menu.
  function click(which) {
    if (bar) bar.tip.withdraw(button)
    bar?.pressed?.(button)
    clicked(which)
  }

  // The bar whose list it is on.
  property var _listedOn: null

  // Off the list of the bar it was on, onto <next>'s.
  function _list(next) {
    _listedOn?.listButton(button, false)
    _listedOn = next
    next?.listButton(button, true)
  }

  Accessible.role: Accessible.Button
  Accessible.name: tip || text
  Accessible.ignored: veiled || !pressable
  Accessible.focused: lit
  Accessible.onPressAction: click(Qt.LeftButton)

  visible: hasContent || holdsPlace
  opacity: hasContent && !veiled ? 1 : 0
  implicitWidth: Math.max(12, Style.barSize(12), words.implicitWidth + 2 * Style.spaceReal(margin))
  implicitHeight: thickness

  onBarChanged: _list(bar)
  Component.onCompleted: _list(bar)
  Component.onDestruction: _list(null)
  // Hidden, veiled, made inert or left: the tooltip goes too.
  onPointedAtChanged: if (!pointedAt && bar) bar.tip.withdraw(button)

  Behavior on opacity {
    NumberAnimation { duration: Style.motion.quick; easing.type: Easing.OutCubic }
  }

  Loader {
    anchors.fill: parent
    anchors.margins: Style.space(2)
    active: button.lit
    // The keyboard's ring, in the text's colour: that reads on any bar.
    sourceComponent: ControlFace {
      fillState: "focus"
      tint: button.ink
      frame: Border.flat(button.ink, Style.focusBorderWidth)
    }
  }

  Text {
    id: words
    anchors.centerIn: parent
    anchors.horizontalCenterOffset: Style.nudge
    text: button.text
    textFormat: Text.PlainText
    renderType: Text.NativeRendering
    horizontalAlignment: Text.AlignHCenter
    verticalAlignment: Text.AlignVCenter
    color: button.ink
    font.family: button.fontFamily
    font.pixelSize: button.fontSize

    // Not while the bar recolours everything at once.
    Behavior on color {
      enabled: !button.bar || button.bar.textFades
      ColorAnimation { duration: Style.motion.quick }
    }
  }

  MouseArea {
    id: hand
    anchors.fill: parent
    enabled: button.pressable
    hoverEnabled: true
    cursorShape: Qt.PointingHandCursor
    acceptedButtons: Qt.LeftButton | Qt.MiddleButton | Qt.RightButton
    onEntered: {
      if (button.bar) button.bar.tip.ask(button, button.tip)
      button.crossed(true)
    }
    onExited: button.crossed(false)
    onClicked: mouse => button.click(mouse.button)
    onWheel: wheel => button.scrolled(wheel.angleDelta.y)
  }
}
