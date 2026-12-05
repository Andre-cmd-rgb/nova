import QtQuick

// The wait before something that ended by itself is started again (a
// listener whose program exited): a second, then twice as long each time it
// ends again, five minutes at most, so that one that cannot run (no bus, a
// program gone) is not started every second all day. One that ran a minute
// or more before it ended is given its second again. failed(<since>), with
// when it last started by the wall clock (0, not known), begins the wait;
// triggered() as it ends.
Timer {
  id: backoff

  property int first: 1000
  property int most: 300000
  // Ends in a row, each wait twice the last.
  property int ends: 0

  function failed(since) {
    if (since > 0 && Date.now() - since >= 60000) ends = 0
    interval = Math.min(most, first * Math.pow(2, ends))
    ends++
    restart()
  }

  function reset() {
    stop()
    ends = 0
  }
}
