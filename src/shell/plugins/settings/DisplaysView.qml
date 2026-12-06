import QtQuick
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "DisplaysModel.js" as Model

// Displays' page in Settings, over `nova monitor`: each display's resolution,
// refresh rate, scale and rotation, where it sits next to the others, and
// whether it is on; for the laptop's own display, whether it stays on when a
// monitor is plugged in (`nova monitor plugged-in`), which applies at once
// and needs no keeping: in Monitor only, the monitor that lights is the
// whole desktop, and the laptop's display comes back as it goes. A change applies at once and goes back by itself unless
// it is kept, so a mode a display cannot show, which leaves it black, undoes
// itself. Kept, it is a rule after ~/.config/hypr/monitors.lua's.
//
// The arrangement is drawn as the listing has it, and the listing is read
// again as Hyprland says the displays changed (Panel's DisplaysWatch). Two
// displays on drawn over each other are never drawn so: Hyprland never keeps
// them so (data/hypr/displays.lua), so the listing caught a moment between
// two, or went wrong. It is read again once, a second later; drawn once it
// reads right; and if the read after still has them so, the page says it in
// words instead.
Column {
  id: root
  spacing: Style.space(22)

  // `nova monitor list --json`, as `nova-settings state` reads it.
  property var listing: ({})
  readonly property var displays: listing.displays || []
  readonly property var pending: listing.pending || null
  readonly property var enabledDisplays: displays.filter(function (d) { return d.enabled })
  readonly property var labels: Model.labels(displays)
  // "both" or "monitor-only": what the laptop's display does while a
  // monitor is plugged in.
  readonly property string pluggedIn: Model.pluggedInValue(listing)

  // A `nova monitor` command, which the window runs and then reads the state.
  // <changes>: what it sets, by its path in what this view was given, which
  // Settings shows at once (SettingsState); null for none.
  signal command(var argv, var changes)
  // The clock ran out and the change went back by itself: the window reads
  // the state again.
  signal expired()
  // The listing has two displays over each other: the window reads the
  // displays again.
  signal reread()

  // The two displays on over each other in the listing, or null; whether the
  // displays were read again for them, and the listing then; and whether
  // the read again is long overdue.
  readonly property var overlap: Model.overlap(enabledDisplays)
  readonly property string overlapKey: overlap ? overlap.join("\n") : ""
  property bool rechecked: false
  property var recheckedListing: null
  property bool overdue: false
  // Still over each other in a listing read after the second read: said.
  readonly property bool overlapStays: overlap !== null && rechecked && (listing !== recheckedListing || overdue)

  function overlapSeen() {
    rechecked = false
    recheckedListing = null
    overdue = false
    giveUp.stop()
    if (overlap) recheck.restart()
    else recheck.stop()
  }
  onOverlapKeyChanged: overlapSeen()
  Component.onCompleted: overlapSeen()

  // Kept as properties: tests/qml/displays-overlap-test.qml sees them run.
  property Timer recheck: Timer {
    interval: 1000
    onTriggered: {
      root.rechecked = true
      root.recheckedListing = root.listing
      root.giveUp.restart()
      root.reread()
    }
  }
  property Timer giveUp: Timer {
    interval: 3000
    onTriggered: root.overdue = true
  }

  property real now: Date.now()
  // The clock already reported run out, so a state that still shows it is
  // not read again every second.
  property real expiredAt: 0
  readonly property int secondsLeft: pending ? Model.secondsLeft(pending.until, now) : 0

  onPendingChanged: now = Date.now()

  Timer {
    interval: 1000
    repeat: true
    running: root.pending !== null
    onTriggered: {
      root.now = Date.now()
      if (root.now / 1000 > root.pending.until + 1 && root.expiredAt !== root.pending.until) {
        root.expiredAt = root.pending.until
        root.expired()
      }
    }
  }

  function set(display, setting, value, other) {
    var argv = ["nova-monitor", "set", display.name, setting]
    if (value !== undefined) argv.push(value)
    if (other !== undefined) argv.push(other)
    command(argv, null)
  }

  Rectangle {
    visible: root.pending !== null
    width: parent.width
    height: keep.implicitHeight + Style.space(24)
    radius: Style.cornerRadius
    color: Qt.alpha(Commons.Color.accent, 0.12)
    border.width: 1
    border.color: Qt.alpha(Commons.Color.accent, 0.4)

    // settings-rows: a banner of its own, in the accent, while new display settings wait to be kept
    Line {
      id: keep
      anchors.left: parent.left
      anchors.right: parent.right
      anchors.verticalCenter: parent.verticalCenter
      anchors.margins: Style.space(14)
      label: "Keep these display settings?"
      detail: Model.countdown(root.secondsLeft)
      Row {
        spacing: Style.space(8)
        Button { text: "Go Back"; bordered: true; onClicked: root.command(["nova-monitor", "revert"], null) }
        Button { text: "Keep"; bordered: true; selected: true; onClicked: root.command(["nova-monitor", "keep"], null) }
      }
    }
  }

  Caption {
    width: parent.width
    visible: root.displays.length === 0
    text: "No displays found"
  }

  Section {
    visible: root.enabledDisplays.length > 1
    title: "ARRANGEMENT"

    Caption {
      objectName: "arrangementNote"
      width: parent.width
      visible: root.overlap !== null
      text: root.overlapStays ? Model.overlapText(root.labels, root.overlap) : "Reading the displays…"
    }

    Item {
      id: arrangement
      visible: root.overlap === null
      width: parent.width
      height: Style.space(140)

      Repeater {
        objectName: "arrangementBoxes"
        model: root.overlap === null ? Model.layout(root.enabledDisplays, arrangement.width, arrangement.height) : []
        delegate: Rectangle {
          id: screen
          required property var modelData
          // A hair apart, so two displays edge to edge read as two.
          readonly property int hair: 1
          x: modelData.x + hair
          y: modelData.y + hair
          width: Math.max(2, modelData.width - 2 * hair)
          height: Math.max(2, modelData.height - 2 * hair)
          radius: Style.smallRadius
          color: Qt.alpha(Commons.Color.foreground, 0.06)
          border.width: modelData.focused ? Style.chosenBorderWidth : 1
          border.color: modelData.focused ? Commons.Color.accent : Qt.alpha(Commons.Color.foreground, 0.25)

          Text {
            anchors.centerIn: parent
            width: parent.width - Style.space(8)
            text: root.labels[screen.modelData.name] || screen.modelData.name
            color: Commons.Color.foreground
            font.family: Style.font.family
            font.pixelSize: Style.font.bodySmall
            horizontalAlignment: Text.AlignHCenter
            wrapMode: Text.Wrap
            maximumLineCount: 2
            elide: Text.ElideRight
            textFormat: Text.PlainText
          }
        }
      }
    }
  }

  Repeater {
    model: root.displays

    delegate: Section {
      id: section
      required property var modelData
      readonly property var d: modelData
      readonly property string resolution: d.width + "x" + d.height
      readonly property var others: root.enabledDisplays.filter(function (o) { return o.name !== section.d.name })
      // The display Position is next to, picked where there are several.
      property string otherName: ""
      readonly property var other: Model.pick(others, otherName)

      width: root.width
      title: (root.labels[d.name] || d.name).toUpperCase()

      Toggle {
        width: parent.width
        visible: root.displays.length > 1
        // Never the only display on; and the laptop's own in Monitor only,
        // which that turns off and on.
        enabled: !(section.d.enabled && root.enabledDisplays.length === 1)
          && !(section.d.internal && root.pluggedIn === "monitor-only")
        opacity: enabled ? 1 : 0.5
        label: "Use this display"
        checked: section.d.enabled
        onClicked: root.set(section.d, checked ? "off" : "on")
      }

      Line {
        visible: section.d.internal === true
        label: "When a monitor is plugged in"
        ButtonGroup {
          id: pluggedInChoice
          options: Model.pluggedIn
          value: root.pluggedIn
          onChanged: function (value) {
            if (value !== pluggedInChoice.value) root.command(["nova-monitor", "plugged-in", value], { pluggedIn: value })
          }
        }
      }

      Line {
        visible: section.d.enabled
        label: "Resolution"
        Dropdown {
          options: Model.resolutions(section.d.modes)
          value: section.resolution
          onChanged: function (value) {
            var mode = Model.modeAt(section.d.modes, value, section.d.refresh)
            if (mode !== "" && value !== section.resolution) root.set(section.d, "mode", mode)
          }
        }
      }

      Line {
        visible: section.d.enabled
        label: "Refresh rate"
        Dropdown {
          id: rateChoice
          readonly property string current: Model.rateValue(section.d.modes, section.resolution, section.d.refresh)
          options: Model.rates(section.d.modes, section.resolution)
          value: current
          onChanged: function (value) { if (value !== rateChoice.current) root.set(section.d, "mode", value) }
        }
      }

      Line {
        visible: section.d.enabled
        label: "Scale"
        detail: "Looks like " + section.d.logicalWidth + "\u00a0×\u00a0" + section.d.logicalHeight
        ButtonGroup {
          id: scaleChoice
          options: Model.scaleOptions(section.d.scales, section.d.scale)
          value: Model.scaleValue(section.d.scales, section.d.scale)
          onChanged: function (value) { if (value !== scaleChoice.value) root.set(section.d, "scale", value) }
        }
      }

      Line {
        visible: section.d.enabled
        label: "Rotation"
        ButtonGroup {
          id: rotationChoice
          options: Model.rotations
          value: Model.rotation(section.d.transform)
          onChanged: function (value) { if (value !== rotationChoice.value) root.set(section.d, "rotate", value) }
        }
      }

      Line {
        visible: section.d.enabled && section.other !== null
        label: "Position"
        detail: section.other ? "Next to " + (root.labels[section.other.name] || section.other.name) : ""
        Row {
          spacing: Style.space(8)
          Dropdown {
            anchors.verticalCenter: parent.verticalCenter
            visible: section.others.length > 1
            options: section.others.map(function (o) { return { value: o.name, label: root.labels[o.name] || o.name } })
            value: section.other ? section.other.name : ""
            onChanged: function (value) { section.otherName = value }
          }
          ButtonGroup {
            id: placeChoice
            anchors.verticalCenter: parent.verticalCenter
            options: Model.places
            value: Model.relation(section.d, section.other)
            onChanged: function (value) {
              if (section.other && value !== placeChoice.value) root.set(section.d, "position", value, section.other.name)
            }
          }
        }
      }

      Line {
        visible: section.d.saved
        label: "Defaults"
        Button { text: "Restore"; bordered: true; onClicked: root.command(["nova-monitor", "reset", section.d.name], null) }
      }
    }
  }
}
