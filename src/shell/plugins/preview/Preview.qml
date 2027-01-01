import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "PreviewModel.js" as Model

// Quick Look: the file selected in Files, at a press of Space, in a window with
// nothing else on it but its name. nova-previewer (src/preview) answers Files
// and summons this with the file described as a line of JSON; asked again, the
// next file takes its place. The window is as large as the file allows.
//
//   Space, Esc    close
//   arrows        Files moves its selection that way, and asks for it
//   Return        open it in its app, and close
//
// A file may come from anywhere. A picture of the four common kinds is shown
// from a copy (Commons/Pictures.qml), and everything else the shell does not
// draw itself (a PDF's page, a video's frame, a song's cover, other pictures)
// as the PNG bin/thumb makes of it in a sandbox.
Item {
  id: root

  property var shell: null
  property var manifest: null

  // The file shown (PreviewModel.parse), and how many have been: one opened
  // again may have changed.
  property var info: null
  property int opened: 0
  readonly property string kind: info ? info.kind : "other"
  // A picture through bin/thumb, what it made, or that there is none, nor a
  // text, to show.
  property bool converted: false
  property string thumb: ""
  property bool thumbFailed: false
  property string head: ""

  // The copy of a picture Qt reads, no larger than it is shown; "" while it is
  // made, and for one refused, which bin/thumb has a try at.
  readonly property bool copies: kind === "image" && !converted && info.path !== ""
  readonly property var copyRoom: ({ thumb: Math.min(4096, Math.max(pictureSize.width, pictureSize.height)) })
  readonly property string copy: copies ? Pictures.safe(info.path, opened, copyRoom) : ""
  readonly property bool refused: copies && copy === "" && !Pictures.waiting(info.path, opened, copyRoom)
  // A turn later, as it changes what <refused> is worked out from.
  onRefusedChanged: if (refused) Qt.callLater(() => { if (refused) convert() })

  readonly property string pictureSource: copies ? copy : thumb !== "" ? "file://" + thumb : ""
  readonly property bool moving: copies && ["image/gif", "image/webp"].includes(info.mime)
  readonly property Item picture: moving ? movingPicture : stillPicture
  readonly property bool pictured: ["image", "pdf", "video", "audio"].includes(kind) && picture.status === Image.Ready
  readonly property bool texted: kind === "text" && head !== ""
  // Nothing of it to show: its icon and its name, large.
  readonly property bool named: info !== null && (thumbFailed || info.path === "" || kind === "folder" || kind === "other")

  // The room on the focused screen, and its scale.
  property size room: Qt.size(Style.space(1100), Style.space(700))
  property real roomScale: 2
  readonly property size pictureSize: Qt.size(Math.round(room.width * roomScale), Math.round((room.height - headerHeight) * roomScale))
  readonly property real headerHeight: Math.max(Style.space(34), 2 * Style.font.bodySmall)
  readonly property size stage: Model.stage(kind, pictured ? Qt.size(picture.implicitWidth, picture.implicitHeight) : Qt.size(0, 0),
    Qt.size(room.width, room.height - headerHeight), Style.spaceScale)

  // ---- asked ---------------------------------------------------------------

  function open(json) {
    const next = Model.parse(json)
    if (!next) return
    const same = info && info.uri === next.uri
    info = next
    if (!same) {
      opened++
      thumb = ""
      thumbFailed = false
      head = ""
      converted = kind === "image" && !next.drawn
      measureRoom()
      if (next.path !== "" && (converted || !["image", "folder", "other"].includes(kind))) maker.ask()
    }
    window.visible = true
    Qt.callLater(() => keys.forceActiveFocus())
  }

  // From the shell, which need not be told.
  property bool closing: false
  function close() {
    closing = true
    window.visible = false
    closing = false
  }

  function requestClose() {
    if (shell && typeof shell.hide === "function") shell.hide("nova.preview")
    else close()
  }

  function openInApp() {
    Quickshell.execDetached(["gio", "open", info.uri])
    requestClose()
  }

  // To nova-previewer, which is there while the window is.
  function tell(method, word) {
    Quickshell.execDetached(["gdbus", "call", "--session", "--dest", "org.gnome.NautilusPreviewer", "--object-path",
      "/org/gnome/NautilusPreviewer", "--method", "org.nova.Previewer." + method, String(word)])
  }

  function measureRoom() {
    if (!Quickshell.env("HYPRLAND_INSTANCE_SIGNATURE") || !Hyprland.focusedMonitor) return
    const on = Array.prototype.find.call(Quickshell.screens, s => s.name === Hyprland.focusedMonitor.name)
    if (!on) return
    room = Qt.size(Math.round(on.width * 0.86), Math.round(on.height * 0.86))
    roomScale = Hyprland.focusedMonitor.scale || 1
  }

  function convert() {
    converted = true
    maker.ask()
  }

  // Qt could not read it after all.
  function unreadable(status) {
    if (status === Image.Error && copies) convert()
  }

  // What the file shown needs made or read; for one that came meanwhile, again.
  Process {
    id: maker

    property int of: 0

    function ask() {
      if (running) running = false
      else begin()
    }

    function begin() {
      of = root.opened
      command = root.kind === "text" ? ["head", "-c", "65536", "--", root.info.path]
        : [Quickshell.shellPath("plugins/preview/bin/thumb"), root.kind, root.info.path]
      running = true
    }

    stdout: StdioCollector { id: made }
    onExited: {
      if (!root.info) return
      if (of !== root.opened) {
        if (root.converted || ["pdf", "video", "audio", "text"].includes(root.kind)) begin()
      } else if (root.kind === "text") {
        root.head = Model.head(made.text, 200, 240) || ""
        root.thumbFailed = root.head === ""
      } else {
        root.thumb = made.text.trim()
        root.thumbFailed = root.thumb === ""
      }
    }
  }

  // It stays loaded, so that Space shows a file at once; shut for a while it
  // lets the last file go, a screen's worth of memory.
  Timer {
    interval: 120000
    running: !window.visible && root.info !== null
    onTriggered: {
      root.info = null
      root.thumb = ""
      root.head = ""
    }
  }

  // ---- window ----------------------------------------------------------------

  component Words: Text {
    textFormat: Text.PlainText
    color: Commons.Color.foreground
    font.family: Style.font.family
    font.pixelSize: Style.font.body
  }

  FloatingWindow {
    id: window
    contentItem { x: Style.nudge; y: Style.nudge }
    title: "Quick Look"
    visible: false
    color: Commons.Color.background
    implicitWidth: root.stage.width
    implicitHeight: root.stage.height + root.headerHeight
    // Fixed, or the compositor keeps to the first file's size.
    minimumSize: Qt.size(implicitWidth, implicitHeight)
    maximumSize: Qt.size(implicitWidth, implicitHeight)

    // Gone, however it went: Files is told of which file.
    onVisibleChanged: {
      if (visible || !root.info) return
      root.tell("Closed", root.info.seq)
      if (!root.closing) root.requestClose()
    }

    FocusScope {
      id: keys
      anchors.fill: parent
      focus: true

      Accessible.role: Accessible.Document
      Accessible.name: root.info ? root.info.name + ", " + Model.facts(root.info) : ""

      // GTK's numbers for the ways.
      readonly property var ways: ({ [Qt.Key_Up]: 2, [Qt.Key_Down]: 3, [Qt.Key_Left]: 4, [Qt.Key_Right]: 5 })

      Keys.onPressed: event => {
        event.accepted = true
        if (event.key === Qt.Key_Escape || event.key === Qt.Key_Space) root.requestClose()
        else if (ways[event.key]) root.tell("Select", ways[event.key])
        else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) root.openInApp()
        else event.accepted = false
      }

      Words {
        id: title
        width: parent.width
        height: root.headerHeight
        leftPadding: Style.space(16)
        rightPadding: leftPadding
        verticalAlignment: Text.AlignVCenter
        horizontalAlignment: Text.AlignHCenter
        text: root.info && !root.named ? root.info.name : ""
        color: Commons.Color.mutedText
        font.pixelSize: Style.font.bodySmall
        elide: Text.ElideMiddle
        maximumLineCount: 1
      }

      Item {
        anchors.top: title.bottom
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        clip: true

        // Decoded no larger than the window can be, and drawn at its own
        // proportions while the window takes another file's size.
        Image {
          id: stillPicture
          readonly property real fit: Math.min(parent.width / Math.max(1, implicitWidth), parent.height / Math.max(1, implicitHeight))
          anchors.centerIn: parent
          width: implicitWidth * fit
          height: implicitHeight * fit
          visible: !root.moving && root.pictured
          // picture-paths: the file's copy (Pictures.safe), or bin/thumb's
          // PNG, made in a sandbox and checked
          source: root.moving ? "" : root.pictureSource
          sourceSize: root.pictureSize
          autoTransform: true
          asynchronous: Util.loadsAsync(source)
          cache: false
          onStatusChanged: root.unreadable(status)
        }

        AnimatedImage {
          id: movingPicture
          anchors.fill: parent
          visible: root.moving
          // picture-paths: as the still one's
          source: root.moving ? root.pictureSource : ""
          fillMode: Image.PreserveAspectFit
          asynchronous: Util.loadsAsync(source)
          cache: false
          playing: window.visible
          onStatusChanged: root.unreadable(status)
        }

        Flickable {
          id: page
          anchors.fill: parent
          visible: root.texted
          contentWidth: body.implicitWidth
          contentHeight: body.implicitHeight
          boundsBehavior: Flickable.StopAtBounds

          TouchpadScroll { flickable: page }

          Words {
            id: body
            padding: Style.space(16)
            topPadding: Style.space(4)
            text: root.head
          }
        }

        // Anything else, and what has no picture or text to show.
        Column {
          anchors.centerIn: parent
          width: parent.width - Style.space(48)
          spacing: Style.space(8)
          visible: root.named

          Image {
            anchors.horizontalCenter: parent.horizontalCenter
            visible: status === Image.Ready
            width: Style.space(96)
            height: width
            // picture-paths: Pictures.icon(), a plain name's
            source: root.info ? Model.iconFor(root.info.icon, Pictures.icon) : ""
            sourceSize: Qt.size(width * 2, height * 2)
            fillMode: Image.PreserveAspectFit
            asynchronous: Util.loadsAsync(source)
          }

          Words {
            width: parent.width
            horizontalAlignment: Text.AlignHCenter
            text: root.info ? root.info.name : ""
            font.pixelSize: Style.font.title
            font.bold: true
            elide: Text.ElideMiddle
          }

          Words {
            width: parent.width
            horizontalAlignment: Text.AlignHCenter
            text: root.info ? Model.facts(root.info) : ""
            color: Commons.Color.mutedText
            elide: Text.ElideRight
          }
        }
      }
    }
  }
}
