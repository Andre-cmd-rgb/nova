import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import qs.Commons
import qs.Ui
import "ShortcutsModel.js" as Model

// Keyboard Shortcuts, over `nova shortcuts`: a click on a shortcut's keys
// records new ones, the next key pressed with what is held. Keys another
// shortcut has are said to be before anything changes, and can be taken from
// it. Your own config's keys are listed after Nova's, as they are.
Column {
  id: root
  spacing: Style.space(22)

  // Settings' search lists the same.
  property var searchCommand: ["nova-shortcuts", "--json"]

  // The last list read, shown until this page has read it again.
  property var listing: Model.last.listing || ({ shortcuts: [], yours: [], changes: false, problem: "" })
  property bool loaded: Model.last.listing !== null
  property string unread: ""
  readonly property var byId: (listing.shortcuts || []).reduce((all, one) => { all[one.id] = one; return all }, {})
  readonly property var sections: Model.sections(Model.matching(listing.shortcuts, search.text))

  // The id of the shortcut whose keys are being recorded, "" for none, the
  // row's keys, which get the focus back, and the modifiers held so far.
  property string recording: ""
  property Item recorder: null
  property var heldCaps: []
  // Keys recorded that another shortcut has: { id, keys, caps, other }.
  property var clash: null
  // Why a shortcut was not changed, by its id; "" for Restore All Defaults.
  property var refusals: ({})

  function refuse(id, why) {
    const next = Object.assign({}, refusals)
    if (why === "") delete next[id]
    else next[id] = why
    refusals = next
  }

  function record(id, from) {
    if (changer.running) return
    refusals = ({})
    clash = null
    heldCaps = []
    recorder = from || null
    recording = id
    keys.forceActiveFocus()
  }

  function stopRecording() {
    if (recording === "") return
    recording = ""
    heldCaps = []
    if (keys.activeFocus && recorder) recorder.forceActiveFocus()
  }

  // Kept until it is done, when the page is left (README.md).
  readonly property bool changing: changer.running

  // `nova shortcuts` with each of <commands>, one after another until one
  // fails; <undo> is run then.
  function change(id, commands, undo) {
    if (changer.running) return
    clash = null
    refuse(id, "")
    changer.shortcut = id
    changer.undo = undo || null
    changer.next(commands)
  }

  function give(id, keys) {
    const other = Model.holder(listing, id, keys)
    if (!other) change(id, [["set", id, keys]])
    else if (other.id) clash = { id: id, keys: keys, caps: other.caps, other: other }
    else refuse(id, Model.capsText(other.caps) + " is already used for “" + other.description + "” in your config.")
  }

  // The clash's keys taken from the shortcut that has them, which is off
  // then, and has them again should they be refused all the same.
  function take() {
    const at = clash
    change(at.id, [["off", at.other.id], ["set", at.id, at.keys]], ["set", at.other.id, at.other.keys])
  }

  // A key pressed while recording.
  function pressed(event) {
    event.accepted = true
    if (Model.isModifier(event.key)) {
      heldCaps = Model.heldCaps(event.modifiers)
      return
    }
    if (Model.cancels(event.key, event.modifiers)) {
      stopRecording()
      return
    }
    const typed = Model.keysOf(event.key, event.modifiers, event.nativeScanCode)
    if (typed === "") return
    const id = recording
    stopRecording()
    give(id, typed)
  }

  function read() {
    if (reader.running) reader.again = true
    else reader.running = true
  }
  Component.onCompleted: read()

  Process {
    id: reader
    property bool again: false
    command: root.searchCommand
    stdout: StdioCollector { id: list }
    stderr: StdioCollector { id: listErrors }
    onExited: {
      try {
        const listing = JSON.parse(list.text)
        Model.last.listing = listing
        root.listing = listing
        root.loaded = true
        root.unread = ""
      } catch (none) {
        root.unread = Util.failureText(listErrors.text, "Could not read the shortcuts.")
      }
      if (again) Qt.callLater(root.read)
      again = false
    }
  }

  Process {
    id: changer
    property string shortcut: ""
    property var left: []
    property var undo: null
    stderr: StdioCollector { id: changeErrors }

    function next(commands) {
      left = commands.slice(1)
      command = ["nova-shortcuts"].concat(commands[0])
      running = true
    }

    onExited: code => {
      if (code === 0 && left.length > 0) {
        next(left)
        return
      }
      if (code !== 0) {
        const said = Util.failureText(changeErrors.text, "That did not work.")
        const tried = command
        // Keys that are the same by another name, which only the command knows.
        const other = tried[1] === "set" && !undo ? Model.named(root.listing, said) : null
        if (other) root.clash = { id: shortcut, keys: tried[3], caps: other.caps, other: other }
        else root.refuse(shortcut, said)
        const back = undo
        undo = null
        if (back) {
          next([back])
          return
        }
      }
      root.read()
    }
  }

  // Hyprland's own keys reach the window while keys are recorded.
  ShortcutInhibitor {
    window: root.QsWindow.window
    enabled: root.recording !== "" && root.QsWindow.window !== null
  }

  Item {
    id: keys
    Keys.onPressed: event => { if (root.recording !== "") root.pressed(event) }
    Keys.onReleased: event => {
      if (root.recording === "") return
      event.accepted = true
      if (Model.isModifier(event.key)) root.heldCaps = Model.heldCaps(event.modifiers)
    }
    onActiveFocusChanged: if (!activeFocus) root.stopRecording()
  }

  TextField {
    id: search
    width: parent.width
    placeholderText: "Search shortcuts"
    Keys.onEscapePressed: event => {
      event.accepted = text !== ""
      text = ""
    }
  }

  Caption {
    width: parent.width
    visible: text !== ""
    text: root.refusals[""] || root.listing.problem || root.unread
  }

  Caption {
    width: parent.width
    visible: search.text !== "" && root.sections.length === 0 && own.count === 0
    text: "No shortcuts found"
  }

  // The rows are by name, and stay as the list is read again: a row keeps
  // the focus through a change of its own.
  Repeater {
    model: ScriptModel { values: root.sections.map(one => one.name) }

    delegate: Section {
      id: section
      required property string modelData
      title: modelData.toUpperCase()

      Repeater {
        model: ScriptModel { values: (root.sections.find(one => one.name === section.modelData) || { shortcuts: [] }).shortcuts.map(one => one.id) }

        delegate: Line {
          id: row
          required property string modelData
          readonly property var shortcut: root.byId[modelData] || ({ caps: [] })
          readonly property bool records: root.recording === modelData
          readonly property var clash: root.clash && root.clash.id === modelData ? root.clash : null
          readonly property bool on: shortcut.state !== "off"
          label: shortcut.description || ""
          detail: clash ? "Used by “" + clash.other.description + "”" : Model.detail(shortcut, root.refusals[modelData])

          Row {
            spacing: Style.space(8)
            Keys.onEscapePressed: event => {
              event.accepted = row.clash !== null
              if (row.clash) root.clash = null
            }

            // The keys; those of one done with the mouse are not recorded.
            Item {
              id: keysButton
              readonly property bool takes: !row.shortcut.mouse
              anchors.verticalCenter: parent.verticalCenter
              width: caps.width
              height: caps.height
              activeFocusOnTab: takes
              Accessible.role: takes ? Accessible.Button : Accessible.StaticText
              Accessible.name: row.label + ": " + Model.capsText(row.shortcut.caps)
              Accessible.onPressAction: if (takes) root.record(row.modelData, keysButton)
              Keys.onPressed: event => {
                if (event.key !== Qt.Key_Return && event.key !== Qt.Key_Enter && event.key !== Qt.Key_Space) return
                event.accepted = true
                root.record(row.modelData, keysButton)
              }

              Row {
                id: caps
                spacing: Style.space(4)
                Repeater {
                  model: row.records ? root.heldCaps.concat(["…"]) : row.clash ? row.clash.caps : row.shortcut.caps
                  Keycap {
                    required property string modelData
                    text: modelData
                    lit: row.records || row.clash !== null || keysButton.activeFocus
                    faded: !row.on && !lit
                  }
                }
              }

              MouseArea {
                id: pointer
                anchors.fill: parent
                enabled: keysButton.takes
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: row.records ? root.stopRecording() : root.record(row.modelData, keysButton)
              }

              PanelToolTip {
                visible: pointer.containsMouse && !row.records
                text: "Type new keys"
              }
            }

            Button {
              anchors.verticalCenter: parent.verticalCenter
              visible: row.clash !== null
              onVisibleChanged: if (visible) forceActiveFocus()
              text: "Replace"
              bordered: true
              tabStop: true
              onClicked: {
                keysButton.forceActiveFocus()
                root.take()
              }
            }
            Button {
              anchors.verticalCenter: parent.verticalCenter
              visible: row.clash !== null
              text: "Cancel"
              bordered: true
              tabStop: true
              onClicked: {
                keysButton.forceActiveFocus()
                root.clash = null
              }
            }

            // In its place while there is nothing to restore, so that the
            // keys do not move.
            Button {
              anchors.verticalCenter: parent.verticalCenter
              visible: row.clash === null
              iconText: "\u{F099B}"
              tooltipText: "Restore Default"
              tabStop: enabled
              enabled: (row.shortcut.state || "default") !== "default"
              opacity: enabled ? 1 : 0
              onClicked: root.change(row.modelData, [["reset", row.modelData]])
            }

            // Its ring reaches past the end of the row, where the switch is.
            Item {
              anchors.verticalCenter: parent.verticalCenter
              visible: row.clash === null
              width: onOff.width - onOff.ringGap
              height: onOff.height
              ToggleSwitch {
                id: onOff
                checked: row.on
                busy: changer.running
                hasCursor: activeFocus
                activeFocusOnTab: true
                Accessible.role: Accessible.CheckBox
                Accessible.name: row.label
                Accessible.checkable: true
                Accessible.checked: checked
                Keys.onPressed: event => {
                  if (event.key !== Qt.Key_Return && event.key !== Qt.Key_Enter && event.key !== Qt.Key_Space) return
                  event.accepted = true
                  if (!busy) toggled()
                }
                onToggled: root.change(row.modelData, [[row.on ? "off" : "reset", row.modelData]])
              }
            }
          }
        }
      }
    }
  }

  Section {
    title: "YOUR OWN"
    visible: own.count > 0

    Repeater {
      id: own
      model: Model.matching(root.listing.yours, search.text)
      delegate: Line {
        id: mine
        required property var modelData
        label: modelData.description
        detail: "In your Hyprland config"
        Row {
          spacing: Style.space(4)
          Repeater {
            model: mine.modelData.caps
            Keycap {
              required property string modelData
              text: modelData
            }
          }
        }
      }
    }
  }

  Button {
    anchors.right: parent.right
    visible: root.loaded
    text: "Restore All Defaults"
    bordered: true
    tabStop: true
    enabled: Model.restorable(root.listing) && !changer.running
    opacity: enabled ? 1 : 0.4
    onClicked: root.change("", [["reset", "--all"]])
  }
}
