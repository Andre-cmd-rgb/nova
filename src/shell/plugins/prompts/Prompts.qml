import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "PromptsModel.js" as Model

// Nova's own dialogs: what nova-sessiond needs from the person at the
// computer, asked on a card over the dimmed screen, the polkit card's twin:
// an encrypted drive's passphrase, a Bluetooth pairing's code, a printer's
// user name and password. A duty connects to $XDG_RUNTIME_DIR/nova/prompts.sock, in the
// user's private runtime folder, and one connection is one dialog
// (PromptsModel.js has the lines each way; prompt.rs the duty's side).
//
// One card at a time: a second dialog waits for the first to end. The card
// has the question's title on a tab above it, and on it the fields to type
// in, or a code to compare and the answers Cancel and the duty's own, or
// Cancel alone while the duty waits (a code typed on the other device), or
// the duty's answer alone (a message). It may have a list to choose one of,
// in sections (a screen or a window to share), and a switch or two under it
// (unlock this keyring at login). Return answers, Escape cancels, Tab goes to
// the next field; the arrows up and down choose in the list, and Space turns
// the switch. Answered, it says "Checking..." until the duty says it is done,
// or that the answer was wrong: then it shakes, in the error colours, its
// secret fields emptied.
//
// A question takes no answer from a key or a click until it has been on
// screen a moment: from its first frame drawn, 0.8 s (<held>), and 0.8 s
// from each key pressed on the card or click on it before then. An app can
// time a question just before a key it can foresee, Return as the person
// types in its window, and the card would take that key, meant for the app,
// as the answer; a run of keys or clicks only holds it longer, and only a
// pause lets it go. Keys typed in a field do not hold it longer, so that the
// Return after a passphrase typed as the card comes is taken.
//
// Meanwhile Return, Space, a click on the duty's answer or on a switch and
// a double click in the list do nothing, and the duty's answer is faint, so
// that a click on it that does nothing says why; Escape and a click on
// Cancel cancel. The arrows, Tab and a click in the list still choose, but
// not on a question that grants an app something (<still>): a Right the app
// foresaw would have Return grant it once the hold is over. There the
// pointer never chooses an answer either (one resting where the app's own
// button was would choose for the next Return).
//
// A click is taken as it is pressed: one pressed while the question is held
// does nothing, however late it is let go (an app could ask the person to
// hold a button of its own down, where the card's answer comes, and let go
// after the hold). Nor does one count for any question but the one it was
// pressed on: a new question, or one held anew as the keys come back, takes
// no click pressed before it (the app could end its request, or ask again,
// under a button held down, to have the next question answered). Nor does a
// key held down answer or turn a switch as it repeats: only a press does. A
// card that does not have the keys (another overlay has them, and may cover
// it) is held anew when they come.
//
// What is typed is only ever the fields' text. It goes to the duty on Return
// and the secret fields are emptied then, and whenever a question starts or
// ends.
Item {
  id: root

  // Injected by nova-shell.
  property var shell: null
  property var manifest: null

  // The [polkit] section of the theme's shell.toml: the two cards are one.
  readonly property QtObject colors: Commons.Color.polkit
  readonly property string family: Style.font.menuFamily
  readonly property int lineHeight: Math.max(Style.space(42), Style.spacing.controlHeight)
  readonly property int padding: Style.spacing.panelPadding
  readonly property string folder: Quickshell.env("XDG_RUNTIME_DIR") + "/nova"

  // ---------------------------------------------------------------- state

  // The dialogs open with a question, oldest first; the card is the first's.
  property var dialogs: []
  readonly property var current: dialogs.length > 0 ? dialogs[0] : null
  // The question on the card, kept while the card lingers after its end.
  property var ask: null
  property bool checking: false
  property bool wrong: false
  property string wrongText: ""
  // The answer to a yes or no under the pointer or the arrows: 0 Cancel, 1
  // the duty's. The duty's is chosen at first, unless it grants an app
  // something (Set as Background, a screen to share): then Cancel, and the
  // pointer does not choose.
  property int choice: 1
  // What is chosen in the list, by id, and how each switch is.
  property string chosenId: ""
  property var toggleStates: []
  property bool leaving: false
  property int shake: 0
  // The question has not been on screen long enough to be answered (above):
  // until a frame synced after it came (<synced>) is drawn, and 0.8 s after.
  property bool held: false
  property bool synced: false
  // Whether the 0.8 s are being counted: from that frame on, never before.
  readonly property bool counting: holding.running
  // How many times a question has been held: a click counts only if it was
  // pressed on the question as it is, held as many times (above).
  property int holds: 0
  // The card's window does not have the keys, or has not had them yet:
  // another overlay has them (the polkit card, the lock), and may cover it.
  property bool away: true
  // A question that grants an app something, held: nothing chooses on it.
  readonly property bool still: held && ask !== null && ask.grants

  readonly property bool shown: ask !== null && (current !== null || leaving)
  readonly property var fields: ask ? ask.fields : []
  readonly property var choices: ask ? ask.choices : []
  readonly property var toggles: ask ? ask.toggles : []
  readonly property int chosenIndex: {
    for (var i = 0; i < choices.length; i++) if (choices[i].id === chosenId) return i
    return -1
  }
  readonly property color tint: wrong ? colors.textError : colors.accent
  readonly property color ink: wrong ? colors.textError : colors.text
  readonly property bool hasText: ask !== null && ask.text !== ""
  readonly property bool hasCode: ask !== null && ask.code !== ""
  // A yes or no has the duty's answer as well as Cancel; a wait, Cancel alone.
  readonly property bool hasAccept: ask !== null && ask.accept !== ""

  // The card's window, made while it is shown and gone after (null then):
  // it is up the moment a question comes, and holds nothing in between.
  readonly property var surface: cardLoader.item

  readonly property int cardWidth: Math.min(Style.space(choices.length > 0 ? 440 : hasCode || fields.length === 0 ? 380 : 340),
    Math.max(Style.space(260), (surface ? surface.width : 0) - Style.gapsOut * 2))

  // The next dialog's question at once; with none, the card lingers a
  // moment on the last one, and goes.
  onCurrentChanged: if (current) present()

  // ---------------------------------------------------------------- the dialogs

  function heard(dialog, line) {
    var said = Model.parse(line)
    if (!said) return
    if (said.type === "ask") {
      dialog.ask = said
      if (dialogs.indexOf(dialog) < 0) dialogs = dialogs.concat([dialog])
      else if (dialog === current) present()
    } else if (said.type === "wrong") {
      if (dialog === current) refused(said.text)
    } else if (said.type === "done") {
      finish(dialog)
    }
  }

  // The dialog is over. A card that has just said "wrong" shakes to the end
  // first.
  function finish(dialog) {
    if (dialog === current && wrong) {
      dialog.ending = true
      return
    }
    drop(dialog)
    dialog.connected = false
  }

  function drop(dialog) {
    if (dialogs.indexOf(dialog) < 0) return
    if (dialog === current) leave()
    dialogs = dialogs.filter(function (d) { return d !== dialog })
  }

  // The card for the first dialog's question, from the start. Its fields
  // are made anew for it, empty but for a value of their own.
  function present() {
    lingering.stop()
    leaving = false
    checking = false
    wrong = false
    wrongFor.stop()
    ask = current.ask
    choice = hasAccept && (ask.alone || !ask.grants) ? 1 : 0
    chosenId = ask.chosen
    toggleStates = ask.toggles.map(function (t) { return t.value })
    hold()
    Qt.callLater(takeKeys)
  }

  // A new question is held until it has been on screen a moment. A card up
  // already is drawn again for it, though it looks the same.
  function hold() {
    holds++
    held = true
    synced = false
    holding.stop()
    if (surface) surface.redraw()
  }

  // A key or a click while the question is held holds it 0.8 s from then:
  // an app may foresee a key or a click, or a run of them (the person
  // typing in its window, clicking on a Next of its own under the card),
  // but not the pause of a person who reads the card first. Before its
  // first frame is drawn, the hold has not begun.
  function holdOn() {
    if (held && holding.running) holding.restart()
  }

  // A key pressed on the card: <again> when it is a key held down,
  // repeating; <at> the field it was typed in, or -1 when no field has the
  // keys (Escape cancels, Return answers, the arrows and Tab choose between
  // a yes or no's answers, the arrows up and down in the list, Space turns
  // the switch). True when it did something there, and goes no further.
  function key(code, again, at) {
    if (at < 0) holdOn()
    switch (code) {
    case Qt.Key_Escape:
      cancel()
      return true
    case Qt.Key_Return:
    case Qt.Key_Enter:
      // Only a press answers. Where keys repeat after a long while (up to
      // 2 s), a Return pressed as the question came and kept down would
      // answer at its first repeat.
      if (again) return true
      if (at >= 0 && at < fields.length - 1 && texts()[at] !== "") {
        next(at)
      } else if (!held) {
        if (fields.length === 0) choose(choice)
        else answer()
      }
      return true
    case Qt.Key_Tab:
    case Qt.Key_Backtab:
      if (at >= 0) {
        next(code === Qt.Key_Tab ? at : at + fields.length - 2)
        return true
      }
      return turn()
    case Qt.Key_Left:
    case Qt.Key_Right:
      return at < 0 && turn()
    case Qt.Key_Up:
    case Qt.Key_Down:
      if (at >= 0 || choices.length === 0) return false
      if (!still) chooseNext(code === Qt.Key_Down ? 1 : -1)
      return true
    case Qt.Key_Space:
      if (at >= 0 || toggles.length === 0) return false
      if (!held && !again) flip(0)
      return true
    }
    return false
  }

  // The other answer of a yes or no chosen, from the keys.
  function turn() {
    if (fields.length > 0) return false
    if (hasAccept && !ask.alone && !still) choice = 1 - choice
    return true
  }

  // The card's window has the keys (<have>), or has lost them. Once they
  // come after it had them not, the question is held anew, as though it had
  // just come: the person may not have seen it until then.
  function keysMoved(have) {
    if (!have) {
      away = true
    } else if (away) {
      away = false
      if (shown) hold()
    }
  }

  // The window's frames, as Qt syncs them (on this thread) and then shows
  // them: the first shown after one synced since the question came has it.
  function frameSynced() {
    if (held) synced = true
  }
  function frameSwapped() {
    if (held && synced && !holding.running) holding.start()
  }

  function texts() {
    var all = []
    if (!surface) return all
    for (var i = 0; i < surface.fieldLines.count; i++) {
      var line = surface.fieldLines.itemAt(i)
      all.push(line ? line.input.text : "")
    }
    return all
  }

  // The secret fields emptied, while there is a card.
  function clearSecrets() {
    if (!surface) return
    for (var i = 0; i < surface.fieldLines.count; i++) {
      var line = surface.fieldLines.itemAt(i)
      if (line && fields[i] && fields[i].secret) line.input.text = ""
    }
  }

  // The keys go to the first field not typed in, else the last; with no
  // field, to the card.
  function takeKeys() {
    if (!shown || !surface) return
    var lines = surface.fieldLines
    for (var i = 0; i < lines.count; i++) {
      var line = lines.itemAt(i)
      if (line && (line.input.text === "" || i === lines.count - 1)) {
        line.input.forceActiveFocus()
        return
      }
    }
    surface.keyCatcher.forceActiveFocus()
  }

  function next(from) {
    if (!surface) return
    var line = surface.fieldLines.itemAt((from + 1) % Math.max(1, surface.fieldLines.count))
    if (line) line.input.forceActiveFocus()
  }

  // ---------------------------------------------------------------- the answer

  function answer() {
    if (!current || checking || wrong || leaving) return
    var typed = texts()
    if (!Model.answerable(fields, typed)) {
      takeKeys()
      return
    }
    current.write(Model.answerLine(fields, typed, choices.length > 0 ? chosenId : "", toggles, toggleStates))
    current.flush()
    checking = true
    clearSecrets()
    if (surface) surface.keyCatcher.forceActiveFocus()
  }

  function cancel() {
    if (!current) return
    // A message has one answer, which Escape gives too.
    if (ask && ask.alone) {
      answer()
      return
    }
    // What was typed of a secret goes at once, not with the card.
    clearSecrets()
    var dialog = current
    dialog.write(Model.cancelLine())
    dialog.flush()
    drop(dialog)
    dialog.connected = false
  }

  function choose(which) {
    if (which === 1 && hasAccept) answer()
    else if (which === 0 && !(ask && ask.alone)) cancel()
  }

  // The next or the one before in the list, kept in view.
  function chooseNext(step) {
    if (choices.length === 0 || checking) return
    var at = Math.max(0, Math.min(choices.length - 1, chosenIndex + step))
    chosenId = choices[at].id
    if (surface) surface.choiceList.positionViewAtIndex(at, ListView.Contain)
  }

  function flip(which) {
    if (which < 0 || which >= toggles.length || checking) return
    var next = toggleStates.slice()
    next[which] = !next[which]
    toggleStates = next
  }

  function refused(text) {
    checking = false
    wrong = true
    wrongText = text
    clearSecrets()
    wrongFor.restart()
    shaking.restart()
    Qt.callLater(takeKeys)
  }

  function leave() {
    leaving = true
    checking = false
    lingering.restart()
  }

  Timer {
    id: holding
    interval: 800
    onTriggered: root.held = false
  }

  Timer {
    id: lingering
    interval: 300
    onTriggered: {
      root.leaving = false
      if (!root.current) root.ask = null
    }
  }

  Timer {
    id: wrongFor
    interval: 1200
    onTriggered: {
      root.wrong = false
      var dialog = root.current
      if (dialog && dialog.ending) {
        root.drop(dialog)
        dialog.connected = false
      } else {
        Qt.callLater(root.takeKeys)
      }
    }
  }

  // A shake of the head: left, right, and back.
  Shake {
    id: shaking
    target: root
  }

  // ---------------------------------------------------------------- the socket

  // The runtime folder may not be there yet as the shell starts.
  Process {
    command: ["mkdir", "-p", "-m", "700", root.folder]
    running: true
    onExited: server.active = true
  }

  SocketServer {
    id: server
    active: false
    path: root.folder + "/prompts.sock"

    handler: Socket {
      id: dialog

      // The question it asks, once it has.
      property var ask: null
      // The duty said done while the card shook: it goes after.
      property bool ending: false

      parser: SplitParser {
        onRead: data => root.heard(dialog, data)
      }
      onConnectedChanged: {
        if (!connected) root.drop(dialog)
      }
    }
  }

  // ---------------------------------------------------------------- the card

  LazyLoader {
    id: cardLoader
    active: root.shown

    PanelWindow {
      id: cardWindow
      visible: true
      anchors { top: true; bottom: true; left: true; right: true }
      color: "transparent"
      WlrLayershell.namespace: "nova-prompts"
      WlrLayershell.layer: WlrLayer.Overlay
      WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive
      exclusionMode: ExclusionMode.Ignore

      // What the card's logic reaches of it.
      property alias fieldLines: fieldLines
      property alias keyCatcher: keyCatcher
      property alias choiceList: choiceList

      // Made as a question comes: the keys go to it then, once it has them.
      Component.onCompleted: {
        root.away = true
        Qt.callLater(root.takeKeys)
      }

      function redraw() {
        if (frames.backing) frames.backing.update()
      }

      // When a question is first on screen.
      Item {
        id: frames
        readonly property var backing: Window.window

        Connections {
          target: frames.backing
          function onAfterAnimating() { root.frameSynced() }
          function onFrameSwapped() { root.frameSwapped() }
          function onActiveChanged() { root.keysMoved(frames.backing.active) }
        }
      }

      Rectangle {
        anchors.fill: parent
        color: root.colors.scrim
      }

      // A click anywhere gives the keys back to the card; it cancels nothing.
      MouseArea {
        anchors.fill: parent
        onClicked: root.takeKeys()
      }

      BorderSurface {
        id: card
        anchors.centerIn: parent
        anchors.horizontalCenterOffset: root.shake
        width: root.cardWidth
        height: inset.top + content.implicitHeight + inset.bottom
        radius: Style.cornerRadius
        color: root.colors.background
        frame: root.wrong
          ? Border.surfaceSpec("polkit", "border-error", root.colors.borderError, Style.surfaceBorderWidth, "border-alpha")
          : Border.surfaceSpec("polkit", "border", root.colors.border, Style.surfaceBorderWidth, "border-alpha")
        padding: root.padding

        MouseArea {
          anchors.fill: parent
          onClicked: root.takeKeys()
        }

        // The card's own keys, when no field has them (root.key()). Return
        // and Space do nothing while the question is held, and any key then
        // holds it longer.
        Item {
          id: keyCatcher
          anchors.fill: parent
          focus: true
          Keys.priority: Keys.BeforeItem
          Keys.onPressed: function (event) {
            if (root.key(event.key, event.isAutoRepeat, -1)) event.accepted = true
          }
        }

        Row {
          id: content
          x: card.inset.left
          y: card.inset.top
          width: card.width - card.inset.left - card.inset.right
          spacing: Style.space(14)

          // What it is about.
          Text {
            id: glyph
            width: Style.space(26)
            height: root.lineHeight
            horizontalAlignment: Text.AlignHCenter
            verticalAlignment: Text.AlignVCenter
            textFormat: Text.PlainText
            text: Model.glyph(root.ask ? root.ask.glyph : "")
            color: root.tint
            font.family: root.family
            font.pixelSize: Style.font.iconLarge
          }

          Column {
            width: parent.width - glyph.width - parent.spacing
            spacing: Style.space(6)

            // A code to compare, or to type on the other device, large.
            Text {
              width: parent.width
              visible: root.hasCode
              height: visible ? root.lineHeight : 0
              verticalAlignment: Text.AlignVCenter
              textFormat: Text.PlainText
              text: root.ask ? root.ask.code : ""
              color: root.ink
              font.family: root.family
              font.pixelSize: Math.round(Style.font.iconLarge * 1.3)
              font.letterSpacing: Style.space(3)
              font.bold: true
            }

            // What it asks, in a line or two; alone, as high as the glyph's
            // line at the least, and level with it.
            Item {
              width: parent.width
              visible: root.hasText
              height: visible ? (root.hasCode ? words.implicitHeight : Math.max(root.lineHeight, words.implicitHeight)) : 0

              Text {
                id: words
                width: parent.width
                anchors.verticalCenter: parent.verticalCenter
                textFormat: Text.PlainText
                text: root.ask ? root.ask.text : ""
                // A path with no space in it (Set as Background's folder)
                // wraps where it must.
                wrapMode: Text.Wrap
                color: root.colors.text
                opacity: 0.72
                font.family: root.family
                font.pixelSize: Style.font.bodySmall
              }
            }

            Repeater {
              id: fieldLines
              model: root.fields

              // A line to type in: dots for a secret, unless shown; what it is
              // for while it is empty, or how the answer went.
              Item {
                id: line
                required property var modelData
                required property int index
                readonly property alias input: field
                width: parent.width
                height: root.lineHeight

                Component.onCompleted: field.text = modelData.secret ? "" : modelData.value

                TextInput {
                  id: field
                  anchors.fill: parent
                  verticalAlignment: TextInput.AlignVCenter
                  clip: true
                  enabled: root.shown
                  readOnly: root.checking || root.wrong
                  echoMode: line.modelData.secret ? TextInput.Password : TextInput.Normal
                  passwordCharacter: "•"
                  cursorVisible: activeFocus && !root.checking && !root.wrong
                  color: root.ink
                  selectionColor: Util.alpha(root.colors.accent, 0.45)
                  selectedTextColor: root.colors.text
                  font.family: root.family
                  font.pixelSize: Style.font.iconLarge
                  // Escape, Return and Tab are the card's (root.key()), the
                  // rest the field's.
                  Keys.onPressed: function (event) {
                    if (root.key(event.key, event.isAutoRepeat, line.index)) event.accepted = true
                  }
                }

                Text {
                  anchors.left: parent.left
                  anchors.right: parent.right
                  anchors.verticalCenter: parent.verticalCenter
                  visible: field.text.length === 0
                  textFormat: Text.PlainText
                  text: root.wrong && line.modelData.secret ? "Wrong"
                    : root.checking && line.index === root.fields.length - 1 ? "Checking..."
                    : line.modelData.label
                  color: root.ink
                  opacity: root.wrong && line.modelData.secret ? 1 : 0.36
                  font.family: root.family
                  font.pixelSize: Style.font.iconLarge
                  elide: Text.ElideRight
                }

                // The empty field's cursor, which the words above would cover.
                Rectangle {
                  anchors.left: parent.left
                  anchors.verticalCenter: parent.verticalCenter
                  width: Math.max(1, Style.space(2))
                  height: Style.space(24)
                  visible: field.activeFocus && field.text.length === 0 && !root.checking && !root.wrong
                  color: root.ink
                }

                MouseArea {
                  anchors.fill: parent
                  acceptedButtons: Qt.LeftButton
                  onClicked: field.forceActiveFocus()
                }
              }
            }

            // One of a list, in sections: a heading over the first of each.
            ListView {
              id: choiceList
              width: parent.width
              visible: root.choices.length > 0
              height: visible ? Math.min(contentHeight, Style.space(330)) : 0
              clip: true
              interactive: contentHeight > height
              boundsBehavior: Flickable.StopAtBounds
              model: root.choices

              delegate: Column {
                id: entry
                required property var modelData
                required property int index
                readonly property bool chosen: root.chosenId === modelData.id
                width: choiceList.width

                Text {
                  width: parent.width
                  visible: entry.modelData.section !== "" && (entry.index === 0 || root.choices[entry.index - 1].section !== entry.modelData.section)
                  height: visible ? Style.space(26) : 0
                  verticalAlignment: Text.AlignBottom
                  bottomPadding: Style.space(4)
                  textFormat: Text.PlainText
                  text: entry.modelData.section
                  color: root.colors.text
                  opacity: 0.55
                  font.family: root.family
                  font.pixelSize: Style.font.caption
                  font.bold: true
                }

                Rectangle {
                  width: parent.width
                  height: Style.space(38)
                  radius: Style.cornerRadius
                  color: entry.chosen ? Util.alpha(root.colors.accent, 0.2) : pointer.containsMouse ? Util.alpha(root.colors.text, 0.06) : "transparent"
                  border.width: entry.chosen ? Style.normalBorderWidth : 0
                  border.color: root.colors.accent

                  Text {
                    id: mark
                    x: Style.space(10)
                    width: Style.space(22)
                    anchors.verticalCenter: parent.verticalCenter
                    horizontalAlignment: Text.AlignHCenter
                    textFormat: Text.PlainText
                    text: entry.modelData.glyph ? Model.glyph(entry.modelData.glyph) : ""
                    color: entry.chosen ? root.colors.accent : root.colors.text
                    font.family: root.family
                    font.pixelSize: Style.font.body
                  }

                  Text {
                    anchors.left: mark.right
                    anchors.leftMargin: Style.space(10)
                    anchors.right: parent.right
                    anchors.rightMargin: Style.space(10)
                    anchors.verticalCenter: parent.verticalCenter
                    textFormat: Text.PlainText
                    text: entry.modelData.label + (entry.modelData.detail ? "  ·  " + entry.modelData.detail : "")
                    color: entry.chosen ? root.colors.accent : root.colors.text
                    elide: Text.ElideRight
                    font.family: root.family
                    font.pixelSize: Style.font.bodySmall
                  }

                  MouseArea {
                    id: pointer
                    // The question it was pressed on (<holds>), or -1 when
                    // pressed with the question <still>.
                    property int pressedOn: -1
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onPressed: pressedOn = root.still ? -1 : root.holds
                    onClicked: if (!root.checking && pressedOn === root.holds && !root.still) root.chosenId = entry.modelData.id
                    onDoubleClicked: {
                      if (root.checking || root.held) return
                      root.chosenId = entry.modelData.id
                      root.answer()
                    }
                  }
                }
              }
            }

            // A switch or two, with what each is for.
            Repeater {
              model: root.toggles

              Item {
                id: switchLine
                required property var modelData
                required property int index
                width: parent.width
                height: Style.space(36)

                // Its click is the line's (below).
                ToggleSwitch {
                  id: knob
                  anchors.left: parent.left
                  anchors.verticalCenter: parent.verticalCenter
                  checked: root.toggleStates[switchLine.index] === true
                  foreground: root.colors.text
                }

                Text {
                  anchors.left: knob.right
                  anchors.leftMargin: Style.space(10)
                  anchors.right: parent.right
                  anchors.verticalCenter: parent.verticalCenter
                  textFormat: Text.PlainText
                  text: switchLine.modelData.label
                  wrapMode: Text.WordWrap
                  color: root.colors.text
                  font.family: root.family
                  font.pixelSize: Style.font.bodySmall
                }

                // A click on the line, the switch or its words, turns it,
                // unless it was pressed while the question was held, or on
                // another.
                MouseArea {
                  property int pressedOn: -1
                  anchors.fill: parent
                  cursorShape: Qt.PointingHandCursor
                  onPressed: pressedOn = root.held ? -1 : root.holds
                  onClicked: if (pressedOn === root.holds && !root.held) root.flip(switchLine.index)
                }
              }
            }

            // A yes or no: Cancel, and the duty's answer.
            Row {
              anchors.right: parent.right
              visible: root.fields.length === 0
              topPadding: Style.space(6)
              spacing: Style.space(10)

              Answer { which: 0; label: root.ask ? root.ask.cancel : "Cancel"; visible: !(root.ask && root.ask.alone) }
              Answer {
                which: 1
                visible: root.hasAccept
                label: root.checking ? "Checking..." : root.ask ? root.ask.accept : ""
              }
            }
          }
        }
      }

      // What the question is about, on a tab above the card; what was wrong,
      // while the card says so.
      Rectangle {
        anchors.horizontalCenter: card.horizontalCenter
        anchors.bottom: card.top
        anchors.bottomMargin: Style.space(10)
        width: Math.min(label.implicitWidth + Style.space(24), cardWindow.width - Style.gapsOut * 2)
        height: Style.space(28)
        radius: Style.cornerRadius
        color: root.colors.background

        Text {
          id: label
          anchors.fill: parent
          anchors.leftMargin: Style.space(12)
          anchors.rightMargin: Style.space(12)
          horizontalAlignment: Text.AlignHCenter
          verticalAlignment: Text.AlignVCenter
          textFormat: Text.PlainText
          text: root.wrong && root.wrongText !== "" ? root.wrongText : root.ask ? root.ask.title : ""
          color: root.wrong ? root.colors.textError : root.colors.text
          font.family: root.family
          font.pixelSize: Style.font.bodySmall
          elide: Text.ElideMiddle
        }
      }

      // Every press on the window, before what is under it has it (it is
      // passed on): it holds a held question longer.
      MouseArea {
        anchors.fill: parent
        onPressed: function (mouse) {
          root.holdOn()
          mouse.accepted = false
        }
      }
    }
  }

  // An answer to a yes or no, outlined faintly; filled while chosen, the
  // duty's in the accent colour, and faintly under the pointer. The duty's
  // is faint all over while the question is held.
  component Answer: BorderSurface {
    id: answer

    required property int which
    required property string label
    readonly property bool chosen: root.choice === which && !root.checking
    readonly property color strength: which === 1 ? root.colors.accent : root.colors.text

    width: Math.max(Style.space(88), words.implicitWidth + Style.space(24))
    height: Style.space(34)
    opacity: which === 1 && root.held ? 0.4 : 1
    color: chosen ? Util.alpha(strength, 0.2) : pointer.containsMouse ? Util.alpha(root.colors.text, 0.06) : "transparent"
    frame: Border.flat(chosen ? strength : Util.alpha(strength, 0.45), Style.normalBorderWidth)

    Text {
      id: words
      anchors.centerIn: parent
      text: answer.label
      textFormat: Text.PlainText
      color: answer.chosen ? answer.strength : root.colors.text
      font.family: root.family
      font.pixelSize: Style.font.caption
    }

    MouseArea {
      id: pointer
      // The question it was pressed on (<holds>), or -1 when pressed while
      // it was held.
      property int pressedOn: -1
      anchors.fill: parent
      hoverEnabled: true
      cursorShape: Qt.PointingHandCursor
      // The pointer chooses too, but not on a question that grants an app
      // something: a pointer resting where the app's own button was, as the
      // card comes, would choose its yes for the next Return.
      onEntered: if (!root.checking && !(root.ask && root.ask.grants)) root.choice = answer.which
      onPressed: pressedOn = root.held ? -1 : root.holds
      // Cancel at once (cancelling is always safe, and a click that brings
      // the card the keys still cancels); the duty's answer if pressed on
      // this question, once it was no longer held, and let go before it is
      // held again.
      onClicked: if (answer.which === 0 || (pressedOn === root.holds && !root.held)) root.choose(answer.which)
    }
  }
}
