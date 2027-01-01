import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "PrintersModel.js" as Model

// Printers, over `nova-printers` (CUPS's own tools): each one and what it is
// doing, and for the one chosen its ink, the documents waiting and the user's
// own choices for it. Adding, removing and pausing are for CUPS's
// administrators; for anyone else those are off, and a line says why.
Column {
  id: root
  spacing: Style.space(22)

  property var args: ({})
  property Item overlayParent: null

  property alias addSheet: addSheet
  property alias removeSheet: removeSheet

  // `nova-printers list`: {printers, default, admin, service}.
  property var listing: ({})
  property bool loaded: false
  readonly property var printers: listing.printers || []
  readonly property var names: printers.map(one => one.name)
  readonly property bool absent: listing.service === "absent"
  readonly property bool off: listing.service === "off" || absent
  readonly property string adminLine: Model.adminLine(listing.admin)
  readonly property bool may: adminLine === ""

  // The printer chosen, and `nova-printers detail` of it once it is read.
  property string selectedName: ""
  readonly property var selected: printers.find(one => one.name === selectedName) || null
  readonly property string chosen: selected ? selectedName : ""
  property var detail: ({})
  readonly property var shown: detail.name === selectedName ? detail : ({})
  readonly property bool paused: !!selected && selected.state === 5
  // Chosen once it is listed: the one just added, or a notification's.
  property string wantName: ""
  // Printing was got or turned on here: the printers near come next.
  property bool begun: false
  onArgsChanged: {
    if (!args.printer) return
    wantName = String(args.printer)
    refresh()
  }
  // Whose documents this user may sign in for: their own.
  property string user: Quickshell.env("USER") || ""

  // ---- asking CUPS

  Component.onCompleted: refresh()

  function refresh() {
    if (lister.running) lister.again = true
    else lister.running = true
  }

  function select(name) {
    selectedName = name
    chosenNow = ({})
    look()
  }

  function look() {
    if (chosen === "") return
    if (looker.running) {
      looker.again = true
      return
    }
    looker.command = ["nova-printers", "detail", chosen]
    looker.running = true
  }

  Process {
    id: lister
    property bool again: false
    command: ["nova-printers", "list"]
    stdout: StdioCollector { id: listed }
    stderr: StdioCollector { id: listErrors }
    onExited: code => {
      try {
        root.listing = JSON.parse(listed.text)
        unlisted.text = ""
      } catch (none) {
        unlisted.text = Util.failureText(listErrors.text, "Could not reach the print service.")
      }
      root.loaded = true
      if (root.names.indexOf(root.wantName) >= 0) {
        root.select(root.wantName)
        root.wantName = ""
      } else if (!root.selected) {
        root.select(root.names.indexOf(root.listing.default) >= 0 ? root.listing.default : root.names[0] || "")
      } else {
        root.look()
      }
      if (code === 0 && !root.off) {
        follower.running = true
        if (root.begun && root.may && root.printers.length === 0) addSheet.open()
        root.begun = false
      }
      if (again) Qt.callLater(root.refresh)
      again = false
    }
  }

  Process {
    id: looker
    property bool again: false
    stdout: StdioCollector { id: looked }
    onExited: {
      try {
        root.detail = JSON.parse(looked.text)
        root.chosenNow = ({})
      } catch (none) {
        // What is shown stays.
      }
      if (again) Qt.callLater(root.look)
      again = false
    }
  }

  // CUPS says when something happens: a document queued, a printer jammed.
  Process {
    id: follower
    command: ["nova-printers", "follow"]
    stdout: SplitParser { onRead: soon.restart() }
  }
  Timer { id: soon; interval: 200; onTriggered: root.refresh() }

  // ---- changes, one at a time and in order

  property var queue: []
  // Kept until it is done, when the page is left (README.md).
  readonly property bool changing: actor.running || queue.length > 0
  // What was chosen in the options, shown until it is read back.
  property var chosenNow: ({})

  // Runs `nova-printers <argv>`; <failure> says why it did not work.
  function run(argv, failure) {
    for (const one of [failed, unchanged, unprinted, unkept]) one.text = ""
    queue = queue.concat([{ argv: ["nova-printers"].concat(argv), failure: failure || failed }])
    pump()
  }

  function pump() {
    if (actor.running || queue.length === 0) return
    actor.failure = queue[0].failure
    actor.command = queue[0].argv
    actor.running = true
    queue = queue.slice(1)
  }

  Process {
    id: actor
    property Failure failure: null
    stderr: StdioCollector { id: actErrors }
    onExited: code => {
      if (code !== 0) {
        failure.text = Util.failureText(actErrors.text, "That did not work.")
        root.queue = []
        root.chosenNow = ({})
        root.begun = false
      }
      if (root.queue.length > 0) root.pump()
      else root.refresh()
    }
  }

  // One of the user's own choices for the printer.
  component Choice: ListRow {
    id: choice
    property string key: ""
    property var offered: []
    property int fewest: 1
    readonly property var all: root.shown[key] || ({})
    readonly property bool has: offered.length >= fewest
    visible: has
    Dropdown {
      options: Model.withDefault(choice.offered, choice.all.default)
      value: Model.chosen(choice.offered, root.chosenNow[choice.key] !== undefined ? root.chosenNow[choice.key] : choice.all.mine)
      onChanged: value => {
        root.chosenNow = Object.assign({}, root.chosenNow, { [choice.key]: value })
        root.run(["option", root.chosen, choice.key, value], unkept)
      }
    }
  }

  // ---- what shows

  Section {
    title: "PRINTERS"

    // ipp-usb: a printer on a cable that speaks as those in the network do.
    InstallLine {
      id: getting
      visible: root.absent
      pkg: "cups"
      extras: ["ipp-usb"]
      label: "Printing"
      offer: "Finds the printers on this network and on a cable, and prints from every app."
      after: "Looking for printers…"
      // It is turned on with it (nova-apps-apply).
      onStageChanged: {
        if (stage !== "done" && stage !== "failed") return
        root.begun = stage === "done"
        root.refresh()
      }
    }

    ListRow {
      visible: root.off && !root.absent
      label: "Printing is off"
      Button {
        text: "Turn On…"
        bordered: true
        tabStop: true
        enabled: !actor.running
        opacity: enabled ? 1 : 0.5
        onClicked: {
          root.begun = true
          root.run(["start"])
        }
      }
    }

    Repeater {
      model: ScriptModel { values: root.names }

      delegate: Item {
        id: row
        required property string modelData
        readonly property var printer: root.printers.find(one => one.name === modelData) || ({})
        readonly property var report: Model.status(printer)
        readonly property bool settingsRow: true
        readonly property real textX: words.x
        readonly property bool lit: modelData === root.chosen
        width: parent.width
        height: words.height + 2 * Style.spacing.md

        activeFocusOnTab: true
        Accessible.role: Accessible.RadioButton
        Accessible.name: modelData + ", " + report.text
        Accessible.checked: lit
        Accessible.onPressAction: root.select(modelData)
        Keys.onPressed: event => {
          if (event.key !== Qt.Key_Return && event.key !== Qt.Key_Enter && event.key !== Qt.Key_Space) return
          event.accepted = true
          root.select(modelData)
        }

        CursorSurface {
          anchors.fill: parent
          anchors.margins: Style.smallRadius
          radius: Style.smallRadius
          fillState: row.activeFocus ? "focus" : row.lit ? "selected" : hover.hovered ? "hover-cursor" : ""
          edgeState: row.activeFocus ? "focus" : ""
        }
        HoverHandler { id: hover }
        TapHandler { onTapped: root.select(row.modelData) }

        Text {
          id: glyph
          x: Style.spacing.rowPaddingX
          anchors.verticalCenter: parent.verticalCenter
          text: "\u{F042A}"
          textFormat: Text.PlainText
          color: row.lit ? Commons.Color.accent : Commons.Color.foreground
          font.family: Style.font.family
          font.pixelSize: Style.font.display
        }
        Column {
          id: words
          x: glyph.x + glyph.width + Style.space(12)
          width: (tag.visible ? tag.x : row.width) - x - Style.space(12)
          anchors.verticalCenter: parent.verticalCenter
          spacing: Style.space(2)
          Text {
            width: parent.width
            text: row.modelData
            textFormat: Text.PlainText
            elide: Text.ElideRight
            color: Commons.Color.foreground
            font.family: Style.font.family
            font.pixelSize: Style.font.body
          }
          Caption {
            width: parent.width
            text: row.report.text
            wrapMode: Text.NoWrap
            elide: Text.ElideRight
            color: row.report.tone === "problem" ? Commons.Color.urgent
              : row.report.tone === "busy" ? Commons.Color.accent
              : Commons.Color.quieter(Commons.Color.foreground, Commons.Color.background, 0.6)
          }
        }
        Caption {
          id: tag
          anchors.right: parent.right
          anchors.rightMargin: Style.spacing.rowPaddingX
          anchors.verticalCenter: parent.verticalCenter
          visible: row.modelData === root.listing.default
          text: "Default"
        }
      }
    }

    ListRow {
      visible: root.loaded && !root.off && root.printers.length === 0
      label: "No printers"
    }

    footer: [
      Failure { id: unlisted },
      Failure { id: failed },
      Failure { text: getting.failed },
      Button {
        anchors.right: parent.right
        visible: root.loaded && !root.off
        text: "Add Printer…"
        bordered: true
        tabStop: true
        enabled: root.may
        opacity: enabled ? 1 : 0.5
        onClicked: addSheet.open()
      },
      Caption {
        width: parent.width
        visible: text !== "" && !root.off
        text: root.adminLine
      }
    ]
  }

  Section {
    title: root.chosen.toUpperCase()
    visible: root.selected !== null

    ListRow {
      label: root.selected ? root.selected.model || root.selected.info || root.chosen : ""
      detail: root.selected ? root.selected.location || "" : ""
      Row {
        spacing: Style.space(8)
        Button {
          id: testPage
          text: "Print Test Page"
          bordered: true
          tabStop: true
          onClicked: root.run(["test-page", root.chosen], unchanged)
        }
        Button {
          text: root.paused ? "Resume" : "Pause"
          bordered: true
          tabStop: true
          enabled: root.may
          opacity: enabled ? 1 : 0.5
          onClicked: root.run([root.paused ? "resume" : "pause", root.chosen], unchanged)
        }
      }
    }

    ListRow {
      visible: root.chosen !== root.listing.default
      label: "Default printer"
      Button {
        text: "Make Default"
        bordered: true
        tabStop: true
        onClicked: {
          // This line goes once it is done.
          if (_ringed) testPage.forceActiveFocus()
          root.run(["default", root.chosen], unchanged)
        }
      }
    }

    Repeater {
      model: (root.shown.markers || []).filter(one => Model.levelOf(one) >= 0)
      ListRow {
        id: marker
        required property var modelData
        readonly property int level: Model.levelOf(modelData)
        label: modelData.name
        detail: level + "%"

        // Outlined, for black ink on a dark page and white on a light one.
        Rectangle {
          width: Style.space(160)
          height: Style.space(8)
          radius: height / 2
          color: Qt.alpha(Commons.Color.foreground, 0.12)
          Rectangle {
            width: Math.max(height, parent.width * marker.level / 100)
            height: parent.height
            radius: parent.radius
            color: Model.markerColor(marker.modelData, Commons.Color.foreground)
            border.width: 1
            border.color: Qt.alpha(Commons.Color.foreground, 0.35)
          }
        }
      }
    }

    footer: [
      Failure { id: unchanged },
      Button {
        anchors.right: parent.right
        text: "Remove Printer…"
        bordered: true
        tabStop: true
        enabled: root.may
        opacity: enabled ? 1 : 0.5
        onClicked: removeSheet.opened = true
      }
    ]
  }

  Section {
    id: waiting
    title: "WAITING TO PRINT"
    visible: (root.shown.jobs || []).length > 0
    footer: Failure { id: unprinted }

    Repeater {
      // By the document, so that Cancel keeps the keys as others print.
      model: ScriptModel { objectProp: "id"; values: root.shown.jobs || [] }
      ListRow {
        id: job
        required property var modelData
        label: modelData.name || "Document"
        detail: Model.jobText(modelData) + (modelData.user ? "  ·  " + modelData.user : "")
        Row {
          spacing: Style.space(8)
          // The user name and password are asked for on nova-sessiond's card,
          // and CUPS takes them from the document's owner alone.
          Button {
            text: "Sign In…"
            bordered: true
            tabStop: true
            visible: Model.asksForPassword(job.modelData) && (!job.modelData.user || job.modelData.user === root.user)
            onClicked: root.run(["sign-in", root.chosen, String(job.modelData.id)], unprinted)
          }
          Button {
            text: "Cancel"
            bordered: true
            tabStop: true
            onClicked: root.run(["cancel", root.chosen, String(job.modelData.id)], unprinted)
          }
        }
      }
    }
  }

  Section {
    title: "YOUR DEFAULTS"
    visible: paper.has || twoSided.has || colors.has
    footer: Failure { id: unkept }

    Choice {
      id: paper
      label: "Paper size"
      key: "media"
      offered: Model.papers(all.supported)
      fewest: 2
    }
    Choice {
      id: twoSided
      label: "Two-sided"
      key: "sides"
      offered: Model.sides(all.supported)
    }
    Choice {
      id: colors
      label: "Color"
      key: "color"
      offered: Model.colors(all.supported)
    }
  }

  SettingsSheet {
    id: removeSheet
    // The one asked about, also once another is chosen as it goes.
    property string name: ""
    parent: root.overlayParent
    anchors.fill: parent
    z: 100
    onOpenedChanged: if (opened) name = root.chosen
    onCanceled: opened = false

    Text {
      width: parent.width
      text: "Remove “" + removeSheet.name + "”?"
      textFormat: Text.PlainText
      wrapMode: Text.WordWrap
      color: Commons.Color.foreground
      font.family: Style.font.family
      font.pixelSize: Style.font.title
    }
    Caption {
      width: parent.width
      visible: waiting.visible && removeSheet.name === root.chosen
      text: "The documents waiting for it are not printed."
    }
    Row {
      anchors.right: parent.right
      spacing: Style.space(8)
      Button { text: "Cancel"; bordered: true; tabStop: true; onClicked: removeSheet.opened = false }
      Button {
        text: "Remove"
        bordered: true
        foreground: Commons.Color.urgent
        tabStop: true
        onClicked: {
          removeSheet.opened = false
          root.run(["remove", removeSheet.name])
        }
      }
    }
  }

  PrintersSheet {
    id: addSheet
    parent: root.overlayParent
    anchors.fill: parent
    z: 100
    printers: root.printers
    onAdded: (name, uri, driver) => {
      root.wantName = name
      root.run(["add", name, uri, driver])
    }
  }
}
