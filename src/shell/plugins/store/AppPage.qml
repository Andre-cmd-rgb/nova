import QtQuick
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "StoreModel.js" as Model

// An app's page: what it is, Get or Open and Remove, where it comes from and
// what it may do here, its pictures, and what it says of itself.
//
// <app> is the list's entry, enough for the top of the page; the rest is in
// the app's page file, so that the window does not hold it for every app.
PageScroll {
  id: page

  property var store: null
  property var app: null
  // The app's page file as read, or null.
  property var full: null
  // The kind of source picked here, "" for the catalog's first.
  property string picked: ""
  // nova-apps-facts' answer about the source shown, or null.
  property var told: null

  readonly property var entry: full || app
  readonly property var st: store.statusOf(app)
  readonly property var from: Model.installedFrom(app, store.installed)
  readonly property var source: {
    var shown = Model.offered(entry, from ? from.kind : picked)
    return shown && from ? Object.assign({}, shown, { version: from.version }) : shown
  }
  readonly property bool unchecked: source !== null && source.kind === "aur"
  readonly property var choices: from ? [] : Model.choices(entry)
  readonly property var pictures: ((full && full.shots) || []).filter(shot => !shots.done || shots.files[shot.url])

  spacing: Style.space(24)

  function look(index) {
    if (shots.done) store.look(pictures.map(shot => ({ file: shots.files[shot.url], caption: shot.caption || "" })), index)
  }

  // Back from it, at the picture looked at last.
  function looked(index) {
    strip.currentIndex = index
    strip.forceActiveFocus()
  }

  FileView {
    path: page.app && page.app.page ? page.store.catalog.pages + "/" + page.app.page : ""
    printErrors: false
    onLoaded: page.full = Model.readPage(text(), page.app)
  }

  Shots {
    id: shots
    urls: ((page.full && page.full.shots) || []).map(shot => shot.url)
  }

  // What is asked of nova-apps-facts, as one text: asked anew when another
  // source is picked, or the app is installed or gone.
  readonly property string question: {
    if (!source || (unchecked && !from)) return ""
    if (source.kind === "flathub") return "flathub " + source.app
    return ["repo", source.package].concat(from ? [] : source.with || []).join(" ")
  }
  onQuestionChanged: {
    told = null
    askFacts()
  }
  onFromChanged: askFacts()

  function askFacts() {
    facts.stale = facts.running
    if (facts.running || question === "") return
    facts.command = ["nova-apps-facts"].concat(question.split(" "))
    facts.running = true
  }

  Process {
    id: facts
    property bool stale: false
    stdout: StdioCollector {
      onStreamFinished: if (!facts.stale) page.told = Model.object(text) || {}
    }
    onExited: if (stale) page.askFacts()
  }

  // ---- the app, and what can be done with it ----------------------------------

  Column {
    width: parent.width
    spacing: Style.space(20)

    Button {
      // In line with the page, its room wider.
      x: -Style.space(10)
      tabStop: true
      iconText: "󰅁"
      text: page.store.backLabel
      onClicked: page.store.back()
    }

    // The words beside the icon, or under it where there is no room.
    Item {
      id: header
      readonly property bool narrow: width < Style.space(440)
      width: parent.width
      height: narrow ? about.y + about.implicitHeight : Math.max(icon.height, about.implicitHeight)

      AppIcon {
        id: icon
        app: page.app
        size: Style.space(96)
      }

      Column {
        id: about
        x: header.narrow ? 0 : icon.width + Style.space(20)
        y: header.narrow ? icon.height + Style.space(16) : 0
        width: parent.width - x
        spacing: Style.space(6)

        PageTitle {
          width: parent.width
          text: page.app.name
          // One long word breaks too.
          wrapMode: Text.Wrap
        }
        Text {
          width: parent.width
          visible: text !== ""
          text: page.app.summary || ""
          color: Commons.Color.foreground
          font.family: Style.font.family
          font.pixelSize: Style.font.subtitle
          wrapMode: Text.WordWrap
          textFormat: Text.PlainText
        }
        Caption {
          width: parent.width
          visible: text !== ""
          text: page.entry.developer || ""
        }

        Item {
          width: 1
          height: Style.space(6)
        }

        Flow {
          width: parent.width
          spacing: Style.space(12)

          Button {
            visible: page.st.action === "get" && (!page.unchecked || page.store.installed.helper !== "")
            width: Math.max(implicitWidth, Style.space(88))
            tabStop: true
            bordered: true
            selected: true
            text: page.unchecked ? "Build…" : "Get"
            onClicked: page.store.install(page.app, page.source)
          }
          Row {
            visible: page.st.action === "get" && page.choices.length > 0
            spacing: Style.space(12)
            Caption {
              anchors.verticalCenter: parent.verticalCenter
              text: "from"
            }
            ButtonGroup {
              name: "From"
              options: page.choices
              value: page.source ? page.source.kind : ""
              onChanged: value => page.picked = value
            }
          }
          Progress {
            visible: page.st.action === "busy"
            width: Style.space(280)
            st: page.st
          }
          AppButtons {
            room: parent.width
            visible: page.st.action !== "get"
            app: page.app
            store: page.store
            st: page.st
            from: page.from
          }
        }

        Problem {
          width: parent.width
          st: page.st
          store: page.store
        }
        Caption {
          width: parent.width
          visible: text !== ""
          text: page.st.action === "busy" ? "You can close the App Center: this goes on by itself."
            : page.st.action === "open" ? page.st.kept : ""
        }
      }
    }
  }

  Column {
    width: parent.width
    visible: page.unchecked && page.from === null
    spacing: Style.space(12)

    Text {
      width: Math.min(parent.width, Style.space(680))
      text: "This comes from the AUR, where anybody can upload a package and nobody checks it. It is built on this computer from a recipe: read it before you say yes."
      color: Commons.Color.foreground
      font.family: Style.font.family
      font.pixelSize: Style.font.body
      lineHeight: 1.15
      wrapMode: Text.WordWrap
      textFormat: Text.PlainText
    }
    NeedsHelper {
      width: parent.width
      visible: page.store.installed !== null && page.store.installed.helper === ""
      store: page.store
    }
  }

  Facts {
    width: parent.width
    facts: Model.facts(page.entry, page.from, page.source, page.told, page.store.installed)
  }

  // ---- its pictures -----------------------------------------------------------

  // One stop for Tab: the arrows go through them, Return shows one large.
  ListView {
    id: strip
    visible: count > 0
    width: parent.width
    height: Math.min(Style.space(260), Math.round(width * 0.6))
    orientation: ListView.Horizontal
    spacing: Style.space(12)
    clip: true
    activeFocusOnTab: true
    keyNavigationEnabled: true
    highlightMoveDuration: Style.motion.pop
    boundsBehavior: Flickable.StopAtBounds
    model: page.pictures

    Keys.onReturnPressed: page.look(currentIndex)
    Keys.onEnterPressed: page.look(currentIndex)
    Keys.onSpacePressed: page.look(currentIndex)

    TouchpadScroll {
      flickable: strip
      across: true
    }

    delegate: Picture {
      id: shot
      required property var modelData
      required property int index
      height: strip.height
      width: Math.min(strip.width, Math.round(height * ratio))
      file: shots.files[modelData.url] || ""

      Accessible.role: Accessible.Button
      Accessible.name: modelData.caption || "Screenshot " + (index + 1)
      Accessible.onPressAction: page.look(index)

      HoverHandler { cursorShape: Qt.PointingHandCursor }
      TapHandler { onTapped: page.look(shot.index) }
      Rectangle {
        anchors.fill: parent
        visible: shot.ListView.isCurrentItem && strip.activeFocus
        radius: shot.corner
        color: "transparent"
        border.width: Style.chosenBorderWidth
        border.color: Commons.Color.accent
      }
    }
  }

  // ---- what it says of itself --------------------------------------------------

  Column {
    visible: words.count > 0
    width: Math.min(parent.width, Style.space(680))
    spacing: Style.space(10)

    Repeater {
      id: words
      model: page.entry.description || []
      delegate: Text {
        required property string modelData
        width: parent.width
        text: modelData
        color: Commons.Color.foreground
        font.family: Style.font.family
        font.pixelSize: Style.font.body
        lineHeight: 1.25
        wrapMode: Text.WordWrap
        textFormat: Text.PlainText
      }
    }
  }

  Column {
    visible: rows.count > 0 || !!page.entry.homepage
    width: parent.width
    spacing: Style.space(10)

    PageTitle {
      part: true
      width: parent.width
      text: "Information"
    }
    Repeater {
      id: rows
      model: Model.details(page.entry, page.from, page.source, Model.alongside(page.store.apps, page.app, page.source))
      delegate: Item {
        id: detail
        required property var modelData
        width: parent.width
        height: Math.max(label.implicitHeight, value.implicitHeight)
        Caption {
          id: label
          width: Style.space(120)
          text: detail.modelData.label
          font.pixelSize: Style.font.body
        }
        Text {
          id: value
          anchors.left: label.right
          anchors.leftMargin: Style.space(12)
          anchors.right: parent.right
          text: detail.modelData.value
          color: Commons.Color.foreground
          font.family: Style.font.family
          font.pixelSize: Style.font.body
          wrapMode: Text.Wrap
          textFormat: Text.PlainText
        }
      }
    }
    Button {
      id: site
      visible: !!page.entry.homepage
      tabStop: true
      bordered: true
      iconText: "󰖟"
      text: "Website"
      onClicked: Util.execArgv(["nova-launch-browser", page.entry.homepage])
    }
  }
}
