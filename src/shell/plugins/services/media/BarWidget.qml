import QtQuick
import Quickshell
import Quickshell.Hyprland
import qs.Ui
import qs.Commons
import qs.Commons as Commons
import "../../panels/audio/menu"
import "MediaModel.js" as Media

// What plays, on the bar: a play or pause mark, title and artist, running
// past once where they do not fit. A click plays or pauses, a middle click
// skips on, the wheel goes back or on; a right click opens the menu with the
// cover, the buttons and every player to pick from. The playing is the media
// service's.
Panel {
  id: widget
  widgetId: "nova.media"

  readonly property var media: bar?.shell?.serviceFor("nova.media")
  readonly property var player: media ? media.activePlayer : null
  readonly property var listed: media ? media.listed : []
  readonly property bool playing: !!player && player.isPlaying
  readonly property string title: Media.line(player?.trackTitle)
  readonly property string artist: Media.line(player?.trackArtist)
  // Shown for a track with a title or an artist, and while its menu is open:
  // a player that goes, or is between two tracks, does not take it along.
  readonly property bool shown: title !== "" || artist !== "" || opened
  // The bar shows a tooltip only while its widget says the pointer is on it.
  readonly property bool pointedAt: visible && pointer.containsMouse
  // Its screen shows a window fullscreen, with the bar faded away under it. A
  // maximized window counts as fullscreen on its workspace too, with the bar
  // shown, so the window's own state is asked.
  readonly property var monitor: QsWindow.window && QsWindow.window.screen ? Hyprland.monitorFor(QsWindow.window.screen) : null
  readonly property var workspace: monitor ? monitor.activeWorkspace : null
  property bool covered: !!workspace && workspace.hasFullscreen
    && workspace.toplevels.values.some(window => !!window.wayland && window.wayland.fullscreen)
  // The title runs past.
  readonly property bool scrolling: scroll.running

  onOpenedChanged: if (opened) cursor.start("play")

  // A player playing shows pause, one stopped play.
  function mark(isPlaying) {
    return isPlaying ? "\u{F03E4}" : "\u{F040A}"
  }

  // On the player the menu shows when <onShown>, else on the one the service
  // picks; with no on-screen display, as the bar shows it.
  function act(action, onShown) {
    if (media) media.press(action, true, onShown ? Media.playerKey(player) : "")
  }

  // A mouse's notch skips a track. A touchpad sends a swipe as dozens of small
  // turns, and skips one for all of it.
  property real wheelLeft: 0

  function wheeled(delta) {
    const notch = Math.abs(delta) >= 120
    swipe.restart()
    if (!player || delta === 0 || swipe.spent && !notch) return
    const turn = Util.wheelSteps(wheelLeft, delta)
    wheelLeft = turn.remainder
    if (turn.steps === 0) return
    swipe.spent = !notch
    act(turn.steps > 0 ? "previous" : "next")
  }

  // The fingers are off the touchpad once nothing has come for this long.
  Timer {
    id: swipe
    property bool spent: false
    interval: 200
    onTriggered: {
      spent = false
      widget.wheelLeft = 0
    }
  }

  visible: shown
  implicitWidth: shown ? strip.implicitWidth + Style.space(14) : 0
  implicitHeight: thickness

  Row {
    id: strip
    anchors.centerIn: parent
    spacing: Style.space(6)

    BarText {
      id: playMark
      anchors.verticalCenter: parent.verticalCenter
      text: widget.mark(widget.playing)
      color: widget.playing ? widget.bar.textColour : Util.faded(widget.bar.textColour, 1.5)
      font.pixelSize: Style.font.body

      Behavior on color {
        enabled: !widget.bar || widget.bar.textFades
        ColorAnimation { duration: Style.motion.quick }
      }
    }

    // Running past costs a frame each refresh, so once for a title, as it
    // begins to play or can be seen again, and never under the menu. The
    // tooltip has all of it for whoever missed it.
    Item {
      id: ticker
      anchors.verticalCenter: parent.verticalCenter
      width: Math.min(Style.space(180), tape.implicitWidth)
      height: playMark.height
      clip: true
      visible: widget.title !== ""

      BarText {
        id: tape
        anchors.verticalCenter: parent.verticalCenter
        text: widget.title + (widget.artist ? "  ·  " + widget.artist : "")
        color: widget.bar.textColour
        font.pixelSize: Style.font.body
        onTextChanged: if (scroll.wanted) scroll.restart()

        NumberAnimation on x {
          id: scroll
          readonly property bool wanted: tape.implicitWidth > ticker.width && !widget.opened
            && !widget.bar.tucked && !widget.covered && widget.playing
          running: wanted
          onRunningChanged: if (!running) tape.x = 0
          duration: Math.max(6000, tape.implicitWidth * 25)
          from: ticker.width
          to: -tape.implicitWidth
          easing.type: Easing.Linear
        }
      }
    }
  }

  // A click puts the tooltip away, as on the bar's buttons.
  MouseArea {
    id: pointer
    anchors.fill: parent
    hoverEnabled: true
    acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.MiddleButton
    cursorShape: widget.player ? Qt.PointingHandCursor : Qt.ArrowCursor

    onEntered: if (widget.bar) widget.bar.tip.ask(widget, [widget.title, widget.artist].filter(Boolean).join(" — "))
    onExited: if (widget.bar) widget.bar.tip.withdraw(widget)
    onClicked: function(mouse) {
      if (widget.bar) widget.bar.tip.withdraw(widget)
      if (!widget.player) return
      if (mouse.button === Qt.RightButton) widget.toggle()
      else widget.act(mouse.button === Qt.MiddleButton ? "next" : "playPause")
    }
    onWheel: wheel => widget.wheeled(wheel.angleDelta.y)
  }

  MenuCursor {
    id: cursor
    stops: ["play"].concat(widget.listed.length > 1 ? widget.listed.map((player, i) => "player " + i) : [])
  }

  // Return plays or pauses, and left and right skip back and on; on a player
  // in the list, Return makes it the one shown.
  QuickMenu {
    id: card
    widget: widget
    host: widget
    cursor: cursor
    onMoved: dx => widget.act(dx < 0 ? "previous" : "next", true)
    onPressed: {
      const index = cursor.at.split(" ")[1]
      if (index === undefined) widget.act("playPause", true)
      else widget.media?.choose(widget.listed[index])
    }

    Row {
      width: parent.width
      spacing: Style.space(12)

      Cover { id: cover }

      Column {
        anchors.verticalCenter: parent.verticalCenter
        width: parent.width - cover.width - parent.spacing
        spacing: Style.space(4)

        CardLine {
          text: widget.title || "Nothing playing"
          font.pixelSize: Style.font.title
          font.bold: true
        }
        CardLine {
          text: widget.artist
          font.pixelSize: Style.font.body
        }
        CardLine {
          text: Media.line(widget.player?.trackAlbum)
          color: Commons.Color.quieter(widget.ink, Commons.Color.popups.background, 0.71)
          font.pixelSize: Style.font.bodySmall
        }
      }
    }

    // Back, play or pause, and on: each works when the player says it can.
    Stop {
      menu: card
      place: "play"
      implicitHeight: transport.implicitHeight + Style.space(8)

      Row {
        id: transport
        anchors.centerIn: parent
        spacing: Style.space(8)

        Repeater {
          model: [
            { action: "previous", icon: "\u{F04AE}", name: "Previous" },
            { action: "playPause", icon: widget.mark(widget.playing), name: widget.playing ? "Pause" : "Play" },
            { action: "next", icon: "\u{F04AD}", name: "Next" }
          ]

          Button {
            required property var modelData

            foreground: widget.ink
            iconText: modelData.icon
            iconSize: Style.font.iconLarge
            enabled: Media.can(widget.player, modelData.action)
            opacity: enabled ? 1 : Style.disabledOpacity
            onClicked: widget.act(modelData.action, true)

            Accessible.role: Accessible.Button
            Accessible.name: modelData.name
            Accessible.onPressAction: widget.act(modelData.action, true)
          }
        }
      }
    }

    MenuSection {
      visible: widget.listed.length > 1
      title: "PLAYERS"

      Repeater {
        model: widget.listed.length > 1 ? widget.listed : []

        ChoiceRow {
          required property var modelData
          required property int index
          menu: card
          place: "player " + index
          icon: widget.mark(modelData.isPlaying)
          text: Media.label(modelData) || "Media player"
          note: Media.line(modelData.trackTitle) ? Media.line(modelData.identity) : ""
          chosen: !!widget.player && Media.playerKey(modelData) === Media.playerKey(widget.player)
          onClicked: widget.media?.choose(modelData)
        }
      }
    }
  }

  component BarText: Text {
    textFormat: Text.PlainText
    font.family: widget.bar.fontFamily
  }

  // None while empty.
  component CardLine: BarText {
    width: parent.width
    visible: text !== ""
    elide: Text.ElideRight
    color: widget.ink
  }

  // The track's cover, or a note where it has none, shown from a copy of what
  // the player names (Commons/Pictures.qml), which may be a pipe, or an https
  // address (Spotify's). A player may write each cover to one file, so the
  // copies go by track. Asked for only while the menu shows it: nobody fetches
  // a cover a track for a menu that is closed.
  component Cover: BorderSurface {
    width: Style.space(64)
    height: width
    radius: Style.smallRadius
    color: Style.normalFillFor(widget.ink, Commons.Color.accent)
    frame: Border.controlSpec("normal", widget.ink, Commons.Color.accent)

    Image {
      id: art
      anchors.fill: parent
      anchors.margins: Style.space(2)
      visible: status === Image.Ready
      source: !card.visible ? "" : Pictures.safe(widget.player?.trackArtUrl, widget.player?.uniqueId,
        { web: true, room: Math.max(width, height) * Screen.devicePixelRatio })
      sourceSize: Qt.size(width, height)
      fillMode: Image.PreserveAspectCrop
      asynchronous: Util.loadsAsync(source)
    }

    BarText {
      anchors.centerIn: parent
      visible: art.status !== Image.Ready
      text: "\u{F075A}"
      color: widget.ink
      font.pixelSize: Style.font.displayLarge
    }
  }
}
