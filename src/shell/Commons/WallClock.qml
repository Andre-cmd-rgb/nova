import QtQuick
import Quickshell

// The time, new at each minute, or second. In the hour that comes twice as
// summer time ends, Quickshell looks for the next one in the first of the two,
// an hour back, and so at once again, hundreds of times a second until it is
// over: this one rests until the next.
SystemClock {
  id: clock

  precision: SystemClock.Minutes
  onDateChanged: if (Date.now() - date.getTime() > 600000) Qt.callLater(rest)

  function rest() {
    const step = precision === SystemClock.Seconds ? 1000 : 60000
    enabled = false
    next.interval = step + 50 - Date.now() % step
    next.restart()
  }

  property Timer next: Timer {
    onTriggered: clock.enabled = true
  }
}
