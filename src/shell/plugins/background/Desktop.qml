import QtQuick
import QtQuick.Effects
import QtQuick.Shapes
import Quickshell
import Quickshell.Wayland
import qs.Commons
import qs.Ui

// One screen's background: the image shown and, while a new one comes in,
// the last one under it and the new one over it, seen through a band that
// leans a little and widens from the middle. Double-click for the
// background picker, right double-click for the theme picker.
PanelWindow {
  id: desktop

  required property var modelData
  // Background.qml, whose images these are.
  required property var plugin

  // Whether this screen's band is drawn for the reveal under way.
  property bool bandDrawn: false

  // Two slots for pictures: the one in front is shown, the one behind is
  // the new picture of a change, seen through the band. At the end of a
  // change they trade places, so no picture is read twice: the old one is
  // read once (and only if it was let go), the new one once. At rest the
  // front one is let go too once its frame is on screen: the window keeps
  // that buffer, and Qt draws nothing until something changes (DrawOnChange),
  // so a screen's worth of decoded picture (36 MB at 3840x2400) is not kept
  // for nothing. A frame needed again (a new size or scale, another screen)
  // waits for the picture to be read again, keeping the old buffer meanwhile;
  // the window is mapped again (Ui/Remap) once it is read, a second at most,
  // and its reading starts as the screen moves, so the frame Qt draws as it
  // maps the window has the picture. A screen plugged in has it read at its
  // own scale before its window is first shown (ratio). (At the shell's
  // start, before the link is read, there is no picture yet: that first
  // frame has none.) A slot reads at the size it was given: at a new size,
  // the picture in front stays shown while the other slot reads it again,
  // and they trade. A picture that cannot be read never holds a change up,
  // nor leaves a frame without one (imageStatus).
  property int front: 0
  // The URL each slot is to read, "" for none, and the size it reads at.
  property url urlA: ""
  property url urlB: ""
  property size sizeA: Qt.size(0, 0)
  property size sizeB: Qt.size(0, 0)
  // This screen's slots traded places for the change under way.
  property bool swapped: false
  readonly property var frontImage: front === 0 ? imageA : imageB
  readonly property var backImage: front === 0 ? imageB : imageA
  readonly property bool changing: plugin.incoming !== ""
  // A frame may be drawn: the picture in front has to be there for it. And
  // while the screen moves, for the window's mapping again (Ui/Remap).
  readonly property bool needed: changing || !drawing.still || remap.pending
  // The window's ratio of pixels to points: the screen's scale, fractional
  // too. Only a window shown on the screen has it, from its first frame on:
  // the compositor gives it with the window's first size. Before, a window
  // has the screen's as Qt's Screen gives it, rounded up (2 for the P1's
  // 1.6), and a layer window not shown has none (Quickshell makes it anew
  // each time it is shown). So it is the one this window drew with last;
  // before it ever drew, and when the screen's size in points changes while
  // the window draws on it no more (a scale or resolution changed while it
  // is hidden: the boot's lock, a remap), the one of a pixel shown on the
  // screen for that (screenScale, below). Unknown until then (<scaled>
  // false), and nothing is read meanwhile (place()).
  property real ratio: 1
  property bool scaled: false
  // The window drew: its ratio is the screen's. If it is not the one its
  // picture was read at (the scale changed while it was not shown, the
  // screen's points the same), the frame it drew does not count
  // (DrawOnChange's ready), and it draws again with the picture read at
  // this one.
  function rescaled() {
    if (!backingWindowVisible || drawing.syncs === 0) return
    ratio = devicePixelRatio
    scaled = true
  }
  onDevicePixelRatioChanged: rescaled()
  onScaledChanged: Qt.callLater(place)
  readonly property size points: Qt.size(modelData.width, modelData.height)
  onPointsChanged: if (!backingWindowVisible || drawing.syncs === 0) scaled = false
  // The size a picture is read at: the screen's own pixels, one image pixel
  // to each of the screen's at a fractional scale too, as the window covers
  // the screen. Never the window's own size: a window not shown (a screen
  // plugged in, before its picture is read; a remap) has no size, and
  // Quickshell then gives the 100x100 it starts with (12-06: Nova's
  // 3840x2400 wallpaper read at 160x100 on each screen plugged in, and
  // drawn so until the next background).
  readonly property size want: Qt.size(Math.round(modelData.width * ratio), Math.round(modelData.height * ratio))

  // Whether this screen has the shown image as it is now: the change's new
  // picture in front, or with no change, the shown one, read or let go.
  readonly property bool showing: changing ? (swapped && frontImage.status === Image.Ready)
    : drawing.still || frontImage.status === Image.Ready
  onShowingChanged: if (showing) plugin.settle()

  // <slot> to read <url> at <size>: the size first, so that a new picture
  // is read once. Let go (<url> ""), the picture first: given the size
  // first, a slot let go as the other comes to the front (resized()) read
  // its picture again at the other's size, from Qt's cache at once, and
  // came back to the front, the other let go in its place, then itself:
  // no picture in either, and the window was mapped without one a second
  // later (12-06, a monitor rescaled while hidden).
  function setSlot(slot, url, size) {
    const letGo = String(url) === ""
    if (slot === 0) {
      if (letGo) urlA = url
      sizeA = size
      urlA = url
    } else {
      if (letGo) urlB = url
      sizeB = size
      urlB = url
    }
  }
  function urlOf(slot) { return String(slot === 0 ? urlA : urlB) }
  function sized(slot) {
    const size = slot === 0 ? sizeA : sizeB
    return size.width === want.width && size.height === want.height
  }

  // What each slot reads now: nothing before the screen's scale is known.
  function place() {
    if (!scaled) return
    if (changing && !swapped) {
      // The old picture stays in front if it is still read; let go at rest,
      // it is read again from the copy the change holds of it.
      if (frontImage.status !== Image.Ready || urlOf(front) === "")
        setSlot(front, plugin.outgoing ? Util.fileUrl(plugin.outgoing) : plugin.shownSource, want)
      setSlot(1 - front, Util.fileUrl(plugin.incoming), want)
    } else if (!changing && needed) {
      // At rest, a frame to draw: the shown picture (or the change's in
      // front, the same picture under another name). Read at another size,
      // it stays shown while the other slot reads it at this one (resized()).
      if (frontImage.status === Image.Ready && (swapped || urlOf(front) === String(plugin.shownSource))) {
        setSlot(1 - front, sized(front) ? "" : plugin.shownSource, want)
      } else {
        swapped = false
        setSlot(front, plugin.shownSource, want)
        setSlot(1 - front, "", want)
      }
    } else if (!changing) {
      swapped = false
      setSlot(0, "", want)
      setSlot(1, "", want)
    }
  }

  // At rest, the shown picture read at the screen's new pixels (want) behind:
  // it comes to the front, and the one read at the old size is let go.
  function resized() {
    if (changing || backImage.status !== Image.Ready || urlOf(1 - front) !== String(plugin.shownSource) || !sized(1 - front)) return
    const old = front
    front = 1 - front
    swapped = false
    setSlot(old, "", want)
  }

  // The change's new picture is shown through the whole band: it comes to
  // the front, and the old one is let go.
  function trade() {
    if (!changing || swapped || plugin.progress < 1 || backImage.status !== Image.Ready) return
    // The roles first: letting the old one go reports its status at once.
    const old = front
    front = 1 - front
    swapped = true
    setSlot(old, "", want)
  }

  // The new image is loaded here, under it the old one (or the old one could
  // not be read), and the band not yet drawn for it.
  function ready() {
    return changing && !swapped && plugin.progress === 0 && !bandDrawn && backImage.status === Image.Ready
      && (frontImage.status === Image.Ready || frontImage.status === Image.Error)
  }

  // The reveal starts a turn after the new image is ready here, once it is
  // drawn; over an old one that could not be read, it is shown at once.
  function revealWhenReady() {
    if (!ready()) return
    Qt.callLater(function () {
      if (!desktop.ready()) return
      if (desktop.frontImage.status === Image.Error) desktop.plugin.revealAtOnce()
      else desktop.plugin.startReveal(desktop)
    })
  }

  // A picture that cannot be read (deleted: a copy pruned, a cache emptied,
  // a theme's file replaced): a change's new one does not come in; the old
  // one under a change is not waited for; the one shown at rest is looked
  // for again (Background.lost). A frame is drawn only with the picture in
  // front read (DrawOnChange's ready).
  function imageStatus(slot, status) {
    if (status === Image.Error) {
      if (changing && !swapped) {
        if (slot !== front) desktop.plugin.giveUp()
      } else if (!changing) {
        const source = slot === 0 ? urlA : urlB
        if (slot !== front) setSlot(slot, "", want)
        desktop.plugin.lost(source)
      }
    } else if (status === Image.Ready && !changing && slot === front) {
      desktop.plugin.found()
    }
    trade()
    resized()
    revealWhenReady()
  }

  onNeededChanged: Qt.callLater(place)
  onWantChanged: if (needed) Qt.callLater(place)
  Component.onCompleted: place()

  screen: modelData
  visible: drawing.mapped
  anchors { top: true; bottom: true; left: true; right: true }
  color: "transparent"
  WlrLayershell.namespace: "nova-background"
  WlrLayershell.layer: WlrLayer.Background
  WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
  exclusionMode: ExclusionMode.Ignore

  Remap {
    id: remap
    window: desktop
    ready: drawing.ready
  }

  // Drawn again only when the picture changes: each new frame of a layer
  // under the windows has Hyprland blur the screen again (Ui/DrawOnChange).
  DrawOnChange {
    id: drawing
    window: desktop
    onSyncsChanged: if (syncs === 1) desktop.rescaled()
    // Not before the boot's lock is up (Commons/BootLock.qml).
    shown: !BootLock.pending && !remap.remapping
    // The picture, and the size it is read at.
    content: [desktop.plugin.shownSource, desktop.want]
    // A change of background, from the band's first frame to its images
    // let go.
    busy: desktop.changing || desktop.plugin.outgoing !== ""
    // No frame without the picture in front: the window keeps the buffer it
    // has until it is read, and is not mapped before. One that cannot be
    // read is never there: another is looked for meanwhile (imageStatus).
    // At rest, read at the screen's size too: with the picture read at
    // another (the screen's last, as its resolution or scale changed while
    // the window was hidden), the window is not mapped, a frame does not
    // count as the change's, and the window does not stand still while the
    // other slot reads it again (resized()).
    ready: String(desktop.frontImage.source) === ""
      ? !desktop.needed || String(desktop.plugin.shownSource) === ""
      : desktop.frontImage.status === Image.Ready && (desktop.changing || desktop.sized(desktop.front))
  }

  // The screen's scale, before the window is first shown (or shown again
  // on a screen of another size, ratio): a pixel shown on the screen for
  // that alone, clear and with no input, until a window drew there (its own
  // or this one). The compositor gives a window the screen's scale with its
  // first size, before its first frame, so the picture is read once, at the
  // screen's own pixels, and the frame Qt draws as it first maps the window
  // has it: on a screen plugged in, a panel turned on again, and at the
  // shell's start. Read at the scale Qt's Screen gives (2 for 1.6), it was
  // read again at 1.6 once the window was shown, and that first frame had
  // the picture read at another size.
  PanelWindow {
    id: screenScale
    screen: desktop.modelData
    visible: !desktop.scaled
    implicitWidth: 1
    implicitHeight: 1
    anchors { top: true; left: true }
    color: "transparent"
    mask: Region { }
    exclusionMode: ExclusionMode.Ignore
    WlrLayershell.layer: WlrLayer.Background
    WlrLayershell.namespace: "nova-screen-scale"
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

    Item {
      id: scaleInside
      readonly property var backing: Window.window
    }

    // Its first frame on screen: its ratio is the screen's. (Not as Qt
    // syncs it: hiding a window then would end it inside its own frame.)
    Connections {
      target: scaleInside.backing
      function onFrameSwapped() {
        if (desktop.scaled) return
        desktop.ratio = screenScale.devicePixelRatio
        desktop.scaled = true
      }
    }
  }

  // An image as the screen draws it: over all of it, cropped to fill it,
  // and decoded off the main thread at the size its slot gives (`want`, the
  // screen's own pixels). Sharp, and a large photo costs a screen's worth of
  // memory, no more: decoded larger, it would only be scaled down again to
  // draw. Screens of one size share it (cache); one let go is not kept in
  // Qt's cache, which holds only small images it is done with. Nova's
  // 3840x2400 wallpapers count on it: nova-theme draws no copy for a screen
  // they cover (sharp.rs), as scaled down smoothly while decoded and then
  // drawn pixel for pixel, they are as sharp as a copy drawn at the
  // screen's size (12-06: 0.55 of 255 apart at 2560x1440).
  //
  // Qt reads a picture again for a window whose ratio is not the one it was
  // read for: one read before its window was shown (for the highest of all
  // screens', without a window), as the window is made (at the screen's,
  // rounded up) and as the compositor gives its own. Read again from the
  // file, it would leave the window's first frame without a picture: black
  // for the length of a read (12-06, on each monitor plugged in beside the
  // P1's panel at 1.6, on the panel turned on again and on a remap). Held
  // while read again (retainWhileLoading), the picture is the one Qt finds
  // in its cache for the same file and size, ready at once: no read, and the
  // frame has it. A slot given another picture keeps the one it had until
  // it is read.
  component ScreenImage: Image {
    anchors.fill: parent
    fillMode: Image.PreserveAspectCrop
    asynchronous: Util.loadsAsync(source)
    cache: true
    retainWhileLoading: true
  }

  // A slot: in front, or behind and seen through the band while it widens.
  component Slot: Item {
    id: slot
    required property int index
    required property Image picture
    readonly property bool inFront: desktop.front === index
    anchors.fill: parent
    z: inFront ? 0 : 1
    visible: picture.status === Image.Ready
      && (inFront || (desktop.changing && !desktop.swapped && (desktop.plugin.progress >= 1 || desktop.bandDrawn)))
    layer.enabled: !inFront && desktop.changing && desktop.plugin.progress < 1
    layer.smooth: true
    layer.effect: MultiEffect {
      maskEnabled: true
      maskSource: band
      maskThresholdMin: 0.5
      maskSpreadAtMin: 0.02
    }
  }

  Slot {
    index: 0
    picture: imageA
    ScreenImage {
      id: imageA
      sourceSize: desktop.sizeA
      // picture-paths: the background the user chose (nova-theme's
      // current/background, or one picked here), or the one before it
      source: desktop.urlA
      onStatusChanged: desktop.imageStatus(0, status)
    }
  }

  Slot {
    index: 1
    picture: imageB
    ScreenImage {
      id: imageB
      sourceSize: desktop.sizeB
      // picture-paths: as imageA's
      source: desktop.urlB
      onStatusChanged: desktop.imageStatus(1, status)
    }
  }

  // The band: its middle leans by `slant` of the height, its half width
  // grows with the progress, and at the end it is past both edges. Its
  // layer, a screen's worth of texture, is there only while the new image
  // above is seen through it: a layer once drawn keeps its texture for as
  // long as it is enabled, and the desktop lasts the session.
  Item {
    id: band
    anchors.fill: parent
    visible: false
    layer.enabled: desktop.plugin.incoming !== "" && desktop.plugin.progress < 1

    readonly property real slant: -0.18
    readonly property real topMiddle: width / 2 - slant * height / 2
    readonly property real bottomMiddle: width / 2 + slant * height / 2
    // style-values: screen pixels past the edge, so the slanted band leaves no seam
    readonly property real halfWidth: (width / 2 + Math.abs(slant) * height / 2 + 4) * desktop.plugin.progress

    Shape {
      anchors.fill: parent
      antialiasing: true
      preferredRendererType: Shape.CurveRenderer
      ShapePath {
        fillColor: "white"
        strokeColor: "transparent"
        startX: band.topMiddle - band.halfWidth; startY: 0
        PathLine { x: band.topMiddle + band.halfWidth; y: 0 }
        PathLine { x: band.bottomMiddle + band.halfWidth; y: band.height }
        PathLine { x: band.bottomMiddle - band.halfWidth; y: band.height }
        PathLine { x: band.topMiddle - band.halfWidth; y: 0 }
      }
    }
  }

  Connections {
    target: desktop.plugin
    function onIncomingChanged() {
      desktop.bandDrawn = false
      if (desktop.plugin.incoming !== "") desktop.swapped = false
      desktop.place()
      desktop.revealWhenReady()
    }
    function onShownSourceChanged() { desktop.place() }
    function onProgressChanged() { desktop.trade() }
  }

  MouseArea {
    anchors.fill: parent
    acceptedButtons: Qt.LeftButton | Qt.RightButton
    onDoubleClicked: function (mouse) {
      desktop.plugin.pick(mouse.button === Qt.RightButton)
      mouse.accepted = true
    }
  }
}
