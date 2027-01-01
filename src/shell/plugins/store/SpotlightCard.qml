import QtQuick
import qs.Commons
import qs.Commons as Commons

// A large card at the top of the front page: an app's first picture, and the
// app under it.
Item {
  id: card

  property var store: null
  property var app: null
  property string file: ""

  implicitHeight: picture.height + foot.height + Style.space(12)
  activeFocusOnTab: true

  Keys.onReturnPressed: store.show(app)
  Keys.onEnterPressed: store.show(app)
  Keys.onSpacePressed: store.show(app)
  Accessible.role: Accessible.Button
  Accessible.name: app ? app.name : ""
  Accessible.description: app ? app.summary || "" : ""
  Accessible.onPressAction: store.show(app)

  HoverHandler {
    id: hover
    cursorShape: Qt.PointingHandCursor
  }
  TapHandler { onTapped: card.store.show(card.app) }

  Picture {
    id: picture
    width: parent.width
    height: Math.round(width * 10 / 16)
    file: card.file

    AppIcon {
      anchors.centerIn: parent
      visible: !picture.ready
      app: card.app
      size: Style.space(64)
    }
    Rectangle {
      anchors.fill: parent
      radius: picture.corner
      color: hover.hovered ? Qt.alpha(Commons.Color.foreground, 0.05) : "transparent"
      border.width: card.activeFocus ? Style.chosenBorderWidth : 0
      border.color: Commons.Color.accent
    }
  }

  Item {
    id: foot
    anchors.top: picture.bottom
    anchors.topMargin: Style.space(12)
    width: parent.width
    height: Math.max(icon.height, words.implicitHeight, action.implicitHeight)

    AppIcon {
      id: icon
      anchors.verticalCenter: parent.verticalCenter
      app: card.app
      size: Style.space(36)
    }
    Column {
      id: words
      anchors.left: icon.right
      anchors.leftMargin: Style.space(10)
      anchors.right: action.left
      anchors.rightMargin: Style.space(8)
      anchors.verticalCenter: parent.verticalCenter
      spacing: Style.space(2)
      Text {
        width: parent.width
        text: card.app ? card.app.name : ""
        color: Commons.Color.foreground
        font.family: Style.font.family
        font.pixelSize: Style.font.body
        font.bold: true
        elide: Text.ElideRight
        textFormat: Text.PlainText
      }
      Caption {
        width: parent.width
        text: card.app ? card.app.summary || "" : ""
        wrapMode: Text.NoWrap
        elide: Text.ElideRight
      }
    }
    AppAction {
      id: action
      anchors.right: parent.right
      anchors.verticalCenter: parent.verticalCenter
      app: card.app
      store: card.store
    }
  }
}
