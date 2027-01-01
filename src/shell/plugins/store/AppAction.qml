import QtQuick
import qs.Commons
import qs.Ui

// An app's one button in a list, Get or Open, or how far its job is. One that
// only the AUR has is got from its page, which says what that means.
Item {
  id: action

  required property var app
  required property var store
  readonly property var st: store.statusOf(app)
  readonly property bool unchecked: app.sources[0].kind === "aur"

  implicitWidth: Math.max(Style.space(64), button.implicitWidth)
  implicitHeight: button.implicitHeight

  Button {
    id: button
    anchors.fill: parent
    visible: action.st.action === "get" || action.st.action === "open"
    text: action.st.action === "open" ? "Open" : action.unchecked ? "Get…" : "Get"
    bordered: true
    onClicked: {
      if (action.st.action === "open") action.store.launch(action.app)
      else if (action.unchecked) action.store.show(action.app)
      else action.store.install(action.app, action.app.sources[0])
    }
  }

  Caption {
    anchors.centerIn: parent
    visible: action.st.action === "busy"
    text: action.st.progress >= 0 ? Math.round(action.st.progress * 100) + "%" : "…"
  }
}
