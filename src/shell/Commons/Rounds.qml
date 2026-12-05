import QtQuick
import qs.Commons as Commons

// Work done every so often for somebody to see, the weather's and the
// calendar's: none while nobody can see it, and what is owed done when they
// can again. due() says a round is to be done, at once the first time, then
// <period> after the last; none while the lock is up or the screens are
// dark (the lock service's locked and darkened), nor while not <wanted>.
// When the lock goes, or the computer wakes from sleep (Commons/Wake), a
// round is due at once if the last one is <period> old or older, and
// otherwise when it will be: a wake from a night's sleep is one round, not
// one for each period slept through, and an unlock a minute after the last
// is none.
//
// The time runs on the wall clock: a Timer's clock stands still while the
// computer sleeps, and one aimed at the next round would come late by the
// sleep. The owner says ran() when it does the work for a reason of its own
// (a place chosen, the network back), and the next round counts from then;
// missed() when it could not, and the next chance is a round.
QtObject {
  id: rounds

  // From one round to the next, in milliseconds.
  property double period: 0
  // The owner wants its rounds at all: a widget holds it, there is an
  // account to sync.
  property bool wanted: false
  // The lock's service (shell.serviceFor("nova.lock")), or a test's stand-in;
  // none, never away.
  property var lock: null
  readonly property bool away: !!lock && (lock.locked === true || lock.darkened === true)
  readonly property bool going: wanted && !away && period > 0
  // When the last round began, by the wall clock, in milliseconds; 0 before
  // the first.
  property double last: 0

  signal due()

  function ran() {
    last = Date.now()
    aim()
  }

  function missed() {
    last = 0
    aim()
  }

  // The round owed, if one is, and the timer aimed at the next. A last round
  // in the future is a clock set back: counted from now. One within a
  // twentieth of the period of its time is owed: a Timer, coarse, may fire
  // that much early, and aimed again for the rest it would wake once more.
  function aim() {
    if (!going) {
      timer.stop()
      return
    }
    const now = Date.now()
    if (last > now) last = now
    if (last <= 0 || last + period - now <= period / 20) {
      last = now
      due()
    }
    // due() may have stopped the rounds, or begun the next itself (ran()).
    if (!going) return
    timer.interval = Math.max(1, Math.ceil(last + period - Date.now()))
    timer.restart()
  }

  onGoingChanged: aim()
  onPeriodChanged: aim()

  property Timer timer: Timer {
    onTriggered: rounds.aim()
  }

  property Connections woken: Connections {
    target: Commons.Wake
    function onWoke() { rounds.aim() }
  }
}
