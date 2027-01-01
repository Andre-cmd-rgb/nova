// stub: bin/fprintd-list answers
// stub: bin/fprintd-enroll answers
// stub: bin/fprintd-delete answers
// stub: bin/busctl answers
import QtQuick
import Quickshell
import Quickshell.Io
import "lib"
import "plugins/settings" as Settings
import "plugins/settings/Fingerprints.js" as Fingerprints

// Lock screen's fingers, over stand-ins for fprintd's tools: the ones there
// are, one added touch by touch, one that fails, and one taken away.
ShellRoot {
  id: root

  PageTest { id: test }

  readonly property string listed: "found 1 devices\nFingerprints for user sam on Reader (press):\n - #0: left-thumb\n - #1: right-index-finger\n"
  readonly property string none: "The fingerprint reader does not answer. Restart the computer to wake it."
  FileView { id: list; path: Quickshell.env("HOME") + "/fprintd-list"; blockWrites: true; printErrors: false }
  FileView { id: enroll; path: Quickshell.env("HOME") + "/fprintd-enroll"; blockWrites: true; printErrors: false }
  // Both of busctl's answers, the reader and its touches.
  FileView { id: touches; path: Quickshell.env("HOME") + "/busctl"; blockWrites: true; printErrors: false }
  FileView { id: calls; path: Quickshell.env("HOME") + "/stub-calls"; blockAllReads: true; printErrors: false }
  function called(pattern) {
    calls.reload()
    return (calls.text() || "").split("\n").some(line => pattern.test(line))
  }

  FloatingWindow {
    implicitWidth: 600
    implicitHeight: 600
    Item { id: over; anchors.fill: parent }
    Loader {
      id: page
      width: 560
      active: false
      sourceComponent: Settings.FingerprintSettings { overlayParent: over }
    }
  }
  function sheet() {
    return Array.from(over.children).find(item => typeof item.hear === "function")
  }

  Component.onCompleted: Qt.callLater(words)

  function words() {
    test.same([Fingerprints.enrolled(listed), Fingerprints.enrolled("User sam has no fingers enrolled for Reader.")], [["right-index-finger", "left-thumb"], []], "the fingers fprintd lists")
    test.same(["i 9\n", "i 0", "", "Failed to get property"].map(Fingerprints.stages), [9, 0, -1, -1], "how many touches the reader wants, and no reader")
    test.same([Fingerprints.share(3, 9), Fingerprints.share(0, 0), Fingerprints.share(9, 0) < 1], [1 / 3, 0, true], "how far that is, with a reader that does not say, never whole before its end")
    test.same(["enroll-stage-passed", "enroll-too-fast", "enroll-duplicate", "enroll-unknown-error"].map(word => Fingerprints.heard("Enroll result: " + word)),
      [{ passed: true, hint: "Lift your finger, and touch again" }, { passed: false, hint: "That was too fast: touch again" }, { error: "This finger is added already. Use another." }, { error: "The finger could not be added. Try again." }],
      "what fprintd-enroll says, in words")
    test.same([listed + "auth sufficient pam_fprintd.so # chwd-fprintd\ni 9\n", listed + "i 9\n"].map(Fingerprints.sudo), [true, false], "whether sudo takes a finger too, as the system has set it up")
    list.setText(listed)
    page.active = true
    test.when(() => test.words(page).indexOf(none) >= 0, "a reader that does not answer", () => {
      test.same(test.button(page, "Add…").enabled, false, "adds no finger")
      touches.setText("i 5\n")
      page.item.read()
      test.when(() => test.button(page, "Add…")?.enabled === true, "the reader answers", add)
    })
  }

  function add() {
    test.same([test.labels(page), test.words(page).indexOf(none)], [["Right index", "Left thumb", "Another finger"], -1], "the page: each finger, and another, and no failure that is over")
    enroll.setText("Using device /net/reactivated/Fprint/Device/0\nEnroll result: enroll-stage-passed\nEnroll result: enroll-retry-scan\nEnroll result: enroll-stage-passed\nEnroll result: enroll-completed\n")
    test.button(page, "Add…").clicked()
    test.same([sheet().finger, sheet().available.indexOf("left-thumb")], ["right-thumb", -1], "one that is there is not offered again")
    sheet().enrolling = true
    sheet().hear("Enroll result: enroll-stage-passed")
    sheet().hear("Enroll result: enroll-finger-not-centered")
    test.same([sheet().touches, test.words(over), test.buttons(over)], [1, ["Right thumb", "󰈷", "Move your finger to the middle"], ["Cancel"]], "a touch counts, a bad one says what to do")
    sheet().cancel()
    sheet().hear("Enroll result: enroll-completed")
    test.same([sheet().opened, sheet().completed], [false, false], "given up, nothing said later adds it")
    test.button(page, "Add…").clicked()
    test.button(over, "Start").clicked()
    test.when(() => sheet().completed, "the finger is added", () => {
      test.same([called(/^fprintd-enroll -f right-thumb$/), sheet().touches, test.words(over)[0], test.buttons(over)], [true, 3, "Right thumb added", ["Add another…", "Done"]], "by fprintd, as it says it")
      enroll.setText("")
      test.button(over, "Add another…").clicked()
      test.button(over, "Start").clicked()
      test.when(() => sheet().error !== "", "one that ends with no word", remove)
    })
  }

  function remove() {
    test.same([test.words(over).pop(), test.buttons(over)], ["The finger could not be added. Try again.", ["Cancel", "Try again"]], "is a failure")
    test.button(over, "Cancel").clicked()
    test.button(test.row(page, "Left thumb"), "Remove…").clicked()
    test.same([test.words(over).indexOf("Remove left thumb?") >= 0, called(/^fprintd-delete/)], [true, false], "a question before one goes")
    test.button(over, "Remove").clicked()
    test.when(() => called(/^fprintd-delete \S+ -f left-thumb$/), "that finger alone is taken away", test.done)
  }
}
