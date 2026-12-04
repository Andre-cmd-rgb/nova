import QtQuick
import QtQuick.Controls
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "AppUpdates.js" as Updates

// The App Center's Updates: each installed app that has a newer version,
// Chrome and VS Code from their AUR recipes and Flathub's apps, with Update
// for one and Update All, and Check Again; how far each is while the run
// goes; why one was not updated; the recipe of one that was held, to read
// before it is built; and whether Flathub's apps update by themselves. Apps from Arch Linux are not here: they move with Nova's release,
// which Settings → Software Update installs.
//
// The store (Panel.qml) reads what is behind and runs the update; this only
// shows it.
ListView {
  id: list

  property var store: null

  readonly property real margin: Style.space(28)
  readonly property real inset: Style.space(10)
  readonly property var run: store ? store.appsRun.status : ({})
  readonly property bool running: store ? store.appsRun.running : false
  readonly property bool novaBusy: store ? store.novaRun.running : false

  RecipeReview { id: recipe }
  // Read from outside, by tests/qml/store-updates-test.qml.
  readonly property alias recipe: recipe

  clip: true
  leftMargin: margin - inset
  rightMargin: margin - inset
  bottomMargin: margin
  boundsBehavior: Flickable.StopAtBounds
  ScrollBar.vertical: ScrollBar {}
  model: store ? store.updateRows : []

  TouchpadScroll { flickable: list }

  header: Column {
    width: list.width - 2 * (list.margin - list.inset)
    leftPadding: list.inset
    rightPadding: list.inset
    topPadding: Style.space(28)
    bottomPadding: Style.space(16)
    spacing: Style.space(6)
    readonly property real inner: width - leftPadding - rightPadding

    Item {
      width: parent.inner
      height: Math.max(title.implicitHeight, all.implicitHeight)
      Text {
        id: title
        anchors.left: parent.left
        anchors.verticalCenter: parent.verticalCenter
        text: "Updates"
        color: Commons.Color.foreground
        font.family: Style.font.family
        font.pixelSize: Style.font.display
        font.bold: true
        textFormat: Text.PlainText
      }
      Row {
        id: all
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        spacing: Style.space(8)
        // What is behind is kept for half an hour: asked anew here.
        Button {
          visible: !list.running && list.store !== null && !list.store.behindReading
          text: "Check Again"
          bordered: true
          onClicked: list.store.readBehind(true)
        }
        Button {
          visible: list.count > 1 && !list.running && !list.novaBusy
          text: "Update All"
          bordered: true
          onClicked: list.store.updateAll()
        }
        // While the apps update: Stop, so that nothing need wait for a long
        // build (Nova's update, in Settings, waits for the same service).
        Button {
          visible: list.running
          text: list.store !== null && list.store.appsRun.stopping ? "Stopping…" : "Stop"
          bordered: true
          onClicked: list.store.stopUpdates()
        }
      }
    }

    Caption {
      width: parent.inner
      visible: text.length > 0
      text: {
        if (!list.store) return ""
        if (list.store.behind === null) return list.store.behindReading ? "Checking for updates…" : "Could not check for updates."
        if (list.count === 0 && !list.running) return "Your apps are up to date."
        return ""
      }
    }
    Caption {
      width: parent.inner
      visible: list.novaBusy
      text: "Nova is being updated. Apps can be updated once it is done."
    }
    Caption {
      width: parent.inner
      visible: text.length > 0
      text: list.store ? Updates.runText(list.run, list.store.appsRun.state) : ""
      color: Commons.Color.urgent
      opacity: 1
    }
    Row {
      spacing: Style.space(8)
      visible: unreachable.text.length > 0
      Caption {
        id: unreachable
        anchors.verticalCenter: parent.verticalCenter
        width: Math.min(implicitWidth, list.width - Style.space(200))
        text: list.store && list.store.behind ? Updates.unreachableText(list.store.behind) : ""
      }
      Button {
        anchors.verticalCenter: parent.verticalCenter
        visible: !list.store.behindReading
        text: "Try Again"
        bordered: true
        onClicked: list.store.readBehind(true)
      }
    }
  }

  footer: Column {
    x: list.inset
    width: list.width - 2 * list.margin
    topPadding: Style.space(16)
    spacing: Style.space(12)

    // Flathub's apps by themselves, once a day (nova-apps-autoupdate);
    // Chrome and VS Code wait here, their recipes to be read first. The
    // switch row Settings has (Ui/Toggle).
    Toggle {
      width: parent.width
      visible: list.store !== null && list.store.autoUpdate !== ""
      label: "Update Flathub apps automatically"
      detail: "Once a day, while plugged in and on an unmetered connection."
      checked: list.store !== null && list.store.autoUpdate === "on"
      onClicked: list.store.setAutoUpdate(!checked)
    }
    Caption {
      width: parent.width
      text: "Apps from Arch Linux are updated with Nova, in Settings → Software Update."
    }
  }

  delegate: Column {
    id: row
    required property var modelData
    readonly property var st: Updates.rowState(modelData, list.run, list.running, list.novaBusy)
    readonly property bool open: recipe.reviewing === modelData.key
    width: list.width - 2 * (list.margin - list.inset)
    spacing: Style.space(6)

    Item {
      width: parent.width
      implicitHeight: Style.space(56)
      height: implicitHeight

      Rectangle {
        anchors.fill: parent
        anchors.topMargin: Style.space(1)
        anchors.bottomMargin: Style.space(1)
        radius: Style.cornerRadius
        color: hover.hovered && row.modelData.app.sources ? Style.hoverFill : "transparent"
      }
      HoverHandler {
        id: hover
        cursorShape: row.modelData.app.sources ? Qt.PointingHandCursor : Qt.ArrowCursor
      }
      // Its page, for one the catalog has.
      TapHandler { onTapped: if (row.modelData.app.sources) list.store.show(row.modelData.app) }

      AppIcon {
        id: icon
        anchors.left: parent.left
        anchors.leftMargin: Style.space(10)
        anchors.verticalCenter: parent.verticalCenter
        app: row.modelData.app
        size: Style.space(36)
      }

      Column {
        anchors.left: icon.right
        anchors.leftMargin: Style.space(12)
        anchors.right: buttons.left
        anchors.rightMargin: Style.space(12)
        anchors.verticalCenter: parent.verticalCenter
        spacing: Style.space(3)
        Text {
          width: parent.width
          text: row.modelData.name
          color: Commons.Color.foreground
          font.family: Style.font.family
          font.pixelSize: Style.font.body
          font.bold: true
          elide: Text.ElideRight
          textFormat: Text.PlainText
        }
        Caption {
          width: parent.width
          visible: row.st.action !== "busy"
          text: row.st.error || (row.st.action === "review" ? row.st.text : Updates.versionText(row.modelData))
          color: row.st.error ? Commons.Color.urgent : Commons.Color.foreground
          opacity: row.st.error ? 1 : 0.6
          wrapMode: Text.NoWrap
          elide: Text.ElideRight
        }
        ProgressLine {
          visible: row.st.action === "busy"
          width: Math.min(parent.width, Style.space(240))
          fraction: row.st.progress
        }
      }

      Row {
        id: buttons
        anchors.right: parent.right
        anchors.rightMargin: Style.space(10)
        anchors.verticalCenter: parent.verticalCenter
        spacing: Style.space(8)

        Caption {
          anchors.verticalCenter: parent.verticalCenter
          visible: row.st.action === "busy" || row.st.action === "done"
          text: row.st.text
        }
        Button {
          visible: row.st.action === "update"
          text: "Update"
          bordered: true
          onClicked: list.store.updateOne(row.modelData.key)
        }
        Button {
          visible: row.st.action === "review" && row.open && recipe.commit !== "" && !list.novaBusy
          text: "Build"
          bordered: true
          onClicked: {
            list.store.build(row.modelData.key, recipe.commit)
            recipe.review("")
          }
        }
        Button {
          visible: row.st.action === "review"
          text: row.open ? "Not Now" : "Review…"
          bordered: true
          onClicked: recipe.review(row.open ? "" : row.modelData.key)
        }
      }
    }

    // The recipe's change since the build before, to read before Build.
    Caption {
      x: Style.space(10)
      width: parent.width - Style.space(20)
      visible: row.open && recipe.commit === ""
      text: recipe.reading ? "Reading the recipe…" : "Could not read the recipe."
    }
    Item {
      visible: row.open && recipe.commit !== ""
      x: Style.space(10)
      width: parent.width - Style.space(20)
      height: visible ? Style.space(220) : 0
      Rectangle {
        anchors.fill: parent
        radius: Style.smallRadius
        color: Commons.Color.foreground
        opacity: 0.05
      }
      Flickable {
        id: flick
        anchors.fill: parent
        anchors.margins: Style.space(10)
        clip: true
        contentWidth: width
        contentHeight: change.implicitHeight
        boundsBehavior: Flickable.StopAtBounds
        ScrollBar.vertical: ScrollBar {}
        Caption {
          id: change
          width: flick.width
          wrapMode: Text.WrapAnywhere
          text: row.open ? recipe.body : ""
        }
      }
    }
  }
}
