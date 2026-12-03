import QtQuick
import Quickshell.Io
import qs.Commons
import qs.Ui
import "RegionModel.js" as Model

// Language & Region's page in Settings, over `nova locale`: the language
// apps use, and the region whose formats they write dates, times, numbers,
// money and measures in, with an example of each. Both are the account's
// own (~/.config/locale.conf); a locale this computer has not made yet is
// made as it is picked. Apps opened from then on have it; the rest, the
// shell among them, at the next login. Nova itself is in English.
//
// Searched for (menu.jsonc's settings.language aliases): language, region,
// locale, formats, currency, units, metric.
Column {
  id: root
  spacing: Style.space(22)

  // `nova locale --json`, as `nova-settings state` reads it.
  property var locale: ({})
  // Where the sheets open: the window.
  property Item overlayParent: null
  // A `nova locale` command, which the window runs and then reads the state.
  // <changes>: what it sets, by its path in what this view was given; null
  // for none.
  signal command(var argv, var changes)

  // `nova locale list --json`, read as the page is made.
  property var list: []
  property bool listRead: false

  readonly property var language: locale.language || ({})
  readonly property var region: locale.region || ({})
  readonly property var regionLocale: Qt.locale(Model.qtName(region.locale))
  readonly property var shown: Model.examples(regionLocale, Model.sample())
  readonly property bool exampled: Model.known(regionLocale)

  function nativeName(name) {
    const own = Qt.locale(Model.qtName(name))
    return Model.known(own) ? own.nativeLanguageName : ""
  }

  function pick(which, value) {
    const entry = list.filter(e => e.locale === value)[0] || { locale: value, language: value, territory: "" }
    const changes = {}
    changes[which] = { locale: entry.locale, language: entry.language, territory: entry.territory }
    command(["nova-locale", which, value], changes)
  }

  Process {
    running: true
    command: ["nova-locale", "list", "--json"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        try {
          root.list = JSON.parse(text) || []
        } catch (e) {
          root.list = []
        }
        root.listRead = true
      }
    }
    onExited: function (code) { if (code !== 0) root.listRead = true }
  }

  Caption {
    width: parent.width
    text: "Nova's own menus and settings are in English; Chrome and other GTK and Qt apps use the language set here."
  }

  Section {
    title: "LANGUAGE"

    Line {
      label: "Language for apps"
      detail: Model.named(root.language)
      Button {
        text: "Change…"
        bordered: true
        onClicked: languages.open(root.language.locale)
      }
    }
  }

  Section {
    title: "REGION"

    Line {
      label: "Region"
      detail: Model.placeOf(root.region)
      Button {
        text: "Change…"
        bordered: true
        onClicked: regions.open(root.region.locale)
      }
    }


    // How apps write each, the region's way.
    Repeater {
      model: root.exampled ? [
        { label: "Dates", example: root.shown.date },
        { label: "Times", example: root.shown.time },
        { label: "Numbers", example: root.shown.number },
        { label: "Currency", example: root.shown.currency },
        { label: "Measurement units", example: root.shown.measurement },
        { label: "First day of the week", example: root.shown.firstDay }
      ].filter(row => row.example !== "") : []
      delegate: Line {
        required property var modelData
        label: modelData.label
        Caption {
          text: modelData.example
          wrapMode: Text.NoWrap
        }
      }
    }
  }

  Caption {
    width: parent.width
    visible: Model.pending(root.locale)
    text: "Apps you open from now on use it; log out to apply everywhere."
  }

  PickSheet {
    id: languages
    parent: root.overlayParent
    anchors.fill: parent
    z: 100
    title: "Language for Apps"
    choices: Model.choices(root.list, "language", root.nativeName)
    emptyText: root.listRead ? "Could not read the languages." : "Reading the languages…"
    onPicked: value => root.pick("language", value)
  }

  PickSheet {
    id: regions
    parent: root.overlayParent
    anchors.fill: parent
    z: 100
    title: "Region"
    choices: Model.choices(root.list, "region", root.nativeName)
    emptyText: root.listRead ? "Could not read the regions." : "Reading the regions…"
    onPicked: value => root.pick("region", value)
  }
}
