// platform: wayland
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import qs.Commons as Commons
import "lib"
import "plugins/prompts" as Prompts
import "plugins/prompts/PromptsModel.js" as Model

// Every kind of question on the card, the tallest at 200% text too: each fits
// the screen and has no text cut off. A picture of each goes beside the
// installed tree, in nova-shots/prompts, which CI keeps.
ShellRoot {
  id: test

  readonly property string shots: Quickshell.env("TEST_PLUGINS") + "/../../../../../../nova-shots/prompts"
  property int at: -1

  readonly property var questions: kinds.concat(kinds.filter(kind => ["keyring", "printer", "share", "windows"].includes(kind.name))
    .map(kind => Object.assign({}, kind, { name: kind.name + "-200", large: true })))
  readonly property var kinds: [
    { name: "administrator", from: "foot", title: "Password needed", accept: "Allow",
      text: "“/usr/bin/pacman -S --needed krita” wants to run as root, with full control of this computer.",
      fields: [{ id: "answer", label: "Password for anna", secret: true }] },
    { name: "wrong", says: "Asked through The systemd Project", title: "Password needed", accept: "Allow",
      text: "To manage system services or other units.",
      fields: [{ id: "answer", label: "Password for anna", secret: true }],
      wrong: "Wrong password", note: "The account is locked due to 3 failed logins." },
    { name: "drive", glyph: "drive", title: "“Backup” is encrypted", accept: "Unlock", typed: "correct horse",
      fields: [{ id: "passphrase", label: "Password", secret: true }] },
    { name: "keyring", glyph: "keyring", title: "Unlock Login Keyring", accept: "Unlock",
      text: "The password you use to log in to your computer no longer matches that of your login keyring.",
      fields: [{ id: "password", label: "Password", secret: true }],
      toggles: [{ id: "remember", label: "Automatically unlock this keyring whenever I’m logged in", value: true }] },
    { name: "pair", glyph: "bluetooth", title: "Pair with “Pixel 8”", text: "Does “Pixel 8” show this code?", code: "482913", accept: "Pair" },
    { name: "printer", glyph: "printer", title: "Sign in to print", text: "“Office” asks who is printing.", accept: "Print",
      fields: [{ id: "user", label: "User name", value: "anna" }, { id: "password", label: "Password", secret: true }] },
    { name: "share", glyph: "share", from: "Firefox", title: "Share screen", text: "Choose what Firefox will see.", accept: "Share", grants: true, chosen: "window:93",
      choices: [{ id: "screen:1", label: "Built-in display", detail: "2560 × 1600", glyph: "monitor", section: "Displays" },
                { id: "screen:2", label: "Dell U2723QE", detail: "3840 × 2160", glyph: "monitor", section: "Displays" },
                { id: "window:93", label: "Notes", detail: "foot", glyph: "window", section: "Windows", window: "5d2c" },
                { id: "region", label: "Part of a screen", glyph: "region", section: "Other" }],
      toggles: [{ id: "again", label: "Let Firefox share it again without asking", value: false }] },
    { name: "share-at-first", glyph: "share", from: "Firefox", title: "Share screen", text: "Choose what Firefox will see.", accept: "Share", grants: true,
      choices: [{ id: "screen:1", label: "Built-in display", detail: "2560 × 1600", glyph: "monitor", section: "Displays" }] },
    { name: "windows", glyph: "share", from: "Firefox", title: "Share screen", text: "Choose what Firefox will see.", accept: "Share", grants: true, chosen: "w11",
      choices: Array.from({ length: 12 }, (none, i) => ({ id: "w" + i, label: "Window " + i, detail: "foot", glyph: "window", section: "Windows", window: "5d2c" })),
      toggles: [{ id: "again", label: "Let Firefox share it again without asking", value: false }] },
    { name: "background", glyph: "picture", title: "Set as wallpaper", accept: "Set wallpaper", grants: true,
      text: "“Photos” asks to use a picture in ~/.var/app/org.example.Photos/" + "cache/".repeat(12) + "x as your wallpaper: “sea.jpg”." },
    { name: "download", glyph: "app", title: "Open “Sketchbook”?", accept: "Open", grants: true,
      text: "“Sketchbook-2.1-x86_64.AppImage” comes from the web and runs with all your rights: it can read and change all your files. Open it only if you trust the site it is from.",
      toggles: [{ id: "keep", label: "Move it to Applications and into the menu", value: true }] },
    { name: "download-elsewhere", glyph: "app", title: "“sketchbook_2.1_amd64.deb” is for Debian and Ubuntu", accept: "Look in the App Center", cancel: "Close",
      text: "It does not open here. The App Center may have “sketchbook” for this computer, and keeps it up to date." }
  ]

  function check(ok, what) { console.log((ok ? "ok   " : "FAIL ") + what) }

  Waiter { id: waiter }

  // What the card dims.
  PanelWindow {
    anchors { top: true; bottom: true; left: true; right: true }
    exclusionMode: ExclusionMode.Ignore
    WlrLayershell.layer: WlrLayer.Background
    Rectangle {
      anchors.fill: parent
      gradient: Gradient {
        GradientStop { position: 0; color: "#5b7fa6" }
        GradientStop { position: 1; color: "#d9a066" }
      }
    }
  }

  Prompts.PromptCard { id: card }

  // The texts on <item> that do not all fit.
  function cut(item) {
    if (!item.visible) return []
    const here = item.truncated === true ? [item.text] : []
    return Array.from(item.children).reduce((all, child) => all.concat(cut(child)), here)
  }

  Process {
    id: camera
    onExited: code => {
      test.check(code === 0, test.questions[test.at].name + ": a picture of it")
      test.next()
    }
  }

  Component.onCompleted: folder.running = true
  Process {
    id: folder
    command: ["mkdir", "-p", test.shots]
    onExited: test.next()
  }

  function next() {
    at++
    if (at === questions.length) {
      console.log("DONE")
      Qt.quit()
      return
    }
    const question = questions[at]
    if (question.large) Commons.Color.shellValues = Object.assign({}, Commons.Color.shellValues, { "font.base-size": "24" })
    card.note = question.note || ""
    card.show(Model.question(question))
    if (question.says) card.from = question.says
    waiter.when(() => card.surface !== null && !card.held, question.name + " is asked", () => {
      if (question.typed) card.surface.fields.itemAt(0).input.text = question.typed
      if (question.wrong) card.refuse(question.wrong)
      if (question.chosen) card.pick(question.chosen)
      waiter.stays(() => card.surface.keys.parent.height < card.surface.height, question.name + " fits the screen", () => {
        const missing = cut(card.surface.contentItem)
        check(missing.length === 0, question.name + ": nothing on it is cut off" + missing.map(text => ": " + text).join(""))
        const list = card.surface.choices, chosen = list.itemAtIndex((question.choices || []).findIndex(choice => choice.id === question.chosen))
        check(!question.chosen || chosen && chosen.y >= list.contentY && chosen.y + chosen.height <= list.contentY + list.height + 1, question.name + ": what is chosen is in sight")
        camera.exec(["grim", shots + "/" + String(at + 1) + "-" + question.name + ".png"])
      })
    })
  }
}
