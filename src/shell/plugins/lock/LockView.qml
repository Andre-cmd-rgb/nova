import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "../../Commons/ClockFormat.js" as ClockFormat

// What the lock screen shows, for the lock and the greeter alike: the
// background, blurred, the clock, and a field for the password. The holder
// keeps what is typed and checks it.
//
//   backdrop            the background, small and blurred already (nova-theme
//                       makes it); without one, the theme's background
//   name                who the password is for
//   fadeIn              comes in over what is there, rather than at once
//   going               the way is open: what is on the backdrop fades out
//   fingerReady         a finger can open it too: the mark shows
//   typed               the holder's copy of the field
//   prompt              what to type, where it is not the password
//   blank               Return does with nothing typed
//   checking, failure   a check under way; why the last one failed
//   takesInput          whether the field takes keys
//   dark                the screens are off: the clock stands still
//   level               what a volume or brightness key set, as the on-screen
//                       display has it (OsdModel.parse), or null
//
// edited(text) and submitted(text) hand the field back; failureSeen() says a
// key was typed after a failure; stirred() is any key, click or move.
Item {
  id: view

  property string backdrop: ""
  property string name: ""
  property bool twentyFour: true
  property bool fadeIn: false
  property bool going: false
  property bool fingerReady: false
  property string typed: ""
  property string prompt: ""
  property bool blank: false
  property bool checking: false
  property string failure: ""
  property bool takesInput: true
  property bool dark: false
  property var level: null

  signal edited(string text)
  signal submitted(string text)
  signal failureSeen()
  signal stirred()

  readonly property QtObject ink: Commons.Color.lock
  readonly property bool failing: failure !== ""
  property bool capsLock: false
  // Return pressed while the last password is checked: this one is next.
  property bool next: false

  function focusField() {
    field.forceActiveFocus()
  }

  function submit() {
    next = checking
    if (checking || (typed === "" && !blank)) return
    const given = typed
    edited("")
    submitted(given)
  }

  onTypedChanged: field.show(typed)
  onTakesInputChanged: if (takesInput) Qt.callLater(focusField)
  // A turn later: asked from inside the end of the last one, `checking` would
  // not follow, and PAM's process would hang on the lock of the log.
  onCheckingChanged: if (!checking && next) Qt.callLater(submit)
  onFailureChanged: if (failing) shake.restart()

  onBackdropChanged: readBackdrop()
  Component.onCompleted: {
    field.show(typed)
    if (takesInput) Qt.callLater(focusField)
  }

  // Read before the first frame, which is then the finished lock screen; one
  // that is not there is passed over without a word in the log.
  property string found: ""
  function readBackdrop() {
    probe.path = backdrop
    const bytes = probe.data()
    probe.path = ""
    // An empty buffer, a file that is not there, can't be read as bytes.
    const there = bytes && bytes.byteLength > 0
    look(there ? new Uint8Array(bytes) : [])
    found = there ? backdrop : ""
  }

  FileView {
    id: probe
    blockLoading: true
    printErrors: false
  }

  // Some of the pixels (a PPM's, rows from the top) where the words are: in the
  // middle third, from the clock to what is said under the field.
  function look(bytes) {
    const head = /^P6\n(?:#.*\n)*(\d+) (\d+)\n/.exec(Array.from(bytes.slice(0, 5000), byte => String.fromCharCode(byte)).join(""))
    const [width, height] = head ? [Number(head[1]), Number(head[2])] : [1, 1]
    const some = []
    const step = Math.min(307, Math.ceil(bytes.length / 3000))
    for (let at = 0, i = bytes.length - 3; i > 0; at += step, i -= 3 * step) {
      const across = (at % width) / width
      const up = Math.floor(at / width) / height
      if (head && (across < 0.33 || across > 0.67 || up < 0.35 || up > 0.9)) continue
      const colour = Qt.rgba(bytes[i] / 255, bytes[i + 1] / 255, bytes[i + 2] / 255, 1)
      some.push({ colour, light: Util.luminance(colour) })
    }
    seen = some.sort((a, b) => a.light - b.light)
  }

  // Those, dark to light, and the one the words are hardest to read on: nearly
  // the lightest under light words, nearly the darkest under dark ones.
  property var seen: []
  readonly property color behind: {
    const light = Util.luminance(Commons.Color.foreground) > Util.luminance(Commons.Color.background)
    return seen.length > 0 ? seen[Math.floor(seen.length * (light ? 0.97 : 0.03))].colour : Commons.Color.background
  }

  // How much of the theme's background goes over the backdrop, for the words
  // to read at 4.5:1 there.
  readonly property real shade: {
    for (let share = 0.4; share < 0.8; share += 0.05) {
      if (Util.contrast(Commons.Color.foreground, Qt.tint(behind, Util.alpha(Commons.Color.background, share))) >= 4.5) return share
    }
    return 0.8
  }

  // A fade starts from the window's first frame, which can take longer than
  // the fade.
  property bool framed: !fadeIn
  Connections {
    target: view.framed ? null : view.Window.window
    function onFrameSwapped() { view.framed = true }
  }

  // ---------------------------------------------------------------- caps lock

  // A letter typed says it for certain; until then, Hyprland does.
  Process {
    id: keyboards
    running: view.takesInput
    command: ["hyprctl", "-j", "devices"]
    stdout: StdioCollector {
      onStreamFinished: {
        try {
          view.capsLock = JSON.parse(text).keyboards.some(keyboard => keyboard.capsLock)
        } catch (e) {}
      }
    }
  }

  function readCaps(event) {
    const letter = event.text
    if (letter.length !== 1 || letter.toLowerCase() === letter.toUpperCase()) return
    capsLock = (letter === letter.toUpperCase()) !== !!(event.modifiers & Qt.ShiftModifier)
  }

  // ---------------------------------------------------------------- the clock

  WallClock {
    id: clock
    onDateChanged: view.now = date
  }

  property date now: new Date()

  // A new minute is a new frame, and nobody sees one on dark screens: as they
  // light, the time is right at once. SystemClock's next minute is late by as
  // long as the computer slept, so a wake starts it again too.
  onDarkChanged: setClock()
  Connections {
    target: Commons.Wake
    function onWoke() { view.setClock() }
  }

  function setClock() {
    clock.enabled = false
    clock.enabled = !dark
    now = new Date()
  }

  // ---------------------------------------------------------------- what shows

  Item {
    anchors.fill: parent
    opacity: view.framed ? 1 : 0
    Behavior on opacity { NumberAnimation { duration: Style.motion.pop; easing.type: Easing.OutCubic } }

    Rectangle {
      anchors.fill: parent
      color: Commons.Color.background
    }

    Image {
      id: picture
      anchors.fill: parent
      // picture-paths: nova-theme's backdrop, in the user's state folder
      source: Util.fileUrl(view.found)
      fillMode: Image.PreserveAspectCrop
      asynchronous: false
      cache: false
    }

    Item {
      id: things
      anchors.fill: parent
      opacity: view.going ? 0 : 1
      Behavior on opacity { NumberAnimation { duration: Style.motion.quick; easing.type: Easing.OutCubic } }

      Rectangle {
        anchors.fill: parent
        visible: picture.status === Image.Ready
        color: Util.alpha(Commons.Color.background, view.shade)
      }

      // Halfway between the top of the screen and the name.
      Column {
        anchors.horizontalCenter: parent.horizontalCenter
        y: Math.max(0, Math.round((form.y - height) / 2))
        spacing: Style.spacing.sm

        Words {
          anchors.horizontalCenter: parent.horizontalCenter
          text: ClockFormat.timeOf(view.now, view.twentyFour)
          // "12:34 PM" fits an upright screen too.
          font.pixelSize: Math.max(1, Math.min(Style.font.hero * 2, form.y / 2, view.width / 5.5))
          font.weight: Font.Medium
        }

        Words {
          anchors.horizontalCenter: parent.horizontalCenter
          text: ClockFormat.dayOf(view.now, "dddd d MMMM")
          font.pixelSize: Style.font.heading
        }
      }

      Column {
        id: form
        anchors.horizontalCenter: parent.horizontalCenter
        // The card, not the column, is in the middle of the screen.
        y: Math.round((parent.height - card.height) / 2 - card.y)
        width: Math.min(Style.spacing.panelWidth, parent.width - 2 * Style.spacing.panelPadding)
        spacing: Style.space(12)

        Words {
          width: parent.width
          visible: text !== ""
          text: view.name
          font.pixelSize: Style.font.heading
          font.weight: Font.Medium
        }

        Item {
          id: card
          width: parent.width
          height: Style.space(48)

          property real shake: 0
          Shake {
            id: shake
            target: card
          }

          BorderSurface {
            id: face
            x: card.shake
            width: parent.width
            height: parent.height
            radius: Style.cornerRadius
            color: view.ink.background
            frame: Border.surfaceSpec("lock", view.failing ? "border-error" : "border-active",
              view.failing ? view.ink.borderError : view.ink.borderActive, Style.surfaceBorderWidth, "border-alpha")

            // As much room on both sides as the finger's mark takes on one,
            // so that the dots are in the middle and never under it.
            readonly property real side: Style.spacing.rowPaddingX + edge.right
              + (view.fingerReady ? mark.width + Style.spacing.rowPaddingX : 0)

            TextInput {
              id: field

              // True while the holder's text is written in, which is no edit.
              property bool showing: false
              readonly property bool dotted: text !== ""
              // Too many dots for the field are drawn smaller, so that each
              // key still shows one more.
              readonly property real squeeze: dots.advanceWidth > 0 ? Math.min(1, (width - Style.space(4)) / dots.advanceWidth) : 1

              function show(value) {
                if (text === value) return
                showing = true
                text = value
                showing = false
              }

              anchors.fill: parent
              anchors.leftMargin: face.side
              anchors.rightMargin: face.side
              clip: true
              enabled: view.takesInput
              echoMode: TextInput.Password
              passwordCharacter: "●"
              passwordMaskDelay: 0
              inputMethodHints: Qt.ImhSensitiveData | Qt.ImhNoPredictiveText
              horizontalAlignment: TextInput.AlignHCenter
              verticalAlignment: TextInput.AlignVCenter
              font.family: Style.font.family
              font.pixelSize: Math.max(1, Math.floor(Style.font.heading * squeeze))
              font.letterSpacing: dots.font.letterSpacing * squeeze
              color: view.ink.text
              selectionColor: view.ink.selection
              selectedTextColor: view.ink.text
              cursorDelegate: Rectangle {
                width: Style.space(2)
                visible: field.cursorVisible && field.dotted
                color: view.ink.text
              }

              Accessible.role: Accessible.EditableText
              Accessible.passwordEdit: true
              Accessible.name: hint.text
              Accessible.description: view.failure

              onTextChanged: {
                if (showing) return
                view.next = false
                view.edited(text)
                if (view.failing) view.failureSeen()
              }
              onAccepted: view.submit()

              Keys.onPressed: event => {
                view.stirred()
                view.readCaps(event)
                if (event.key === Qt.Key_Escape || (event.key === Qt.Key_U && event.modifiers & Qt.ControlModifier)) view.edited("")
                // Nothing copied goes in, and nothing taken out comes back.
                else if (![StandardKey.Paste, StandardKey.Undo, StandardKey.Redo].some(key => event.matches(key))) return
                event.accepted = true
              }
              Keys.onReleased: event => {
                if (event.key === Qt.Key_CapsLock) keyboards.running = true
              }

              TextMetrics {
                id: dots
                text: "●".repeat(field.text.length)
                font.family: Style.font.family
                font.pixelSize: Style.font.heading
                font.letterSpacing: Style.space(3)
              }
            }

            Words {
              id: hint
              anchors.fill: field
              visible: !field.dotted
              text: view.checking ? "Checking…" : view.prompt || "Enter password"
              font.pixelSize: Style.font.title
              color: view.ink.placeholder
            }

            Words {
              id: mark
              visible: view.fingerReady
              anchors.right: parent.right
              anchors.rightMargin: Style.spacing.rowPaddingX + face.edge.right
              anchors.verticalCenter: parent.verticalCenter
              text: "\u{F0237}"
              font.pixelSize: Style.font.iconLarge
              color: view.ink.placeholder
              Accessible.ignored: true
            }
          }
        }

        // Below the card, where they move nothing.
        Words {
          width: parent.width
          visible: view.failing
          text: view.failure
          wrapMode: Text.Wrap
          maximumLineCount: 3
          font.pixelSize: Style.font.title
          Accessible.role: Accessible.AlertMessage
        }

        Words {
          width: parent.width
          visible: view.capsLock
          text: "Caps Lock is on"
          font.pixelSize: Style.font.title
          Accessible.role: Accessible.AlertMessage
        }
      }

      // Where the on-screen display shows it, which is under the lock; over words
      // that reach down here, for the moment it is there.
      Loader {
        anchors.horizontalCenter: parent.horizontalCenter
        y: parent.height - Commons.Bottom.foot - height
        active: view.level !== null
        sourceComponent: Pill {
          id: pill
          rowWidth: levelRowWidth

          Row {
            height: parent.height
            spacing: pill.gap

            Words {
              width: Math.min(Math.ceil(pill.levelInk), pill.inkMax)
              height: parent.height
              text: view.level?.glyph ?? ""
              font.pixelSize: pill.glyphSize
              color: Commons.Color.popups.text
              elide: Text.ElideNone
              Accessible.ignored: true
            }

            ProgressLine {
              anchors.verticalCenter: parent.verticalCenter
              width: pill.barLength
              ink: Commons.Color.popups.text
              fill: Commons.Color.popups.text
              fraction: view.level?.fill ?? 0
            }

            Words {
              width: Math.ceil(pill.readoutWidth)
              height: parent.height
              text: view.level?.words ?? ""
              font.pixelSize: pill.wordsSize
              color: Commons.Color.popups.text
              horizontalAlignment: Text.AlignRight
            }
          }
        }
      }
    }
  }

  // Over everything: the field is written by keys alone. The pointer may lie
  // on the field as the screen locks: hidden, until moved.
  MouseArea {
    property point first: Qt.point(-1, -1)
    property bool moved: false
    anchors.fill: parent
    acceptedButtons: Qt.AllButtons
    hoverEnabled: true
    cursorShape: moved ? Qt.ArrowCursor : Qt.BlankCursor
    onPositionChanged: mouse => {
      view.stirred()
      if (first.x < 0) first = Qt.point(mouse.x, mouse.y)
      else if (Math.abs(mouse.x - first.x) + Math.abs(mouse.y - first.y) > 4) moved = true
    }
    onPressed: {
      view.stirred()
      view.focusField()
    }
  }

  component Words: Text {
    textFormat: Text.PlainText
    font.family: Style.font.family
    color: Commons.Color.foreground
    elide: Text.ElideRight
    horizontalAlignment: Text.AlignHCenter
    verticalAlignment: Text.AlignVCenter
    Accessible.role: Accessible.StaticText
    Accessible.name: text
  }
}
