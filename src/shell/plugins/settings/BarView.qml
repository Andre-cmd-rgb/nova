import QtQuick
import qs.Commons
import qs.Ui

// Settings' Menu Bar: how it looks, and what is in it.
Column {
  id: root

  property var info: ({})
  property var run: null

  readonly property var shown: info.shown || []

  spacing: Style.space(22)

  Section {
    Toggle {
      width: parent.width
      label: "Transparent"
      checked: root.info.transparent === true
      onClicked: root.run(["nova-bar", "transparent", checked ? "false" : "true"], { transparent: !checked })
    }
  }

  Section {
    title: "IN THE BAR"
    visible: (root.info.widgets || []).length > 0
    Repeater {
      model: root.info.widgets || []
      delegate: Toggle {
        required property var modelData
        width: parent.width
        label: modelData.name
        checked: root.shown.indexOf(modelData.id) >= 0
        onClicked: root.run(["nova-bar", checked ? "remove" : "put", modelData.id],
          { shown: checked ? root.shown.filter(id => id !== modelData.id) : root.shown.concat([modelData.id]) })
      }
    }
  }

  TrayIconsView {
    width: root.width
    bar: root.info
    onCommand: (argv, changes) => root.run(argv, changes)
  }
}
