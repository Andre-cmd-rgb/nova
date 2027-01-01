import QtQuick
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "StoreModel.js" as Model

// What can be done with an installed app, or with its job: Open, and Remove
// after a second click that says what goes.
Row {
  id: buttons

  property var app: null
  property var store: null
  property var st: null
  property var from: null
  property bool confirming: false

  onStChanged: if (st.action !== "open") confirming = false
  spacing: Style.space(8)

  Button {
    visible: buttons.st.action === "open" && !buttons.confirming
    tabStop: true
    bordered: true
    text: "Open"
    onClicked: buttons.store.launch(buttons.app)
  }
  Button {
    visible: buttons.st.action === "open" && !buttons.confirming && buttons.st.kept === ""
    tabStop: true
    bordered: true
    text: "Remove…"
    onClicked: {
      buttons.confirming = true
      cancel.forceActiveFocus()
    }
  }
  Caption {
    anchors.verticalCenter: parent.verticalCenter
    visible: buttons.confirming
    text: buttons.confirming ? Model.removalText(buttons.store.apps, buttons.app, buttons.from) : ""
  }
  Button {
    visible: buttons.confirming
    tabStop: true
    bordered: true
    foreground: Commons.Color.urgent
    text: "Remove"
    onClicked: {
      buttons.confirming = false
      buttons.store.remove(buttons.app)
    }
  }
  Button {
    id: cancel
    visible: buttons.confirming
    tabStop: true
    bordered: true
    text: "Cancel"
    onClicked: buttons.confirming = false
  }
  Button {
    visible: buttons.st.action === "busy" && buttons.st.cancel
    tabStop: true
    bordered: true
    text: "Stop"
    onClicked: buttons.store.cancel(buttons.app.id)
  }
}
