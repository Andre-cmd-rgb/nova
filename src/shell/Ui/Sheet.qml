import QtQuick
import qs.Commons
import qs.Commons as Commons

// A card over a window, which the rest waits behind: a question, a form.
// <title> and <text> head it, what it holds is its form, <actions> the
// buttons at its foot, Cancel first, and <aside> those at its other end, for
// what deletes. Escape and a click beside it send canceled(); Return sends
// accepted(), unless a button has the focus or it is still held from what
// opened it. Tab stays among its controls, and closed, the focus goes back to
// where it was.
//
// A form taller than the window scrolls, and follows the focus. <first> is the
// field that has the keys as it opens; without one the sheet has them itself,
// so that Return answers a question at once.
FocusScope {
  id: sheet

  property bool opened: false
  property string title: ""
  property string text: ""
  property Item first: null
  property real cardWidth: Style.spacing.sheetWidth
  default property alias content: form.data
  property alias actions: foot.data
  property alias aside: other.data

  signal canceled()
  signal accepted()

  // A double click that opened it must not close it again.
  property real _openedAt: 0
  property Item _before: null
  // Its heading as it last was while open, which stays as it goes: whoever asks
  // may have forgotten by then what about.
  property string _title: ""
  property string _text: ""
  // What of its own had the keys last.
  property Item _had: null

  function _keepHead() {
    if (!opened) return
    _title = title
    _text = text
  }

  function _holds(item) {
    for (; item; item = item.parent) if (item === sheet) return true
    return false
  }

  // The next of the sheet's own controls after <item>, or before it.
  function _next(item, on) {
    const met = []
    for (let at = item.nextItemInFocusChain(on); at && !met.includes(at); at = at.nextItemInFocusChain(on)) {
      if (at !== sheet && _holds(at)) return at
      met.push(at)
    }
    return rest
  }

  function _go(from, on) {
    _next(from, on).forceActiveFocus(on ? Qt.TabFocusReason : Qt.BacktabFocusReason)
  }

  // Tab went past its last control to the page behind, or Shift + Tab past its
  // first: round to the other end. What lies over the sheet, as a list opened
  // from it, keeps the keys.
  function _keep() {
    const now = Window.activeFocusItem
    if (!opened || !now) return
    if (_holds(now)) {
      _had = now
      return
    }
    let beside = now
    while (beside && beside.parent !== parent) beside = beside.parent
    if (beside && beside.z < z) _go(now, _had === null || _had.nextItemInFocusChain(false) !== now)
  }

  anchors.fill: parent
  z: 20
  visible: opened || back.opacity > 0
  enabled: opened

  onTitleChanged: Qt.callLater(_keepHead)
  onTextChanged: Qt.callLater(_keepHead)
  onOpenedChanged: {
    if (opened) {
      Qt.callLater(_keepHead)
      _openedAt = Date.now()
      _had = null
      _before = Window.activeFocusItem
      ;(first || rest).forceActiveFocus()
    } else if (_before) {
      _before.forceActiveFocus()
      _before = null
    }
  }

  Connections {
    target: sheet.opened ? sheet.Window.window : null
    function onActiveFocusItemChanged() { Qt.callLater(sheet._keep) }
  }

  // Nothing typed gets past it to the window behind.
  Keys.onPressed: event => {
    if (event.key === Qt.Key_Tab || event.key === Qt.Key_Backtab) _go(rest, event.key === Qt.Key_Tab)
    else if (event.key === Qt.Key_Escape) canceled()
    else if ((event.key === Qt.Key_Return || event.key === Qt.Key_Enter) && !event.isAutoRepeat) accepted()
    event.accepted = true
  }

  Accessible.role: Accessible.Dialog
  Accessible.name: title
  Accessible.description: text

  // Has the keys while none of its controls does; Tab goes on from here.
  Item { id: rest }

  Rectangle {
    id: back
    anchors.fill: parent
    color: Util.alpha(Commons.Color.background, 0.7)
    opacity: sheet.opened ? 1 : 0
    Behavior on opacity { NumberAnimation { duration: sheet.opened ? Style.motion.enter : Style.motion.leave; easing.type: Easing.OutCubic } }

    MouseArea {
      anchors.fill: parent
      hoverEnabled: true
      onClicked: if (Date.now() - sheet._openedAt > 500) sheet.canceled()
      onWheel: wheel => wheel.accepted = true
    }

    BorderSurface {
      id: card
      x: sharp((parent.width - width) / 2)
      y: sharp((parent.height - height) / 2)
      width: sharp(Math.min(parent.width - 2 * Style.spacing.xl, sheet.cardWidth))
      height: sharp(Math.min(parent.height - 2 * Style.spacing.xl, 2 * padding + head.height + form.implicitHeight + foot.room))
      padding: Style.spacing.sheetPadding
      radius: Style.cornerRadius
      color: Commons.Color.background
      frame: Border.popupSpec(Commons.Color.popups.border, Style.normalBorderWidth)
      // Nova's own card is over it, about the same size.
      opacity: Asking.now ? 0 : 1
      Behavior on opacity { NumberAnimation { duration: Style.motion.quick; easing.type: Easing.OutCubic } }
      scale: sheet.opened ? 1 : 0.97
      Behavior on scale { NumberAnimation { duration: sheet.opened ? Style.motion.enter : Style.motion.leave; easing.type: Easing.OutCubic } }

      MouseArea { anchors.fill: parent }

      Column {
        id: head
        x: card.padding
        y: card.padding
        width: card.width - 2 * card.padding
        height: Style.onGrid(implicitHeight)
        spacing: Style.spacing.md
        bottomPadding: name.text !== "" || words.text !== "" ? Style.spacing.xl : 0

        Text {
          id: name
          width: parent.width
          visible: text !== ""
          text: sheet.opened ? sheet.title : sheet._title
          textFormat: Text.PlainText
          wrapMode: Text.Wrap
          color: Commons.Color.foreground
          font.family: Style.font.family
          font.pixelSize: Style.font.heading
          font.bold: true
        }

        Text {
          id: words
          width: parent.width
          visible: text !== ""
          text: sheet.opened ? sheet.text : sheet._text
          textFormat: Text.PlainText
          wrapMode: Text.Wrap
          color: Commons.Color.mutedText
          font.family: Style.font.family
          font.pixelSize: Style.font.body
        }
      }

      Flickable {
        id: body
        x: card.padding
        y: head.y + head.height
        // To the card's edge, where the bar is, beside the form and not over it.
        width: card.width - card.padding
        height: card.height - y - foot.room - card.padding
        // The card on whole pixels can be a part of one too low for its form,
        // which is no reason to scroll.
        contentHeight: form.implicitHeight > height + 1 ? form.implicitHeight : height
        clip: contentHeight > height
        interactive: clip
        boundsBehavior: Flickable.StopAtBounds
        TouchpadScroll { z: -1; flickable: body }

        // What the keys go to, with what is over it.
        readonly property Item focused: sheet.opened ? Window.activeFocusItem : null
        onFocusedChanged: {
          let at = focused
          while (at && at !== form) at = at.parent
          if (!at) return
          const top = focused.mapToItem(form, 0, 0).y, gap = Style.spacing.rowHeight
          const least = Math.min(contentHeight, top + focused.height + gap) - height
          contentY = Math.max(0, Math.min(top - gap, Math.max(contentY, least)))
        }

        Column {
          id: form
          width: head.width
          spacing: Style.spacing.lg
        }
      }

      // Over the others where the card is too narrow for both.
      Row {
        id: other
        readonly property bool over: width > 0 && width + foot.width + Style.spacing.md > head.width
        x: card.padding
        anchors.bottom: over ? foot.top : foot.bottom
        anchors.bottomMargin: over ? Style.spacing.md : 0
        spacing: Style.spacing.md
      }

      Row {
        id: foot
        readonly property real room: height === 0 ? 0 : height + (other.over ? other.height + Style.spacing.md : 0)
          + (form.implicitHeight > 0 ? Style.spacing.huge : Style.spacing.md)
        anchors.right: parent.right
        anchors.rightMargin: card.padding
        anchors.bottom: parent.bottom
        anchors.bottomMargin: card.padding
        spacing: Style.spacing.md
      }
    }
  }
}
