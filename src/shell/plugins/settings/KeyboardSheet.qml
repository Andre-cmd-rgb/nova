import QtQuick
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "KeyboardModel.js" as Model

// Add a layout: xkb's layouts, found as they are typed, and the keys of the
// one chosen drawn under them before it is added.
SettingsSheet {
  id: sheet

  property var known: []
  property var chosen: []
  signal picked(string value)

  readonly property var found: Model.matching(known, search.text, chosen)
  readonly property var choice: found[list.currentIndex] || null
  // The keys drawn: `nova input preview`'s four rows, and the layout they
  // are of.
  property var keys: []
  property string drawn: ""

  function open() {
    search.text = ""
    list.currentIndex = 0
    list.positionViewAtBeginning()
    opened = true
    search.forceActiveFocus()
  }

  function add() {
    if (!choice) return
    opened = false
    picked(choice.value)
  }

  onCanceled: opened = false
  onChoiceChanged: if (opened) soon.restart()
  onOpenedChanged: if (opened) soon.restart()

  // Not one for each layout that Down runs past.
  Timer {
    id: soon
    interval: 80
    onTriggered: {
      if (!sheet.choice || reader.running || sheet.drawn === sheet.choice.value) return
      reader.layout = sheet.choice.value
      reader.running = true
    }
  }

  Process {
    id: reader
    property string layout: ""
    command: ["nova-input", "preview", layout]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        try {
          sheet.keys = JSON.parse(text)
        } catch (e) {
          sheet.keys = []
        }
        sheet.drawn = reader.layout
      }
    }
    onRunningChanged: if (!running) soon.restart()
  }

  Text {
    width: parent.width
    text: "Add a layout"
    color: Commons.Color.foreground
    font.family: Style.font.family
    font.pixelSize: Style.font.title
  }

  TextField {
    id: search
    width: parent.width
    placeholderText: "Search"
    onTextChanged: list.currentIndex = 0
    onAccepted: sheet.add()
    Keys.onPressed: event => {
      if (event.key === Qt.Key_Down) list.currentIndex = Math.min(sheet.found.length - 1, list.currentIndex + 1)
      else if (event.key === Qt.Key_Up) list.currentIndex = Math.max(0, list.currentIndex - 1)
      else return
      event.accepted = true
    }
  }

  ListView {
    id: list
    width: parent.width
    height: Style.space(180)
    clip: true
    boundsBehavior: Flickable.StopAtBounds
    model: sheet.found

    TouchpadScroll { flickable: list }

    delegate: Rectangle {
      id: option
      required property var modelData
      required property int index
      width: list.width
      height: Style.space(28)
      radius: Style.smallRadius
      color: ListView.isCurrentItem ? Style.selectedFill : hover.hovered ? Style.hoverFill : "transparent"
      Accessible.role: Accessible.ListItem
      Accessible.name: modelData.name

      HoverHandler { id: hover }
      TapHandler {
        onTapped: {
          list.currentIndex = option.index
          search.forceActiveFocus()
        }
        onDoubleTapped: sheet.add()
      }

      Text {
        anchors.verticalCenter: parent.verticalCenter
        x: Style.space(10)
        width: parent.width - 2 * x
        text: option.modelData.name
        textFormat: Text.PlainText
        elide: Text.ElideRight
        color: Commons.Color.foreground
        font.family: Style.font.family
        font.pixelSize: Style.font.body
      }
    }

    Caption {
      anchors.centerIn: parent
      visible: sheet.found.length === 0
      text: sheet.known.length === 0 ? "The layouts could not be read. Open this page again." : "No results"
    }
  }

  // Each row starts further in, as on a keyboard; the third, 1.8 keys in, is
  // the longest.
  Column {
    id: board
    readonly property real gap: Style.space(3)
    readonly property real key: Math.floor((width - 11 * gap) / 13.8)
    width: parent.width
    spacing: gap
    opacity: sheet.choice && sheet.drawn === sheet.choice.value ? 1 : 0.4
    Behavior on opacity { NumberAnimation { duration: Style.motion.quick } }
    Accessible.role: Accessible.StaticText
    Accessible.name: sheet.keys.map(row => row.map(k => k[0]).join(" ")).join("\n")

    Repeater {
      model: 4
      Row {
        id: line
        required property int index
        readonly property var types: sheet.keys[index] || []
        x: Math.round([0, 1.5, 1.8, 1.1][index] * board.key)
        spacing: board.gap
        Repeater {
          model: [13, 12, 12, 11][line.index]
          Rectangle {
            id: cap
            required property int index
            readonly property var types: line.types[index] || ["", ""]
            // A letter's key says it once, in capitals, as keyboards do.
            readonly property bool letter: types[0] !== types[1] && types[0].toUpperCase() === types[1]
            width: board.key
            height: Math.round(board.key * 1.25)
            radius: Style.smallRadius
            color: Style.normalFillFor(Commons.Color.foreground)
            Text {
              anchors.horizontalCenter: parent.horizontalCenter
              anchors.bottom: cap.letter ? undefined : parent.bottom
              anchors.verticalCenter: cap.letter ? parent.verticalCenter : undefined
              text: cap.letter ? cap.types[1] : cap.types[0]
              textFormat: Text.PlainText
              color: Commons.Color.foreground
              font.family: Style.font.family
              font.pixelSize: cap.letter ? Style.font.bodySmall : Math.min(Style.font.bodySmall, Math.floor(board.key * 0.42))
            }
            Text {
              anchors.horizontalCenter: parent.horizontalCenter
              anchors.top: parent.top
              visible: !cap.letter
              text: cap.types[1]
              textFormat: Text.PlainText
              color: Commons.Color.quieter(Commons.Color.foreground, Commons.Color.background, 0.6)
              font.family: Style.font.family
              font.pixelSize: Math.min(Style.font.bodySmall, Math.floor(board.key * 0.42))
            }
          }
        }
      }
    }
  }

  Row {
    anchors.right: parent.right
    spacing: Style.space(8)
    Button { text: "Cancel"; bordered: true; tabStop: true; onClicked: sheet.opened = false }
    Button {
      text: "Add"
      bordered: true
      tabStop: true
      enabled: sheet.choice !== null
      opacity: enabled ? 1 : 0.4
      onClicked: sheet.add()
    }
  }
}
