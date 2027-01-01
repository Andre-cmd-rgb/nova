// platform: wayland
import QtQuick
import Quickshell
import qs.Commons as Commons
import "plugins/dictation"
import "lib"

// The key, held and tapped, and what the pill makes of what nova-dictate says
// (src/dictation/src/session.rs), which a few lines of sh stand in for here.
ShellRoot {
  id: test

  function check(ok, what) {
    console.log((ok ? "ok   " : "FAIL ") + what)
  }

  // Listens, and ends as it is told to.
  readonly property var listens: ["sh", "-c",
    "echo listening; echo level 60; while read -r told; do case $told in finish) echo working; echo done; exit ;; keep) exit ;; esac; done"]
  function says(line) { return ["sh", "-c", "echo " + line] }

  Dictation { id: dictation; program: test.listens }
  Waiter { id: waiter }
  Contrast { id: contrast }

  Component.onCompleted: Qt.callLater(held)

  function held() {
    check(dictation.press() === "listening", "a press listens at once")
    waiter.when(() => dictation.loud === 0.6, "the bars follow the voice", () => {
      dictation.pressedAt -= dictation.tapMs
      check(dictation.release() === "transcribing", "a key held stops as it is let go")
      waiter.when(() => dictation.phase === "done", "the words are pasted", () => {
        check(dictation.look === "done", "and a check says so")
        waiter.when(() => dictation.phase === "idle", "which goes by itself", tapped)
      })
    })
  }

  function tapped() {
    dictation.press()
    check(dictation.release() === "listening", "a tap goes on listening")
    check(dictation.release() === "listening", "until the next one")
    check(dictation.press() === "transcribing", "which stops it")
    check(dictation.release() === "transcribing", "its let-go is nothing more")
    waiter.when(() => dictation.phase === "idle", "the pill goes", toggled)
  }

  function toggled() {
    dictation.toggle()
    dictation.pressedAt -= dictation.tapMs
    check(dictation.release() === "listening", "`nova dictation toggle` goes on without a key held")
    check(dictation.toggle() === "transcribing", "and the next one stops it")
    waiter.when(() => dictation.phase === "idle", "the pill goes again", cancelled)
  }

  function cancelled() {
    dictation.press()
    waiter.when(() => dictation.loud > 0, "listening again", () => {
      dictation.cancel()
      check(dictation.phase === "idle", "Esc takes the pill away at once")
      // The last one's program may still be ending.
      dictation.press()
      check(dictation.loud === 0, "a press right after it starts afresh")
      waiter.when(() => dictation.loud > 0, "and is heard", locked)
    })
  }

  function locked() {
    dictation.lock = { locked: true }
    check(dictation.phase === "idle", "the lock ends it")
    check(dictation.press() === "idle", "and the key does nothing behind it")
    dictation.lock = null
    dictation.program = says("waiting WH-1000XM5; sleep 5")
    dictation.press()
    waiter.when(() => dictation.words === "Getting WH-1000XM5 ready…", "a headset that wakes up is named", () => {
      dictation.cancel()
      dictation.program = says("error muted Blue Yeti")
      dictation.press()
      waiter.when(() => dictation.phase === "message", "a muted microphone is said", () => {
        check(dictation.message === "Blue Yeti is muted" && dictation.hint !== "", "by its name, and what to do")
        Commons.Color.loadColors('background = "#faf4ed"\nforeground = "#575279"')
        const reads = () => dictation.phase === "message" && dictation.card.visible && dictation.card.opacity === 1 && contrast.faint(dictation.card, Commons.Color.popups.background).length === 0
        waiter.when(reads, "which reads in a light theme too", elsewhere)
      })
    })
  }

  function elsewhere() {
    dictation.program = says("working; echo elsewhere")
    dictation.press()
    waiter.when(() => dictation.hint === "Super+V pastes the words", "words that were not pasted are said to be on the clipboard", broken)
  }

  function broken() {
    dictation.program = ["sh", "-c", "exit 1"]
    dictation.press()
    waiter.when(() => dictation.message === "Dictation did not work", "a program that ends without a word is said too", offered)
  }

  function offered() {
    dictation.program = says("error no-model")
    dictation.helper = ["sh", "-c", "echo 40%; exit 1"]
    dictation.press()
    waiter.when(() => dictation.phase === "offer", "without its model it offers the download", () => {
      check(!dictation.downloading && dictation.message.includes(dictation.modelSize), "its size first, and none of it yet")
      check(dictation.press() === "downloading", "a second press downloads")
      waiter.when(() => dictation.phase === "offer", "one that stopped", () => {
        check(dictation.progress === 40 && dictation.message === "The download stopped", "says so")
        dictation.helper = ["sh", "-c", "exit 3"]
        dictation.press()
        waiter.when(() => dictation.noRoom, "one with no room for it", () => {
          check(dictation.phase === "offer" && dictation.message.includes("free space"), "says what it needs")
          dictation.helper = ["sh", "-c", "echo 90%; echo Checking; exec sleep 30"]
          dictation.press()
          waiter.when(() => dictation.verifying, "and the next press carries on", stopped)
        })
      })
    })
  }

  function stopped() {
    dictation.cancel()
    check(dictation.phase === "idle" && dictation.downloading, "Esc hides the download, which goes on")
    check(dictation.press() === "downloading", "the key shows it again")
    dictation.stopDownload()
    waiter.when(() => !dictation.downloading, "Settings' Stop stops it", () => {
      check(dictation.phase === "idle" && !dictation.downloadFailed, "with nothing to say")
      dictation.helper = ["true"]
      dictation.download()
      waiter.when(() => dictation.phase === "message", "a download that ends", () => {
        check(dictation.message === "Dictation is ready", "says dictation is ready")
        console.log("DONE")
        Qt.quit()
      })
    })
  }
}
