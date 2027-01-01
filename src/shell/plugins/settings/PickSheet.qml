import QtQuick
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "Pick.js" as Pick

// A sheet to pick one of a long list from, found as it is typed: Up and Down
// move along the ones found, Return or a click picks the one lit, Escape or
// Cancel closes it. A choice is { value, name, detail }; a search finds all
// three (Pick.js), or as <match> says.
SettingsSheet {
  id: sheet

  property string title: ""
  property var choices: []
  // Said while there are no choices, and when a search finds none.
  property string emptyText: ""
  property string nothingText: "Nothing found"
  property var match: Pick.matching
  signal picked(string value)

  readonly property var found: match(choices, search.text)

  // Where the pointer was last over the list, in the window.
  property point pointerAt: Qt.point(NaN, NaN)

  // Opens with the search empty and <value>, the one in use, lit.
  function open(value) {
    search.text = ""
    opened = true
    list.currentIndex = Pick.indexOf(found, value)
    list.positionViewAtIndex(list.currentIndex, ListView.Center)
    pointerAt = Qt.point(NaN, NaN)
    search.forceActiveFocus()
  }

  // Lights the row under the pointer once it moves: one at rest, which the
  // list scrolls or opens under, would take the light from the keys.
  function follow(scene) {
    const seen = !isNaN(pointerAt.x)
    const moved = scene.x !== pointerAt.x || scene.y !== pointerAt.y
    pointerAt = scene
    if (!seen || !moved) return
    const at = list.mapFromItem(null, scene.x, scene.y)
    const index = list.indexAt(at.x + list.contentX, at.y + list.contentY)
    if (index >= 0) list.currentIndex = index
  }

  function pick(index) {
    if (index < 0 || index >= found.length) return
    opened = false
    picked(found[index].value)
  }

  onCanceled: opened = false

  Text {
    width: parent.width
    text: sheet.title
    textFormat: Text.PlainText
    color: Commons.Color.foreground
    font.family: Style.font.family
    font.pixelSize: Style.font.title
  }

  TextField {
    id: search
    width: parent.width
    placeholderText: "Search"
    onTextChanged: list.currentIndex = 0
    onAccepted: sheet.pick(list.currentIndex)
    Keys.onPressed: function (event) {
      if (event.key === Qt.Key_Down) list.currentIndex = Math.min(sheet.found.length - 1, list.currentIndex + 1)
      else if (event.key === Qt.Key_Up) list.currentIndex = Math.max(0, list.currentIndex - 1)
      else return
      event.accepted = true
    }
  }

  ListView {
    id: list
    width: parent.width
    height: Style.space(260)
    clip: true
    boundsBehavior: Flickable.StopAtBounds
    model: sheet.found

    TouchpadScroll { flickable: list }

    HoverHandler {
      onPointChanged: sheet.follow(point.scenePosition)
    }

    delegate: Rectangle {
      id: choice
      required property var modelData
      required property int index
      width: list.width
      height: Style.space(32)
      radius: Style.cornerRadius
      color: ListView.isCurrentItem ? Style.selectedFill : "transparent"
      Accessible.role: Accessible.ListItem
      Accessible.name: [modelData.name, modelData.detail].filter(Boolean).join(", ")
      Accessible.selected: ListView.isCurrentItem
      Accessible.focused: ListView.isCurrentItem
      Accessible.onPressAction: sheet.pick(index)

      TapHandler {
        onTapped: sheet.pick(choice.index)
      }

      Text {
        id: name
        anchors.left: parent.left
        anchors.right: detail.left
        anchors.verticalCenter: parent.verticalCenter
        anchors.leftMargin: Style.space(10)
        anchors.rightMargin: Style.space(10)
        text: choice.modelData.name
        textFormat: Text.PlainText
        elide: Text.ElideRight
        color: Commons.Color.foreground
        font.family: Style.font.family
        font.pixelSize: Style.font.body
      }

      Caption {
        id: detail
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        anchors.rightMargin: Style.space(10)
        width: Math.min(implicitWidth, choice.width * 0.5)
        text: choice.modelData.detail || ""
        wrapMode: Text.NoWrap
        elide: Text.ElideRight
      }
    }

    Caption {
      anchors.centerIn: parent
      visible: sheet.found.length === 0
      text: sheet.choices.length === 0 ? sheet.emptyText : sheet.nothingText
    }
  }

  Row {
    anchors.right: parent.right
    Button { text: "Cancel"; bordered: true; tabStop: true; onClicked: sheet.opened = false }
  }
}
