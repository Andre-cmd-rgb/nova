// stub: bin/nova-privacy answers
import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import "lib"
import "plugins/settings" as Settings
import "plugins/settings/PrivacyModel.js" as Model

// Settings → Privacy: who uses the camera, the microphone and the screen, now
// and lately, and what each sandboxed app may use, which is changed in a
// sheet of its own.
ShellRoot {
  id: root

  PageTest { id: test }

  readonly property var listing: ({
    store: true,
    apps: [
      { id: "org.example.Zoo", flatpak: true, direct: { network: true, files: false }, permissions: { camera: "yes", microphone: "no", location: "ask" } },
      { id: "org.example.Chess", flatpak: true, direct: {}, permissions: {} },
      { id: "org.example.Gone", flatpak: false, direct: {}, permissions: { camera: "yes" } },
      { id: "org.example.Tool", flatpak: false, direct: {}, permissions: { screenshot: "yes" } }
    ],
    location: { service: true, weather: "", nightlight: "Rome" }
  })

  FileView { id: answer; path: Quickshell.env("HOME") + "/nova-privacy.--json"; blockWrites: true; printErrors: false }
  FileView { id: status; path: Quickshell.env("HOME") + "/nova-privacy.status"; blockWrites: true; printErrors: false }
  FileView { id: calls; path: Quickshell.env("HOME") + "/stub-calls"; blockAllReads: true; printErrors: false }
  function called() {
    calls.reload()
    return (calls.text() || "").trim().split("\n").filter(line => line !== "nova-privacy --json")
  }

  FloatingWindow {
    implicitWidth: 600
    implicitHeight: 900
    Item { id: over; anchors.fill: parent }
    Loader {
      id: page
      width: 560
      active: false
      sourceComponent: Settings.PrivacyView { overlayParent: over; info: ({ schedule: "sunset" }) }
    }
  }

  Component.onCompleted: Qt.callLater(words)

  function words() {
    const using = { camera: [{ key: "a", name: "Firefox", icon: "firefox" }], microphone: [{ key: "a", name: "Firefox", icon: "firefox", muted: true }], screen: [] }
    const recent = [
      { kind: "camera", key: "a", name: "Firefox", icon: "firefox", until: 900 },
      { kind: "microphone", key: "b", name: "Discord", icon: "", until: 700 }, { kind: "screen", key: "b", name: "Discord", icon: "", until: 400 }]
    test.same(Model.uses(using, recent, 1000).map(row => [row.name, row.detail, row.when]),
      [["Firefox", "Camera and microphone (muted)", "In use"], ["Discord", "Microphone and screen", "5 minutes ago"]], "a row for each app: now, then lately, the latest time said")
    test.same([Model.uses({}, undefined, 0), Model.rows({}, id => id, id => false)], [[], []], "nothing to say is no row")
    answer.setText(JSON.stringify(listing))
    Privacy.entries = [{ id: "org.example.Tool", name: "Tool", icon: "" }]
    page.active = true
    test.when(() => test.labels(page).length === 8, "the page is read", look)
  }

  property Item zoo: null

  function look() {
    test.same(test.rows(page).map(row => [row.label, row.detail]), [
      ["Not in use", ""],
      ["Weather", "Uses your time zone's city; nobody is asked where you are"], ["Night light", "Sunset and sunrise in Rome"],
      ["Location service", "Apps can ask it where you are. The ones listed below ask you first."],
      ["Chess", "Nothing so far"], ["Tool", "Screenshots"], ["Zoo", "Camera and internet"], ["Gone", "No longer installed"]], "the page: what is in use, who knows the place, the apps by name, one of the system's that asked among them")
    zoo = test.row(page, "Zoo")
    page.item.recent = [{ kind: "camera", key: "a", name: "Firefox", icon: "", until: Date.now() / 1000 }]
    test.same([test.labels(page)[0], test.row(page, "Firefox").detail], ["Firefox", "Camera"], "what was used a moment ago is there")
    test.same([test.buttons(test.row(page, "Zoo")), test.buttons(test.row(page, "Gone"))], [["Change…"], ["Forget"]], "one can be changed, one that is gone forgotten")
    test.button(test.row(page, "Zoo"), "Change…").clicked()
    test.same(test.rows(over).map(row => [row.label, row.checked, row.detail]),
      [["Camera", true, ""], ["Microphone", false, ""], ["Location", false, "Asks each time"], ["Internet", true, ""], ["All your files", false, ""]], "the sheet: what it asked for, and what it has without asking")
    test.row(over, "Microphone").clicked()
    test.row(over, "Internet").clicked()
    test.same([test.row(over, "Microphone").checked, test.row(over, "Internet").checked], [true, false], "a switch turns at once")
    test.when(() => called().length === 2, "and is set", () => {
      test.same(called(), ["nova-privacy allow org.example.Zoo microphone", "nova-privacy deny org.example.Zoo network"], "one after the other")
      test.when(() => test.row(over, "Microphone").checked === false, "then the page reads again what is so", fail)
    })
  }

  function fail() {
    test.same(test.row(page, "Zoo") === zoo, true, "its row is the one that had the keys")
    status.setText("1")
    test.row(over, "Camera").clicked()
    test.when(() => test.words(over).indexOf("The change was not made. Try again.") >= 0, "a change refused is said in the sheet it was made in", () => {
      test.same(test.words(page).indexOf("The change was not made. Try again."), -1, "and not behind it")
      refuse()
    })
  }

  function refuse() {
    test.button(over, "Reset").clicked()
    test.same(test.rows(over), [], "reset, the sheet is gone")
    test.when(() => test.words(page).indexOf("The change was not made. Try again.") >= 0, "a refusal is said", () => {
      test.same(called().pop(), "nova-privacy reset org.example.Zoo", "for the app it was about")
      page.item.shell = { shellConfig: { timeZone: { automatic: true } }, serviceFor: () => ({}) }
      test.same(test.row(page, "Time zone") !== null, true, "the automatic time zone is among who asks where the computer is")
      test.done()
    })
  }
}
