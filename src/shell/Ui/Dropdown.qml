import QtQuick
import qs.Commons
import qs.Commons as Commons
import "Options.js" as Options

// One choice from a list: a field showing the chosen option, that opens the
// list (DropdownPopup) beside itself. <options> as Options.js reads them.
// <value> is the owner's to set, on changed(): so the field shows what the
// setting holds, also when a change fails.
//
// The field is a Tab stop; Return, Enter, Space or Down opens the list.
Item {
  id: dropdown

  property string value: ""
  property var options: []
  property string name: Util.nameAbove(dropdown)
  property color foreground: Commons.Color.popups.text
  property color background: Commons.Color.popups.background
  property color accent: Commons.Color.accent
  property string fontFamily: Style.font.family
  property int rowHeight: Style.spacing.controlHeight
  property int popupRowHeight: Style.spacing.popupRowHeight

  signal changed(string value)

  function open() { list.open() }
  function close() { list.close() }
  function toggle() { list.opened ? list.close() : list.open() }

  // The value itself when no option has it.
  function currentLabel() {
    const at = Options.find(options, value)
    return at < 0 ? value : Options.labelOf(options[at])
  }

  function choose(index) {
    if (index < 0 || index >= options.length) return
    changed(Options.valueOf(options[index]))
    list.close()
  }

  implicitWidth: Style.spacing.dropdownWidth
  implicitHeight: rowHeight
  opacity: enabled ? 1 : Style.disabledOpacity

  ControlFace {
    id: field

    property bool _byPointer: false
    readonly property string _state: (activeFocus && !_byPointer) || list.opened ? "focus" : hover.hovered ? "hover-cursor" : "normal"

    width: parent.width
    height: dropdown.rowHeight
    tint: dropdown.foreground
    fillState: _state
    edgeState: _state
    activeFocusOnTab: true

    Accessible.role: Accessible.ComboBox
    Accessible.name: (dropdown.name ? dropdown.name + ": " : "") + dropdown.currentLabel()
    Accessible.focusable: true
    Accessible.onPressAction: dropdown.toggle()

    onActiveFocusChanged: if (!activeFocus && !list.opened) _byPointer = false
    Keys.onPressed: event => {
      _byPointer = false
      if ([Qt.Key_Return, Qt.Key_Enter, Qt.Key_Space, Qt.Key_Down].includes(event.key)) {
        if (!event.isAutoRepeat) dropdown.toggle()
      } else if (event.key === Qt.Key_Escape && list.opened) list.close()
      else return
      event.accepted = true
    }

    HoverHandler { id: hover }

    Text {
      anchors.verticalCenter: parent.verticalCenter
      x: Style.spacing.controlPaddingX
      width: chevron.x - x - Style.spacing.md
      textFormat: Text.PlainText
      horizontalAlignment: Text.AlignLeft
      text: dropdown.currentLabel()
      color: dropdown.foreground
      font.family: Style.font.words
      font.weight: Font.Medium
      font.pixelSize: Style.font.body
      elide: Text.ElideRight
    }

    Text {
      id: chevron
      anchors.verticalCenter: parent.verticalCenter
      x: field.width - width - Style.spacing.md
      text: "\u{F0140}"
      color: Commons.Color.quieter(dropdown.foreground, dropdown.background, 0.8)
      font.family: dropdown.fontFamily
      font.pixelSize: Style.font.icon
    }

    MouseArea {
      anchors.fill: parent
      cursorShape: Qt.PointingHandCursor
      onClicked: {
        field._byPointer = true
        field.forceActiveFocus()
        dropdown.toggle()
      }
    }

    DropdownPopup {
      id: list
      owner: dropdown
      width: field.width
    }
  }
}
