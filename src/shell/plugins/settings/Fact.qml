import QtQuick
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// A row that only tells: what it is, and across from it what it is now. It is
// not there without a <value>. What it holds goes after the value.
ListRow {
  id: fact

  property string value: ""
  default property alias after: pieces.data

  visible: value !== ""

  Row {
    id: pieces
    spacing: Style.spacing.md
    Text {
      anchors.verticalCenter: parent.verticalCenter
      // On its own line where it is long, and more than one where it must.
      width: Math.min(implicitWidth, fact.width - 2 * Style.spacing.rowPaddingX)
      wrapMode: Text.Wrap
      horizontalAlignment: Text.AlignRight
      text: fact.value
      color: Commons.Color.quieter(Commons.Color.foreground, Commons.Color.background, 0.7)
      font.family: Style.font.words
      font.pixelSize: Style.font.body
      font.features: ({ "tnum": 1 })
      textFormat: Text.PlainText
    }
  }
}
