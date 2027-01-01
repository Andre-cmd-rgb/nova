import QtQuick
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// The sums worked out before, newest first: one clicked comes back, as with
// the Up key.
Item {
  id: pane

  required property var calculator
  readonly property int walked: calculator.walked
  onWalkedChanged: if (walked >= 0) past.positionViewAtIndex(walked, ListView.Contain)

  component Words: Text {
    width: parent.width
    horizontalAlignment: Text.AlignRight
    color: Commons.Color.foreground
    font.family: Style.font.family
    font.pixelSize: Style.font.body
    elide: Text.ElideLeft
    textFormat: Text.PlainText
  }

  Words {
    id: title
    x: pane.calculator.pad
    width: clear.x - x
    height: pane.calculator.pad + pane.calculator.headerHeight
    horizontalAlignment: Text.AlignLeft
    verticalAlignment: Text.AlignVCenter
    text: "History"
    font.pixelSize: Style.font.title
    font.bold: true
    elide: Text.ElideRight
  }

  Button {
    id: clear
    anchors.right: parent.right
    anchors.rightMargin: pane.calculator.pad
    anchors.verticalCenter: title.verticalCenter
    visible: pane.calculator.history.length > 0
    text: "Clear"
    tabStop: true
    Accessible.role: Accessible.Button
    Accessible.name: "Clear the history"
    onClicked: pane.calculator.forget()
  }

  ListView {
    id: past
    anchors.top: title.bottom
    anchors.bottom: parent.bottom
    width: parent.width
    clip: true
    model: pane.calculator.history
    boundsBehavior: Flickable.StopAtBounds

    delegate: Pressable {
      id: entry
      required property var modelData
      required property int index

      x: Style.space(6)
      width: ListView.view.width - 2 * x
      height: both.height + Style.space(12)
      radius: Style.smallRadius
      fillState: _pointer.pressed ? "pressed" : _pointer.containsMouse ? "hover-cursor" : index === pane.walked ? "selected" : ""
      onClicked: pane.calculator.recall(modelData)

      Accessible.role: Accessible.Button
      Accessible.name: modelData.expression + " = " + modelData.result
      Accessible.onPressAction: clicked()

      Column {
        id: both
        x: pane.calculator.pad - entry.x
        width: parent.width - 2 * x
        anchors.verticalCenter: parent.verticalCenter
        spacing: Style.space(2)

        Words {
          text: entry.modelData.expression
          color: Commons.Color.mutedText
          font.pixelSize: Style.font.bodySmall
        }
        Words {
          text: entry.modelData.result
          font.pixelSize: Style.font.heading
        }
      }
    }

    TouchpadScroll {
      anchors.fill: parent
      flickable: past
    }
  }

  Words {
    anchors.centerIn: past
    width: parent.width - 2 * pane.calculator.pad
    visible: pane.calculator.history.length === 0
    horizontalAlignment: Text.AlignHCenter
    text: "No sums yet"
    color: Commons.Color.mutedText
    elide: Text.ElideRight
  }
}
