import QtQuick
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// A calendar's name and its colour, one of the theme's; a subscription is
// also ended here.
Sheet {
  id: sheet

  required property var calendar

  readonly property var store: calendar.store
  property var entry: null
  readonly property var current: entry && store ? store.entry(entry.id) || entry : entry
  readonly property bool subscribed: current !== null && current.kind === "subscription"
  property bool confirming: false

  title: subscribed ? "Subscription" : "Calendar"
  first: name
  onCanceled: done()
  onAccepted: done()

  function edit(c) {
    entry = c
    confirming = false
    name.text = c.name
    opened = true
  }

  function done() {
    var typed = name.text.trim()
    if (current && typed && typed !== current.name) store.setCalendar(current.id, "name", typed)
    opened = false
  }

  Field {
    label: "Name"
    TextField {
      id: name
      width: parent.width
      Accessible.name: "Name"
    }
  }

  Field {
    label: "Colour"
    Repeater {
      model: ["accent", "red", "orange", "yellow", "green", "cyan", "blue", "magenta"]

      Line {
        id: swatch
        required property string modelData
        readonly property bool chosen: sheet.current !== null && sheet.current.color === modelData
        width: Style.space(28)
        height: width
        radius: width / 2
        name: modelData
        Accessible.role: Accessible.RadioButton
        Accessible.checked: chosen
        onClicked: sheet.store.setCalendar(sheet.current.id, "color", modelData)

        Rectangle {
          anchors.centerIn: parent
          width: Style.space(20)
          height: width
          radius: width / 2
          color: Commons.Color.hue(swatch.modelData)
          Words {
            anchors.centerIn: parent
            visible: swatch.chosen
            text: "󰄬"
            color: Commons.Color.background
          }
        }
      }
    }
  }

  Words {
    readonly property string words: sheet.subscribed && sheet.store ? sheet.store.stateWords(sheet.current.id) : ""
    visible: sheet.subscribed
    width: parent.width
    text: words || (sheet.current ? sheet.current.host || "" : "")
    color: words ? Commons.Color.urgent : Commons.Color.mutedText
    font.pixelSize: Style.font.bodySmall
    wrapMode: Text.Wrap
  }

  Words {
    visible: sheet.confirming
    width: parent.width
    text: "End this subscription?"
    wrapMode: Text.Wrap
  }

  aside: Button {
    visible: sheet.subscribed
    tabStop: true
    text: sheet.confirming ? "Unsubscribe" : "Unsubscribe…"
    danger: true
    bordered: true
    selected: sheet.confirming
    onClicked: {
      if (!sheet.confirming) {
        sheet.confirming = true
        return
      }
      sheet.store.remove(sheet.current.id)
      sheet.opened = false
    }
  }
  actions: Button {
    tabStop: true
    text: sheet.confirming ? "Cancel" : "Done"
    bordered: true
    primary: !sheet.confirming
    onClicked: sheet.confirming ? sheet.confirming = false : sheet.done()
  }
}
