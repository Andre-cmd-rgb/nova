import QtQuick
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// The calendars: this computer's, then each account's and the subscriptions,
// with what its last sync has to say. An account's and a calendar's settings
// are behind the button their row shows under the pointer or the focus.
Item {
  id: side

  required property var calendar

  readonly property var store: calendar.store
  readonly property var groups: {
    var list = store ? store.list : []
    var out = [{ heading: "On This Computer", account: null, calendars: list.filter(function (c) { return c.kind === "local" }) }]
    ;(store ? store.accounts : []).forEach(function (a) {
      out.push({ heading: a.name, account: a, calendars: list.filter(function (c) { return c.account === a.id }) })
    })
    var subscriptions = list.filter(function (c) { return c.kind === "subscription" })
    if (subscriptions.length) out.push({ heading: "Subscriptions", account: null, calendars: subscriptions })
    return out
  }

  // A row's button, shown while the row is under the pointer or it has the
  // focus itself.
  component More: Button {
    property bool near: false
    anchors.right: parent.right
    anchors.verticalCenter: parent.verticalCenter
    opacity: near || hot || activeFocus ? 1 : 0
    tabStop: true
    iconText: "󰇘"
    iconSize: Style.font.caption
  }

  Flickable {
    id: scroll
    anchors.fill: parent
    anchors.bottomMargin: add.height + Style.space(20)
    contentHeight: column.implicitHeight + Style.space(20)
    boundsBehavior: Flickable.StopAtBounds
    clip: true

    Column {
      id: column
      x: Style.space(8)
      y: Style.space(8)
      width: parent.width - 2 * x
      spacing: Style.space(8)

      // By their number, here and below: a row made again at each change would
      // lose the keyboard's place.
      Repeater {
        model: side.groups.length

        Column {
          id: group
          required property int index
          readonly property var of: side.groups[index] || { heading: "", account: null, calendars: [] }
          readonly property var account: of.account
          width: column.width

          Item {
            width: parent.width
            height: Style.space(28)
            HoverHandler { id: headHover }

            PanelSectionHeader {
              x: Style.space(6)
              width: parent.width - x - Style.space(32)
              anchors.verticalCenter: parent.verticalCenter
              text: String(group.of.heading).toUpperCase()
              elide: Text.ElideRight
            }
            More {
              visible: group.account !== null
              near: headHover.hovered
              tooltipText: "Account"
              onClicked: side.calendar.manageAccount(group.account)
            }
          }

          Words { of: group.account }

          Repeater {
            model: group.of.calendars.length

            Column {
              id: row
              required property int index
              readonly property var entry: group.of.calendars[index] || side.store.localEntry
              width: group.width

              CalendarLine {
                entry: row.entry
                store: side.store
                spare: Style.space(28)
                More {
                  near: parent.under
                  tooltipText: "Calendar"
                  onClicked: side.calendar.editCalendar(row.entry)
                }
              }
              Words { of: row.entry }
            }
          }
        }
      }
    }
  }

  // What an account or a calendar has to say, when it has anything.
  component Words: Label {
    property var of: null
    readonly property var synced: of && side.store ? side.store.status[of.id] || null : null
    visible: text !== ""
    width: parent.width
    leftPadding: Style.space(6)
    bottomPadding: Style.space(4)
    text: of && side.store ? side.store.stateWords(of.id) : ""
    color: !synced || synced.state === "signin" || synced.state === "error" ? Commons.Color.urgent : Commons.Color.mutedText
    font.pixelSize: Style.font.caption
    wrapMode: Text.Wrap
    maximumLineCount: 3
  }

  TouchpadScroll {
    anchors.fill: scroll
    flickable: scroll
  }

  Button {
    id: add
    x: Style.space(8)
    anchors.bottom: parent.bottom
    anchors.bottomMargin: Style.space(8)
    tabStop: true
    iconText: "󰐕"
    text: "Add Account"
    fontSize: Style.font.bodySmall
    onClicked: side.calendar.addAccount()
  }
}
