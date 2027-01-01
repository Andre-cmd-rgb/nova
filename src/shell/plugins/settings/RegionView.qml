import QtQuick
import Quickshell.Io
import qs.Commons
import qs.Ui
import "RegionModel.js" as Model

// Language & region (`nova locale`): the language apps use, and the region
// whose way of writing dates, numbers and money they take, in Nova's
// session alone.
Column {
  id: root
  spacing: Style.space(22)

  property var info: ({})
  property var run: null
  property Item overlayParent: null

  // `nova locale list --json`.
  property var list: []
  property bool listRead: false

  readonly property var language: info.language || ({})
  readonly property var region: info.region || ({})
  readonly property var regionLocale: Qt.locale(Model.qtName(region.locale))

  // Its own name for itself: "italiano".
  function nativeName(name) {
    const own = Qt.locale(Model.qtName(name))
    return Model.known(own) ? own.nativeLanguageName : ""
  }

  function pick(which, value) {
    const entry = list.find(one => one.locale === value)
    if (entry) run(["nova-locale", which, value], { [which]: entry })
  }

  Process {
    running: true
    command: ["nova-locale", "list", "--json"]
    stdout: StdioCollector {
      onStreamFinished: {
        try {
          root.list = JSON.parse(text)
        } catch (none) {}
        root.listRead = true
      }
    }
  }

  Section {
    title: "LANGUAGE"
    ListRow {
      label: "Language for apps"
      detail: Model.named(root.language)
      Button {
        text: "Change…"
        bordered: true
        tabStop: true
        onClicked: languages.open(root.language.locale)
      }
    }
    footer: Caption {
      width: parent.width
      text: "Nova's own windows are in English."
    }
  }

  Section {
    title: "REGION"
    ListRow {
      label: "Region"
      detail: Model.placeOf(root.region)
      Button {
        text: "Change…"
        bordered: true
        tabStop: true
        onClicked: regions.open(root.region.locale)
      }
    }
    Repeater {
      model: Model.known(root.regionLocale) ? Model.examples(root.regionLocale) : []
      ListRow {
        id: way
        required property var modelData
        label: modelData.label
        Caption {
          text: way.modelData.example
          wrapMode: Text.NoWrap
        }
      }
    }
    footer: Caption {
      width: parent.width
      visible: text !== ""
      text: Model.pendingText(root.info)
    }
  }

  PickSheet {
    id: languages
    parent: root.overlayParent
    anchors.fill: parent
    z: 100
    title: "Language for apps"
    choices: Model.choices(root.list, "language", root.nativeName)
    emptyText: root.listRead ? "The languages could not be read. Open this page again." : "Loading the languages…"
    onPicked: value => root.pick("language", value)
  }

  PickSheet {
    id: regions
    parent: root.overlayParent
    anchors.fill: parent
    z: 100
    title: "Region"
    choices: Model.choices(root.list, "region", root.nativeName)
    emptyText: root.listRead ? "The regions could not be read. Open this page again." : "Loading the regions…"
    onPicked: value => root.pick("region", value)
  }
}
