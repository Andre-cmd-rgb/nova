import QtQuick
import QtQuick.Controls
import Quickshell
import qs.Commons
import qs.Commons as Commons
import "Options.js" as Options

// The open list of a Dropdown, eight rows at most before it scrolls. Up and
// Down (k and j) move, Return and Enter choose, Escape closes, and letters
// typed go to the first option that starts with them.
Popup {
  id: popup

  required property Item owner

  property string _typed: ""

  function _seek(text) {
    _typed += text.toLowerCase()
    forgets.restart()
    const at = owner.options.findIndex(option => Options.labelOf(option).toLowerCase().startsWith(_typed))
    if (at >= 0) rows.currentIndex = at
  }

  implicitHeight: Math.min(owner.options.length, 8) * owner.popupRowHeight + 2 * padding
  padding: Style.spacing.xs
  focus: true

  enter: Transition { NumberAnimation { property: "opacity"; from: 0; to: 1; duration: Style.motion.quick } }
  exit: Transition { NumberAnimation { property: "opacity"; to: 0; duration: Style.motion.quick } }

  // The keys work from the first frame on, not once it has faded in.
  onAboutToShow: rows.currentIndex = Math.max(0, Options.find(owner.options, owner.value))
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

    Keys.priority: Keys.BeforeItem
    Keys.onPressed: event => {
      const last = count - 1
      if (event.key === Qt.Key_Escape) popup.close()
      else if (event.key === Qt.Key_Down || event.text === "j" && !popup._typed) currentIndex = Math.min(last, currentIndex + 1)
      else if (event.key === Qt.Key_Up || event.text === "k" && !popup._typed) currentIndex = Math.max(0, currentIndex - 1)
      else if (event.key === Qt.Key_Home) currentIndex = 0
      else if (event.key === Qt.Key_End) currentIndex = last
      else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) popup.owner.choose(currentIndex)
      else if (event.text > " " && event.key !== Qt.Key_Delete) popup._seek(event.text)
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

      Text {
        anchors.verticalCenter: parent.verticalCenter
        x: Style.spacing.md
        width: option.width - 2 * x
        textFormat: Text.PlainText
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
