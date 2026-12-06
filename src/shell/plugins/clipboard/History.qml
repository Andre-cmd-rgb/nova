import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons as Commons
import "ClipboardHistory.js" as ClipboardHistory

// What was copied, text and images, newest first, as
// $XDG_STATE_HOME/nova/clipboard-history.json keeps it, 300 entries at
// most. Two wl-paste watchers print each copy as the entry that goes on
// top: nova-clipboard-capture a text's, capture.sh an image's. When an
// entry leaves the history (it drops off the end, is deleted, or the
// history is cleared), or the history is read, what it leaves behind goes
// five seconds on (and a minute after that, for a file made in the last
// minute, which both spare): images no entry names any more, deleted by
// prune-images.sh, and the files Open made for the editor of texts no entry
// holds any more (nova-clipboard-open --prune, with the md5 of each text
// the history holds, its newlines at the end dropped, as the file holds
// it). A copy that drops no entry, as none does until the history is full,
// starts neither.
Item {
  id: history

  readonly property string helpers: Quickshell.env("NOVA_PATH") + "/shell/plugins/clipboard/"
  readonly property int limit: 300
  property var entries: []

  // The file was read again, or a copy came in.
  signal updated()

  // The md5 of each text this history wrote to its file and has not read
  // back yet, oldest first, and of the text it holds now: the last it
  // wrote, or read from elsewhere ("" until the first). The md5s and not
  // the texts, of up to 300 entries each (a history of 150 is 200 KiB of
  // JSON): eight such texts were kept here. Each change to the file comes
  // back to the FileView, which reads it again: a text of its own is not
  // parsed a second time (300 entries, and the picker's rows rebuilt, at
  // every copy). Copies close together write the file more than once, and
  // a read may come back between two writes, or once more after the last:
  // the earlier text is not taken for a change from elsewhere (it would put
  // the history back a copy or two, and the next save would lose them).
  // Nor is any text read twice in a row: a file moved into place by
  // another writer (as `mv` and every atomic write do) says it changed more
  // than once, and the reads after the first find the same text. The
  // unread ones are forgotten when a read finds something else. Compact,
  // as nothing reads the file by eye: jq reads it for the paste helpers.
  property var unreadSums: []
  property string heldSum: ""

  function save() {
    const text = JSON.stringify(entries.slice(0, limit)) + "\n"
    heldSum = Qt.md5(text)
    unreadSums = unreadSums.slice(-7).concat([heldSum])
    file.setText(text)
  }

  function drop(index) {
    const gone = entries.slice(index, index + 1)
    entries = ClipboardHistory.removed(entries, index)
    save()
    pruneFor(gone)
  }

  // Clear history: the texts Open made from it for the editor go too
  // (nova-clipboard-open --forget), and its images with the next prune.
  // --forget waits for the emptied history to be on disk: FileView writes
  // on a thread of its own, and an Open between --forget and the write
  // would still find its text in the file, and keep the file it made for
  // it. A save first waits for the one before it, which says it is saved
  // then: so the wait begins once this save has.
  property bool forgetWhenSaved: false
  function clear() {
    const gone = entries
    entries = []
    save()
    forgetWhenSaved = true
    pruneFor(gone)
  }
  function written() {
    if (!forgetWhenSaved) return
    forgetWhenSaved = false
    forget.running = true
  }

  // The history in <text>, read as the shell starts or written from
  // elsewhere: whatever it no longer holds goes.
  function read(text) {
    entries = ClipboardHistory.parse(text)
    updated()
    pruneImages = true
    pruneTexts = true
    pruneSoon.restart()
  }

  // A line a watcher printed: the entry copied. One that falls off the end
  // for it leaves its image or its text's file behind; the same entry
  // further down is the copy itself, gone to the top.
  function add(line) {
    var entry = ClipboardHistory.parseLine(line)
    if (!entry) return
    var before = entries
    entries = ClipboardHistory.added(before, entry, limit)
    save()
    updated()
    pruneFor(ClipboardHistory.left(before, entries))
  }

  // The file; tests/qml/clipboard-history-test.qml hears its reads.
  property FileView file: FileView {
    path: Commons.Color.stateHome + "/nova/clipboard-history.json"
    watchChanges: true
    atomicWrites: true
    printErrors: false
    onLoaded: {
      const text = history.file.text()
      const sum = Qt.md5(text)
      const at = history.unreadSums.indexOf(sum)
      if (at >= 0) {
        history.unreadSums = history.unreadSums.slice(at + 1)
      } else if (sum !== history.heldSum) {
        history.unreadSums = []
        history.heldSum = sum
        history.read(text)
      }
    }
    onLoadFailed: {
      history.unreadSums = []
      history.heldSum = ""
      history.read("[]")
    }
    onFileChanged: reload()
    // A failed write forgets the texts all the same.
    onSaved: history.written()
    onSaveFailed: history.written()
  }

  // ---------------------------------------------------------------- watchers

  // Watchers a shell before this one left are ended first, an older Nova's
  // too, which ran capture.sh for text. Ours end with the shell however it
  // ends: setpriv has the kernel signal them when it goes. (The pattern is
  // in this command's own line, which it would find but for the brackets.)
  Component.onCompleted: reap.running = true

  Process {
    id: reap
    command: ["nova-session-pgrep", "--signal", "TERM", "-f", "wl-paste .*--watch .*(/shell/plugins/clipboard/capture\\.sh|nova-clipboard-captur[e])( |$)"]
    onExited: {
      startup.running = true
      textWatch.running = true
      imageWatch.running = true
    }
  }

  // What is on the clipboard as the shell starts.
  Process {
    id: startup
    command: [history.helpers + "capture.sh"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: history.add(text)
    }
  }

  // A text copied, as one program wl-paste runs (src/shell/clipboard), not
  // a script: the copy is read, decoded and printed with no other started.
  Process {
    id: textWatch
    command: ["setpriv", "--pdeathsig", "TERM", "wl-paste", "--type", "text", "--watch", "nova-clipboard-capture", "text"]
    onExited: rewatch.restart()
    stdout: SplitParser {
      onRead: function (line) { history.add(line) }
    }
  }

  Process {
    id: imageWatch
    command: ["setpriv", "--pdeathsig", "TERM", "wl-paste", "--type", "image/png", "--watch", history.helpers + "capture.sh", "image/png"]
    onExited: rewatch.restart()
    stdout: SplitParser {
      onRead: function (line) { history.add(line) }
    }
  }

  // A watcher that died would stop the history without a sign, as copying
  // still works and the picker still shows what it had: it is started
  // again.
  Timer {
    id: rewatch
    interval: 1000
    onTriggered: {
      if (!textWatch.running) textWatch.running = true
      if (!imageWatch.running) imageWatch.running = true
    }
  }

  // What is to go with the next prune: the images no entry names (an image
  // entry left), and the files Open made of texts no entry holds (a text
  // entry left). <pruneDelay> after the last entry left, or the last read.
  // Both spare a file written in the last minute (its entry may be on its
  // way), so a prune is run once more <lateDelay> after it: an entry
  // deleted, or the history cleared, within a minute of its copy leaves no
  // file behind until the next. A copy that drops nothing prunes nothing:
  // until the history is full, most copies.
  property bool pruneImages: false
  property bool pruneTexts: false
  property bool lateImages: false
  property bool lateTexts: false
  property int pruneDelay: 5000
  property int lateDelay: 65000
  // Set apart for the tests: what deletes the images.
  property string imagesPruner: helpers + "prune-images.sh"

  // The entries <gone> left the history: what they leave behind goes with
  // the next prune.
  function pruneFor(gone) {
    for (const entry of gone) {
      if (entry.type === "image") pruneImages = true
      else pruneTexts = true
    }
    if (gone.length > 0) pruneSoon.restart()
  }

  Timer {
    id: pruneSoon
    interval: history.pruneDelay
    onTriggered: {
      if (prune.running || pruneOpened.running) return restart()
      history.pruneNow(history.pruneImages, history.pruneTexts)
    }
  }

  Timer {
    id: pruneLate
    interval: history.lateDelay
    onTriggered: {
      if (prune.running || pruneOpened.running) return restart()
      const images = history.lateImages, texts = history.lateTexts
      history.lateImages = history.lateTexts = false
      history.pruneRun(images, texts)
    }
  }

  // The images no entry names deleted (<images>), and the files Open made of
  // texts no entry holds (<texts>); and once more <lateDelay> on.
  function pruneNow(images, texts) {
    pruneImages = pruneImages && !images
    pruneTexts = pruneTexts && !texts
    lateImages = lateImages || images
    lateTexts = lateTexts || texts
    if (images || texts) pruneLate.restart()
    pruneRun(images, texts)
  }

  function pruneRun(images, texts) {
    if (images) {
      var kept = []
      for (const entry of entries) if (entry.type === "image") kept.push(entry.path)
      prune.command = [imagesPruner].concat(kept)
      prune.running = true
    }
    if (texts) {
      var sums = []
      for (const entry of entries) if (entry.type === "text" && typeof entry.text === "string") sums.push(Qt.md5(entry.text.replace(/\n+$/, "")))
      pruneOpened.command = ["nova-clipboard-open", "--prune"].concat(sums)
      pruneOpened.running = true
    }
  }

  Process { id: prune }
  Process { id: pruneOpened }

  Process {
    id: forget
    command: ["nova-clipboard-open", "--forget"]
  }
}
