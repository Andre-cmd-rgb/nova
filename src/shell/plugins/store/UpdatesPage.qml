import QtQuick
import qs.Commons
import qs.Ui
import "StoreModel.js" as Model

// What has a newer version. CachyOS's apps come with the system, all of it at
// once, in Settings; Flathub's can be updated here, one by one or together,
// or by themselves.
PageScroll {
  id: page

  property var store: null
  readonly property var updates: store.updates
  readonly property bool system: updates !== null && (updates.withSystem.length > 0 || updates.others > 0)
  readonly property bool aur: updates !== null && updates.aur.length > 0

  Item {
    width: parent.width
    height: Math.max(title.implicitHeight, again.implicitHeight)
    PageTitle {
      id: title
      anchors.left: parent.left
      anchors.right: again.left
      anchors.verticalCenter: parent.verticalCenter
      text: "Updates"
    }
    Button {
      id: again
      anchors.right: parent.right
      anchors.verticalCenter: parent.verticalCenter
      enabled: !page.store.checking
      tabStop: true
      bordered: true
      text: page.store.checking ? "Checking…" : "Check again"
      onClicked: page.store.checkUpdates(true)
    }
  }

  Caption {
    width: parent.width
    visible: text !== ""
    text: page.updates === null ? (page.store.checking ? "" : "The updates could not be checked. Try again in a while.")
      : page.updates.error !== "" ? page.updates.error
      : page.store.updatable.length === 0 && !page.system && !page.aur ? "Everything is up to date." : ""
  }

  Column {
    width: parent.width
    visible: page.system
    spacing: Style.space(8)

    PageTitle {
      part: true
      width: parent.width
      text: "With the system"
    }
    Caption {
      width: parent.width
      text: page.system ? Model.systemText(page.updates) + "." : ""
    }
    Button {
      tabStop: true
      bordered: true
      text: "Open Software update"
      onClicked: page.store.openSoftwareUpdate()
    }
  }

  Column {
    width: parent.width
    visible: page.aur
    spacing: Style.space(8)

    PageTitle {
      part: true
      width: parent.width
      text: "From the AUR"
    }
    Caption {
      width: parent.width
      text: page.aur ? Model.allText(page.updates.aur) + ". After the system, built on this computer." : ""
    }
    // As in Settings.
    Button {
      tabStop: true
      bordered: true
      text: "Update in a terminal…"
      onClicked: Util.execArgv(["nova-launch-tui", "--app-id=org.nova.update", "bash", "-c",
        "nova-update; echo; read -rsn1 -p 'Press any key to close.'"])
    }
  }

  Column {
    width: parent.width
    visible: each.count > 0
    spacing: Style.space(8)

    Item {
      width: parent.width
      height: Math.max(flathub.implicitHeight, all.implicitHeight)
      PageTitle {
        id: flathub
        part: true
        anchors.left: parent.left
        anchors.right: all.left
        anchors.verticalCenter: parent.verticalCenter
        text: "From Flathub"
      }
      Button {
        id: all
        visible: each.waiting.length > 1
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        tabStop: true
        bordered: true
        text: "Update all"
        onClicked: each.waiting.forEach(update => page.store.update(update.app))
      }
    }

    Column {
      // In line with the heading, the hover wider.
      x: -Style.space(10)
      width: parent.width + 2 * Style.space(10)
      Repeater {
        id: each
        readonly property var waiting: page.store.updatable.filter(update => page.store.statusOf(update.app).action !== "busy")
        model: page.store.updatable
        delegate: AppRow {
          id: row
          required property var modelData
          width: parent.width
          store: page.store
          app: modelData.app
          st: page.store.statusOf(app)
          line: modelData.text

          Button {
            visible: row.st.action !== "busy"
            tabStop: true
            bordered: true
            text: "Update"
            onClicked: page.store.update(row.app)
          }
          Button {
            visible: row.st.action === "busy" && row.st.cancel
            tabStop: true
            bordered: true
            text: "Stop"
            onClicked: page.store.cancel(row.app.id)
          }
        }
      }
    }
  }

  Section {
    visible: page.store.installed !== null && page.store.missing.indexOf("flatpak") < 0
    Toggle {
      label: "Update Flathub's apps automatically"
      detail: "Once a day, while plugged in, and never on a metered connection. CachyOS's apps are updated with the system."
      checked: page.store.autoUpdate
      onClicked: page.store.setAutoUpdate(!checked)
    }
  }
}
