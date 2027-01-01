import QtQuick
import Quickshell
import Quickshell.Hyprland
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// The search at the top of the menu, the clipboard and the emoji picker: a
// magnifier, or the way back from a menu; then the field that is typed into,
// with what there is to search while it is empty. The card sees each key first
// (<press>, true for one it took). What it puts at the end goes in <end>.
Item {
  id: header

  required property MenuLook look
  property string title: ""
  property string typed: ""
  property bool inMenu: false
  property var press: event => false
  property var hyprland: Quickshell.env("HYPRLAND_INSTANCE_SIGNATURE") ? Hyprland : null
  property alias end: trailing.data
  // Whether a letter typed now only makes the text longer: the caret is at its
  // end, nothing is selected, nor half composed by an input method.
  readonly property bool atEnd: field.cursorPosition === field.text.length && !field.selectedText && !field.preeditText && field.text.length < field.maximumLength

  signal back()
  // What is typed was changed in the field.
  signal edited(string text)

  onTypedChanged: if (field.text !== typed) field.text = typed

  function takeKeys() {
    field.forceActiveFocus()
  }

  height: look.headerHeight

  CentredGlyph {
    x: header.look.inset
    anchors.verticalCenter: parent.verticalCenter
    width: header.look.glyphSize
    height: width
    text: header.inMenu ? "\u{F0141}" : "\u{F0349}"
    color: header.look.quiet
    fontFamily: header.look.font
    fontSize: Style.font.iconLarge

    MouseArea {
      anchors.fill: parent
      anchors.margins: -header.look.inset
      enabled: header.inMenu
      cursorShape: Qt.PointingHandCursor
      onClicked: header.back()
      Accessible.role: Accessible.Button
      Accessible.name: "Back"
      Accessible.ignored: !header.inMenu
    }
  }

  Text {
    anchors.fill: field
    visible: !field.text && !field.preeditText
    textFormat: Text.PlainText
    text: header.title + (/[?…]$/.test(header.title) ? "" : "…")
    color: header.look.quiet
    font: field.font
    elide: Text.ElideRight
  }

  TextInput {
    id: field
    x: header.look.inset + header.look.glyphSize + header.look.glyphGap
    width: header.width - x - header.look.inset - trailing.width
    anchors.verticalCenter: parent.verticalCenter
    clip: contentWidth > width
    focus: true
    // What was typed since the key that opened this, which Hyprland has kept
    // (data/hypr/typing.lua), can come now. The focus alone is there before
    // the window has the keyboard.
    readonly property bool listening: activeFocus && Window.active
    onListeningChanged: if (listening && header.hyprland) header.hyprland.dispatch("nova.give_keys")
    maximumLength: 500
    color: header.look.ink
    selectedTextColor: header.look.ink
    selectionColor: Style.selectionFillFor(header.look.ink, Commons.Color.accent)
    font.family: header.look.font
    font.pixelSize: Style.font.heading
    // Lines pasted are words of one search.
    onTextEdited: header.edited(text.replace(/[\x00-\x1f\x7f\u2028\u2029]+/g, " "))
    // With Alt or the Super key a letter is no text.
    Keys.onPressed: event => event.accepted = header.press(event) || (event.modifiers & (Qt.AltModifier | Qt.MetaModifier)) !== 0

    Accessible.role: Accessible.EditableText
    Accessible.name: header.title

    // It does not blink, which would draw the screen again twice a second.
    cursorDelegate: Item {
      Rectangle {
        x: field.text || field.preeditText ? Math.min(0, field.width - parent.x - width) : -width * 2
        anchors.verticalCenter: parent.verticalCenter
        width: Style.space(2)
        height: Style.space(20)
        color: Commons.Color.accent
      }
    }
  }

  Row {
    id: trailing
    anchors.right: parent.right
    anchors.rightMargin: header.look.inset
    anchors.verticalCenter: parent.verticalCenter
  }
}
