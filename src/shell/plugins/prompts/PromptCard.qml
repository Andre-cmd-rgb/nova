import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Wayland
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// The one card Nova asks on, over the whole screen dimmed, the bar too: the
// polkit agent's questions (plugins/polkit) and nova-sessiond's
// (Prompts.qml). It says in full what is asked and who asks, and has what
// the question needs: fields to type in, a code to compare, a list, switches.
// Return answers, Escape cancels, Tab goes round and the arrows choose.
//
// show() puts a question on it (PromptsModel.js's question()), refuse() says
// that its answer was wrong, and leave() takes it away. What is typed in a
// secret field is emptied as it is answered or cancelled.
//
// An app can ask just before a Return or a click it foresees in its own
// window. So a question is <held> until it has been on screen 0.8 s, and
// 0.8 s from any key or click on it before then: only Escape, Cancel and
// typing in a field do something, and the rest is switched off, a button
// already pressed with it. A question that gives an app something (<grants>)
// starts on Cancel, with nothing of its list picked; what is picked then is
// what Return gives. One covered by another card is held anew as the keys
// come back to it.
Item {
  id: root

  // The window's name, for the compositor.
  property string windowName: "nova-prompts"
  // Asked while the screen is shared: the others see black and not the card,
  // by its window's name (data/hypr/rules.lua).
  property bool unseen: false
  // Said under the fields besides what was wrong: PAM's own words.
  property string note: ""
  // Who asks, under the question.
  property string from: ""
  // Answered, until the answer is known to be right or wrong; and what is
  // said the while.
  property bool checking: false
  property string busy: "Checking…"

  signal answered(var texts)
  signal cancelled()

  // The question on the card, null for none.
  property var ask: null
  property string wrong: ""
  property string chosenId: ""
  property var toggleStates: []
  property bool leaving: false
  readonly property bool up: ask !== null && !leaving
  onUpChanged: Asking.cards += up ? 1 : -1
  Component.onDestruction: if (up) Asking.cards -= 1
  property bool capsLock: false
  property int shake: 0

  // Nothing of its list is picked yet: there is no answer to give.
  readonly property bool unpicked: !!ask && ask.choices.length > 0 && chosenId === ""
  // Return gives its answer, and not Cancel.
  readonly property bool sure: !!ask && (!ask.grants || chosenId !== "")
  // The pointer has moved over the list. One at rest where the card came up
  // lights no row: that would look picked.
  property bool pointed: false

  property bool held: false
  // A frame with the question in it is on its way to the screen.
  property bool drawn: false
  // When the hold was last counted from.
  property double since: 0
  // The window has not had the keys yet, or another has taken them.
  property bool away: true

  // The card's window, made with a question and gone with it.
  readonly property var surface: loader.item
  readonly property QtObject colors: Commons.Color.polkit
  readonly property string family: Style.font.menuFamily

  function show(question) {
    atRest()
    lingering.stop()
    leaving = false
    checking = false
    capsLock = false
    wrong = ""
    from = question.from
    if (!surface) unseen = Privacy.screenInUse
    ask = question
    chosenId = question.chosen
    toggleStates = question.toggles.map(toggle => toggle.value)
    hold()
    Qt.callLater(takeKeys)
  }

  function refuse(text) {
    if (!ask || leaving) return
    checking = false
    wrong = text
    clearSecrets()
    shaking.restart()
    Qt.callLater(takeKeys)
  }

  // At once, unless it has just said what was wrong, and nobody cancelled.
  function leave() {
    if (!ask || leaving) return
    clearSecrets()
    checking = false
    leaving = true
    lingering.interval = wrong === "" ? Style.motion.quick : 1500
    lingering.start()
  }

  function answer() {
    if (!ask || checking || leaving || held || unpicked) return
    const texts = inputs().map(input => input.text)
    if (texts.includes("")) return takeKeys()
    wrong = ""
    checking = true
    clearSecrets()
    takeKeys()
    answered(texts)
  }

  function cancel() {
    if (!ask || leaving) return
    clearSecrets()
    wrong = ""
    cancelled()
  }

  // ---------------------------------------------------------------- the hold

  function hold() {
    held = true
    drawn = false
    holding.stop()
    if (!surface) return
    // A card already up may look the same, and draw no frame by itself.
    surface.redraw()
    settle()
  }

  function holdOn() {
    if (holding.running) count()
  }

  function count() {
    since = Date.now()
    holding.interval = 800
    holding.restart()
  }

  function keysMoved(here) {
    if (here && away && ask) hold()
    away = !here
  }

  // A Timer counts as animations do, and is early after a slow frame: the
  // clock has the last word.
  Timer {
    id: holding
    onTriggered: {
      const left = root.since + 800 - Date.now()
      if (left > 0 && left <= 800) {
        interval = left
        return restart()
      }
      root.held = false
      root.settle()
    }
  }

  // ---------------------------------------------------------------- keys

  function inputs() {
    const all = []
    if (surface) for (let i = 0; i < surface.fields.count; i++) all.push(surface.fields.itemAt(i).input)
    return all
  }

  function clearSecrets() {
    inputs().forEach((input, i) => { if (ask.fields[i].secret) input.text = "" })
  }

  // To the first field not filled in, or the last; without one, to the
  // answer Return would give. A card that only waits has none: a code to
  // type on a keyboard, "then Return", may be typed here by mistake.
  function takeKeys() {
    if (!surface || !ask) return
    const all = inputs()
    let to = surface.keys
    if (checking || leaving) to = surface.keys
    else if (all.length > 0) to = all.find(input => input.text === "") || all[all.length - 1]
    else if (!held && ask.accept !== "") to = sure ? surface.acceptButton : surface.cancelButton
    to.forceActiveFocus()
  }

  // The same, unless a field has them: an answer switched off loses them.
  function settle() {
    reveal()
    if (!inputs().some(input => input.activeFocus)) takeKeys()
  }

  // A key pressed on the card or a control of it, <again> as it repeats:
  // true when the control is not to have it. Only a press answers.
  function key(code, again) {
    const all = inputs()
    const at = all.findIndex(input => input.activeFocus)
    if (at < 0) holdOn()
    switch (code) {
    case Qt.Key_Escape:
      cancel()
      return true
    case Qt.Key_Return:
    case Qt.Key_Enter:
      if (again || at < 0) return again
      if (at < all.length - 1 && all[at].text !== "") all[at + 1].forceActiveFocus()
      else answer()
      return true
    case Qt.Key_Space:
      return again && at < 0
    case Qt.Key_Tab:
    case Qt.Key_Backtab:
      return held && at < 0
    case Qt.Key_Left:
    case Qt.Key_Right: {
      if (at >= 0) return false
      const other = surface.acceptButton.activeFocus ? surface.cancelButton : surface.acceptButton
      if (other.visible && other.enabled) other.forceActiveFocus()
      return true
    }
    case Qt.Key_Up:
    case Qt.Key_Down:
      if (at >= 0) return false
      if (!held) chooseNext(code === Qt.Key_Down ? 1 : -1)
      return true
    }
    return false
  }

  function chooseNext(step) {
    const last = ask.choices.length - 1
    if (last < 0 || checking) return
    atRest()
    const at = Math.max(0, Math.min(last, ask.choices.findIndex(choice => choice.id === chosenId) + step))
    pick(ask.choices[at].id)
  }

  // The rows come, or move, under a pointer that does not.
  function atRest() {
    pointed = false
    gate.rowsMoved()
  }

  PointerMoveGate {
    id: gate
    within: root.surface?.keys ?? null
  }

  // Return gives it from now on.
  function pick(id) {
    chosenId = id
    reveal()
    takeKeys()
  }

  // The chosen one in sight: it is what a yes gives.
  function reveal() {
    if (!surface || !ask) return
    const at = ask.choices.findIndex(choice => choice.id === chosenId)
    if (at >= 0) surface.choices.positionViewAtIndex(at, ListView.Contain)
  }

  // The window at <address>, to take a picture of; null where there is none.
  function windowAt(address) {
    if (address === "" || !Quickshell.env("HYPRLAND_INSTANCE_SIGNATURE")) return null
    const found = Hyprland.toplevels.values.find(window => String(window.address).replace(/^0x/, "") === address)
    return found?.wayland ?? null
  }

  function flip(which) {
    if (!checking) toggleStates = toggleStates.map((on, i) => i === which ? !on : on)
  }

  Timer {
    id: lingering
    onTriggered: {
      root.ask = null
      root.leaving = false
    }
  }

  ServiceHold {
    service: Privacy
    holder: root
  }

  Shake {
    id: shaking
    target: root
  }

  // ---------------------------------------------------------------- the card

  LazyLoader {
    id: loader
    active: root.ask !== null

    PanelWindow {
      id: cardWindow
      contentItem { x: Style.nudge; y: Style.nudge }
      anchors { top: true; bottom: true; left: true; right: true }
      color: "transparent"
      WlrLayershell.namespace: root.windowName + (root.unseen ? "-unseen" : "")
      WlrLayershell.layer: WlrLayer.Overlay
      // None as it fades: a window that opens meanwhile, as of the app just
      // allowed, would come up without them.
      WlrLayershell.keyboardFocus: root.leaving && root.wrong === "" ? WlrKeyboardFocus.None : WlrKeyboardFocus.Exclusive
      exclusionMode: ExclusionMode.Ignore

      readonly property alias keys: keys
      readonly property alias fields: fields
      readonly property alias choices: choices
      readonly property alias cancelButton: cancelButton
      readonly property alias acceptButton: acceptButton

      Component.onCompleted: {
        root.away = true
        stage.here = true
        Qt.callLater(root.takeKeys)
      }

      function redraw() {
        if (stage.Window.window) stage.Window.window.update()
      }

      // Its screen went, and the compositor closed it: up again on another,
      // with what was typed. A moment later, as there may be none yet.
      onClosed: {
        root.away = true
        back.restart()
      }
      Timer {
        id: back
        interval: 200
        onTriggered: {
          cardWindow.visible = true
          root.hold()
        }
      }

      // The hold is counted from the first frame that has the question in it.
      Connections {
        target: stage.Window.window
        function onAfterAnimating() { if (root.held) root.drawn = true }
        function onFrameSwapped() { if (root.held && root.drawn && !holding.running) root.count() }
        function onActiveChanged() { root.keysMoved(stage.Window.window.active) }
      }

      Item {
        id: stage
        property bool here: false
        anchors.fill: parent
        opacity: here && (!root.leaving || root.wrong !== "") ? 1 : 0

        Behavior on opacity {
          NumberAnimation { duration: Style.motion.quick; easing.type: Easing.OutCubic }
        }

        Rectangle {
          anchors.fill: parent
          color: root.colors.scrim
        }

        // A click beside the card cancels nothing.
        MouseArea {
          anchors.fill: parent
          onClicked: root.takeKeys()
        }

        BorderSurface {
          id: card
          x: sharp((parent.width - width) / 2) + root.shake
          y: sharp((parent.height - height) / 2)
          width: sharp(Math.min(Style.space(root.ask?.choices.length ? 440 : 400), parent.width - Style.gapsOut * 2))
          height: sharp(inset.top + content.implicitHeight + inset.bottom)
          padding: Style.spacing.panelPadding
          radius: Style.cornerRadius
          color: root.colors.background
          frame: root.wrong !== ""
            ? Border.surfaceSpec("polkit", "border-error", root.colors.borderError, Style.surfaceBorderWidth, "border-alpha")
            : Border.surfaceSpec("polkit", "border", root.colors.border, Style.surfaceBorderWidth, "border-alpha")

          Accessible.role: Accessible.Dialog
          Accessible.name: title.text
          Accessible.description: words.text + "\n" + root.from

          // What has the keys when nothing else does, and sees every
          // control's first.
          Item {
            id: keys
            Keys.onPressed: event => {
              // A capital without Shift, or a small letter with it.
              if (event.text.toLowerCase() !== event.text.toUpperCase())
                root.capsLock = (event.text === event.text.toUpperCase()) !== ((event.modifiers & Qt.ShiftModifier) !== 0)
              if (root.key(event.key, event.isAutoRepeat)) event.accepted = true
            }
          }

          Column {
            id: content
            x: card.inset.left
            y: card.inset.top
            width: card.width - card.inset.left - card.inset.right
            spacing: Style.space(16)

            Row {
              width: parent.width
              height: Style.onGrid(implicitHeight)
              spacing: Style.space(12)

              CentredGlyph {
                id: glyph
                width: Style.space(28)
                height: title.contentHeight / Math.max(1, title.lineCount)
                text: root.ask?.glyph ?? ""
                fontFamily: root.family
                fontSize: Style.font.display
                color: root.wrong !== "" ? root.colors.textError : root.colors.accent
              }

              Column {
                width: parent.width - glyph.width - parent.spacing
                spacing: Style.space(8)

                Words {
                  id: title
                  text: root.ask?.title ?? ""
                  maximumLineCount: 4
                  font.pixelSize: Style.font.heading
                  font.bold: true
                }
                Words {
                  id: words
                  text: root.ask?.text ?? ""
                  maximumLineCount: 12
                }
                Words {
                  text: root.from
                  maximumLineCount: 3
                  color: Commons.Color.quieter(root.colors.text, root.colors.background, 0.66)
                  font.pixelSize: Style.font.bodySmall
                }
              }
            }

            // To compare, or to type on the other device.
            Words {
              text: root.ask?.code ?? ""
              height: Style.onGrid(implicitHeight)
              horizontalAlignment: Text.AlignHCenter
              font.pixelSize: Style.font.display
              font.letterSpacing: Style.space(4)
              font.bold: true
            }

            Column {
              width: parent.width
              visible: fields.count > 0 || said.text !== ""
              spacing: Style.space(8)

              Repeater {
                id: fields
                model: root.ask?.fields ?? []

                Column {
                  id: field
                  required property var modelData
                  readonly property alias input: input
                  width: content.width
                  spacing: Style.spacing.labelGap

                  // A field on its own says what it is for while it is empty.
                  Words {
                    visible: fields.count > 1
                    text: field.modelData.label
                    font.pixelSize: Style.font.bodySmall
                  }

                  TextField {
                    id: input
                    width: parent.width
                    text: field.modelData.secret ? "" : field.modelData.value
                    placeholderText: fields.count > 1 ? "" : field.modelData.label
                    echoMode: field.modelData.secret ? TextInput.Password : TextInput.Normal
                    readOnly: root.checking || root.leaving
                    tint: root.colors.text
                    paper: root.colors.background
                    padY: Style.spacing.xl
                    font.family: root.family
                    Keys.forwardTo: [keys]
                    onTextEdited: root.wrong = ""
                    Accessible.name: field.modelData.label
                  }
                }
              }

              // Its line is kept while it says nothing, so that the card
              // does not grow as it speaks.
              Words {
                id: said
                visible: true
                height: Style.onGrid(implicitHeight)
                text: root.checking ? root.busy
                  : [root.wrong, root.note].filter(line => line !== "").join("\n") || (root.capsLock ? "Caps Lock is on" : "")
                color: root.wrong !== "" ? root.colors.textError : Commons.Color.quieter(root.colors.text, root.colors.background, 0.8)
                font.pixelSize: Style.font.bodySmall
                Accessible.role: Accessible.AlertMessage
                Accessible.name: text
              }
            }

            // A heading over the first of each section. It leaves room for the
            // answers under it, whatever the size of the text.
            ListView {
              id: choices
              width: parent.width
              visible: count > 0
              height: Math.min(contentHeight, Style.space(320), Math.max(Style.space(80), cardWindow.height - Style.space(260)))
              clip: true
              enabled: !root.held && !root.checking
              interactive: contentHeight > height
              boundsBehavior: Flickable.StopAtBounds
              spacing: Style.spacing.xxs
              TouchpadScroll { flickable: choices }
              model: root.ask?.choices ?? []

              delegate: Column {
                id: choice
                required property var modelData
                required property int index
                width: choices.width
                spacing: Style.spacing.labelGap

                PanelSectionHeader {
                  readonly property string section: choice.modelData.section
                  width: parent.width
                  visible: section !== "" && (choice.index === 0 || root.ask?.choices[choice.index - 1].section !== section)
                  text: section.toUpperCase()
                  elide: Text.ElideRight
                  foreground: root.colors.text
                  topPadding: choice.index === 0 ? 0 : Style.space(8)
                }

                // A window's has a picture of it, and its app on a line below.
                CursorSurface {
                  id: row
                  readonly property bool pictured: choice.modelData.window !== ""
                  width: parent.width
                  height: Style.space(pictured ? 56 : 36)
                  foreground: root.colors.text
                  current: root.chosenId === choice.modelData.id
                  // Fainter than the one picked.
                  hasCursor: pointer.containsMouse && root.pointed && !current
                  edgeState: ""

                  Accessible.role: Accessible.RadioButton
                  Accessible.name: said
                  Accessible.checked: current
                  readonly property string said: [choice.modelData.label, choice.modelData.detail].filter(part => part !== "").join("  ·  ")

                  CentredGlyph {
                    id: mark
                    x: Style.spacing.xl
                    width: Style.space(row.pictured ? 72 : 20)
                    height: parent.height
                    visible: picture.item?.hasContent !== true
                    text: choice.modelData.glyph
                    fontFamily: root.family
                    fontSize: Style.font.icon
                    color: parent.current ? root.colors.accent : root.colors.text
                  }
                  // As the card opens: one that moved would cost a frame each.
                  Loader {
                    id: picture
                    readonly property var window: root.windowAt(choice.modelData.window)
                    anchors.centerIn: mark
                    active: window !== null
                    sourceComponent: ScreencopyView {
                      constraintSize: Qt.size(mark.width, row.height - 2 * Style.spacing.sm)
                      captureSource: picture.window
                    }
                  }
                  Column {
                    x: mark.x + mark.width + Style.spacing.xl
                    width: parent.width - x - Style.spacing.xl
                    anchors.verticalCenter: parent.verticalCenter

                    Words {
                      height: Style.onGrid(implicitHeight)
                      text: row.pictured ? choice.modelData.label : row.said
                      maximumLineCount: 1
                      font.bold: row.current
                    }
                    Words {
                      visible: row.pictured && text !== ""
                      height: Style.onGrid(implicitHeight)
                      text: choice.modelData.detail
                      maximumLineCount: 1
                      color: Commons.Color.quieter(root.colors.text, root.colors.background, 0.8)
                      font.pixelSize: Style.font.bodySmall
                    }
                  }
                  MouseArea {
                    id: pointer
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onPositionChanged: mouse => { if (gate.moved(pointer, mouse)) root.pointed = true }
                    onClicked: root.pick(choice.modelData.id)
                  }
                }
              }
            }

            Repeater {
              model: root.ask?.toggles ?? []

              Item {
                id: line
                required property var modelData
                required property int index
                width: content.width
                height: Style.onGrid(Math.max(knob.height, label.height))
                enabled: !root.held && !root.checking
                activeFocusOnTab: true
                Keys.forwardTo: [keys]
                Keys.onSpacePressed: root.flip(index)
                Keys.onReturnPressed: root.flip(index)
                Keys.onEnterPressed: root.flip(index)

                Accessible.role: Accessible.CheckBox
                Accessible.name: label.text
                Accessible.checked: knob.checked

                MouseArea {
                  anchors.fill: parent
                  cursorShape: Qt.PointingHandCursor
                  onClicked: root.flip(line.index)
                }
                ToggleSwitch {
                  id: knob
                  x: -ringGap
                  anchors.verticalCenter: parent.verticalCenter
                  checked: root.toggleStates[line.index] === true
                  hasCursor: line.activeFocus
                  foreground: root.colors.text
                  onToggled: root.flip(line.index)
                }
                Words {
                  id: label
                  x: knob.width
                  width: parent.width - x
                  anchors.verticalCenter: parent.verticalCenter
                  text: line.modelData.label
                }
              }
            }

            // The one Return gives is the main one.
            Row {
              id: answers
              readonly property bool no: cancelButton.activeFocus || root.unpicked || (root.held && !root.sure)
              anchors.right: parent.right
              spacing: Style.space(8)

              Answer {
                id: cancelButton
                primary: answers.no
                text: root.ask?.cancel ?? ""
                Keys.forwardTo: [keys]
                onClicked: root.cancel()
              }
              Answer {
                id: acceptButton
                visible: text !== ""
                enabled: !root.held && !root.checking && !root.unpicked
                primary: !answers.no
                text: root.ask?.accept ?? ""
                Keys.forwardTo: [keys]
                onClicked: root.answer()
              }
            }
          }
        }

        // Sees every press before what is under it does.
        MouseArea {
          anchors.fill: parent
          onPressed: mouse => {
            root.holdOn()
            mouse.accepted = false
          }
        }
      }
    }
  }

  component Words: Text {
    width: parent.width
    visible: text !== ""
    textFormat: Text.PlainText
    // A path has no space to break at.
    wrapMode: Text.Wrap
    elide: Text.ElideRight
    color: root.colors.text
    font.family: root.family
    font.pixelSize: Style.font.body
  }

  component Answer: Button {
    bordered: true
    tabStop: true
    foreground: root.colors.text
    accent: root.colors.accent
    fontFamily: root.family
    padX: Style.space(16)
    padY: Style.space(8)
    Accessible.role: Accessible.Button
    Accessible.name: text
    Accessible.onPressAction: clicked()
  }
}
