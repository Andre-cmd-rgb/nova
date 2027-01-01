import QtQuick
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// The updates that wait, for every screen's SystemUpdate: the last answer of
// `nova update check --json`, which is kept in a file. Nova's session asks
// twice a day and Settings when it is opened; here it is only read, each
// time it is written.
BarWidgetService {
  id: check

  property var answer: null
  readonly property int count: answer?.updates?.length ?? 0
  // For the tooltip.
  readonly property string words: {
    if (count === 0) return ""
    const nova = answer.updates.some(update => update.kind === "nova")
    const others = count - (nova ? 1 : 0)
    const updates = others === 1 ? "1 update" : others + " updates"
    return (nova ? "A new Nova" + (others > 0 ? " and " + updates : "") : updates) + (answer.restart ? ", with a restart" : "")
  }

  function read(text) {
    try {
      answer = JSON.parse(text)
    } catch (e) {
      answer = null
    }
  }

  // nova-shell nova.system-update refresh
  function refresh() {
    file.reload()
  }

  WatchedFile {
    id: file
    path: check.wanted ? Commons.Color.stateHome + "/nova/updates.json" : ""
    onLoaded: check.read(text())
    onLoadFailed: check.answer = null
  }
}
