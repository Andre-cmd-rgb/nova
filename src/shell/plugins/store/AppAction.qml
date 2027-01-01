import QtQuick
import qs.Commons
import qs.Ui

// An app's one button in a list, Get or Open, or how far its job is.
Item {
  id: action

  required property var app
  required property var store
  readonly property var st: store.statusOf(app)

  implicitWidth: Math.max(Style.space(64), button.implicitWidth)
  implicitHeight: button.implicitHeight

  Button {
    id: button
    anchors.fill: parent
    visible: action.st.action === "get" || action.st.action === "open"
    text: action.st.action === "open" ? "Open" : "Get"
    bordered: true
    onClicked: {
      if (action.st.action === "open") action.store.launch(action.app)
      else action.store.install(action.app, action.app.sources[0])
    }
  }

  Caption {
    anchors.centerIn: parent
    visible: action.st.action === "busy"
    text: action.st.progress >= 0 ? Math.round(action.st.progress * 100) + "%" : "…"
  }
}
