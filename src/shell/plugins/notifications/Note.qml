import QtQuick
import QtQuick.Layouts
import Quickshell
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "Notes.js" as Notes

// What a notification says, on a toast and in the list alike: its picture
// with its app's icon at the corner, or the icon alone; its summary in bold
// over its body; how far along it is; and its buttons, or the field its
// reply is written in.
RowLayout {
  id: note

  required property var service
  required property var row
  // The window it is in, as the service's replyIn names it.
  required property string where

  property color ink: Commons.Color.popups.text
  property color paper: Commons.Color.popups.background
  property int summarySize: Style.font.title
  property int bodySize: Style.font.subtitle
  property int faceSize: Style.space(40)
  // The body's lines; more on a toast under the pointer.
  property int most: 3
  // At the end of the summary's line: the time, or how many wait behind; the
  // button that takes the notification away in its place while <closable>.
  property string corner: ""
  property bool closable: false
  // The button the keyboard is on, by its place in <buttons>.
  property int cursor: -1

  signal dismissed()

  readonly property var said: Notes.markup(row.body)
  readonly property bool replying: service.replying === row.key && service.replyIn === where
  readonly property var buttons: {
    const out = row.answers.map((answer, which) => ({ name: which + answer.says, says: answer.says, main: answer.main, which: which, minor: answer.minor === true }))
    if (row.reply !== null) out.unshift({ name: "reply", says: row.reply, main: false, which: -1, minor: false })
    return out.filter(button => where === "list" || !button.minor)
  }
  // Words alone, or a glyph and a line of them.
  readonly property bool slight: said.text === "" && row.image === "" && row.icon === "" && row.progress < 0 && buttons.length === 0

  function press(at) {
    const button = buttons[at]
    if (!button) return
    if (button.which < 0) service.startReply(row.key, where)
    else service.press(row.key, button.which)
  }

  spacing: slight ? Style.space(8) : Style.space(12)

  Item {
    id: face

    readonly property var app: note.service.appOf(note.row)
    readonly property string initial: note.row.own || note.row.app === "notify-send" || note.row.app + note.row.entry === "" ? "" : note.service.nameOf(note.row)
    readonly property bool waiting: Pictures.waiting(note.row.image, note.row.key + note.row.version, { room: 96 })
    readonly property bool pictured: note.row.image !== "" && (waiting || photo.status === Image.Ready || photo.status === Image.Loading)
    readonly property string icon: iconOf(note.row.icon) || iconOf(app ? app.icon : "")

    function iconOf(name) {
      return /[\/:]/.test(name) ? Pictures.safe(name, note.row.key + note.row.version, { room: 96 }) : Pictures.icon(name)
    }

    Layout.alignment: Qt.AlignTop
    Layout.preferredWidth: note.slight ? Style.space(20) : note.faceSize
    Layout.preferredHeight: note.slight ? words.lineHeight : note.faceSize
    visible: pictured || icon !== "" || note.row.glyph !== "" || initial !== ""

    Image {
      id: photo
      anchors.fill: parent
      source: Pictures.safe(note.row.image, note.row.key + note.row.version, { room: 96 })
      sourceSize.width: width * Screen.devicePixelRatio
      sourceSize.height: height * Screen.devicePixelRatio
      fillMode: Image.PreserveAspectFit
      asynchronous: Util.loadsAsync(source)
      retainWhileLoading: true
      visible: face.pictured
    }

    // The app's icon: all there is, or a badge on the picture.
    Image {
      id: badge
      readonly property real side: face.pictured ? Math.round(face.width * 0.45) : face.width
      x: face.width - width + (face.pictured ? Style.space(4) : 0)
      y: face.height - height + (face.pictured ? Style.space(4) : 0)
      width: side
      height: side
      // picture-paths: iconOf(): an icon by a plain name, or Pictures' copy
      source: face.icon
      sourceSize.width: width * Screen.devicePixelRatio
      sourceSize.height: height * Screen.devicePixelRatio
      fillMode: Image.PreserveAspectFit
      asynchronous: Util.loadsAsync(source)
      visible: status === Image.Ready && (face.pictured ? String(photo.source) !== face.icon : note.row.glyph === "")
    }

    Text {
      anchors.centerIn: parent
      visible: !face.pictured && note.row.glyph !== ""
      textFormat: Text.PlainText
      text: note.row.glyph
      color: note.ink
      font.family: Style.font.family
      font.pixelSize: note.slight ? Style.font.icon : Style.font.displayLarge
    }

    InitialTile {
      anchors.fill: parent
      visible: !face.pictured && face.icon === "" && note.row.glyph === "" && face.initial !== ""
      name: face.initial
    }
  }

  ColumnLayout {
    id: words

    readonly property real lineHeight: summaryMetrics.height

    Layout.fillWidth: true
    Layout.alignment: note.said.text === "" && note.row.site === "" && note.row.progress < 0 && note.buttons.length === 0 ? Qt.AlignVCenter : Qt.AlignTop
    spacing: Style.space(4)

    FontMetrics {
      id: summaryMetrics
      font: summary.font
    }

    // A web page's notification says whose it is.
    Words {
      visible: note.row.site !== ""
      text: note.row.site
      color: Commons.Color.quieter(note.ink, note.paper, 0.71)
      font.pixelSize: Style.font.bodySmall
      maximumLineCount: 1
    }

    RowLayout {
      spacing: Style.space(8)

      Words {
        id: summary
        Layout.alignment: Qt.AlignTop
        text: note.row.summary || note.service.nameOf(note.row)
        font.bold: true
        font.pixelSize: note.summarySize
        maximumLineCount: 2
      }

      Item {
        Layout.alignment: Qt.AlignTop
        Layout.preferredWidth: Math.max(close.implicitWidth, aside.implicitWidth)
        Layout.preferredHeight: words.lineHeight

        Text {
          id: aside
          anchors.right: parent.right
          anchors.verticalCenter: parent.verticalCenter
          visible: !note.closable
          textFormat: Text.PlainText
          text: note.corner
          color: Commons.Color.quieter(note.ink, note.paper, 0.71)
          font.family: Style.font.family
          font.pixelSize: Style.font.bodySmall
        }

        PanelActionButton {
          id: close
          anchors.right: parent.right
          anchors.verticalCenter: parent.verticalCenter
          visible: note.closable
          iconText: "\u{F0156}"
          foreground: note.ink
          Accessible.role: Accessible.Button
          Accessible.name: note.where === "list" ? "Clear" : "Dismiss"
          onClicked: note.dismissed()
        }
      }
    }

    Words {
      visible: text !== ""
      textFormat: Text.StyledText
      text: note.said.text
      color: Commons.Color.quieter(note.ink, note.paper, 0.87)
      linkColor: Commons.Color.quieter(Commons.Color.accent, note.paper, 1)
      font.pixelSize: note.bodySize
      maximumLineCount: note.most
      onLinkActivated: link => note.service.openLink(note.said.links[Number(link)])

      HoverHandler {
        enabled: parent.hoveredLink !== ""
        cursorShape: Qt.PointingHandCursor
      }

      // Where a link goes, whatever it says.
      PanelToolTip {
        visible: parent.hoveredLink !== ""
        text: visible ? Notes.cut(note.said.links[Number(parent.hoveredLink)], 60) : ""
      }
    }

    ProgressLine {
      Layout.fillWidth: true
      Layout.topMargin: Style.space(4)
      visible: note.row.progress >= 0
      ink: note.ink
      fraction: Math.max(0, note.row.progress) / 100
    }

    Flow {
      id: choices
      Layout.fillWidth: true
      Layout.topMargin: Style.space(4)
      visible: note.buttons.length > 0 && !note.replying
      spacing: Style.space(8)

      Repeater {
        model: ScriptModel {
          values: note.buttons
          objectProp: "name"
        }

        Button {
          required property var modelData
          required property int index
          text: says.elidedText
          bordered: true
          selected: modelData.main
          hasCursor: note.cursor === index
          foreground: note.ink
          Accessible.role: Accessible.Button
          Accessible.name: modelData.says
          onClicked: note.press(index)

          // No wider than the card.
          TextMetrics {
            id: says
            font.family: Style.font.family
            font.pixelSize: Style.font.body
            font.bold: modelData.main
            elide: Text.ElideRight
            elideWidth: choices.width - 2 * Style.spacing.controlPaddingX - Style.space(4)
            text: modelData.says
          }
        }
      }
    }

    Loader {
      Layout.fillWidth: true
      Layout.topMargin: Style.space(4)
      active: note.replying
      visible: active

      sourceComponent: RowLayout {
        id: writing
        spacing: Style.space(8)

        function send() {
          note.service.reply(note.row.key, field.text)
        }

        TextField {
          id: field
          Layout.fillWidth: true
          tint: note.ink
          paper: note.paper
          placeholderText: note.row.reply || ""
          maximumLength: 4096
          Accessible.name: placeholderText
          Component.onCompleted: {
            text = note.service.drafts[note.row.key] || ""
            forceActiveFocus()
          }
          onTextChanged: note.service.drafts[note.row.key] = text
          onAccepted: writing.send()
          Keys.onEscapePressed: note.service.replying = ""
        }

        PanelActionButton {
          iconText: "\u{F048A}"
          foreground: note.ink
          enabled: field.text.trim() !== ""
          Accessible.role: Accessible.Button
          Accessible.name: "Send"
          onClicked: writing.send()
        }

        // A field left empty holds the toasts no longer.
        Timer {
          interval: 20000
          running: field.text === "" && field.preeditText === ""
          onTriggered: note.service.replying = ""
        }
      }
    }
  }

  component Words: Text {
    Layout.fillWidth: true
    textFormat: Text.PlainText
    color: note.ink
    font.family: Style.font.family
    wrapMode: Text.Wrap
    elide: Text.ElideRight
  }
}
