import QtQuick
import QtQuick.Effects
import QtQuick.Shapes
import qs.Commons
import qs.Commons as Commons
import "ImagePickerModel.js" as Model

// One picture of the picker's carousel: a slanted slice of it, or, in the
// middle, the whole of it. Everything follows from how far it is from the
// middle, so that the carousel glides as one. A click opens a slice; on the
// open one, it takes the picture.
Item {
  id: slice

  // Its picture's place in the picker's list.
  required property int modelData
  readonly property int index: modelData
  // ImagePicker.qml, whose picture this is.
  required property var picker

  readonly property var image: picker.images[index] ?? null
  readonly property int position: picker.positions[index] ?? -1
  readonly property bool chosen: position >= 0 && index === picker.chosen
  // In slices: 0 in the middle, less to the left. And how open it is for it.
  readonly property real away: position - picker.at
  readonly property real open: Math.max(0, 1 - Math.abs(away))

  // What it is made of is there once it is near, until the picker lets the
  // slice go, a little further on: going back and forth reads no picture
  // twice.
  property bool made: false
  readonly property bool near: position >= 0 && Math.abs(away) <= picker.beside + 1
  onNearChanged: if (near) made = true
  Component.onCompleted: made = near

  Accessible.role: Accessible.ListItem
  Accessible.name: image ? image.caption : ""
  Accessible.selected: chosen
  Accessible.focused: chosen
  Accessible.onPressAction: picker.choose(index)

  visible: near
  x: (picker.room.width - picker.expandedWidth) / 2 + (away <= 0 ? away * picker.pitch
    : away < 1 ? away * (picker.expandedWidth - picker.lean)
    : picker.expandedWidth - picker.lean + (away - 1) * picker.pitch)
  y: (picker.expandedHeight - height) / 2
  z: -Math.abs(away)
  width: picker.sliceWidth + (picker.expandedWidth - picker.sliceWidth) * open
  height: picker.sliceHeight + (picker.expandedHeight - picker.sliceHeight) * open

  Loader {
    anchors.fill: parent
    active: slice.made
    sourceComponent: Item {
      // The slice's shape, as the mask the picture is cut out by: a texture,
      // as the picture's, only while it shows.
      Item {
        id: outline
        anchors.fill: parent
        visible: false
        layer.enabled: slice.visible

        Parallelogram { inside: "white" }
      }

      Item {
        anchors.fill: parent
        layer.enabled: slice.visible
        layer.smooth: true
        layer.effect: MultiEffect {
          maskEnabled: true
          maskSource: outline
          maskThresholdMin: 0.3
          maskSpreadAtMin: 0.3
        }

        // Under a picture being read; and for one that cannot be, its name.
        Rectangle {
          anchors.fill: parent
          color: Commons.Color.popups.background

          Text {
            anchors.fill: parent
            anchors.margins: Style.space(12)
            visible: slice.chosen && !!slice.image && String(picture.source) === ""
              && !Pictures.waiting(picture.thumbnail, "", { thumb: picture.side })
            horizontalAlignment: Text.AlignHCenter
            verticalAlignment: Text.AlignVCenter
            textFormat: Text.PlainText
            text: slice.image ? Model.fileOf(slice.image.path) : ""
            color: slice.picker.ink
            font.family: Style.font.family
            font.pixelSize: Style.font.title
            wrapMode: Text.WrapAnywhere
            elide: Text.ElideRight
          }
        }

        Image {
          id: picture
          readonly property string thumbnail: slice.image ? slice.image.thumbnail : ""
          // Read at the pixels of the open slice, whatever this one shows,
          // so that gliding reads none again.
          readonly property size pixels: Qt.size(Math.round(slice.picker.expandedWidth * slice.picker.ratio),
            Math.round(slice.picker.expandedHeight * slice.picker.ratio))
          readonly property int side: Math.max(pixels.width, pixels.height)

          anchors.fill: parent
          // picture-paths: nova-theme's own thumbnail as it is
          // (Model.isThemeThumbnail); any other from a copy, as the rows and
          // the folders may name a pipe, or an SVG naming one
          source: Model.isThemeThumbnail(thumbnail, Commons.Color.stateHome, Commons.Backgrounds.share) ? Util.fileUrl(thumbnail)
            : Pictures.safe(thumbnail, "", { thumb: side })
          sourceSize: pixels
          fillMode: Image.PreserveAspectCrop
          autoTransform: true
          asynchronous: Util.loadsAsync(source)
          retainWhileLoading: true
        }

        Rectangle {
          anchors.fill: parent
          color: Util.alpha(Commons.Color.background, 0.2 * (1 - slice.open))
        }
      }

      Parallelogram {
        edge: slice.chosen ? slice.picker.selectedBorder : slice.picker.unselectedBorder
        edgeWidth: 1 + (Style.space(3) - 1) * slice.open
      }
    }
  }

  MouseArea {
    anchors.fill: parent
    cursorShape: Qt.PointingHandCursor
    onClicked: slice.chosen ? slice.picker.accept() : slice.picker.choose(slice.index)
  }

  // The slice's shape: filled <inside>, edged <edge> <edgeWidth> wide.
  component Parallelogram: Shape {
    id: shape

    property color inside: "transparent"
    property color edge: "transparent"
    property real edgeWidth: 1

    anchors.fill: parent
    antialiasing: true
    preferredRendererType: Shape.CurveRenderer

    ShapePath {
      fillColor: shape.inside
      strokeColor: shape.edge
      strokeWidth: shape.edgeWidth
      startX: slice.picker.lean; startY: 0
      PathLine { x: slice.width; y: 0 }
      PathLine { x: slice.width - slice.picker.lean; y: slice.height }
      PathLine { x: 0; y: slice.height }
      PathLine { x: slice.picker.lean; y: 0 }
    }
  }
}
