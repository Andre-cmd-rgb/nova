import QtQuick
import QtQuick.Controls
import Quickshell
import qs.Commons
import qs.Commons as Commons
import "Options.js" as Options

// The open list of a Dropdown, below its field, or above it where the window
// ends too soon and there is more room. Up and Down (k and j) move, Return,
// Enter and Space choose, Escape closes, and letters typed go to the first
// option that starts with them.
Popup {
  id: popup

  required property Item owner

  property string _typed: ""
  property bool _above: false
  property real _room: Infinity

  function _seek(text) {
    _typed += text.toLowerCase()
    forgets.restart()
    const at = owner.options.findIndex(option => Options.labelOf(option).toLowerCase().startsWith(_typed))
    if (at >= 0) rows.currentIndex = at
  }

  // The window's room over the field and under it, a gap left at both ends.
  function _place() {
    const at = parent.mapToItem(null, 0, 0).y, gaps = 2 * Style.spacing.xs
    const over = at - gaps, under = parent.Window.height - at - parent.height - gaps
    _above = under < _wanted && over > under
    _room = Math.max(_above ? over : under, owner.popupRowHeight + 2 * padding)
  }

  // Cut through a row where there are more, so that it is seen to scroll.
  readonly property real _wanted: Math.min(owner.options.length, 8.5) * owner.popupRowHeight + 2 * padding

  implicitHeight: Math.min(_wanted, _room)
  y: _above ? -implicitHeight - Style.spacing.xs : (parent ? parent.height : 0) + Style.spacing.xs // none as its window goes
  padding: Style.spacing.xs
  focus: true
  // A press on the field is the field's, which closes it.
  closePolicy: Popup.CloseOnEscape | Popup.CloseOnPressOutsideParent

  enter: Transition { NumberAnimation { property: "opacity"; from: 0; to: 1; duration: Style.motion.quick } }
  exit: Transition { NumberAnimation { property: "opacity"; to: 0; duration: Style.motion.quick } }

  // The keys work from the first frame on, not once it has faded in.
  onAboutToShow: {
    _place()
    _typed = ""
    rows.currentIndex = Math.max(0, Options.find(owner.options, owner.value))
  }
  onOpened: rows.positionViewAtIndex(rows.currentIndex, ListView.Contain)

  Timer {
    id: forgets
    interval: 800
    onTriggered: popup._typed = ""
  }

  background: BorderSurface {
    radius: Style.cornerRadius
    color: popup.owner.background
    frame: Border.popupSpec(Commons.Color.popups.border, Style.normalBorderWidth)
  }

  contentItem: ListView {
    id: rows

    focus: true
    clip: true
    boundsBehavior: Flickable.StopAtBounds
    highlightMoveDuration: 0
    // By their values: the lit option stays lit as others come and go.
    model: ScriptModel { objectProp: "value"; values: popup.owner.options }
    currentIndex: -1

    Accessible.role: Accessible.List

    TouchpadScroll { flickable: rows }

    Keys.priority: Keys.BeforeItem
    Keys.onPressed: event => {
      const last = count - 1
      if (event.key === Qt.Key_Escape) popup.close()
      else if (event.key === Qt.Key_Down || event.text === "j" && !popup._typed) currentIndex = Math.min(last, currentIndex + 1)
      else if (event.key === Qt.Key_Up || event.text === "k" && !popup._typed) currentIndex = Math.max(0, currentIndex - 1)
      else if (event.key === Qt.Key_Home) currentIndex = 0
      else if (event.key === Qt.Key_End) currentIndex = last
      else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Space && !popup._typed) {
        if (!event.isAutoRepeat) popup.owner.choose(currentIndex)
      } else if (event.text >= " " && event.key !== Qt.Key_Delete) popup._seek(event.text)
      else return
      event.accepted = true
    }

    delegate: Rectangle {
      id: option

      required property var modelData
      required property int index
      readonly property bool chosen: Options.valueOf(modelData) === popup.owner.value

      width: rows.width
      height: popup.owner.popupRowHeight
      radius: Style.smallRadius
      color: index === rows.currentIndex ? Style.hoverFillFor(popup.owner.foreground) : "transparent"

      Accessible.role: Accessible.ListItem
      Accessible.name: Options.labelOf(modelData)
      Accessible.selected: chosen
      Accessible.onPressAction: popup.owner.choose(index)

      Text {
        anchors.verticalCenter: parent.verticalCenter
        x: Style.spacing.md
        width: option.width - 2 * x
        textFormat: Text.PlainText
        horizontalAlignment: Text.AlignLeft
        text: Options.labelOf(option.modelData)
        color: popup.owner.foreground
        font.family: popup.owner.fontFamily
        font.pixelSize: Style.font.body
        font.bold: option.chosen
        elide: Text.ElideRight
      }

      MouseArea {
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onPositionChanged: rows.currentIndex = option.index
        onClicked: popup.owner.choose(option.index)
      }
    }
  }
}
