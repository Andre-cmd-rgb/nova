import QtQuick
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// An app's pictures, large, over the whole window. The arrows go through
// them; Escape or a click is the way back.
Rectangle {
  id: viewer

  // [{ file, caption }]
  property var pictures: []
  property int at: 0
  readonly property var shown: pictures[at] || null

  signal closed()

  function step(by) {
    if (pictures[at + by]) at += by
  }

  visible: shown !== null
  color: Qt.alpha(Commons.Color.background, 0.97)

  // Nothing behind it is clicked or reached by Tab.
  MouseArea {
    anchors.fill: parent
    hoverEnabled: true
    onClicked: viewer.closed()
    onWheel: wheel => wheel.accepted = true
  }
  Keys.onPressed: event => {
    if (event.key === Qt.Key_Left) step(-1)
    else if (event.key === Qt.Key_Right) step(1)
    else if ([Qt.Key_Escape, Qt.Key_Return, Qt.Key_Enter, Qt.Key_Space, Qt.Key_Back].indexOf(event.key) >= 0) closed()
    event.accepted = true
  }

  Image {
    id: picture
    anchors.top: parent.top
    anchors.bottom: foot.top
    anchors.left: parent.left
    anchors.right: parent.right
    anchors.margins: Style.space(24)
    anchors.leftMargin: Style.space(64)
    anchors.rightMargin: Style.space(64)
    // picture-paths: a Picture's, downloaded by nova-apps-shots
    source: viewer.shown ? Util.fileUrl(viewer.shown.file) : ""
    sourceSize: Qt.size(Math.ceil(viewer.width * 2), Math.ceil(viewer.height * 2))
    fillMode: Image.PreserveAspectFit
    asynchronous: Util.loadsAsync(source)
    smooth: true
    mipmap: true
  }

  Button {
    visible: viewer.at > 0
    anchors.left: parent.left
    anchors.leftMargin: Style.space(12)
    anchors.verticalCenter: picture.verticalCenter
    iconText: "󰅁"
    Accessible.name: "Previous picture"
    onClicked: viewer.step(-1)
  }
  Button {
    visible: viewer.at < viewer.pictures.length - 1
    anchors.right: parent.right
    anchors.rightMargin: Style.space(12)
    anchors.verticalCenter: picture.verticalCenter
    iconText: "󰅂"
    Accessible.name: "Next picture"
    onClicked: viewer.step(1)
  }

  Item {
    id: foot
    anchors.left: parent.left
    anchors.right: parent.right
    anchors.bottom: parent.bottom
    anchors.margins: Style.space(20)
    height: Math.max(done.implicitHeight, said.implicitHeight)

    Caption {
      id: said
      anchors.left: parent.left
      anchors.right: done.left
      anchors.rightMargin: Style.space(16)
      anchors.verticalCenter: parent.verticalCenter
      text: [viewer.pictures.length > 1 ? (viewer.at + 1) + " of " + viewer.pictures.length : "", viewer.shown ? viewer.shown.caption : ""].filter(Boolean).join(" · ")
      maximumLineCount: 2
      elide: Text.ElideRight
    }
    Button {
      id: done
      anchors.right: parent.right
      anchors.verticalCenter: parent.verticalCenter
      bordered: true
      text: "Close"
      onClicked: viewer.closed()
    }
  }
}
