import QtQuick
import Quickshell
import Quickshell.Wayland
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// One screen's background. A new picture fades in over the last.
//
// At rest it costs nothing: once a picture's frame is on screen the window
// keeps that buffer and draws no more (Ui/DrawOnChange), and the picture,
// 36 MB decoded at 3840x2400, is let go. A frame needed later (another
// size or scale, the next change) has it read again first, the old buffer
// on screen meanwhile.
PanelWindow {
  id: desktop

  required property var modelData
  // Background.qml, which says what to show.
  required property var plugin

  readonly property url picture: plugin.pictureOf(modelData)

  // The picture on screen; the one that fades in over it, or ""; and what the
  // one under it is read from meanwhile.
  property url shown: ""
  property url incoming: ""
  property url from: ""
  readonly property bool fading: String(incoming) !== ""
  // The one to come is not to be seen yet.
  readonly property bool reading: fading && over.opacity === 0

  readonly property alias under: under
  readonly property alias over: over
  readonly property alias fade: fade

  // Whether the pictures are held. Let go a turn after the frame that has
  // them: DrawOnChange says it is still for a moment as that frame is synced.
  readonly property bool wanted: fading || !drawing.still || remap.pending
  property bool needed: true
  onWantedChanged: wanted ? needed = true : Qt.callLater(letGo)
  function letGo() {
    needed = wanted
  }

  // A picture's pixel for each of the screen's. From the screen's size: a
  // window not yet shown has none.
  readonly property size pixels: Qt.size(Math.round(room.width * devicePixelRatio),
    Math.round(room.height * devicePixelRatio))
  // By itself: the ratio changes as the window goes, when its screen is gone.
  readonly property size room: Qt.size(modelData.width, modelData.height)

  // What is to be drawn is read.
  readonly property bool pictured: String(shown) === "" ? plugin.known
    : !needed || (under.standing === Image.Ready && (!fading || over.standing === Image.Ready))

  onPictureChanged: change()
  Component.onCompleted: change()

  function change() {
    if (fading) arrive()
    if (String(picture) === String(shown)) return
    if (String(shown) === "" || plugin.quiet) {
      shown = picture
      return
    }
    from = String(plugin.last) !== "" ? plugin.last : shown
    incoming = picture
    begin()
  }

  // Once a change: as it ends, the image under has the new picture and says so.
  function begin() {
    if (!fading || over.opacity > 0 || over.standing !== Image.Ready) return
    if (under.standing === Image.Ready) fade.start()
    else if (under.standing === Image.Error) arrive()
  }

  // The new picture is the one shown: first read by the image under, which
  // finds it in Qt's cache while the one over still holds it.
  function arrive() {
    over.opacity = 1
    from = incoming
    shown = incoming
    end()
  }

  function end() {
    fade.stop()
    incoming = ""
    over.opacity = 0
  }

  screen: modelData
  visible: drawing.mapped
  anchors { top: true; bottom: true; left: true; right: true }
  color: "black"
  WlrLayershell.namespace: "nova-background"
  WlrLayershell.layer: WlrLayer.Background
  WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
  exclusionMode: ExclusionMode.Ignore

  Remap {
    id: remap
    window: desktop
    ready: drawing.ready
  }

  DrawOnChange {
    id: drawing
    window: desktop
    shown: !remap.remapping
    ready: false
    content: [desktop.shown, desktop.pixels, ground.color]
    busy: desktop.fading
  }

  // Told at once that a picture is not there, and a turn later that it is:
  // told at once, the window would be shown, and have the picture read again
  // at its screen's scale, within the binding that said so.
  onPicturedChanged: pictured ? Qt.callLater(tell) : tell()
  function tell() {
    drawing.ready = pictured
  }

  // With no picture to be had, or under one seen through.
  Rectangle {
    id: ground
    anchors.fill: parent
    color: Commons.Color.background
  }

  component Picture: Image {
    id: image

    // What it shows, and the last one Qt could not read. That one (Qt
    // decodes 256 MB at most) and an SVG (which may name a pipe, that Qt
    // would wait on for good) are read from a copy drawn for the screen.
    property url picture: ""
    property url unread: ""
    readonly property int room: Math.min(4096, 1.6 * Math.max(desktop.pixels.width, desktop.pixels.height))
    function copied() {
      return String(picture) !== "" && (/\.svg(\?|$)/i.test(picture) || String(unread) === String(picture))
    }
    // How its reading stands: its status, with the copy's making in it. Who
    // hears it change answers a turn later: another picture asked for within
    // the change would be lost on this binding.
    readonly property int standing: !copied() ? (status === Image.Error ? Image.Loading : status)
      : String(source) !== "" ? status
      : Pictures.waiting(picture, picture, { thumb: room }) ? Image.Loading : Image.Error
    onStatusChanged: if (status === Image.Error && !copied()) Qt.callLater(refuse, picture)
    function refuse(one) { unread = one }

    anchors.fill: parent
    // picture-paths: the background the user chose (nova-theme's
    // current/background, or one picked here), or the one before it
    source: copied() ? Pictures.safe(picture, picture, { thumb: room }) : picture
    fillMode: Image.PreserveAspectCrop
    sourceSize: desktop.pixels
    autoTransform: true
    asynchronous: Util.loadsAsync(source)
    // Read at another scale, as the window learns its screen's, the picture
    // stays until the next is there.
    retainWhileLoading: true
  }

  Picture {
    id: under
    picture: !desktop.needed ? "" : desktop.fading ? desktop.from : desktop.shown
    onStandingChanged: Qt.callLater(look)
    function look() {
      if (standing === Image.Error && !desktop.fading) desktop.plugin.lost(desktop)
      else desktop.begin()
    }
  }

  Picture {
    id: over
    opacity: 0
    picture: desktop.incoming
    onStandingChanged: Qt.callLater(look)
    function look() {
      if (standing !== Image.Error) return desktop.begin()
      desktop.end()
      desktop.plugin.refused()
    }
  }

  NumberAnimation {
    id: fade
    target: over
    property: "opacity"
    from: 0
    to: 1
    duration: Math.min(Style.motion.fade, 320) // style-values: the slowest a whole screen may change
    easing.type: Easing.InOutQuad
    onFinished: desktop.arrive()
  }

  MouseArea {
    anchors.fill: parent
    acceptedButtons: Qt.LeftButton | Qt.RightButton
    onPressed: mouse => { if (mouse.button === Qt.RightButton) desktop.plugin.openMenu(desktop.modelData, mouse.x, mouse.y) }
    onDoubleClicked: mouse => { if (mouse.button === Qt.LeftButton) desktop.plugin.pick() }
  }
}
