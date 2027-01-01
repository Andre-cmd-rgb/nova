import QtQuick
import Quickshell
import Quickshell.Wayland
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// What was just taken, small in the corner for a few seconds: a click marks it
// up, a drag hands the file to a window, and under the pointer it waits and
// shows what else there is. A right click puts it away.
PanelWindow {
  id: corner

  // { still, file, screen }: the picture shown, a copy only Nova can write,
  // where what was taken is, and the screen it is shown on. An app that may
  // write there could have swapped it.
  property var shot: null
  readonly property bool video: !!shot && !/\.png$/.test(shot.file)
  property bool up: false
  // Whether this shot has been up, and is done once it has faded.
  property bool seen: false
  property bool pointed: over.hovered

  signal markup()
  signal gone()

  function leave() {
    up = false
  }

  function run(command) {
    Quickshell.execDetached(command)
    leave()
  }

  function inFiles() {
    run(["gdbus", "call", "--session", "--dest", "org.freedesktop.FileManager1", "--object-path", "/org/freedesktop/FileManager1",
      "--method", "org.freedesktop.FileManager1.ShowItems", "['" + Util.fileUrl(shot.file).replace(/'/g, "%27") + "']", ""])
  }

  onUpChanged: if (up) seen = true
  onShotChanged: {
    seen = false
    up = false
  }

  visible: up || card.opacity > 0
  color: "transparent"
  anchors {
    right: true
    bottom: true
  }
  implicitWidth: card.width + 2 * card.edgeRoom
  implicitHeight: card.height + 2 * card.edgeRoom
  WlrLayershell.layer: WlrLayer.Overlay
  WlrLayershell.namespace: "nova-capture-corner"
  WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
  mask: Region { item: card }

  Timer {
    interval: 6000
    running: corner.up && !corner.pointed && !press.drag.active
    onTriggered: corner.leave()
  }

  BorderSurface {
    id: card

    readonly property int edgeRoom: Style.space(16)
    // The picture as it fits in the corner, never larger than it is.
    readonly property real fit: Math.min(1, Style.space(240) / Math.max(1, picture.implicitWidth), Style.space(160) / Math.max(1, picture.implicitHeight))

    x: edgeRoom
    y: edgeRoom
    width: inset.left + Math.max(actions.implicitWidth + 2 * Style.spacing.md, Math.round(picture.implicitWidth * fit)) + inset.right
    height: inset.top + Math.max(actions.implicitHeight + 2 * Style.spacing.md, Math.round(picture.implicitHeight * fit)) + inset.bottom
    padding: Style.spacing.sm
    radius: Style.cornerRadius
    color: Commons.Color.popups.background
    frame: Border.surfaceSpec("popups", "border", Commons.Color.popups.border, Style.surfaceBorderWidth)
    opacity: corner.up ? 1 : 0
    onOpacityChanged: if (opacity === 0 && corner.seen && !corner.up) corner.gone()
    transform: Translate {
      x: corner.up ? 0 : card.edgeRoom
      Behavior on x { NumberAnimation { duration: corner.up ? Style.motion.pop : Style.motion.quick; easing.type: Easing.OutCubic } }
    }

    Behavior on opacity { NumberAnimation { duration: corner.up ? Style.motion.pop : Style.motion.quick; easing.type: Easing.OutCubic } }

    Accessible.role: Accessible.Button
    Accessible.name: corner.video ? "Show the recording in Files" : "Mark up the screenshot"
    Accessible.onPressAction: corner.video ? corner.inFiles() : corner.markup()

    HoverHandler { id: over }

    Image {
      id: picture
      anchors.fill: parent
      anchors.margins: card.inset.left
      // picture-paths: the copy nova-capture-screenshot made, in Nova's own folder
      source: corner.shot ? Util.fileUrl(corner.shot.still) : ""
      asynchronous: Util.loadsAsync(source)
      sourceSize: Qt.size(Style.space(480), Style.space(320))
      cache: false
      fillMode: Image.PreserveAspectFit
      mipmap: true
      onStatusChanged: if (status === Image.Ready || status === Image.Error) corner.up = true
    }

    MouseArea {
      id: press
      anchors.fill: parent
      acceptedButtons: Qt.LeftButton | Qt.RightButton
      cursorShape: Qt.PointingHandCursor
      drag.target: carried
      onClicked: mouse => {
        if (mouse.button === Qt.RightButton) corner.leave()
        else if (corner.video) corner.inFiles()
        else corner.markup()
      }
    }

    Item {
      id: carried
      Drag.active: press.drag.active
      Drag.dragType: Drag.Automatic
      Drag.supportedActions: Qt.CopyAction
      Drag.mimeData: ({ "text/uri-list": corner.shot ? Util.fileUrl(corner.shot.file) + "\r\n" : "" })
      Drag.imageSource: picture.source
      Drag.imageSourceSize: Qt.size(picture.paintedWidth, picture.paintedHeight)
      Drag.onDragFinished: action => {
        x = 0
        y = 0
        if (action !== Qt.IgnoreAction) corner.leave()
      }
    }

    // A recording, by its first frame.
    Text {
      anchors.centerIn: parent
      visible: corner.video && !actions.visible
      text: "\u{F040C}"
      textFormat: Text.PlainText
      color: "white"
      style: Text.Outline
      styleColor: Qt.rgba(0, 0, 0, 0.5)
      font.family: Style.font.family
      font.pixelSize: Style.font.heroGlyph
    }

    Rectangle {
      anchors.fill: actions
      anchors.margins: -Style.spacing.sm
      visible: actions.visible
      radius: Style.cornerRadius
      color: Commons.Color.popups.background
    }

    Row {
      id: actions
      anchors.horizontalCenter: parent.horizontalCenter
      anchors.bottom: parent.bottom
      anchors.bottomMargin: card.inset.bottom + Style.spacing.md
      visible: corner.pointed
      spacing: Style.spacing.sm

      PanelActionButton {
        visible: !corner.video
        iconText: "\u{F03EB}"
        tooltipText: "Mark up"
        foreground: Commons.Color.popups.text
        onClicked: corner.markup()
      }

      PanelActionButton {
        iconText: "\u{F024B}"
        tooltipText: "Show in Files"
        foreground: Commons.Color.popups.text
        onClicked: corner.inFiles()
      }

      PanelActionButton {
        iconText: "\u{F0A7A}"
        tooltipText: "Move to the trash"
        foreground: Commons.Color.popups.text
        onClicked: corner.run(["gio", "trash", "--", corner.shot.file])
      }
    }
  }
}
