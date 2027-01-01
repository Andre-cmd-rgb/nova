import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Wayland
import qs.Commons
import qs.Ui
import "../menu" as Menu

// The window the clipboard and the emoji picker are drawn in, as the menu is:
// a card over the shaded screen, the search at its top and what it finds under
// it, or a glyph and a line where that is nothing. Typing searches, and Escape
// clears the search, then closes; the picker's own keys come to <keyPressed>,
// which accepts the ones it takes, before the field's.
PanelWindow {
  id: picker

  required property string surfaceName
  property bool opened: false
  property string query: ""
  property string placeholder: ""
  // The card's width, and the room under the search, where the screen has it.
  property int cardWidth: look.width
  property int contentHeight: 0
  property bool empty: false
  property string emptyGlyph: ""
  property string emptyText: ""
  // The window it was opened over, by Hyprland's address, which what is picked
  // goes to; "" where that is not known.
  property string under: ""
  property var hyprland: Quickshell.env("HYPRLAND_INSTANCE_SIGNATURE") ? Hyprland : null
  onOpenedChanged: if (opened) under = hyprland?.activeToplevel?.address ?? ""
  // A dialog over the card: while it asks, every key is its own.
  property Item dialog: null

  readonly property Menu.MenuLook look: Menu.MenuLook {}
  readonly property size area: look.sizeOf(picker)
  property alias card: card
  property alias headerEnd: header.end
  default property alias content: found.data

  // The search as it is to be: typed, edited or cleared.
  signal searched(string text)
  // Escape on an empty search, or a click beside the card.
  signal dismissed()
  signal keyPressed(var event)

  function takeKeys() {
    header.takeKeys()
  }

  // A key that types its character, from the keyboard or its keypad.
  function types(event) {
    const code = event.text.length > 0 ? event.text.charCodeAt(0) : 0
    return code >= 32 && code !== 127 && (event.modifiers & ~(Qt.ShiftModifier | Qt.KeypadModifier | Qt.GroupSwitchModifier)) === 0
  }

  // True for a key the picker took; the rest are the field's, as are those
  // that edit while its caret is not at the end.
  function press(event) {
    if (dialog && dialog.asking) {
      dialog.key(event)
    } else if (event.key === Qt.Key_Escape) {
      if (query) searched("")
      else dismissed()
    } else if (!header.atEnd && (types(event) || [Qt.Key_Backspace, Qt.Key_Delete, Qt.Key_Left, Qt.Key_Right, Qt.Key_Home, Qt.Key_End].includes(event.key))) {
      return false
    } else if (Util.editsFilter(event, query)) {
      searched(Util.editedFilter(event, query))
    } else {
      event.accepted = false
      keyPressed(event)
      if (event.accepted) return true
      if (!types(event)) return false
      searched(query + event.text)
    }
    return true
  }

  visible: opened
  anchors { top: true; bottom: true; left: true; right: true }
  color: "transparent"
  WlrLayershell.namespace: picker.surfaceName
  WlrLayershell.layer: WlrLayer.Overlay
  WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive
  exclusionMode: ExclusionMode.Ignore
  // By the compositor, as its screen went.
  onClosed: dismissed()

  Rectangle {
    anchors.fill: parent
    color: picker.look.shade
  }

  MouseArea {
    anchors.fill: parent
    onClicked: picker.dismissed()
  }

  BorderSurface {
    id: card
    anchors.centerIn: parent
    width: Math.min(picker.cardWidth, picker.area.width - Style.gapsOut * 2)
    height: Math.min(picker.look.padding * 2 + picker.look.headerHeight + picker.look.headerGap + picker.contentHeight, picker.area.height - Style.gapsOut * 2)
    radius: picker.look.radius
    color: picker.look.paper
    frame: picker.look.frame

    // A click on the card is not one on the shade.
    MouseArea { anchors.fill: parent }

    Menu.SearchHeader {
      id: header
      anchors { top: parent.top; left: parent.left; right: parent.right; margins: picker.look.padding }
      look: picker.look
      title: picker.placeholder
      typed: picker.query
      press: event => picker.press(event)
      hyprland: picker.hyprland
      onEdited: text => picker.searched(text)
    }

    Item {
      id: found
      anchors { top: header.bottom; topMargin: picker.look.headerGap; left: parent.left; right: parent.right; bottom: parent.bottom }
      anchors { leftMargin: picker.look.padding; rightMargin: picker.look.padding; bottomMargin: picker.look.padding }

      Column {
        anchors.verticalCenter: parent.verticalCenter
        width: parent.width
        spacing: picker.look.glyphGap
        visible: picker.empty

        CentredGlyph {
          anchors.horizontalCenter: parent.horizontalCenter
          width: Style.font.displayLarge
          height: width
          text: picker.emptyGlyph
          color: picker.look.quiet
          fontFamily: picker.look.font
          fontSize: Style.font.displayLarge
        }

        Text {
          width: parent.width
          horizontalAlignment: Text.AlignHCenter
          textFormat: Text.PlainText
          text: picker.emptyText
          color: picker.look.quiet
          font.family: picker.look.font
          font.pixelSize: Style.font.title
          wrapMode: Text.Wrap
          maximumLineCount: 2
          elide: Text.ElideRight
        }
      }
    }
  }
}
