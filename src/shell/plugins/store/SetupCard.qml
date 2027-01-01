import QtQuick
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "StoreModel.js" as Model

// What the App Center lacks on this computer, and one button that brings it,
// for one password.
Rectangle {
  id: card

  property var store: null
  readonly property var missing: store.missing
  readonly property bool flatpak: missing.indexOf("flatpak") >= 0 || missing.indexOf("flathub") >= 0
  readonly property bool list: missing.indexOf("list") >= 0
  readonly property var st: Model.status({ sources: [] }, store.installed, store.jobs.jobs.setup || null, store.isAsked("setup"))
  readonly property bool needed: missing.length > 0 || st.action === "busy"

  implicitHeight: body.implicitHeight + 2 * Style.space(20)
  radius: Style.cornerRadius
  color: Qt.alpha(Commons.Color.accent, 0.1)

  Column {
    id: body
    anchors.left: parent.left
    anchors.right: parent.right
    anchors.top: parent.top
    anchors.margins: Style.space(20)
    spacing: Style.space(12)

    PageTitle {
      part: true
      width: parent.width
      wrapMode: Text.WordWrap
      text: card.flatpak && card.list ? "Set up the App Center"
        : card.flatpak ? "Add the apps of Flathub" : "Add CachyOS's list of apps"
    }
    Text {
      width: Math.min(parent.width, Style.space(560))
      text: (card.flatpak ? "Flathub has thousands of apps, many from their own developers, and each runs in a sandbox. They need Flatpak. " : "")
        + (card.list ? "CachyOS's own apps need a list with their names, pictures and descriptions. " : "")
        + "It is a small download, and asks for your password once."
      color: Commons.Color.foreground
      font.family: Style.font.family
      font.pixelSize: Style.font.body
      lineHeight: 1.15
      wrapMode: Text.WordWrap
      textFormat: Text.PlainText
    }
    Button {
      visible: card.st.action !== "busy"
      tabStop: true
      bordered: true
      selected: true
      text: "Set Up"
      onClicked: card.store.setUp()
    }
    Progress {
      visible: card.st.action === "busy"
      width: Math.min(parent.width, Style.space(320))
      st: card.st
    }
    Problem {
      width: parent.width
      st: card.st
      store: card.store
    }
  }
}
