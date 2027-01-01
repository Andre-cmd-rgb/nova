import QtQuick
import qs.Commons
import qs.Ui

// A row of the front page: a few apps of one kind, in columns. One stop for
// Tab; the arrows go through its tiles.
Column {
  id: shelf

  property var store: null
  // The page it is on, which scrolls to where the keyboard goes.
  property PageScroll scroller: null
  property string title: ""
  property var apps: []
  // The page that has all of the kind, "" for none.
  property string all: ""
  readonly property int columns: Math.max(1, Math.floor(width / Style.space(300)))
  // Whole rows; the page of the kind has the rest.
  readonly property var shown: apps.slice(0, apps.length > columns ? apps.length - apps.length % columns : columns)
  onShownChanged: tiles.at = 0

  visible: apps.length > 0
  spacing: Style.space(8)

  Item {
    width: parent.width
    height: Math.max(heading.implicitHeight, seeAll.implicitHeight)
    PageTitle {
      id: heading
      part: true
      anchors.left: parent.left
      anchors.right: seeAll.left
      anchors.verticalCenter: parent.verticalCenter
      text: shelf.title
    }
    Button {
      id: seeAll
      visible: shelf.all !== ""
      anchors.right: parent.right
      // Its words in line with the buttons under it.
      anchors.rightMargin: -Style.space(10)
      anchors.verticalCenter: parent.verticalCenter
      tabStop: true
      text: "See all"
      onClicked: shelf.store.choose(shelf.all)
    }
  }

  Grid {
    id: tiles
    property int at: 0
    // In line with the heading, as AppGrid's.
    x: -Style.space(10)
    columns: shelf.columns
    activeFocusOnTab: true
    Accessible.role: Accessible.List
    Accessible.name: shelf.title
    Keys.onPressed: event => {
      var by = ({ [Qt.Key_Left]: -1, [Qt.Key_Right]: 1, [Qt.Key_Up]: -shelf.columns, [Qt.Key_Down]: shelf.columns })[event.key]
      if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) shelf.store.show(shelf.shown[at])
      else if (by !== undefined && shelf.shown[at + by]) {
        at += by
        shelf.scroller.reveal(each.itemAt(at))
      } else return
      event.accepted = true
    }

    Repeater {
      id: each
      model: shelf.shown
      delegate: AppTile {
        required property var modelData
        required property int index
        width: Math.floor((shelf.width + 2 * Style.space(10)) / shelf.columns)
        app: modelData
        store: shelf.store
        hasCursor: tiles.activeFocus && tiles.at === index
      }
    }
  }
}
