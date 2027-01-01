import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "../../Commons/ClockFormat.js" as ClockFormat

// Settings' Battery page: how long the charge lasts, where it went today and
// in the last week, and what the computer does with it. The figures are
// `nova-battery json`'s, read again as the charge moves. Without a battery
// only the power button is left.
Column {
  id: root

  property var shell: null
  // As the README has them. Without `run` only the record shows: the page
  // round it then has the rest.
  property var info: ({})
  property var run: null
  property var args: ({})
  property string range: args.range === "week" ? "week" : "today"
  signal rangePicked(string range)

  property var record: ({})
  readonly property var now: record.now || ({})
  readonly property var spell: (weekly ? record.week : record.today) || ({})
  readonly property bool weekly: range === "week"
  readonly property bool twentyFour: ClockFormat.twentyFourIn(shell ? shell.shellConfig : null)

  spacing: Style.space(22)

  // ------------------------------------------------------------- the record

  readonly property var device: Charge.present ? Charge.device : null
  readonly property string moved: device ? device.energy + " " + device.state : ""
  onMovedChanged: soon.restart()

  // The shell notes a reading at the same moment: its first, then this.
  Timer {
    id: soon
    interval: 300
    onTriggered: reader.running = true
  }

  Process {
    id: reader
    running: true
    command: ["nova-battery", "json"]
    stdout: StdioCollector {
      onStreamFinished: {
        try {
          root.record = JSON.parse(text)
        } catch (e) {
          // What is shown stays.
        }
      }
    }
  }

  // -------------------------------------------------------------- the words

  function duration(seconds) {
    const minutes = Math.round((Number(seconds) || 0) / 60)
    const hours = Math.floor(minutes / 60)
    const rest = minutes % 60
    return hours === 0 ? rest + "m" : rest === 0 ? hours + "h" : hours + "h " + rest + "m"
  }

  function power(watts) {
    return Number(watts).toFixed(watts < 9.95 ? 1 : 0) + " W"
  }

  function percent(value) {
    return (value > 0 && value < 1 ? "under 1" : Math.round(value)) + "%"
  }

  function charge(spell) {
    return percent(spell.used) + " of a charge at " + power(spell.watts) + (spell.asleep >= 1 ? ", " + percent(spell.asleep) + " while asleep" : "")
  }

  readonly property string doing: {
    const limit = (info.limit || {}).limit
    switch (now.state) {
    case "discharging": return now.left ? duration(now.left) + " left" : "On battery"
    case "charging": return now.toFull ? duration(now.toFull) + " to " + (limit > 0 && limit < 100 ? limit + "%" : "full") : "Charging"
    case "holding": return "Held at the charge limit"
    case "fully-charged": return "Fully charged"
    case "pending-charge": return "Plugged in, not charging"
    }
    return ""
  }

  readonly property string since: {
    const words = now.watts > 0.05 ? [power(now.watts)] : []
    const stretch = record.stretch
    if (stretch && stretch.awake >= 60) words.push(duration(stretch.awake) + " since " + stretch.percent + "%")
    return words.join("  ·  ")
  }

  component Figure: Column {
    property alias value: figure.text
    property alias label: figureLabel.text
    property alias detail: figureDetail.text
    property int side: Text.AlignLeft
    spacing: Style.space(2)

    Text {
      id: figure
      width: parent.width
      horizontalAlignment: parent.side
      color: Commons.Color.foreground
      font.family: Style.font.family
      font.pixelSize: Style.font.displayLarge
      textFormat: Text.PlainText
    }
    Text {
      id: figureLabel
      width: parent.width
      horizontalAlignment: parent.side
      color: Commons.Color.foreground
      font.family: Style.font.family
      font.pixelSize: Style.font.title
      wrapMode: Text.WordWrap
      textFormat: Text.PlainText
    }
    Caption {
      id: figureDetail
      width: parent.width
      horizontalAlignment: parent.side
    }
  }

  Section {
    visible: root.record.present === true

    Row {
      width: parent.width

      Figure {
        width: parent.width / 2
        value: root.now.percent === undefined ? "" : root.now.percent + "%"
        label: root.doing
        detail: root.since
      }
      Figure {
        width: parent.width / 2
        side: Text.AlignRight
        visible: !!root.record.usual
        value: root.record.usual ? root.duration(root.record.usual.seconds) : ""
        label: "From a full charge"
        detail: root.record.usual ? "At your usual " + root.power(root.record.usual.watts) : ""
      }
    }
  }

  // -------------------------------------------------------------- the chart

  Section {
    visible: root.record.present === true

    Item {
      id: head
      // With large text the buttons go under the words, as in a Line.
      readonly property real beside: width - picker.width - Style.space(16)
      readonly property bool under: beside < wanted.advanceWidth

      width: parent.width
      height: under ? readout.height + Style.spacing.md + picker.height : Math.max(picker.height, readout.height)

      TextMetrics { id: wanted; text: chart.summary[1]; font: saidOf.font }

      Column {
        id: readout
        y: head.under ? 0 : (parent.height - height) / 2
        width: head.under ? parent.width : head.beside
        spacing: Style.space(2)

        Text {
          width: parent.width
          text: chart.said[0]
          color: Commons.Color.foreground
          font.family: Style.font.family
          font.pixelSize: Style.font.body
          elide: Text.ElideRight
          textFormat: Text.PlainText
        }
        Caption {
          id: saidOf
          width: parent.width
          text: chart.said[1]
          elide: Text.ElideRight
          wrapMode: Text.NoWrap
        }
      }
      ButtonGroup {
        id: picker
        name: "Battery use"
        anchors.right: parent.right
        y: head.under ? parent.height - height : (parent.height - height) / 2
        options: [{ value: "today", label: "Today" }, { value: "week", label: "Week" }]
        value: root.range
        onChanged: value => {
          root.rangePicked(value)
          if (root.range !== value) root.range = value
        }
      }
    }

    // Today: the charge at each hour's end. The week: the charge each day
    // used. The pointer, or the arrow keys, read a column out above.
    Item {
      id: chart

      // Apart from `columns`, which follows a change of range a moment later.
      readonly property var days: (root.record.week || {}).days || []
      readonly property var columns: {
        if (root.weekly) return days
        const hours = (root.record.today || {}).hours || []
        return Array.from({ length: 24 }, (_, hour) => hours[hour] || null)
      }
      readonly property real gap: root.weekly ? Style.space(12) : Style.space(3)
      readonly property real step: (width + gap) / Math.max(1, columns.length)
      readonly property real peak: root.weekly ? Math.max(20, ...days.map(day => day.used)) : 100
      property int pointed: -1
      property int walked: -1
      readonly property int at: pointed >= 0 ? pointed : activeFocus ? walked : -1

      // What the page says over the chart: of the column pointed at, or of
      // all of them.
      readonly property var said: at >= 0 ? words(at) : summary
      readonly property var summary: {
        const spells = root.weekly ? days : [root.spell]
        const awake = spells.reduce((sum, spell) => sum + (spell.awake || 0), 0)
        if (awake <= 0) return ["Not on battery", root.weekly ? "In the last 7 days" : "Today"]
        const used = spells.reduce((sum, spell) => sum + spell.used, 0)
        // Not of all seven: Nova may be new here.
        const unplugged = spells.filter(spell => spell.awake > 0).length
        return [root.duration(awake) + " on battery", root.weekly ? root.percent(used / unplugged) + " of a charge a day on battery" : root.charge(root.spell)]
      }

      function when(index) {
        if (!root.weekly) return ClockFormat.hourOf(index, root.twentyFour)
        return days[index] ? Qt.formatDate(new Date(days[index].date + "T12:00"), "dddd") : ""
      }

      // The hour's charge, or the day, and what it was spent on.
      function words(index) {
        const column = columns[index]
        if (!column) return [when(index), ""]
        const used = column.awake > 0 ? root.duration(column.awake) + " on battery" : ""
        if (root.weekly) return [when(index), used ? used + ", " + root.charge(column) : "Not on battery"]
        return [when(index) + "  ·  " + column.percent + "%",
          used ? used + " at " + root.power(column.watts) : column.plugged ? "Plugged in" : "Asleep or off"]
      }

      width: parent.width
      height: Style.space(160)
      activeFocusOnTab: true
      onActiveFocusChanged: walked = columns.length - 1
      onColumnsChanged: walked = Math.min(walked, columns.length - 1)
      Keys.onLeftPressed: walked = Math.max(0, walked - 1)
      Keys.onRightPressed: walked = Math.min(columns.length - 1, walked + 1)

      Accessible.role: Accessible.Chart
      Accessible.name: (root.weekly ? "The last 7 days" : "Today") + ": " + said.join(", ")
      Accessible.focusable: true

      Repeater {
        model: chart.columns.length

        Item {
          id: column
          required property int index
          readonly property var given: chart.columns[index] || null
          readonly property real level: !given ? 0 : (root.weekly ? given.used : given.percent) / chart.peak
          readonly property bool charged: !root.weekly && !!given && given.plugged

          // On whole pixels, or a bar's edge is not its track's.
          x: Math.round(index * chart.step)
          width: Math.round((index + 1) * chart.step - chart.gap) - x
          height: chart.height - axis.height - Style.space(4)

          Rectangle {
            anchors.fill: parent
            radius: Style.smallRadius
            color: Commons.Color.foreground
            opacity: chart.at === column.index ? 0.16 : 0.07
          }
          Rectangle {
            anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
            height: column.level > 0 ? Math.max(Style.space(2), Math.round(parent.height * Math.min(1, column.level))) : 0
            radius: Style.smallRadius
            color: column.charged || root.weekly ? Commons.Color.accent : Commons.Color.foreground
            opacity: column.charged || root.weekly ? 1 : 0.5

            Behavior on height {
              NumberAnimation { duration: Style.motion.quick; easing.type: Easing.OutCubic }
            }
          }
          Text {
            // A day's name under its middle; an hour where it begins.
            x: root.weekly ? Math.round((parent.width - width) / 2) : 0
            y: parent.height + Style.space(4)
            // The quarters of a day; 24 numbers would be a ruler.
            visible: root.weekly || column.index % 6 === 0
            text: root.weekly ? chart.when(column.index).slice(0, 3) : ClockFormat.hourOf(column.index, root.twentyFour)
            color: Commons.Color.quieter(Commons.Color.foreground, Commons.Color.background, 0.6)
            font.family: Style.font.family
            font.pixelSize: Style.font.caption
            textFormat: Text.PlainText
          }
        }
      }

      Item {
        id: axis
        height: Style.font.caption + Style.space(6)
      }

      MouseArea {
        anchors.fill: parent
        hoverEnabled: true
        acceptedButtons: Qt.NoButton
        onPositionChanged: mouse => chart.pointed = Math.min(chart.columns.length - 1, Math.floor(mouse.x / chart.step))
        onExited: chart.pointed = -1
      }
    }

    Row {
      visible: !root.weekly
      spacing: Style.space(16)

      Repeater {
        model: [{ text: "On battery", charged: false }, { text: "Plugged in", charged: true }]

        Row {
          id: key
          required property var modelData
          spacing: Style.space(6)

          Rectangle {
            anchors.verticalCenter: parent.verticalCenter
            width: Style.space(8)
            height: width
            radius: Style.smallRadius
            color: key.modelData.charged ? Commons.Color.accent : Commons.Color.foreground
            opacity: key.modelData.charged ? 1 : 0.5
          }
          Caption { text: key.modelData.text }
        }
      }
    }
  }

  // ----------------------------------------------------------- what used it

  // The names nova-battery gives what is no app.
  readonly property var ours: ({ ".desktop": "Nova", ".background": "Background Tasks" })

  function entry(id) {
    // Read again once the entries are there, or change.
    DesktopEntries.applications.values.length
    return ours[id] ? null : DesktopEntries.heuristicLookup(id) || DesktopEntries.heuristicLookup(id.replace(/-stable$/, ""))
  }

  Section {
    title: root.weekly ? "WHAT USED IT, LAST 7 DAYS" : "WHAT USED IT TODAY"
    visible: (root.spell.apps || []).length > 0
    footer: Caption {
      width: parent.width
      text: "Each one's share of the processor's work on battery."
    }

    Repeater {
      model: root.spell.apps || []

      Line {
        id: app
        required property var modelData
        readonly property var entry: root.entry(modelData.id)

        app: true
        label: root.ours[modelData.id] || (entry ? entry.name : modelData.id)
        icon: entry && root.shell && root.shell.appLibrary ? root.shell.appLibrary.iconSource(entry.icon) : ""

        Row {
          spacing: Style.space(12)

          ProgressLine {
            anchors.verticalCenter: parent.verticalCenter
            width: Style.space(140)
            fraction: app.modelData.share / 100
          }
          Text {
            width: Style.space(36)
            horizontalAlignment: Text.AlignRight
            text: app.modelData.share + "%"
            color: Commons.Color.foreground
            font.family: Style.font.family
            font.pixelSize: Style.font.body
            textFormat: Text.PlainText
          }
        }
      }
    }
  }

  // --------------------------------------------------------- the power modes

  Component.onCompleted: PowerModes.hold(root)
  Component.onDestruction: PowerModes.release(root)

  // The mode each source starts in.
  property var modes: ({})

  function setMode(source, mode) {
    modes = Object.assign({}, modes, { [source]: mode })
    modeSetter.command = ["nova-power-profile", "default", source, mode]
    modeSetter.running = true
  }

  Process {
    id: modeReader
    running: true
    command: ["nova-power-profile", "default"]
    stdout: StdioCollector {
      onStreamFinished: root.modes = text.trim().split("\n").reduce((all, line) => Object.assign(all, { [line.split("\t")[0]]: line.split("\t")[1] }), {})
    }
  }
  Process {
    id: modeSetter
    onExited: {
      modeReader.running = true
      PowerModes.refresh()
    }
  }

  component ModeLine: Line {
    id: modeLine
    required property string source
    // Another mode picked for now, from the menu or the bar; said once it has
    // stayed so, as one being set is another for a moment too.
    readonly property bool differs: PowerModes.pluggedIn === (source === "plugged-in") && PowerModes.active !== ""
      && !!root.modes[source] && PowerModes.active !== root.modes[source] && !modeSetter.running
    property bool other: false
    onDiffersChanged: {
      other = false
      if (differs) settled.restart()
      else settled.stop()
    }

    Timer {
      id: settled
      interval: 600
      onTriggered: modeLine.other = true
    }

    detail: other ? PowerModes.name(PowerModes.active) + " for now" : ""

    ButtonGroup {
      options: PowerModes.names.map(name => ({ value: name, label: PowerModes.name(name) }))
      value: root.modes[modeLine.source] || ""
      onChanged: value => root.setMode(modeLine.source, value)
    }
  }

  Section {
    title: "POWER MODE"
    visible: !!root.run && PowerModes.names.length > 0 && !!root.modes.battery

    ModeLine {
      source: "battery"
      label: "On battery"
    }
    ModeLine {
      source: "plugged-in"
      label: "Plugged in"
    }
  }

  // --------------------------------------------------------- the charge limit

  readonly property var limit: info.limit || ({})

  Section {
    title: "CHARGE LIMIT"
    visible: !!root.run && (root.limit.kind === "threshold" || root.limit.kind === "switch")
    footer: Caption {
      width: parent.width
      visible: root.limit.on !== true
      text: "A battery that is not charged to full each time wears more slowly."
    }

    Line {
      visible: root.limit.kind === "threshold"
      label: "Stop charging at"
      detail: root.limit.on && root.limit.start ? "Charges again below " + root.limit.start + "%" : ""

      ButtonGroup {
        // Those the battery takes, and one set elsewhere, in KDE say.
        options: [60, 70, 80, 90].filter(at => at >= (root.limit.lowest || 50) && at <= (root.limit.highest || 99))
          .concat(100, root.limit.limit).filter((at, i, all) => at > 0 && all.indexOf(at) === i)
          .sort((a, b) => a - b).map(at => ({ value: String(at), label: at + "%" }))
        value: String(root.limit.limit)
        onChanged: value => root.run(["nova-battery-limit", value],
          { "limit.limit": Number(value), "limit.on": value !== "100", "limit.start": null })
      }
    }
    Toggle {
      visible: root.limit.kind === "switch"
      width: parent.width
      label: "Stop charging below full"
      checked: root.limit.on === true
      onClicked: root.run(["nova-battery-limit", checked ? "off" : "on"], { "limit.on": !checked })
    }
  }

  // ------------------------------------------------------- sleep and the lid

  component Choice: Line {
    id: choice
    required property string tool
    required property string key
    property alias options: group.options
    readonly property string chosen: root.info[key] || ""

    visible: chosen !== ""

    ButtonGroup {
      id: group
      value: choice.chosen
      onChanged: value => root.run([choice.tool, value], { [choice.key]: value })
    }
  }

  property bool hibernates: false

  Process {
    running: true
    command: ["nova-hibernation-available", "--supported"]
    onExited: code => root.hibernates = code === 0
  }

  Section {
    title: root.record.present ? "SLEEP AND POWER BUTTON" : ""
    visible: !!root.run

    Line {
      visible: root.record.present === true
      label: "Nearly empty"
      detail: "Warns at 10%"
      Value { text: root.hibernates ? "Hibernates at 3%" : "Sleeps at 3%" }
    }
    Choice {
      label: "Closing the lid, plugged in"
      tool: "nova-power-lid"
      key: "lid"
      options: [{ value: "sleep", label: "Sleep" }, { value: "lock", label: "Lock, Keep Running" }]
    }
    Choice {
      label: "Power button"
      tool: "nova-power-button"
      key: "powerButton"
      options: [{ value: "menu", label: "Menu" }, { value: "sleep", label: "Sleep" }, { value: "off", label: "Shut Down" }]
    }
  }

  // --------------------------------------------------------------- health

  component Value: Text {
    color: Commons.Color.foreground
    font.family: Style.font.family
    font.pixelSize: Style.font.body
    textFormat: Text.PlainText
  }

  Section {
    title: "HEALTH"
    visible: !!root.run && root.record.fullWh > 0
    footer: Caption {
      width: parent.width
      // Where makers too call a battery worn.
      visible: root.record.health > 0 && root.record.health < 80
      text: "Worn: a charge would last " + Math.round(10000 / root.record.health - 100) + "% longer with a new battery."
    }

    Line {
      visible: root.record.health > 0
      label: "Maximum capacity"
      detail: root.record.fullWh + " Wh, " + root.record.designWh + " when new"
      Value { text: root.record.health + "%" }
    }
    Line {
      visible: (root.record.cycles || []).length > 0
      label: "Charge cycles"
      Value { text: (root.record.cycles || []).join(" and ") }
    }
  }
}
