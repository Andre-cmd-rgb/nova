import QtQuick
import qs.Commons
import qs.Commons as Commons

// The caret of every field (its cursorDelegate), which places it. It does not
// blink, which would draw the screen again twice a second.
Item {
  id: caret

  property color color: Commons.Color.accent

  visible: !!parent?.cursorVisible

  Rectangle {
    readonly property Item field: caret.parent
    // Before the words of an empty field, and whole at the end of a full one.
    x: field && (field.length > 0 || field.preeditText) ? Math.min(0, field.width - field.rightPadding - caret.x - width) : -2 * width
    width: Style.space(2)
    height: caret.height
    color: caret.color
  }
}
