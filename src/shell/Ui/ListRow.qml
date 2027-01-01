import QtQuick
import Quickshell
import qs.Commons
import qs.Commons as Commons

// A row: a glyph or an app's icon, a <label> over a <detail>, and at its end
// whatever it holds. Lists, a Section's settings and panels are made of it.
//
// A <clickable> row lights under the pointer and sends clicked(); with
// <tabStop> it also takes the focus, and Return, Enter and Space click it. In
// a panel, where the keys and the pointer share one cursor, <hasCursor> is
// that and the row lights for nothing else (<panelCursor>).
//
// In a Section it pads itself inside the frame. What it holds goes under the
// words where the row is too narrow for both.
ControlFace {
  id: row

  property string label: ""
  property string detail: ""
  // Drawn before the words: a glyph, or an image's source. An <app> row
  // without an icon shows the app's initial, so that a list lines up.
  property string glyph: ""
  property color glyphColor: ink
  property string icon: ""
  property bool app: false
  property bool clickable: false
  property bool tabStop: clickable && !panelCursor
  property bool panelCursor: false
  property bool hasCursor: false
  property bool current: false
  property bool bold: false
  property color ink: Commons.Color.foreground
  property color paper: Commons.Color.background
  property int labelFormat: Text.PlainText
  default property alias control: slot.data

  // Read by Section: this is a row, whether it hangs on to the one before
  // (<joined>), whether it is lit (<found>, by a search), and where its words
  // start.
  readonly property bool settingsRow: true
  readonly property bool lit: fillState !== ""
  property bool joined: false
  property bool found: false
  readonly property real textX: _padX + lead.room

  readonly property bool _grouped: parent?.groupRows === true
  readonly property real _padX: _grouped || clickable || hasCursor || current || panelCursor ? Style.spacing.rowPaddingX : 0
  readonly property real _padY: Style.spacing.xs
  readonly property bool _lit: panelCursor ? hasCursor : clickable && hand.containsMouse
  readonly property bool _ringed: activeFocus && !_byPointer
  property bool _byPointer: false
  // The screen's pixels to one of ours: what is centred goes on a whole one.
  readonly property real _ratio: QsWindow.window?.devicePixelRatio || 1
  function _centred(high) { return Math.round((height - high) / 2 * _ratio) / _ratio }
  readonly property color _behind: Qt.tint(_grouped ? parent.groupPaper : paper, Style.fill(fillState, ink))
  readonly property real _wordsWant: Math.min(Style.space(220),
    Math.ceil(Math.max(title.implicitWidth, detail !== "" ? note.implicitWidth : 0)))
  readonly property bool _under: slot.width > 0 && width - 2 * _padX - lead.room - slot.width - Style.spacing.xl < _wordsWant

  signal clicked()
  signal hovered(bool isHovered)

  width: parent ? parent.width : implicitWidth
  implicitWidth: Style.space(240)
  implicitHeight: Style.onGrid(Math.max(_grouped ? Style.spacing.settingHeight : Style.spacing.rowHeight,
    (_under ? words.height + Style.spacing.md + slot.height : Math.max(words.height, slot.height, lead.height)) + 2 * _padY))

  tint: ink
  fade: Style.motion.follow
  fillState: hand.pressed ? "pressed" : current ? "selected" : _lit || _ringed || found ? "hover-cursor" : ""
  edgeState: _ringed ? "focus" : panelCursor && hasCursor ? "hover-cursor" : ""
  activeFocusOnTab: tabStop
  onActiveFocusChanged: if (!activeFocus) _byPointer = false
  opacity: enabled ? 1 : Style.disabledOpacity

  Accessible.role: clickable ? Accessible.Button : Accessible.ListItem
  Accessible.name: label
  Accessible.description: detail
  Accessible.focusable: tabStop
  Accessible.selected: current
  Accessible.onPressAction: if (clickable) clicked()

  Keys.onPressed: event => {
    _byPointer = false
    if (!tabStop || ![Qt.Key_Return, Qt.Key_Enter, Qt.Key_Space].includes(event.key)) return
    event.accepted = true
    if (!event.isAutoRepeat) clicked()
  }

  // Under what the row holds, which keeps its own clicks.
  MouseArea {
    id: hand
    anchors.fill: parent
    enabled: row.enabled && (row.clickable || row.panelCursor)
    hoverEnabled: true
    cursorShape: row.clickable ? Qt.PointingHandCursor : Qt.ArrowCursor
    onContainsMouseChanged: row.hovered(containsMouse)
    onClicked: {
      if (row.tabStop) {
        row._byPointer = true
        row.forceActiveFocus()
      }
      row.clicked()
    }
  }

  Item {
    id: lead
    readonly property bool picture: row.icon !== "" || row.app
    readonly property real room: picture ? image.room : row.glyph !== "" ? width + Style.spacing.lg : 0
    x: row._padX
    y: words.y + (words.height - height) / 2
    width: Style.font.iconLarge
    height: room > 0 ? width : 0

    CentredGlyph {
      anchors.fill: parent
      visible: !lead.picture
      text: row.glyph
      color: row.glyphColor
      fontSize: Style.font.icon
    }

    RowIcon {
      id: image
      visible: lead.picture && shown
      source: row.icon
      name: row.app ? row.label : ""
    }
  }

  Column {
    id: words
    x: row.textX
    y: row._under ? row._padY : row._centred(height)
    width: Math.max(0, (row._under || slot.width === 0 ? row.width - row._padX : slot.x - Style.spacing.xl) - x)
    spacing: Style.spacing.xxs

    Text {
      id: title
      width: parent.width
      text: row.label
      textFormat: row.labelFormat
      // Beside its icon also in Arabic or Hebrew, which would go to the far side.
      horizontalAlignment: Text.AlignLeft
      elide: Text.ElideRight
      color: row.ink
      font.family: Style.font.family
      font.pixelSize: Style.font.body
      font.bold: row.bold
    }

    Text {
      id: note
      width: parent.width
      visible: text !== ""
      text: row.detail
      textFormat: Text.PlainText
      horizontalAlignment: Text.AlignLeft
      wrapMode: Text.Wrap
      color: Commons.Color.quieter(row.ink, row._behind, 0.6)
      font.family: Style.font.family
      font.pixelSize: Style.font.bodySmall
    }
  }

  // As wide and as high as what shows in it.
  Item {
    id: slot

    function reach(across) {
      let most = 0
      for (const child of Array.from(children))
        if (child.visible) most = Math.max(most, across ? child.x + child.width : child.y + child.height)
      return most
    }

    x: row.width - row._padX - width
    y: row._under ? row.height - row._padY - height : row._centred(height)
    width: reach(true)
    height: reach(false)
  }
}
