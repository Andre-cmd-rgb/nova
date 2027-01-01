import QtQuick
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "TrayList.js" as TrayList

// A row of the tray's card, <card>: a tick or the way back in <mark>, an
// icon, its words, and an arrow for a submenu; or a separator's <line>. The
// card has one cursor for the pointer and the keys, and keeps the marks and
// the icons in columns.
Item {
  id: row

  required property var card
  property string words: ""
  readonly property string shown: TrayList.line(words)
  property string mark: ""
  property string icon: ""
  // Whose icon it is, where its initial stands in for a picture that cannot
  // be shown.
  property string owner: ""
  property bool arrow: false
  property bool line: false
  property bool usable: !line

  readonly property int gap: Style.space(8)
  readonly property int iconSize: Style.space(16)
  readonly property int iconAt: gap + (card.marked ? iconSize + Style.space(4) : 0)
  readonly property int wordsAt: iconAt + (card.pictured ? iconSize + gap : 0)
  readonly property int after: gap + (arrow ? iconSize : 0)
  readonly property real wants: wordsAt + label.implicitWidth + after

  signal chosen(int button)

  function choose(button) {
    if (usable && !card.steadying) chosen(button)
  }

  width: parent?.width ?? 0
  implicitHeight: line ? Style.space(9) : Style.spacing.popupRowHeight
  onWantsChanged: card.widen(wants)

  Accessible.role: line ? Accessible.Separator : Accessible.MenuItem
  Accessible.name: shown

  component Words: Text {
    anchors.verticalCenter: parent.verticalCenter
    textFormat: Text.PlainText
    color: row.usable ? row.card.ink : Commons.Color.quieter(row.card.ink, Commons.Color.popups.background, 0.5)
    font { family: row.card.face; pixelSize: Style.font.body }
  }

  Rectangle {
    visible: row.line
    x: row.gap
    y: Math.floor(row.height / 2)
    width: row.width - 2 * x
    height: 1
    color: Commons.Color.popups.border
    opacity: 0.45
  }

  CursorSurface {
    anchors.fill: parent
    visible: !row.line
    hasCursor: row.card.current === row
    foreground: row.card.ink
  }

  Words {
    x: row.gap
    width: row.iconSize
    horizontalAlignment: Text.AlignHCenter
    text: row.mark
  }

  TrayGlyph {
    visible: row.owner !== "" || (row.icon !== "" && !missing)
    x: row.iconAt
    anchors.verticalCenter: parent.verticalCenter
    width: row.iconSize
    height: row.iconSize
    source: row.icon
    name: row.owner
    tint: row.card.ink
  }

  Words {
    id: label
    x: row.wordsAt
    width: row.width - x - row.after
    text: row.shown
    elide: Text.ElideRight
  }

  Words {
    visible: row.arrow
    x: row.width - width - row.gap
    text: "›"
  }

  MouseArea {
    anchors.fill: parent
    enabled: row.usable
    hoverEnabled: true
    acceptedButtons: Qt.LeftButton | Qt.RightButton
    cursorShape: Qt.PointingHandCursor
    onEntered: row.card.current = row
    onPositionChanged: row.card.current = row
    onExited: if (row.card.current === row) row.card.current = null
    onClicked: mouse => row.choose(mouse.button)
  }
}
