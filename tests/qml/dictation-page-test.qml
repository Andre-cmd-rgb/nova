import QtQuick
import Quickshell
import Quickshell.Io
import "plugins/settings"
import "lib"

// Settings' Dictation page: the model's row, and the microphone chosen, in the
// file nova-dictate reads (src/dictation/src/mic.rs).
ShellRoot {
  id: test

  function check(ok, what) {
    console.log((ok ? "ok   " : "FAIL ") + what)
  }

  // The visible item whose text is <text>.
  function find(item, text) {
    if (!item.visible) return null
    if (item.text === text) return item
    for (const child of item.children) {
      const found = find(child, text)
      if (found) return found
    }
    return null
  }

  // A button of the page's, which Tab stops at.
  function button(text) {
    const made = find(page, text)
    check(made && made.activeFocusOnTab, "Tab gets to " + text)
    return made
  }

  QtObject {
    id: service
    property bool running: false
    property bool downloading: false
    property bool verifying: false
    property bool downloadFailed: false
    property int progress: 0
    function download() { downloading = true }
    function stopDownload() { downloading = false }
  }

  QtObject {
    id: fakeShell
    function serviceFor(id) { return id === "nova.dictation" ? service : null }
  }

  FileView {
    id: file
    path: Quickshell.env("HOME") + "/.config/nova/dictation/microphone"
    blockAllReads: true
    printErrors: false
  }

  Process {
    id: setup
    command: ["sh", "-c", 'mkdir -p "$HOME"/.local/state/nova/dictation/model && echo "a 0" >"$HOME"/.local/state/nova/dictation/model/vocab.txt']
    onExited: service.downloading = false
  }

  Process {
    id: dictation
    command: ["sh", "-c", 'mkdir -p "$XDG_RUNTIME_DIR"/nova/dictation && printf "Hello there." >"$XDG_RUNTIME_DIR"/nova/dictation/last']
    onRunningChanged: service.running = running
  }

  FloatingWindow {
    implicitWidth: 700
    implicitHeight: 600
    DictationView { id: page; width: 640; shell: fakeShell }
  }

  Waiter { id: waiter }

  Component.onCompleted: Qt.callLater(() => waiter.when(() => page.looked && find(page, "Download"), "without the model, it is offered", downloads))

  function downloads() {
    button("Download").clicked()
    service.progress = 40
    check(find(page, "Downloading, 40%") !== null, "the download says how far it is")
    button("Stop").clicked()
    check(find(page, "Download") !== null, "and stops")
    service.downloading = true
    setup.running = true
    waiter.when(() => find(page, "Remove"), "the model is there once it is done", () => {
      button("Remove").clicked()
      check(find(page, "Remove " + page.modelSize) !== null, "Remove asks once more, and says what goes")
      check(find(page, "Last dictation") === null, "nothing was dictated yet")
      dictation.running = true
      waiter.when(() => find(page, "Hello there."), "and the last one's words are there as it ends, pasted or not", microphone)
    })
  }

  function microphone() {
    button("Copy")
    button("Edit")
    page.microphones = [{ value: "alsa_input.usb-Yeti", label: "Blue Yeti" }]
    page.choose("alsa_input.usb-Yeti")
    waiter.when(() => { file.reload(); return file.text() === "alsa_input.usb-Yeti\nBlue Yeti\n" }, "the microphone chosen is written down", () => {
      page.microphones = []
      const kept = page.choices().pop()
      check(kept.value === "alsa_input.usb-Yeti" && kept.label === "Blue Yeti (not connected)", "and stays the choice while it is not connected")
      page.choose("")
      waiter.when(() => { file.reload(); return file.text() === "" }, "Automatic takes it out again", () => {
        console.log("DONE")
        Qt.quit()
      })
    })
  }
}
