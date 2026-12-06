import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "ShortcutsModel.js" as Model

// Keyboard Shortcuts' page in Settings, over `nova shortcuts`: every one of
// Nova's shortcuts, in the sections its config names (data/hypr/keys), each
// with what it does and its keys. A click on the keys records new ones: the
// next key pressed, with the modifiers held, is sent, and `nova shortcuts
// set` keeps it or says why not (another shortcut has the keys, or they are
// for typing), which the row shows under its name, as it shows a shortcut
// whose keys the running Hyprland has not taken. Escape alone stops the
// recording. While it
// records, the window asks Hyprland to hold its own keys back
// (ShortcutInhibitor), so that Super + W reaches the page instead of closing
// the window. Each shortcut has a switch and Restore Default, and the page
// Restore All Defaults. Keys of your own config with a description are
// listed after Nova's, as they are; only your config changes them.
Column {
  id: root
  spacing: Style.space(22)

  // Settings' search reads the shortcuts from the same answer, so that
  // "close window" finds its row (SettingsSearch.js, rowsOf): the page's
  // own, handed over (answered), when it has read them first.
  property var searchCommand: ["nova-shortcuts", "--json"]
  // The list read, as `nova shortcuts --json` printed it: <command> is
  // searchCommand.
  signal answered(var command, string answer)
  // `nova shortcuts --json`: { shortcuts, yours, file, changes, problem }.
  property var listing: ({ shortcuts: [], yours: [], changes: false, problem: "" })
  property bool loaded: false
  // The id of the shortcut whose keys are being recorded, "" for none, and
  // the modifiers held so far.
  property string recording: ""
  property var heldCaps: []
  // Why the last change of a shortcut was refused, by its id; "" for Restore
  // All Defaults.
  property var refusals: ({})

  readonly property var sections: Model.sections(listing.shortcuts)

  function read() {
    reader.running = true
  }

  function record(id) {
    if (changer.running) return
    refusals = ({})
    heldCaps = []
    recording = id
    keys.forceActiveFocus()
  }

  function stopRecording() {
    if (recording === "") return
    recording = ""
    heldCaps = []
    if (keys.activeFocus) root.forceActiveFocus()
  }

  // A `nova shortcuts` change of the shortcut <id>; the list is read again
  // once it is done.
  function change(id, argv) {
    if (changer.running) return
    var next = Object.assign({}, refusals)
    delete next[id]
    refusals = next
    changer.shortcut = id
    changer.command = ["nova-shortcuts"].concat(argv)
    changer.running = true
  }

  // A key pressed while recording: a modifier alone is shown and waited on,
  // Escape stops, and any other key with what is held is sent.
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
    var keysPressed = Model.keysOf(event.key, event.modifiers, event.nativeScanCode)
    if (keysPressed === "") return
    var id = recording
    stopRecording()
    change(id, ["set", id, keysPressed])
  }

  Component.onCompleted: read()

  Process {
    id: reader
    command: root.searchCommand
    stdout: StdioCollector {
      id: readOut
      waitForEnd: true
    }
    onExited: {
      try {
        var parsed = JSON.parse(String(readOut.text))
        if (parsed && Array.isArray(parsed.shortcuts)) {
          root.listing = parsed
          root.loaded = true
          root.answered(root.searchCommand, readOut.text)
        }
      } catch (e) {
        // A read that gives no list keeps what is shown.
      }
    }
  }

  Process {
    id: changer
    property string shortcut: ""
    stderr: StdioCollector {
      id: changeErrors
      waitForEnd: true
    }
    onExited: function (exitCode) {
      if (exitCode !== 0) {
        var next = Object.assign({}, root.refusals)
        next[shortcut] = Util.failureText(changeErrors.text, "That did not work.")
        root.refusals = next
      }
      root.read()
    }
  }

  // Hyprland's keys held back while the keys are recorded, so they reach
  // the window.
  ShortcutInhibitor {
    window: root.QsWindow.window
    enabled: root.recording !== "" && root.QsWindow.window !== null
  }

  // What takes the keys while recording.
  Item {
    id: keys
    width: 0
    height: 0
    Keys.onPressed: function (event) {
      if (root.recording !== "") root.pressed(event)
    }
    Keys.onReleased: function (event) {
      if (root.recording === "") return
      event.accepted = true
      if (Model.isModifier(event.key)) root.heldCaps = Model.heldCaps(event.modifiers)
    }
    onActiveFocusChanged: if (!activeFocus) root.stopRecording()
  }

  Caption {
    width: parent.width
    visible: text.length > 0
    text: root.refusals[""] || root.listing.problem || ""
  }

  Repeater {
    model: root.sections

    delegate: Section {
      id: section
      required property var modelData
      title: modelData.name.toUpperCase()

      Repeater {
        model: section.modelData.shortcuts

        delegate: Line {
          id: row
          required property var modelData
          readonly property bool recordingThis: root.recording === modelData.id
          readonly property bool on: modelData.state !== "off"
          label: modelData.description
          detail: Model.detail(modelData, root.refusals[modelData.id])

          Row {
            spacing: Style.space(10)

            // The keys, clicked to record new ones. One done with the mouse
            // is only turned off or restored.
            Item {
              id: keysButton
              anchors.verticalCenter: parent.verticalCenter
              width: caps.width
              height: caps.height
              activeFocusOnTab: !row.modelData.mouse
              Keys.onPressed: function (event) {
                if (event.key !== Qt.Key_Return && event.key !== Qt.Key_Enter && event.key !== Qt.Key_Space) return
                event.accepted = true
                root.record(row.modelData.id)
              }

              Row {
                id: caps
                spacing: Style.space(4)
                Repeater {
                  model: row.recordingThis
                    ? root.heldCaps.concat(["…"])
                    : row.modelData.caps
                  delegate: Keycap {
                    required property string modelData
                    text: modelData
                    lit: row.recordingThis || keysButton.activeFocus
                    faded: !row.on && !row.recordingThis
                  }
                }
              }

              MouseArea {
                id: pointer
                anchors.fill: parent
                enabled: !row.modelData.mouse
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: row.recordingThis ? root.stopRecording() : root.record(row.modelData.id)
              }

              PanelToolTip {
                visible: pointer.containsMouse && !row.recordingThis
                text: "Type new keys"
              }
            }

            Button {
              anchors.verticalCenter: parent.verticalCenter
              iconText: "\u{F099B}"
              tooltipText: "Restore Default"
              // Kept in its place while there is nothing to restore, so the
              // keys do not move.
              enabled: row.modelData.state !== "default"
              opacity: enabled ? 1 : 0
              onClicked: root.change(row.modelData.id, ["reset", row.modelData.id])
            }

            ToggleSwitch {
              anchors.verticalCenter: parent.verticalCenter
              checked: row.on
              busy: changer.running
              onToggled: root.change(row.modelData.id, row.on ? ["off", row.modelData.id] : ["reset", row.modelData.id])
            }
          }
        }
      }
    }
  }

  Section {
    title: "YOUR OWN"
    visible: (root.listing.yours || []).length > 0

    Repeater {
      model: root.listing.yours || []
      delegate: Line {
        id: own
        required property var modelData
        label: modelData.description
        detail: "In your Hyprland config"
        Row {
          spacing: Style.space(4)
          Repeater {
            model: own.modelData.caps
            delegate: Keycap {
              required property string modelData
              text: modelData
            }
          }
        }
      }
    }
  }

  Item {
    width: parent.width
    height: restoreAll.height
    visible: root.loaded
    Button {
      id: restoreAll
      anchors.right: parent.right
      text: "Restore All Defaults"
      bordered: true
      enabled: Model.restorable(root.listing) && !changer.running
      opacity: enabled ? 1 : 0.4
      onClicked: root.change("", ["reset", "--all"])
    }
  }
}
