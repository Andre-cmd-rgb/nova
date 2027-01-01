import QtQuick
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "StoreModel.js" as Model

// What a search finds; and under it, for whoever asks, what the AUR has.
AppGrid {
  id: page

  readonly property string words: store.searched
  // The AUR's answer: null until it was asked for these words, then a list.
  property var aur: null
  property string aurFailure: ""
  // No more than what a person looks through.
  readonly property var found: Model.search(store.apps, words, 60)

  title: "Results for “" + words + "”"
  note: found.apps.length === 0 ? "No app is called that, or says it in its summary."
    : found.close ? "No app is called that. These are close to it." : ""
  model: found.apps
  onWordsChanged: {
    aur = null
    aurFailure = ""
    ask.running = false
    currentIndex = 0
  }

  Process {
    id: ask
    property string about: ""
    command: ["nova-apps-aur", "search", about]
    stdout: StdioCollector {
      onStreamFinished: {
        var read = Model.object(text)
        if (Array.isArray(read) && ask.about === page.words) page.aur = read
      }
    }
    stderr: StdioCollector { id: errors }
    onExited: exitCode => {
      if (exitCode !== 0 && about === page.words)
        page.aurFailure = Util.failureText(errors.text, "The AUR could not be asked. Try again.")
    }
  }

  // The view places the foot itself: the column stands in from its edge.
  footer: Item {
    width: page.width - 2 * (page.margin - page.inset)
    height: foot.y + foot.height

    Column {
      id: foot
      x: page.inset
      y: Style.space(28)
      width: parent.width - 2 * page.inset
      spacing: Style.space(8)

      PageTitle {
        part: true
        width: parent.width
        text: "The AUR"
      }
      Text {
        width: Math.min(parent.width, Style.space(560))
        text: "Packages anybody can upload, which nobody checks. They are built on this computer from a recipe: read it before you say yes."
        color: Commons.Color.foreground
        font.family: Style.font.family
        font.pixelSize: Style.font.body
        lineHeight: 1.15
        wrapMode: Text.WordWrap
        textFormat: Text.PlainText
      }
      Caption {
        width: parent.width
        visible: text !== ""
        text: page.aurFailure !== "" ? page.aurFailure
          : ask.running ? "Asking…"
          : page.aur && page.aur.length === 0 ? "The AUR has nothing for this." : ""
      }
      Button {
        visible: page.aur === null && !ask.running
        tabStop: true
        bordered: true
        text: "Search the AUR"
        onClicked: {
          page.aurFailure = ""
          ask.about = page.words
          ask.running = true
        }
      }
      NeedsHelper {
        width: parent.width
        visible: page.aur !== null && page.aur.length > 0 && page.store.installed !== null && page.store.installed.helper === ""
        store: page.store
      }

      Repeater {
        model: page.aur || []
        delegate: Item {
          id: item
          required property var modelData
          readonly property bool here: page.store.installed !== null && page.store.installed.pacman[modelData.package] !== undefined
          width: foot.width
          height: Math.max(words.implicitHeight, build.implicitHeight) + Style.space(16)

          Column {
            id: words
            anchors.left: parent.left
            anchors.right: build.left
            anchors.rightMargin: Style.space(12)
            anchors.verticalCenter: parent.verticalCenter
            spacing: Style.space(4)
            Text {
              width: parent.width
              text: item.modelData.package
              color: Commons.Color.foreground
              font.family: Style.font.family
              font.pixelSize: Style.font.body
              font.bold: true
              elide: Text.ElideRight
              textFormat: Text.PlainText
            }
            Caption {
              width: parent.width
              visible: text !== ""
              text: item.modelData.summary
            }
            Caption {
              width: parent.width
              text: Model.aurText(item.modelData, Date.now() / 1000)
              color: item.modelData.outdated || item.modelData.orphaned ? warning() : quiet
            }
          }
          Button {
            id: build
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            visible: !item.here && page.store.installed !== null && page.store.installed.helper !== ""
            tabStop: true
            bordered: true
            text: "Build…"
            onClicked: page.store.build(item.modelData.package)
          }
          Caption {
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            visible: item.here
            text: "Installed"
          }
        }
      }
    }
  }
}
