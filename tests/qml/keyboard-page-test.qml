// warns: nova-input
import QtQuick
import Quickshell
import "plugins/settings"

// Settings' Keyboard & Mouse: two quick changes, the second before the state
// is read back, each build on the one before; no fifth layout, a US put ahead
// of a non-Latin first one counted; one added from its sheet; and what each
// control asks of nova-input, the touchpad's only where there is one.
ShellRoot {
  id: test

  property Item stage: Item {}
  property var sent: []

  function check(name, got, want) {
    const same = JSON.stringify(got) === JSON.stringify(want)
    console.log((same ? "ok   " : "FAIL ") + name + (same ? "" : ": got " + JSON.stringify(got) + ", want " + JSON.stringify(want)))
  }

  // Every item under <item> that <test> passes, in order.
  function all(item, test) {
    let found = test(item) ? [item] : []
    for (let i = 0; i < item.children.length; i++) found = found.concat(all(item.children[i], test))
    return found
  }

  // The Remove button on the row of layout <code>.
  function removeOf(view, code) {
    const row = all(view, item => item.label === view.known.filter(k => k.value === code).map(k => k.name).concat([code])[0])[0]
    return all(row, item => item.text === "Remove" && typeof item.clicked === "function")[0]
  }

  function slider(view, from, to) {
    return all(view, item => typeof item.letGo === "function" && item.from === from && item.to === to)[0]
  }

  Component {
    id: page
    KeyboardView {}
  }

  // The control on the row <label> of section <title>.
  function control(view, title, label) {
    const section = all(view, item => item.title === title)[0]
    const row = all(section, item => item.label === label && item.settingsRow === true && item.visible)[0]
    return row ? [row].concat(all(row, item => item !== row && (item.options !== undefined || typeof item.letGo === "function")))
      .find(item => item.options !== undefined || typeof item.letGo === "function" || item.checked !== undefined) : null
  }

  property var changed: null

  function made(input) {
    const view = page.createObject(stage)
    view.overlayParent = stage
    view.run = (argv, changes) => {
      test.sent.push(argv.join(" "))
      test.changed = changes
    }
    view.info = input
    return view
  }

  // A turn later: Quickshell takes Qt.quit() only once the shell is up.
  Component.onCompleted: Qt.callLater(run)

  function run() {
    const view = made({ layouts: ["us", "de", "fr"], repeat: { delay: 250, rate: 40 }, nonLatin: ["ru"], touchpad: null })
    removeOf(view, "de").clicked()
    removeOf(view, "fr").clicked()
    check("German, then French, taken out before the state is back: US alone", sent, ["nova-input layouts us fr", "nova-input layouts us"])
    check("and the page shows it at once", view.layouts, ["us"])

    sent = []
    const rate = slider(view, 10, 60), delay = slider(view, 3, 20)
    rate._drag(50)
    rate._release()
    delay._drag(6)
    delay._release()
    check("the rate, then the delay: the second keeps the first", sent, ["nova-input repeat 250 50", "nova-input repeat 300 50"])

    const four = made({ layouts: ["us", "ru", "de"], nonLatin: ["ru"] })
    const more = all(four, item => item.text === "Add Layout…")[0]
    check("US, Russian and German: a fourth is offered", more.visible, true)
    sent = []
    four.setLayouts(["ru", "us", "de", "fr"])
    check("Russian moved up: US stays ahead of it, four in all", [sent, four.layouts], [["nova-input layouts us ru de fr"], ["us", "ru", "de", "fr"]])
    check("and no fifth is offered", more.visible, false)
    const own = made({ layouts: ["ru", "de", "fr"], nonLatin: ["ru"] })
    check("three with a non-Latin first and no US, as an input.lua may have them: no fourth, for the US to come", all(own, item => item.text === "Add Layout…")[0].visible, false)

    const adding = made({ layouts: ["us", "de"] })
    adding.known = [{ value: "us", name: "English (US)" }, { value: "de", name: "German" }, { value: "de:nodeadkeys", name: "German (no dead keys)" },
      { value: "fr", name: "French" }]
    sent = []
    all(adding, item => item.text === "Add Layout…")[0].clicked()
    const sheet = all(stage, item => typeof item.picked === "function" && item.opened === true)[0]
    const search = all(sheet, item => item.placeholderText === "Search")[0]
    search.text = "german"
    check("the layouts found as they are typed, the ones chosen left out", sheet.found.map(k => k.value), ["de:nodeadkeys"])
    search.accepted()
    check("Return adds the one lit", sent, ["nova-input layouts us de de:nodeadkeys"])
    check("and closes", sheet.opened, false)
    all(adding, item => item.text === "Add Layout…")[0].clicked()
    search.text = "greek"
    check("none found says so", all(sheet, item => item.text === "No layouts found")[0].visible, true)

    sent = []
    check("no touchpad, no section for one", all(view, item => item.title === "TOUCHPAD")[0].visible, false)
    const laptop = made({ layouts: ["us"], switch: "none", caps: "other", mouse: { speed: 0.5, acceleration: true, natural: false, leftHanded: false },
      touchpad: { speed: 0, natural: true, tap: true, corner: false, swipe: null } })
    check("a Caps Lock set by hand is offered as Custom", control(laptop, "KEYS", "Caps Lock key").options.slice(-1)[0], { value: "other", label: "Custom" })
    control(laptop, "KEYS", "Caps Lock key").changed("escape")
    check("Caps Lock", [sent, changed], [["nova-input caps escape"], { caps: "escape" }])
    const speed = control(laptop, "MOUSE", "Speed")
    speed._drag(-3)
    speed._release()
    check("the mouse's speed", [sent[1], changed], ["nova-input speed mouse -0.3", { "mouse.speed": -0.3 }])
    control(laptop, "MOUSE", "Pointer acceleration").clicked()
    check("its acceleration", [sent[2], changed], ["nova-input acceleration off", { "mouse.acceleration": false }])
    control(laptop, "MOUSE", "Primary button").changed("right")
    check("its primary button", [sent[3], changed], ["nova-input primary-button right", { "mouse.leftHanded": true }])
    control(laptop, "TOUCHPAD", "Natural scrolling").clicked()
    check("the touchpad's scrolling, apart from the mouse's", [sent[4], changed], ["nova-input natural-scroll touchpad off", { "touchpad.natural": false }])
    control(laptop, "TOUCHPAD", "Right click").changed("corner")
    check("its right click", [sent[5], changed], ["nova-input right-click corner", { "touchpad.corner": true }])
    check("a swipe nova-input cannot change is not offered", control(laptop, "TOUCHPAD", "Swipe between workspaces"), null)
    laptop.info = Object.assign({}, laptop.info, { touchpad: { swipe: 3 } })
    control(laptop, "TOUCHPAD", "Swipe between workspaces").changed("off")
    check("one it can is", [sent[6], changed], ["nova-input swipe off", { "touchpad.swipe": 0 }])

    console.log("DONE")
    Qt.quit()
  }
}
