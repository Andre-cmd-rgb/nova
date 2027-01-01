import QtQuick
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// A quick menu's section: a rule over it, its name, what it is set to at the
// far end, and its rows.
Column {
  id: section

  property string title: ""
  property string reading: ""
  property bool quiet: false
  default property alias rows: body.data

  width: parent ? parent.width : implicitWidth
  spacing: Style.space(8)

  PanelSeparator { foreground: Commons.Color.popups.text }

  Item {
    width: parent.width
    implicitHeight: Math.max(name.implicitHeight, far.implicitHeight)

    PanelSectionHeader {
      id: name
      anchors.verticalCenter: parent.verticalCenter
      width: parent.width - far.width - Style.space(8)
      elide: Text.ElideRight
      text: section.title
      foreground: Commons.Color.popups.text
    }

    Text {
      id: far
      anchors { right: parent.right; rightMargin: Style.space(6); verticalCenter: parent.verticalCenter }
      width: Math.min(implicitWidth, parent.width * 0.6)
      elide: Text.ElideRight
      textFormat: Text.PlainText
      text: section.reading
      color: Commons.Color.quieter(Commons.Color.popups.text, Commons.Color.popups.background, section.quiet ? 0.5 : 0.71)
      font { family: Style.font.family; pixelSize: Style.font.caption; bold: true }
    }
  }

  Column {
    id: body
    width: parent.width
    spacing: Style.space(4)
  }
}
