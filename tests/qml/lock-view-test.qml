// platform: wayland
// stub: bin/hyprctl hyprctl
import QtQuick
import QtTest
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import qs.Commons as Commons
import "plugins/lock"
import "plugins/osd/OsdModel.js" as Face
import "lib"

// The lock screen's view by itself: what its first frame shows, and what its
// field does with the keys.
ShellRoot {
  id: test

  readonly property string home: Quickshell.env("HOME")

  function check(ok, what) { console.log((ok ? "ok   " : "FAIL ") + what) }
  function finish() {
    console.log("DONE")
    Qt.quit()
  }

  Waiter { id: waiter }

  PanelWindow {
    anchors { top: true; bottom: true; left: true; right: true }
    exclusionMode: ExclusionMode.Ignore
    color: "black"
    WlrLayershell.layer: WlrLayer.Overlay

    Item {
      id: stage
      anchors.fill: parent
    }

    // Any other field, which the clipboard goes into.
    TextInput { id: other }

    // A headless compositor has no keyboard: the keys go to the window.
    TestCase {
      id: keys
      when: false
    }
  }

  // The holder, as the lock and the greeter are.
  property LockView view: null
  property string typed: ""
  property var given: []
  property bool checking: false
  property string failure: ""

  Component {
    id: maker
    LockView {
      anchors.fill: parent
      typed: test.typed
      checking: test.checking
      failure: test.failure
      onEdited: text => test.typed = text
      onSubmitted: text => test.given = test.given.concat([text])
      onFailureSeen: test.failure = ""
    }
  }

  function show(props) {
    if (view) view.destroy()
    typed = ""
    given = []
    view = maker.createObject(stage, props)
  }

  function find(match, from) {
    const queue = [from || view]
    while (queue.length) {
      const item = queue.shift()
      if (match(item)) return item
      for (const child of item.children) queue.push(child)
    }
    return null
  }
  readonly property TextInput field: view ? find(item => item.echoMode === TextInput.Password) : null
  function shows(words) { return find(item => item.visible && item.text === words && item.echoMode === undefined) !== null }

  function type(word) { for (const letter of word) keys.keyClick(letter) }

  // The mean brightness of the left and right halves of the view, and
  // whether any of it is not drawn.
  FileView {
    id: grabbed
    blockLoading: true
    printErrors: false
  }
  property int grabs: 0
  function look(then) {
    view.grabToImage(result => {
      const path = `${home}/grab-${grabs++}.ppm`
      result.saveToFile(path)
      grabbed.path = ""
      grabbed.path = path
      const bytes = new Uint8Array(grabbed.data())
      const [head, width, height] = /^P6\n(\d+) (\d+)\n255\n/.exec(String.fromCharCode(...bytes.slice(0, 20)))
      const at = (x, y) => {
        const i = head.length + 3 * (Math.floor(y * height) * width + Math.floor(x * width))
        return (bytes[i] + bytes[i + 1] + bytes[i + 2]) / 3
      }
      let left = 0, right = 0, black = 0
      for (let row = 0.05; row < 1; row += 0.1) {
        for (let column = 0.025; column < 0.5; column += 0.05) {
          left += at(column, row) / 100
          right += at(column + 0.5, row) / 100
          if (at(column, row) === 0 || at(column + 0.5, row) === 0) black++
        }
      }
      then({ left, right, black })
    })
  }

  Process {
    id: files
    // A backdrop as wide for its height as a screen: dark on the left, white
    // on the right.
    command: ["sh", "-c", "cd && { printf 'P6\\n16 9\\n255\\n'; for row in 1 2 3 4 5 6 7 8 9; do printf '%024d' 0; printf '\\377%.0s' $(seq 24); done; } >backdrop.ppm && { printf 'P6\\n# a mark\\n16 9\\n255\\n'; printf '%0117d' 0; printf '\\377%.0s' $(seq 6); printf '%0309d' 0; } >spot.ppm && { printf 'P6\\n# a mark\\n16 9\\n255\\n'; printf '%0408d' 0; printf '\\377%.0s' $(seq 24); } >edge.ppm && echo '{\"keyboards\": [{\"capsLock\": false}, {\"capsLock\": true}]}' >devices.json"]
    onExited: waiter.when(() => stage.width > 1000, "the window is up", test.bare)
  }

  // A turn later: Quickshell takes Qt.quit() only once the shell is up.
  Component.onCompleted: Qt.callLater(() => { files.running = true })

  // ---------------------------------------------------------------- drawn

  function bare() {
    show({ backdrop: home + "/none.ppm" })
    look(seen => {
      check(seen.black === 0, "without a backdrop the theme's background shows, and the log says nothing")
      view.backdrop = home + "/backdrop.ppm"
      look(changed)
    })
  }

  // The login screen, as another person is chosen.
  function changed(seen) {
    check(seen.right - seen.left > 30 && seen.right < 95, `another backdrop is drawn at once, and shaded for itself (${Math.round(seen.left)}, ${Math.round(seen.right)})`)
    view.backdrop = home + "/gone.ppm"
    look(none => {
      check(none.black === 0 && Math.abs(none.right - none.left) < 10, "one that is not there leaves the theme's background")
      show({ backdrop: home + "/backdrop.ppm" })
      look(pictured)
    })
  }

  function pictured(seen) {
    check(seen.black === 0 && seen.right - seen.left > 30, `the first frame has the backdrop (${Math.round(seen.left)}, ${Math.round(seen.right)})`)
    check(seen.right < 95, "a white one is shaded until the theme's light words read on it")
    show({ backdrop: home + "/spot.ppm" })
    check(view.shade > 0.5, "so is a dark one with a light spot where the words are")
    show({ backdrop: home + "/edge.ppm" })
    check(view.shade === 0.4, "but not one light only where there are none")
    show({ backdrop: home + "/backdrop.ppm", fadeIn: true })
    const content = find(item => item.parent === view && item.opacity === 0)
    check(content !== null, "a fade starts with nothing drawn")
    waiter.when(() => content.opacity === 1, "the fade ends", going)
  }

  function going() {
    const words = find(item => item.text === "Enter password")
    let things = words
    while (things.parent.parent !== view) things = things.parent
    view.going = true
    waiter.when(() => things.opacity === 0, "what is on the backdrop goes", () => look(seen => {
      check(seen.right > 250 && seen.left > 40, "the way open, the backdrop is left, as it is")
      typing()
    }))
  }

  // ---------------------------------------------------------------- the keys

  function typing() {
    show({ name: "Sam Doe" })
    waiter.when(() => field.activeFocus, "the field has the keys with nothing clicked", () => {
      check(shows("Sam Doe") && shows("Enter password"), "it says whose password it wants")
      view.level = Face.parse({ value: 40 })
      check(shows("40%"), "the level a volume key set is drawn")
      view.level = null
      check(!shows("40%"), "and goes")
      waiter.when(() => shows("Caps Lock is on"), "Caps Lock left on shows before a key is typed", letters)
    })
  }

  function letters() {
    type("pass")
    check(typed === "pass" && !shows("Enter password"), "each letter is the holder's at once")
    check(!shows("Caps Lock is on"), "small letters say that Caps Lock is off")
    type("W")
    check(shows("Caps Lock is on"), "a capital without Shift says that it is on")
    keys.keyClick("W", Qt.ShiftModifier)
    check(!shows("Caps Lock is on"), "and one with Shift that it is off")
    keys.keyClick(Qt.Key_Escape)
    check(typed === "" && field.text === "", "Escape empties the field")
    type("ab")
    keys.keyClick(Qt.Key_U, Qt.ControlModifier)
    check(typed === "", "and so does Ctrl+U")

    type("ab")
    keys.keyClick(Qt.Key_Backspace)
    keys.keyClick(Qt.Key_Backspace)
    keys.keyClick(Qt.Key_Z, Qt.ControlModifier)
    check(typed === "", "a password taken out does not come back with Ctrl+Z")
    other.text = "copied"
    other.selectAll()
    other.copy()
    other.forceActiveFocus()
    keys.keyClick(Qt.Key_V, Qt.ControlModifier)
    keys.keyClick(Qt.Key_V, Qt.ControlModifier)
    check(other.text === "copiedcopied", "what is copied goes into any other field")
    view.focusField()
    keys.keyClick(Qt.Key_V, Qt.ControlModifier)
    keys.keyClick(Qt.Key_Insert, Qt.ShiftModifier)
    keys.mouseClick(field, field.width / 2, field.height / 2, Qt.MiddleButton)
    check(typed === "", "nothing copied goes in")

    type("x".repeat(80))
    check(field.contentWidth <= field.width, "a long password's dots all fit")
    keys.keyClick(Qt.Key_Escape)
    checked()
  }

  function checked() {
    keys.keyClick(Qt.Key_Return)
    check(given.length === 0, "Return in an empty field asks nothing")
    view.blank = true
    keys.keyClick(Qt.Key_Return)
    check(given.length === 1 && given[0] === "", "but where the account may have no password")
    view.blank = false
    given = []
    type("one")
    keys.keyClick(Qt.Key_Return)
    check(given.join() === "one" && typed === "", "Return hands the password over, and the field lets go of it")

    checking = true
    check(shows("Checking…"), "a check under way is said")
    type("two")
    keys.keyClick(Qt.Key_Return)
    check(typed === "two" && given.length === 1, "what is typed meanwhile is kept")
    failure = "Wrong password"
    check(shows("Wrong password"), "why it failed is said")
    checking = false
    check(given.length === 1, "and does not go from inside the check's end")
    waiter.when(() => given.join() === "one,two" && typed === "", "but right after it", again)
  }

  function again() {
    failure = "Wrong password"
    type("t")
    check(failure === "" && typed === "t", "typing on puts the failure away, and loses no letter")

    const clock = Array.from(view.data).find(part => part.date !== undefined)
    view.dark = true
    check(!clock.enabled, "under dark screens the clock draws no new minute")
    Commons.Wake.woke()
    check(!clock.enabled, "nor after a wake that leaves them dark")
    view.now = new Date(2026, 0, 1)
    view.dark = false
    check(clock.enabled && Date.now() - view.now.getTime() < 2000, "and is right before they show it")

    stage.anchors.fill = undefined
    stage.width = 400
    stage.height = 900
    show({ twentyFour: false })
    view.now = new Date(2026, 8, 30, 12, 34)
    const time = find(item => item.text === "12:34 PM")
    check(time !== null && time.width < 400, "the time fits a narrow screen")

    const over = find(item => item.cursorShape === Qt.BlankCursor)
    check(over !== null, "the pointer is hidden as the screen locks")
    keys.mouseMove(view, 100, 100)
    keys.mouseMove(view, 102, 101)
    check(over.cursorShape === Qt.BlankCursor, "a touch of the table does not bring it back")
    keys.mouseMove(view, 140, 100)
    check(over.cursorShape === Qt.ArrowCursor, "and it shows once it is moved")
    finish()
  }
}
