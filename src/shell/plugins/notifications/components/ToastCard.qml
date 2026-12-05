import QtQuick
import QtQuick.Layouts
import Quickshell
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "../NotificationLogic.js" as Notes

// A toast, a row of the service's toasts: its picture or glyph, its summary
// in bold and its body below, three lines at most, then the bar of a
// transfer under way and its buttons, where it has them. A click invokes it,
// a right click dismisses it, a button does what it says. It counts down its lifetime in one timer for
// what is left, stopped while the pointer is on it on any screen, and starts
// over when its sender changes what it says.
BorderSurface {
  id: toast

  required property var service

  required property int index
  required property int originalId
  required property double timestamp
  required property string app
  required property string appIcon
  required property string summary
  required property string body
  required property string image
  // A Nerd Font glyph, for a toast with no picture, as
  // nova-notification-send's -g gives Nova's own.
  required property string glyph
  required property int urgency
  required property double expireTimeout
  // Nova's own: its buttons (Notes.buttonsOf) and how far along it is, 0 to
  // 100, or -1 for no bar.
  required property string buttons
  required property int progress

  readonly property var answers: Notes.buttonsOf(buttons)
  // Its own picture (an avatar, a photo), or its app's icon. A picture that
  // is a file is read as one: through the icon theme's provider (as
  // Quickshell hands an image-path on), one Qt cannot read would be its
  // missing-image picture, rather than the glyph.
  readonly property string imageSource: pictureSource(image)
  readonly property string picture: imageSource !== "" ? imageSource : iconSource(appIcon)
  readonly property bool oneLine: Notes.shownBody(body, app, appIcon) === ""
  // One line with a glyph and no picture: the glyph small, in line.
  readonly property bool smallGlyph: glyph !== "" && picture === "" && !waiting && oneLine
  // One line whose summary starts with its own glyph: no icon.
  readonly property bool bare: oneLine && glyph === "" && Notes.startsWithGlyph(summary)
  readonly property real margin: oneLine ? Style.space(7) : Style.space(10)
  readonly property string glyphFont: service.shell && service.shell.bar ? service.shell.bar.fontFamily : ""
  readonly property color ink: Commons.Color.notifications.text

  readonly property string stem: Notes.stem(toast)
  readonly property real lifetime: Notes.lifetime(urgency, expireTimeout)
  readonly property bool ticking: lifetime > 0 && !service.held[stem]
  // A toast that goes with the pointer on it lets go of it.
  property bool pointed: false

  // The sent picture, a file or one Quickshell holds; never one fetched from
  // the network (Notes.sentPicture). An icon's name sent as the picture is
  // looked up in the theme, checked, and only a plain name
  // (Commons/Pictures.qml's icon(): one with a folder in it climbs out of
  // the theme to any file). "" for none: the app's icon shows.
  function pictureSource(value) {
    const name = Notes.iconName(value)
    if (name !== "") return Pictures.icon(name)
    const picture = Notes.sentPicture(value)
    return picture.startsWith("/") ? fileSource(picture, "image") : picture
  }

  // A picture file, as <role>'s: one of the toasts' own copies as it is (a
  // toast brought back, the history's), a sender's file only from its copy,
  // once made ("" till then, and for one files.sh refused), never the file
  // itself, which may be a pipe (Service's copies). The copy's count in the
  // address loads it anew when the sender changes the picture; the one
  // shown stays till then (retainWhileLoading).
  readonly property int copies: service.copies[stem] || 0
  readonly property var refused: (service.refused || {})[stem] || {}
  function ownCopy(path) {
    return path.startsWith(service.files.images) && path.indexOf("/..") < 0
  }
  function fileSource(path, role) {
    if (ownCopy(path)) return Util.fileUrl(path)
    if (copies === 0 || refused[role]) return ""
    return Util.fileUrl(Notes.copyOf(toast, role, service.files.images)) + "?" + copies
  }
  // A sender's picture file whose copy is being made: the picture's room is
  // kept, so that the words do not move as it comes.
  readonly property bool waiting: copies === 0 && [image, appIcon].some(value => {
    const path = Notes.localFile(value)
    return path !== "" && !ownCopy(path)
  })

  // An icon by its plain name, from the theme, also one sent through the
  // icon provider (image://icon/<name>), checked, so that a name it lacks
  // gives nothing rather than the missing-image picture (Pictures.icon). A
  // file is read as one, from its copy, and another picture Quickshell holds
  // is shown as it is.
  function iconSource(icon) {
    const name = String(icon || "")
    const themed = Notes.iconName(name)
    if (themed !== "") return Pictures.icon(themed)
    const file = Notes.localFile(name)
    if (file !== "") return fileSource(file, "appIcon")
    if (name.startsWith("image://")) return Notes.sentPicture(name)
    return Pictures.icon(name)
  }

  onTickingChanged: ticking ? countdown.go() : countdown.hold()
  onLifetimeChanged: {
    countdown.hold()
    countdown.go()
  }
  onSummaryChanged: countdown.anew()
  onBodyChanged: countdown.anew()
  onImageChanged: countdown.anew()
  Component.onCompleted: countdown.go()
  Component.onDestruction: if (pointed) service.hold(stem, false)

  Timer {
    id: countdown

    // The share of the lifetime left, and when it last began counting.
    property real left: 1.0
    property real from: 0

    function go() {
      stop()
      if (!toast.ticking) return
      from = Date.now()
      interval = Math.max(1, Math.round(left * toast.lifetime))
      start()
    }

    function hold() {
      if (!running) return
      stop()
      if (toast.lifetime > 0) left = Math.max(0, left - (Date.now() - from) / toast.lifetime)
    }

    function anew() {
      left = 1.0
      go()
    }

    onTriggered: {
      left = 0
      toast.service.runOut(toast.stem)
    }
  }

  implicitWidth: Style.spacing.panelWidth
  implicitHeight: content.implicitHeight + margin * 2 + edge.top + edge.bottom
  radius: Style.cornerRadius
  color: Commons.Color.notifications.background
  frame: Border.surfaceSpec("notifications", "border", Commons.Color.notifications.border, Style.surfaceBorderWidth)
  clip: true

  HoverHandler {
    onHoveredChanged: {
      toast.pointed = hovered
      toast.service.hold(toast.stem, hovered)
    }
  }

  MouseArea {
    anchors.fill: parent
    cursorShape: Qt.PointingHandCursor
    acceptedButtons: Qt.LeftButton | Qt.RightButton
    onClicked: mouse => mouse.button === Qt.RightButton ? toast.service.dismiss(toast.index) : toast.service.invoke(toast.index)
  }

  RowLayout {
    id: content
    anchors.top: parent.top
    anchors.left: parent.left
    anchors.right: parent.right
    anchors.topMargin: toast.edge.top + toast.margin
    anchors.leftMargin: toast.edge.left + Style.space(12)
    anchors.rightMargin: toast.edge.right + Style.space(12)
    spacing: toast.bare ? 0 : toast.smallGlyph ? Style.space(8) : Style.space(12)

    // The picture, or the glyph large where there is none or it will not
    // load; with neither, or a picture that will not load and no glyph, no
    // room at all.
    Item {
      id: badge
      // Hidden, the layout leaves it out.
      Layout.preferredWidth: Style.space(40)
      Layout.preferredHeight: Layout.preferredWidth
      Layout.alignment: Qt.AlignVCenter
      visible: !toast.bare && !toast.smallGlyph && (toast.picture !== "" || toast.glyph !== "" || toast.waiting)
        && (toast.glyph !== "" || photo.status !== Image.Error)

      Image {
        id: photo
        anchors.fill: parent
        // picture-paths: pictureSource() and iconSource(): a sender's file
        // from the copy files.sh made, an icon by a plain name, pixels
        // Quickshell holds
        source: toast.picture
        sourceSize.width: badge.width * Screen.devicePixelRatio
        sourceSize.height: badge.height * Screen.devicePixelRatio
        fillMode: Image.PreserveAspectFit
        // A file in the background; a picture sent as data, which Quickshell
        // holds, on the main thread (Util.loadsAsync): one a sender closes
        // as it loads could crash the shell on the image thread.
        asynchronous: Util.loadsAsync(source)
        // A picture loaded anew (the toast written again) does not blink.
        retainWhileLoading: true
        smooth: true
        visible: toast.glyph === "" || status === Image.Ready
      }

      Glyph {
        anchors.centerIn: parent
        visible: toast.glyph !== "" && photo.status !== Image.Ready
        font.pixelSize: Style.font.displayLarge
      }
    }

    Glyph {
      Layout.alignment: Qt.AlignVCenter
      visible: toast.smallGlyph
      font.pixelSize: Style.font.icon
    }

    ColumnLayout {
      Layout.fillWidth: true
      Layout.alignment: Qt.AlignVCenter
      spacing: Style.space(2)

      // Plain text: a summary is one line of text by the specification, and
      // anything richer could only come from a sender up to no good.
      Words {
        textFormat: Text.PlainText
        visible: toast.summary !== ""
        text: toast.summary
        font.bold: true
        maximumLineCount: 2
      }

      // StyledText, the markup the server says it takes, without its images
      // (see Notes.withoutImages).
      Words {
        Layout.topMargin: Style.space(2)
        textFormat: Text.StyledText
        visible: !toast.oneLine
        text: Notes.bodyMarkup(toast.body, toast.app, toast.appIcon)
        color: Commons.Color.quieter(toast.ink, Commons.Color.notifications.background, 0.87)
        maximumLineCount: 3
      }

      // How far along it is.
      ProgressLine {
        Layout.fillWidth: true
        Layout.topMargin: Style.space(6)
        visible: toast.progress >= 0
        ink: toast.ink
        fraction: Math.max(0, Math.min(100, toast.progress)) / 100
      }

      RowLayout {
        Layout.alignment: Qt.AlignRight
        Layout.topMargin: Style.space(8)
        visible: toast.answers.length > 0
        spacing: Style.space(8)

        Repeater {
          model: toast.answers

          Button {
            required property var modelData
            required property int index
            text: modelData.says
            bordered: true
            selected: modelData.main
            foreground: toast.ink
            onClicked: toast.service.press(toast.index, index)
          }
        }
      }
    }
  }

  // The toast's glyph, in the bar's font.
  component Glyph: Text {
    textFormat: Text.PlainText
    text: toast.glyph
    color: toast.ink
    font.family: toast.glyphFont
  }

  component Words: Text {
    textFormat: Text.PlainText
    Layout.fillWidth: true
    color: toast.ink
    font.family: Style.font.family
    font.pixelSize: Style.font.title
    wrapMode: Text.WordWrap
    elide: Text.ElideRight
  }
}
