import QtQuick
import qs.Commons

// The top of a page that is a list: its name, and a line under it. The
// view places the head itself, so what stands in from its edge is in it.
Item {
  id: head

  property string title: ""
  property string note: ""
  property real inset: 0

  implicitHeight: words.implicitHeight + Style.space(44)

  Column {
    id: words
    x: head.inset
    y: Style.space(28)
    width: parent.width - 2 * head.inset
    spacing: Style.space(6)
    PageTitle {
      width: parent.width
      text: head.title
    }
    Caption {
      width: parent.width
      visible: text !== ""
      text: head.note
    }
  }
}
