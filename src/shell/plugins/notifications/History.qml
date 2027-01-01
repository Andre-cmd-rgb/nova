import QtQuick
import Quickshell
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "../../Commons/ClockFormat.js" as ClockFormat
import "Notes.js" as Notes

// The list of the notifications that went by, where the toasts are: under
// the bell, on a bar that has one. Each app's are together, the newest first.
//
// One cursor for the pointer and the keys: Up and Down go along the list,
// Left and Right along a notification's buttons, Return does what a click
// does, x or Delete clears it, and Tab goes to the switch and back.
PanelSurface {
  id: list

  required property var service

  readonly property var lines: Notes.lines(service.rows)
  readonly property var keysShown: lines.filter(line => !line.head).map(line => line.key)
  readonly property bool twentyFour: ClockFormat.twentyFourIn(service.shell ? service.shell.shellConfig : null)
  readonly property bool typing: service.replying !== "" && service.replyIn === "list"

  // "switch", "clear", or a notification's key, with the place it had in the
  // list and its button, -1 for none.
  property string cursor: ""
  property int spot: 0
  property int button: -1

  function show() {
    anchorNow()
    panel.opened = true
    go(keysShown.length > 0 ? keysShown[0] : "switch")
  }

  function go(where) {
    cursor = where
    button = -1
    if (keysShown.indexOf(where) >= 0) spot = keysShown.indexOf(where)
    gate.rowsMoved()
    Qt.callLater(reveal)
  }

  // What the cursor was on is gone: the one that took its place.
  onKeysShownChanged: {
    if (cursor === "switch" || keysShown.indexOf(cursor) >= 0) spot = Math.max(0, keysShown.indexOf(cursor))
    else if (open) go(keysShown.length > 0 ? keysShown[Math.min(spot, keysShown.length - 1)] : "switch")
  }

  function reveal() {
    for (let i = 0; i < column.children.length; i++) {
      const line = column.children[i]
      if (line.key !== cursor) continue
      // The first has its app's name over it.
      const top = spot === 0 ? 0 : line.y
      flick.contentY = Math.max(0, Math.min(top, Math.max(flick.contentY, line.y + line.height - flick.height)))
    }
  }

  function step(dx, dy) {
    const row = service.at(cursor)
    if (!row) {
      if (dy > 0 && keysShown.length > 0) go(keysShown[0])
      else if (dx !== 0 && keysShown.length > 0) go(cursor === "switch" ? "clear" : "switch")
    } else if (dy !== 0) {
      const next = keysShown.indexOf(cursor) + dy
      if (next < 0) go("switch")
      else if (next < keysShown.length) go(keysShown[next])
    } else button = Math.max(-1, Math.min(row.answers.length + (row.reply !== null ? 1 : 0) - 1, button + dx))
  }

  function act() {
    if (cursor === "switch") service.setDoNotDisturb(!service.doNotDisturb)
    else if (cursor === "clear") service.clear(service.now)
    else if (button < 0) service.invoke(cursor)
    else for (let i = 0; i < column.children.length; i++) if (column.children[i].key === cursor) column.children[i].press(button)
  }

  function erase() {
    const row = service.at(cursor)
    if (row) service.clear([row])
  }

  // Under the bell of the screen in use, else at the end of its bar.
  function anchorNow() {
    const bar = panel.bar
    if (!bar) return
    const here = slots => slots.find(slot => bar.screenOf(slot) === bar.focusedOutput) || slots[0] || null
    const bell = here(bar.slotsOf("nova.notifications"))
    const any = here(bar.slots)
    if (bell) list.widget = bell.widget
    else if (any) {
      end.parent = bar.windowOf(any).contentItem
      list.widget = end
    }
  }

  readonly property Item end: Item {
    x: parent ? parent.width : 0
    visible: false
  }

  widget: null
  keys: board
  wantHeight: header.height + Style.spacing.panelGap + (keysShown.length > 0 ? column.height : empty.height)

  host: Panel {
    id: panel
    bar: list.service.shell ? list.service.shell.bar : null

    // Tab.
    function switchPanel(direction) {
      list.go(list.cursor === "switch" && list.keysShown.length > 0 ? list.keysShown[0] : "switch")
      return true
    }

    onOpenedChanged: if (!opened && list.typing) list.service.replying = ""
  }

  readonly property PointerMoveGate gate: PointerMoveGate { within: board }

  onTypingChanged: if (!typing) board.forceActiveFocus()

  PanelKeys {
    id: board
    anchors.fill: parent
    panel: list.host
    typing: list.typing

    onStepped: (dx, dy) => list.step(dx, dy)
    onActivated: list.act()
    onErased: list.erase()
    onStruck: text => { if (text === "\u007f") list.erase() }

    PanelHeader {
      id: header
      glyph: list.service.doNotDisturb ? "\u{F009B}" : "\u{F009A}"
      dimmed: list.service.doNotDisturb
      title: "Notifications"
      note: list.service.doNotDisturb ? "Do Not Disturb" : ""
      ink: panel.ink

      end: Row {
        spacing: Style.space(8)

        PanelActionButton {
          anchors.verticalCenter: parent.verticalCenter
          visible: list.keysShown.length > 0
          iconText: "\u{F039F}"
          tooltipText: "Clear all"
          foreground: panel.ink
          hasCursor: list.cursor === "clear"
          Accessible.role: Accessible.Button
          Accessible.name: tooltipText
          onHovered: on => { if (on) list.go("clear") }
          onClicked: list.service.clear(list.service.now)
        }

        ToggleSwitch {
          id: allowed
          checked: !list.service.doNotDisturb
          foreground: panel.ink
          hasCursor: list.cursor === "switch"
          Accessible.role: Accessible.CheckBox
          Accessible.name: "Show notifications as they come"
          Accessible.checked: checked
          onHovered: on => { if (on) list.go("switch") }
          onToggled: list.service.setDoNotDisturb(checked)

          PanelToolTip {
            visible: allowed.containsMouse
            text: allowed.checked ? "Do Not Disturb" : "Allow Notifications"
          }
        }
      }
    }

    Text {
      id: empty
      anchors.top: header.bottom
      anchors.topMargin: Style.spacing.panelGap
      width: parent.width
      visible: list.keysShown.length === 0
      topPadding: Style.space(12)
      bottomPadding: Style.space(16)
      horizontalAlignment: Text.AlignHCenter
      textFormat: Text.PlainText
      text: "Notifications you miss wait here"
      wrapMode: Text.Wrap
      color: Commons.Color.quieter(panel.ink, Commons.Color.popups.background, 0.67)
      font.family: Style.font.family
      font.pixelSize: Style.font.body
    }

    Flickable {
      id: flick
      anchors.top: header.bottom
      anchors.topMargin: Style.spacing.panelGap
      anchors.bottom: parent.bottom
      width: parent.width
      contentHeight: column.height
      boundsBehavior: Flickable.StopAtBounds
      clip: true

      TouchpadScroll { flickable: flick }

      Column {
        id: column
        width: flick.width

        move: Transition {
          NumberAnimation { property: "y"; duration: Style.motion.quick; easing.type: Easing.OutCubic }
        }

        Repeater {
          model: ScriptModel {
            values: list.lines
            objectProp: "key"
          }

          Loader {
            id: line

            required property var modelData
            required property int index
            readonly property string key: modelData.head ? "" : modelData.key

            function press(at) {
              item.press(at)
            }

            width: column.width
            sourceComponent: modelData.head ? heading : entry

            Component {
              id: heading

              Item {
                implicitHeight: caption.height + Style.space(line.index > 0 ? 16 : 4)

                PanelSectionHeader {
                  id: caption
                  anchors.bottom: parent.bottom
                  anchors.bottomMargin: Style.space(4)
                  width: parent.width
                  text: list.service.nameOf(line.modelData.rows[0]).toUpperCase()
                  elide: Text.ElideRight
                  foreground: panel.ink
                }
              }
            }

            Component {
              id: entry

              CursorSurface {
                id: surface

                function press(at) {
                  note.press(at)
                }

                implicitHeight: note.implicitHeight + 2 * Style.space(8)
                hasCursor: list.cursor === line.key
                foreground: panel.ink
                Accessible.role: Accessible.ListItem
                Accessible.name: line.modelData.row.summary + (note.said.plain ? ". " + note.said.plain : "")
                Accessible.focused: hasCursor

                MouseArea {
                  anchors.fill: parent
                  hoverEnabled: true
                  cursorShape: Qt.PointingHandCursor
                  acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.MiddleButton
                  onPositionChanged: mouse => { if (gate.moved(this, mouse) && list.cursor !== line.key) list.go(line.key) }
                  onClicked: mouse => {
                    if (mouse.button !== Qt.LeftButton) list.service.clear([line.modelData.row])
                    else list.service.invoke(line.key)
                  }
                }

                Note {
                  id: note
                  x: Style.space(8)
                  y: Style.space(8)
                  width: parent.width - 2 * x
                  service: list.service
                  row: line.modelData.row
                  where: "list"
                  ink: panel.ink
                  summarySize: Style.font.subtitle
                  bodySize: Style.font.body
                  faceSize: Style.space(32)
                  most: surface.hasCursor ? 12 : 2
                  cursor: surface.hasCursor ? list.button : -1
                  closable: surface.hasCursor
                  corner: {
                    const time = line.modelData.row.time
                    const day = new Date(time).toDateString() === new Date().toDateString() ? "" : Qt.formatDate(new Date(time), "ddd ")
                    return day + ClockFormat.timeOf(time, list.twentyFour)
                  }
                  onDismissed: list.service.clear([line.modelData.row])
                }
              }
            }
          }
        }
      }
    }
  }
}
