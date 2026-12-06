import QtQuick
import Quickshell
import Quickshell.Hyprland
import qs.Ui
import qs.Commons
import qs.Commons as Commons
import "MediaModel.js" as Media

// The bar's media widget: a play or pause mark and what plays, title and
// artist, running past while it plays and does not fit. A click plays or
// pauses, a middle click skips on, the wheel goes back or on; a right click
// opens a card with the cover, the transport and every player to pick from.
// The media service plays.
BarWidget {
  id: widget
  widgetId: "nova.media"

  readonly property var media: bar?.shell?.serviceFor("nova.media")
  readonly property var player: media ? media.activePlayer : null
  readonly property var listed: media ? media.listed : []
  readonly property bool playing: !!player && player.isPlaying
  readonly property string title: player ? player.trackTitle || "" : ""
  readonly property string artist: player ? player.trackArtist || "" : ""
  // Shown for a track with a title or an artist.
  readonly property bool shown: title !== "" || artist !== ""
  // The bar shows a tooltip only while its widget says the pointer is on it.
  readonly property bool pointedAt: visible && pointer.containsMouse
  // This copy's bar is out of sight: its screen shows a window fullscreen,
  // under which Hyprland fades the bar's layer away (a test sets it).
  // Hyprland counts a window at full width (maximized) as fullscreen on its
  // workspace too, with the bar shown over it; the window's own state, as
  // Hyprland gives it to the toplevel manager, tells the two apart.
  readonly property var monitor: QsWindow.window && QsWindow.window.screen ? Hyprland.monitorFor(QsWindow.window.screen) : null
  readonly property var workspace: monitor ? monitor.activeWorkspace : null
  property bool covered: !!workspace && workspace.hasFullscreen
    && workspace.toplevels.values.some(window => !!window.wayland && window.wayland.fullscreen)
  // The title runs past.
  readonly property bool scrolling: scroll.running

  property bool cardOpen: false
  // The text on the card, whose face is the popups' background.
  readonly property color ink: Commons.Color.popups.text

  // The card's cover, asked for and loaded here while the card is shut, as
  // it was while the card was kept: the card, made as it opens, finds the
  // picture copied and in Qt's cache, and shows it in its first frame.
  readonly property real coverSide: Style.space(64) - 2 * Style.space(2)

  // The widget itself, for its card's own <widget>, which is the name
  // `widget` inside the card (Ui/CardLoader.qml).
  readonly property Item itself: widget

  function close() {
    cardOpen = false
  }

  // A player playing shows pause, one stopped play.
  function mark(isPlaying) {
    return isPlaying ? "\u{F03E4}" : "\u{F040A}"
  }

  // The action on the player the card shows when `onShown`, else on the one
  // the service picks; with no on-screen display, as the bar shows it.
  function act(action, onShown) {
    if (media) media.press(action, true, onShown ? Media.playerKey(player) : "")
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

    // 180 px of title and artist. Longer, they run past,
    // in from the right, while they play on a bar that shows, not tucked
    // away nor under a fullscreen window, with the card closed: a frame each
    // refresh, and under a fullscreen window a wakeup each, so only then.
    // Stopped, they are back at the start.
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

        NumberAnimation on x {
          id: scroll
          running: tape.implicitWidth > ticker.width && !widget.cardOpen
            && !widget.bar.tucked && !widget.covered && widget.playing
          onRunningChanged: if (!running) tape.x = 0
          loops: Animation.Infinite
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

    onEntered: if (widget.bar) widget.bar.tip.ask(widget, widget.shown ? widget.title + (widget.artist ? " — " + widget.artist : "") : "")
    onExited: if (widget.bar) widget.bar.tip.withdraw(widget)
    onClicked: function(mouse) {
      if (widget.bar) widget.bar.tip.withdraw(widget)
      if (!widget.player) return
      if (mouse.button === Qt.RightButton) widget.cardOpen = !widget.cardOpen
      else widget.act(mouse.button === Qt.MiddleButton ? "next" : "playPause")
    }
    onWheel: function(wheel) {
      if (widget.player && wheel.angleDelta.y !== 0) widget.act(wheel.angleDelta.y > 0 ? "previous" : "next")
    }
  }

  Image {
    id: coverKept
    visible: false
    // Covers come as large as 1200 px square, for 64 on the card: one past
    // twice its pixels a side is drawn no larger (Pictures.safe's room).
    source: Pictures.safe(widget.player?.trackArtUrl, widget.player?.uniqueId,
      { web: true, room: widget.coverSide * Screen.devicePixelRatio })
    sourceSize: Qt.size(widget.coverSide, widget.coverSide)
    fillMode: Image.PreserveAspectCrop
    asynchronous: Util.loadsAsync(source)
  }

  // The card, made as it opens and let go once it has faded out: every
  // screen's bar has a copy of the widget (Ui/CardLoader.qml says why).
  CardLoader {
    id: cardLoader
    wanted: widget.cardOpen

    BarPopup {
      id: card
      widget: itself
      host: itself
      open: widget.cardOpen
      wantHeight: sheet.implicitHeight

      Column {
        id: sheet
        anchors.fill: parent
        spacing: Style.space(10)

        Row {
          width: parent.width
          spacing: Style.space(10)

          Cover {}

          Column {
            width: parent.width - Style.space(74)
            spacing: Style.space(4)

            CardLine {
              text: widget.title || "Nothing playing"
              font.pixelSize: Style.font.subtitle
              font.bold: true
            }
            CardLine {
              text: widget.artist
              dim: 1.3
              font.pixelSize: Style.font.bodySmall
            }
            CardLine {
              text: widget.player && widget.player.trackAlbum ? widget.player.trackAlbum : ""
              dim: 1.6
              font.pixelSize: Style.font.caption
            }
          }
        }

        // Back, play or pause, and on, for the player shown, each there when
        // it says it can.
        Row {
          anchors.horizontalCenter: parent.horizontalCenter
          spacing: Style.space(6)

          Repeater {
            model: ["previous", "playPause", "next"]

            Button {
              required property string modelData
              readonly property bool middle: modelData === "playPause"

              foreground: widget.ink
              iconText: middle ? widget.mark(widget.playing) : modelData === "next" ? "\u{F04AD}" : "\u{F04AE}"
              iconSize: middle ? Style.font.iconLarge : Style.font.icon
              padX: middle ? Style.spacing.panelGap : Style.spacing.controlPaddingX
              enabled: Media.can(widget.player, modelData)
              opacity: enabled ? 1.0 : 0.4
              onClicked: widget.act(modelData, true)
            }
          }
        }

        // Every player, with more than one: a click makes it the one shown
        // and played.
        PanelSeparator {
          visible: widget.listed.length > 1
          foreground: widget.ink
        }

        Column {
          visible: widget.listed.length > 1
          width: parent.width
          spacing: Style.space(4)

          Repeater {
            model: widget.listed
            delegate: PlayerChoice {}
          }
        }
      }
    }
  }

  // Text in the bar's font.
  component BarText: Text {
    textFormat: Text.PlainText
    font.family: widget.bar.fontFamily
  }

  // A line of the card in its ink, quieter at a `dim` above 1, cut short at
  // its width; none while empty.
  component CardLine: BarText {
    property real dim: 1
    width: parent.width
    visible: text !== ""
    elide: Text.ElideRight
    color: dim === 1 ? widget.ink : Commons.Color.quieter(widget.ink, Commons.Color.popups.background, 1 / dim)
  }

  // The cover of the track shown, or a note where it has none. The player
  // names the cover's file, which may be a pipe: it is shown from a copy,
  // once made (Commons/Pictures.qml). Track by track, as a player may write
  // each cover to one file. A cover at an https address (Spotify's) is
  // fetched into such a copy, once an address; one at an http address is
  // not shown.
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
      // picture-paths: the cover the widget keeps loaded (coverKept), from Pictures.safe
      source: coverKept.source
      sourceSize: Qt.size(widget.coverSide, widget.coverSide)
      fillMode: Image.PreserveAspectCrop
      // The player names its cover, which may be any address, a picture
      // Quickshell holds too (image://qsimage): only a file or a web
      // address loads in the background (Util.loadsAsync).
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

  // A player in the card's list: its mark, and its track's title and artist
  // or its own name; the one shown stands out.
  component PlayerChoice: BorderSurface {
    id: choice

    required property var modelData
    readonly property bool selected: !!widget.player && Media.playerKey(modelData) === Media.playerKey(widget.player)

    width: parent ? parent.width : 0
    height: line.implicitHeight + Style.space(10)
    radius: Style.smallRadius
    color: selected ? Style.selectedFillFor(widget.ink, Commons.Color.accent) : "transparent"
    frame: selected ? Border.controlSpec("normal", widget.ink, Commons.Color.accent) : Border.none()

    Row {
      id: line
      anchors.verticalCenter: parent.verticalCenter
      anchors.left: parent.left
      anchors.right: parent.right
      anchors.leftMargin: choice.edge.left + Style.space(8)
      anchors.rightMargin: choice.edge.right + Style.space(8)
      spacing: Style.space(8)

      BarText {
        anchors.verticalCenter: parent.verticalCenter
        width: Style.space(18)
        horizontalAlignment: Text.AlignHCenter
        text: widget.mark(choice.modelData.isPlaying)
        color: widget.ink
        font.pixelSize: Style.font.body
      }

      Column {
        anchors.verticalCenter: parent.verticalCenter
        width: parent.width - Style.space(26)
        spacing: Style.space(1)

        CardLine {
          text: Media.label(choice.modelData) || "Media source"
          font.pixelSize: Style.font.bodySmall
          font.bold: choice.selected
        }
        CardLine {
          text: choice.modelData.trackArtist || choice.modelData.identity || ""
          dim: 1.5
          font.pixelSize: Style.font.caption
        }
      }
    }

    MouseArea {
      anchors.fill: parent
      hoverEnabled: true
      cursorShape: Qt.PointingHandCursor
      onClicked: if (widget.media) widget.media.choose(choice.modelData)
    }
  }
}
