import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.Pam
import Quickshell.Services.UPower
import Quickshell.Wayland
import qs.Commons as Commons
import "../../Commons/IdleTimes.js" as IdleTimes

// Nova's lock screen. Wayland's ext-session-lock holds the session and puts
// LockView on every screen; the password opens it through PAM's
// nova-lock-password and, once the boot's first unlock is done, a finger
// can too, through nova-lock-fingerprint.
//
// What hangs on the lock is looked after here as well: an autologin session
// locks before anything shows, a lock left by a shell that crashed is taken
// back, removable drives mount only in a session somebody has unlocked, and
// the screens go dark a while after the last key under the lock: five
// minutes plugged in, one on battery (Commons/IdleTimes.js).
Item {
  id: service

  // Injected by the shell: shell.json's idle says how long the screens stay
  // on under the lock.
  property var shell: null
  readonly property var idleTimes: shell && shell.shellConfig && shell.shellConfig.idle ? shell.shellConfig.idle : ({})
  // Whether the computer runs on its battery, as UPower says; a property of
  // its own so that a test can set it, as UPower cannot be faked.
  property bool onBattery: UPower.onBattery
  // How long the screens stay on after the last key or touch under the lock,
  // in milliseconds, 0 for never: by the power source, and the same for every
  // lock, the boot's, Super+Ctrl+L's, the lid's and the idle one.
  readonly property double screenOffAfter: Math.min(IdleTimes.screenOff(idleTimes, onBattery), 2000000) * 1000

  readonly property string user: Quickshell.env("USER") || Quickshell.env("LOGNAME")
  // greetd's session sets NOVA_LOGIN=password when the greeter has checked a
  // password. Any other start, autologin above all, had nobody sign in.
  readonly property bool autologin: Quickshell.env("NOVA_LOGIN") !== "password"

  // The lock as this shell wants it; session holds the compositor's side.
  property bool wanted: false
  // Waiting for the screens to settle, or for one to show on.
  property bool waiting: false
  // Set while unlock() lets go of the compositor's lock.
  property bool unlocking: false
  readonly property bool locked: wanted || session.locked || session.secure
  // Whether the session is open: not locked, unlocked once this boot, and no
  // lock a crashed shell may have left unanswered. Until it says so the
  // session counts as locked, and what must not happen behind a lock waits:
  // removable drives mounting, and the password card (the polkit agent),
  // which would take the fingerprint reader from the next touch "to unlock".
  readonly property bool sessionOpen: !locked && boot.unlockedOnce && boot.answered
  readonly property bool authenticating: password.checking || fingerprint.reading
  property bool previewing: false

  // What the lock shows: the backdrop nova-theme makes of the desktop's
  // background, or, where there is none, the background itself, through its
  // link. Each lock's views read them anew.
  readonly property string backdropFile: Commons.Color.stateHome + "/nova/current/backdrop.ppm"
  readonly property string pictureFile: Commons.Color.stateHome + "/nova/current/background"

  // Whether the boot's lock is up, or never was to come: the shell's windows
  // may show from then on (Commons/BootLock.qml).
  property bool securedOnce: false
  readonly property bool bootLockDone: !autologin || boot.unlockedOnce || securedOnce
  onBootLockDoneChanged: if (bootLockDone) Commons.BootLock.pending = false

  // What last happened, and when: in the log, and in `nova-shell lock status`.
  property var last: ({ event: "init", at: "" })

  function note(event) {
    last = { event: event, at: new Date().toISOString() }
    console.info(`nova lock ${last.at} ${event}`)
  }

  // The lock's surfaces, one on each screen while the session is locked.
  // Quickshell makes them, one for a screen plugged in under the lock too,
  // and Hyprland draws no window under the lock on any screen (Nova never
  // sets its session_lock_xray), so a display plugged in while the screen is
  // locked shows Hyprland's own dark placeholder until its surface is up,
  // then the lock, never the desktop. Listed here, in the order they came,
  // so that `nova-shell lock status` and the tests can say which screens the
  // lock covers.
  property var surfaces: []

  // The names of the screens a lock surface is on, sorted.
  function coveredScreens() {
    const names = []
    for (const surface of surfaces) {
      const name = surface && surface.screen ? String(surface.screen.name || "") : ""
      if (name && names.indexOf(name) < 0) names.push(name)
    }
    return names.sort()
  }

  // How many screens the lock can show on: one still coming up has no name
  // or size yet.
  function screensUp() {
    const screens = Quickshell.screens || []
    let up = 0
    for (let i = 0; i < screens.length; i++) {
      const s = screens[i]
      if (s && s.name && s.width > 0 && s.height > 0) up++
    }
    return up
  }

  // ---------------------------------------------------------------- locking

  // A lock starts with an empty field and the time to dark running
  // (screenOffAfter), and the compositor is asked at once where the screens
  // have settled (Super+Ctrl+L, the idle lock, mostly), and otherwise once
  // they have. Without the password's PAM file nothing could open it, so
  // none is taken.
  //
  // The boot's own lock (`atBoot`) does not wait where every screen it knows
  // of is up, one or more: the wait is for a lid or a dock moving the screens
  // about as the lock starts, which nothing has done yet at boot (a display
  // that comes up later gets a lock surface of its own, as one plugged in
  // under the lock does), and until the lock is up the boot goes on looking
  // black (the bar and the desktop wait for it: Commons/BootLock.qml).
  //
  // Whether a finger is enrolled is kept from the last look (`fingerprint`):
  // fprintd is asked again here only where none was, as one may have been
  // since; a finger removed shows as the reader failing at once.
  function lockSession(atBoot, beforeSleep) {
    if (!password.pamReady) {
      note("lock-denied: missing-pam")
      return false
    }
    forgetAttempts()
    wanted = true
    blankTimer.arm()
    note("lock-requested")
    if (beforeSleep === true) fingerprint.holdForSleep()
    if (screensSettled() || (atBoot === true && screensAllUp())) askCompositor()
    else waitForScreens()
    if (!fingerprint.enrolled) Qt.callLater(fingerprint.recheck)
    return true
  }

  // The lock as the computer is about to sleep: the lid shut with no other
  // display (nova-system-lid-close), or logind's PrepareForSleep
  // (nova-system-sleep-lock). A lock already waiting for the screens stops
  // waiting, once they have settled; a dock unplugged as the lid shuts moves
  // them, and gets the wait. The fingerprint reader is let be until the
  // wake (fingerprint.holdForSleep), a lock already up included.
  function lockBeforeSleep() {
    if (!locked) return lockSession(false, true)
    fingerprint.holdForSleep()
    if (waiting && settling.running && screensSettled()) {
      settling.stop()
      askCompositor()
    }
    return true
  }

  // The lock asked for by nova-system-sleep-lock (`lock sleep` before a
  // sleep, `lock resumed` after one it was not up for), with a token of its
  // own, which is written to $XDG_RUNTIME_DIR/nova/lock-secure once the lock
  // is secure, at once where it is already: the script reads that file
  // rather than ask the shell, a process each time, until it is. A new
  // token for each run, so that what an earlier lock wrote there, or a shell
  // since gone, never answers for this one; the file is emptied before the
  // lock ends, and the token forgotten with it.
  property string secureToken: ""
  property bool secureTold: false

  function lockFor(token, beforeSleep) {
    if (!password.pamReady) return "missing-pam"
    if (!/^[A-Za-z0-9]{1,64}$/.test(String(token))) return "bad-token"
    secureToken = token
    if (beforeSleep) lockBeforeSleep()
    else if (!locked) lockSession()
    tellSecure()
    return "ok"
  }

  function tellSecure() {
    if (!session.secure || secureToken === "") return
    secureFile.setText(secureToken + "\n")
    secureTold = true
  }

  function forgetSecure() {
    secureToken = ""
    if (!secureTold) return
    secureTold = false
    secureFile.setText("")
  }

  // Written before the call returns (blockWrites): an unlock has emptied it
  // (release) before the compositor hears of the unlock, which the event
  // loop sends after.
  FileView {
    id: secureFile
    path: Quickshell.env("XDG_RUNTIME_DIR") + "/nova/lock-secure"
    preload: false
    blockWrites: true
    atomicWrites: true
    printErrors: false
  }

  // Every screen Quickshell knows of is up, and there is one.
  function screensAllUp() {
    const known = (Quickshell.screens || []).length
    return known > 0 && screensUp() === known
  }

  // The screens have settled: every one is up, and none has come or gone
  // for as long as a lock otherwise waits (screensQuiet).
  function screensSettled() {
    return screensAllUp() && !screensQuiet.running
  }

  // A screen came or went (Quickshell's screens changed).
  function screensMoved() {
    screensQuiet.restart()
  }

  // Runs for as long as a lock otherwise waits from the screens' last
  // change. A Timer keeps the monotonic clock, which a wall clock set
  // forward cannot cut short; it stands still while the computer sleeps,
  // so a change just before a sleep reads as recent after it, which costs
  // the next lock no more than the wait any lock has.
  property Timer screensQuiet: Timer {
    interval: settling.interval
  }

  // Screens come and go around a lid or a dock. A lock taken while they do
  // asks the compositor 500 ms after it starts, and then only once there is
  // a real screen, looked for every 100 ms and whenever the screens change.
  function waitForScreens() {
    waiting = true
    if (!settling.running) note("lock-pending: screen-stabilizing")
    settling.restart()
    if (!polling.running) polling.start()
  }

  function askCompositor() {
    if (!wanted || session.locked || session.secure || settling.running) return
    if (screensUp() > 0) {
      stopWaiting()
      session.locked = true
      return
    }
    if (!waiting || last.event !== "lock-pending: no-real-screen") note("lock-pending: no-real-screen")
    waiting = true
    if (!polling.running) polling.start()
  }

  function stopWaiting() {
    waiting = false
    settling.stop()
    polling.stop()
  }

  // What every end of a lock does: nothing left to wait for, to check or
  // to blank, and the rest of the shell made, should the boot's lock have
  // ended before it was drawn in full (Commons/BootLock.qml).
  function release() {
    wanted = false
    stopWaiting()
    forgetAttempts()
    fingerprint.letGo()
    forgetSecure()
    blankTimer.stop()
    Commons.BootLock.first = false
  }

  // The compositor's lock goes first. WlSessionLock then reads unlocked but
  // announces only secure=false, which would leave `locked` true and the
  // next lock taken for one already up; `wanted` changing after it makes
  // `locked` look again. The screens are woken (nova-system-wake, some
  // eight processes) only where the lock turned them off and nothing has
  // woken them since: otherwise they are on, the keyboard's light with
  // them.
  function unlock() {
    if (!locked) return
    const dark = darkened
    unlocking = true
    session.locked = false
    unlocking = false
    release()
    note("unlocked")
    if (dark) wake()
  }

  // The compositor ended the lock itself: Hyprland's forced unlock, from a
  // TTY past a broken lock screen, or a lock it refused. The session is open
  // then, so the lock is let go as an unlock would, and whoever needs one
  // (the sleep lock, say) asks again.
  function lockLost() {
    if (!wanted || session.locked || session.secure) return
    note("lock-lost: ended by the compositor")
    release()
    wake()
  }

  // An end of the lock that was not ours. Quickshell lets go of its side
  // only after the signal, so that is looked at a turn later.
  function noticeEnd() {
    if (wanted && !unlocking) Qt.callLater(service.lockLost)
  }

  function forgetAttempts() {
    password.clear()
    fingerprint.stop()
  }

  // ---------------------------------------------------------------- the screens

  // A key or a touch under the lock: the screens come on, and the time to
  // dark starts again.
  //
  // Every pointer move and key comes here, and nova-system-wake is some eight
  // processes (brightness, the keyboard's light, the clamshell's check): run
  // at once after the lock darkened the screens, and otherwise at most every
  // two seconds, which still wakes screens something else turned off.
  property bool darkened: false
  property double wokenAt: 0

  function wake() {
    const since = Date.now() - wokenAt
    if (darkened || since > 2000) {
      darkened = false
      wokenAt = Date.now()
      waker.run()
    }
    if (wanted) blankTimer.arm()
  }

  // Plugged in or out under the lock, or the time changed in Settings: the
  // new time counts from now, while the screens are on; dark, they stay so.
  onScreenOffAfterChanged: if (wanted && !darkened) blankTimer.arm()

  // The time to dark; a property, so that a test sees it run and stop.
  property Timer blankTimer: Timer {
    // When it was last started, by the wall clock.
    property double from: 0

    // Never (0) has nothing to run.
    function arm() {
      from = Date.now()
      if (service.screenOffAfter > 0) restart()
      else stop()
    }

    interval: Math.max(1000, service.screenOffAfter)
    onTriggered: {
      // Run out while the machine slept, it would blank a screen just woken
      // under the user; the wall clock shows the gap, and it starts again.
      if (Date.now() - from > interval + 2000) arm()
      // A password being checked keeps the screen on, and the time starts
      // again, so the screen still goes off should the check never end in a
      // key (PAM's own wait). The fingerprint's PAM runs all through the
      // lock, so it does not.
      else if (service.wanted && password.checking) arm()
      else if (service.wanted) {
        service.darkened = true
        blanker.run()
      }
    }
  }

  Timer {
    id: settling
    interval: 500
    onTriggered: service.askCompositor()
  }

  Timer {
    id: polling
    interval: 100
    repeat: true
    onTriggered: service.askCompositor()
  }

  Connections {
    target: Quickshell
    function onScreensChanged() {
      service.screensMoved()
      service.askCompositor()
      // A screen still coming up has no workspace yet, so the stranded lock
      // question starts its count again.
      service.strandedRetry.countAgain()
      boot.askStranded()
    }
  }

  WlSessionLock {
    id: session
    locked: false

    onSecureStateChanged: {
      service.note("secure=" + secure)
      if (!secure) {
        service.forgetSecure()
        service.noticeEnd()
        return
      }
      service.stopWaiting()
      service.securedOnce = true
      service.tellSecure()
      fingerprint.scan()
      // Whichever lock comes first in a boot (the autologin one, a stranded
      // lock taken back, one over IPC) ends the boot submap.
      if (boot.holding || !boot.unlockedOnce) boot.leaveSubmap()
    }

    // Quickshell 0.3.2 announces only a lock taken; an end comes as
    // secure=false.
    onLockStateChanged: {
      service.note("session-locked=" + locked)
      if (locked) service.stopWaiting()
      else service.noticeEnd()
    }

    // Black under the view, as the boot before it was: the view draws
    // nothing until its picture is ready (LockView.qml).
    WlSessionLockSurface {
      id: lockSurface
      color: "black"

      Component.onCompleted: service.surfaces = service.surfaces.concat([lockSurface])
      Component.onDestruction: service.surfaces = service.surfaces.filter(surface => surface !== lockSurface)

      LockView {
        anchors.fill: parent
        backdrop: service.backdropFile
        picture: service.pictureFile
        showPicture: service.locked
        // The boot's lock comes in from the black of the boot.
        fadeIn: !boot.unlockedOnce
        fingerReady: fingerprint.enrolled && boot.unlockedOnce
        takesInput: service.wanted
        checking: password.checking
        failure: password.failure
        typed: password.typed
        onEdited: text => password.typed = text
        onSubmitted: text => password.submit(text)
        onFailureSeen: password.failure = ""
        onStirred: service.wake()
        // The boot's lock drawn in full, its fade over: the rest of the
        // shell is made now (Commons/BootLock.qml).
        onShownChanged: if (shown >= 1) Commons.BootLock.first = false
      }
    }
  }

  // The lock screen as it looks, for `nova-shell lock preview`, over
  // everything until a click. Made only while it is shown: it is asked for
  // now and then, from Settings, and the lock itself is apart from it.
  LazyLoader {
    active: service.previewing

    PanelWindow {
      visible: true
      color: "transparent"
      anchors { top: true; right: true; bottom: true; left: true }
      exclusionMode: ExclusionMode.Ignore
      WlrLayershell.namespace: "nova-lock-preview"
      WlrLayershell.layer: WlrLayer.Overlay
      WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive

      LockView {
        anchors.fill: parent
        backdrop: service.backdropFile
        picture: service.pictureFile
        showPicture: service.previewing
        fingerReady: fingerprint.enrolled
        takesInput: false
      }

      MouseArea {
        anchors.fill: parent
        acceptedButtons: Qt.LeftButton | Qt.RightButton
        onClicked: service.previewing = false
      }
    }
  }

  // ---------------------------------------------------------------- password

  // What the field holds, what PAM is being given, and how the last try went;
  // a property, so that a test can hold a check under way.
  property QtObject password: QtObject {

    // Whether /etc/pam.d/nova-lock-password is there.
    property bool pamReady: false
    property string typed: ""
    property string given: ""
    property bool checking: false
    property string failure: ""
    property int failures: 0

    function clear() {
      typed = ""
      given = ""
      failure = ""
      failures = 0
      checking = false
      watchdog.stop()
      passwordCheck.drop()
    }

    function submit(text) {
      var value = String(text || "")
      if (!service.wanted || checking || !value) return
      service.wake()
      given = value
      failure = ""
      checking = true
      if (passwordCheck.start()) {
        watchdog.restart()
        Qt.callLater(answer)
      } else {
        fail()
      }
    }

    // PAM's prompt, answered with the password while one is being checked.
    function answer() {
      if (checking && passwordCheck.active && passwordCheck.responseRequired) passwordCheck.respond(given)
    }

    // An attempt a reset or the watchdog has settled is over already.
    function checked(result) {
      if (!checking) return
      watchdog.stop()
      checking = false
      given = ""
      if (!service.wanted) return
      if (result === PamResult.Success) {
        if (!boot.unlockedOnce) boot.firstUnlock()
        service.unlock()
      } else {
        fail()
      }
    }

    function fail() {
      if (!service.wanted) return
      watchdog.stop()
      checking = false
      typed = ""
      given = ""
      failures += 1
      failure = "Authentication failed (" + failures + ")"
      service.wake()
    }

    // The screens stay on while a password is checked.
    onCheckingChanged: {
      if (!service.wanted) return
      if (checking) blankTimer.stop()
      else blankTimer.arm()
    }

    // No lock before PAM is known good. A stranded-lock answer from before
    // may be stale (the failsafe can be cleared from a TTY), so the question
    // is asked again.
    onPamReadyChanged: {
      if (!pamReady) return
      boot.lockForAutologin()
      boot.stranded = false
      boot.answered = false
      service.strandedRetry.countAgain()
      boot.askStranded()
    }
  }

  PamContext {
    id: passwordCheck

    // abort() announces nothing; the caller settles the attempt itself.
    function drop() {
      if (active) abort()
    }

    config: "nova-lock-password"
    user: service.user

    onResponseRequiredChanged: password.answer()
    onPamMessage: password.answer()
    // An error is followed by completed(PamResult.Error): every outcome ends
    // here.
    onCompleted: function(result) { password.checked(result) }
  }

  // A module that never answers (a stuck keyring daemon, say) would leave
  // the field at "Checking…" for the rest of the lock, and abort() emits
  // nothing, so the attempt is failed here.
  Timer {
    id: watchdog
    interval: 20000
    onTriggered: {
      if (!password.checking) return
      service.note("password: PAM did not answer")
      passwordCheck.drop()
      password.fail()
    }
  }

  // ---------------------------------------------------------------- fingerprint

  // Whether a finger is enrolled is asked of fprintd (fprintd-list, which
  // starts fprintd where it is not running, and fprintd resets the reader
  // as it starts) and kept, not asked again at every lock. It is asked:
  //   - once the boot's first unlock is done (only after it does a finger
  //     open the lock);
  //   - at a lock while no finger is known, as one may have been enrolled
  //     since;
  //   - once in a lock where the reader fails at once, other than in the
  //     seconds after a wake: it does so for a user with no finger left;
  //   - when Settings adds or removes a finger (Commons/BootLock.qml's
  //     fingersChanged).
  //
  // Before a sleep (lockBeforeSleep) the reader is let be until the wake:
  // fprintd is not asked or started, and a scan under way ends. fprintd
  // started as the computer goes to sleep is too late to take its own sleep
  // inhibitor, and so to put the reader to sleep. The scan starts at the
  // wake (Commons/Wake.qml), when the lid opens (`lock wake`), or, should
  // neither come, after holdLimit.
  QtObject {
    id: fingerprint

    // Its PAM file is there and fprintd has a finger enrolled for this user,
    // as last asked.
    property bool enrolled: false
    // Asked about once in this lock after the reader failed at once.
    property bool askedInLock: false
    // Let be for a sleep.
    property bool held: false
    property Timer holdLimit: Timer {
      interval: 10000
      onTriggered: fingerprint.letGo()
    }
    // A scan under way: PAM is waiting for a finger.
    property bool reading: false
    property double startedAt: 0
    property int quickFailures: 0
    // Quick failures in the seconds after a wake, which wait at most a
    // second and count for nothing after them (scanAgain).
    property int wakeFailures: 0
    // The reader said it listens, in this scan (pam_fprintd's "Place your
    // finger"). In the seconds after a wake it is noted, once a scan, so
    // that `nova sleep report` can say how soon after a wake a finger
    // opens the lock; not otherwise, as a lock left up scans again each
    // time the reader's wait runs out.
    property bool listening: false
    // Runs for the seconds after a wake, on the monotonic clock (a
    // Timer's), which a wall clock set cannot move. The quick failures in
    // them count for nothing once it ends.
    property Timer afterWake: Timer {
      interval: 5000
      onTriggered: fingerprint.wakeFailures = 0
    }

    function recheck() {
      if (!held) enrolment.run()
    }

    // Before a sleep: the scan under way, if any, ends, and none starts, nor
    // is fprintd asked anything, until letGo().
    function holdForSleep() {
      held = true
      holdLimit.restart()
      rescan.stop()
      fingerCheck.drop()
      reading = false
    }

    // Held no longer: the scan starts, under a lock that wants one, and
    // fprintd is asked first where no finger is known.
    function letGo() {
      if (!held) return
      held = false
      holdLimit.stop()
      if (!service.wanted) return
      if (enrolled) scan()
      else recheck()
    }

    // Only under a lock the compositor holds, and after the boot's first
    // unlock: that one takes the password, which opens the keyring too.
    function scan() {
      if (held || !service.wanted || !session.secure || !enrolled || !boot.unlockedOnce) return
      if (fingerCheck.active || reading) return
      reading = true
      listening = false
      startedAt = Date.now()
      if (!fingerCheck.start()) reading = false
    }

    function scanned(result) {
      reading = false
      if (!service.wanted) return
      if (result === PamResult.Success) service.unlock()
      else scanAgain()
    }

    // A finger that does not match takes seconds to say so; pam_fprintd fails
    // at once while the reader is gone or fprintd is down. Failures that
    // quick wait longer each time, from 250 ms to 30 s, but for the first
    // seconds after a wake, while the reader comes back (the P1 Gen 4i's
    // drops off the bus and takes some 0.6 s to return,
    // docs/hardware/thinkpad-p1-gen4i.md, fact 23): then the wait is 250 ms
    // and at most a second, so that the reader is listened to as soon as it
    // is back, and fprintd, which logs each claim it refuses, is asked a
    // few times, not twenty. Those failures count for nothing after them.
    // One at other times may be no finger left (removed since fprintd was
    // last asked): fprintd is asked, once in a lock.
    function scanAgain() {
      if (!service.wanted || !enrolled) return
      const quick = Date.now() - startedAt < 1000
      if (afterWake.running) {
        wakeFailures = quick ? wakeFailures + 1 : 0
        quickFailures = 0
        rescan.interval = Math.min(250 * Math.pow(2, Math.max(wakeFailures - 1, 0)), 1000)
      } else {
        wakeFailures = 0
        quickFailures = quick ? quickFailures + 1 : 0
        rescan.interval = Math.min(250 * Math.pow(2, quickFailures), 30000)
        if (quick && !askedInLock) {
          askedInLock = true
          recheck()
        }
      }
      rescan.restart()
    }

    // Woken (Commons/Wake.qml): a reader let be for the sleep is listened
    // to again, and a scan waiting for its turn starts at once.
    function woke() {
      afterWake.restart()
      quickFailures = 0
      wakeFailures = 0
      if (held) {
        letGo()
      } else if (rescan.running) {
        rescan.stop()
        scan()
      }
    }

    // abort() says nothing, so the scan is marked over here; a finger
    // enrolled again under the same lock then starts without the old wait.
    function stop() {
      rescan.stop()
      fingerCheck.drop()
      reading = false
      quickFailures = 0
      wakeFailures = 0
      askedInLock = false
    }
  }

  PamContext {
    id: fingerCheck

    function drop() {
      if (active) abort()
    }

    config: "nova-lock-fingerprint"
    configDirectory: service.fingerprintPamDirectory
    user: service.user

    onCompleted: function(result) { fingerprint.scanned(result) }
    onPamMessage: {
      if (messageIsError || fingerprint.listening) return
      fingerprint.listening = true
      if (fingerprint.afterWake.running) service.note("fingerprint-listening")
    }
  }

  Connections {
    target: Commons.Wake
    function onWoke() { fingerprint.woke() }
  }

  Timer {
    id: rescan
    interval: 250
    onTriggered: fingerprint.scan()
  }

  // A command run once at a time: asked again while it runs, it is not
  // started twice.
  component Command: Process {
    function run() {
      if (!running) running = true
    }
  }

  // Whether a finger is enrolled, as fprintd-list says: 0 one is; 1 none is,
  // or there is no fingerprint PAM file or no fprintd; 2 fprintd could not
  // say, as for a reader not on the bus (for a moment after a wake, or
  // plugged in again) or fprintd unreachable. fprintd-list fails then, and
  // only then: it lists no finger with success.
  // The folder nova-lock-fingerprint is read from, by the scan's PAM and the
  // check here alike: the system's, or a test's own, so that no test reads
  // the machine's (CI's has none; a test passed on a laptop with Nova
  // installed and failed there, PAM refusing to start).
  property string fingerprintPamDirectory: "/etc/pam.d"
  readonly property var enrolmentCommand: ["bash", "-c",
    "[[ -f $1/nova-lock-fingerprint ]] && command -v fprintd-list >/dev/null || exit 1\n"
    + "list=$(LC_ALL=C fprintd-list \"$USER\" 2>/dev/null) || exit 2\n"
    + "grep -qE '^ *- #[0-9]+: ' <<<\"$list\"",
    "nova-lock-fingerprint", fingerprintPamDirectory]

  // A scan waiting its turn (rescan) keeps it: the answer does not cut the
  // wait short. One that says nothing of the fingers keeps the last: a
  // finger known is tried again as before (scanAgain), not given up on for
  // the rest of the lock because the reader was away when fprintd was asked.
  Command {
    id: enrolment
    command: service.enrolmentCommand
    onExited: function(exitCode) {
      if (exitCode === 0 || exitCode === 1) fingerprint.enrolled = exitCode === 0
      if (!fingerprint.enrolled) fingerprint.stop()
      else if (service.wanted && !rescan.running) fingerprint.scan()
    }
  }

  // A finger added or removed in Settings.
  Connections {
    target: Commons.BootLock
    function onFingersChanged() { fingerprint.recheck() }
  }

  // ---------------------------------------------------------------- the boot

  QtObject {
    id: boot

    // The boot's first unlock takes the password, so it opens the keyring
    // too; a password login at the greeter was that unlock. The runtime
    // directory keeps it for a shell started again. What reads the keyring
    // of itself waits for it (Commons/BootLock.qml).
    property bool unlockedOnce: !service.autologin
    onUnlockedOnceChanged: {
      if (!unlockedOnce) return
      Commons.BootLock.unlocked = true
      fingerprint.recheck()
    }
    property bool known: false
    // The autologin lock, until it is secure and the boot submap can go.
    property bool holding: false
    // A lock a crashed shell left behind, and whether that is answered yet.
    property bool stranded: false
    property bool answered: false

    function lockForAutologin() {
      if (!service.autologin || !known || unlockedOnce || !password.pamReady || service.locked) return
      service.note("lock-autologin")
      holding = service.lockSession(true)
    }

    // Hyprland starts an autologin session in a submap with no binds, so no
    // key works before the lock is up; once it is secure, Hyprland allows
    // only the binds marked for the lock screen.
    function leaveSubmap() {
      holding = false
      Quickshell.execDetached(["hyprctl", "dispatch", "hl.dsp.submap(\"reset\")"])
    }

    // nova-session-first-unlock notes it and starts nova-unlocked.target. The
    // password stays inside PAM: pam_gnome_keyring in nova-lock-password has
    // opened the login keyring with it already.
    function firstUnlock() {
      unlockedOnce = true
      firstUnlockRun.run()
    }

    // ext-session-lock outlives its client and a shell started again holds
    // no lock, so a session locked this early may be an orphan behind
    // Hyprland's failsafe screen. It may also be another shell's live lock,
    // which Hyprland would let this one take over and strand on exit, so
    // the helper answers "cannot tell" while another locker runs or no output
    // is up, and is asked until it can (strandedRetry); the session is not
    // open meanwhile.
    function askStranded() {
      if (answered || service.strandedCheck.running) return
      // A lock this shell took is nobody's orphan.
      if (service.locked) answered = true
      else service.strandedCheck.running = true
    }

    function takeBack() {
      if (!stranded || service.locked || !password.pamReady) return
      stranded = false
      service.note("lock-stranded: recovering")
      service.lockSession()
    }
  }

  // The parts tests/qml/lock-sleep-test.qml, lock-screens-test.qml and
  // lock-fingerprint-test.qml look at and set: the compositor's lock, the
  // screens' wait, the password's PAM file found, the fingerprint reader's
  // tries, and fprintd asked whether a finger is enrolled.
  readonly property QtObject compositorLock: session
  readonly property Timer settleTimer: settling
  readonly property QtObject passwordState: password
  readonly property QtObject fingerprintState: fingerprint
  readonly property Timer fingerprintRescan: rescan
  readonly property Process fingerprintEnrolment: enrolment

  // Kept as properties, the question, its timer and the drives' mounting:
  // tests/qml/lock-stranded-test.qml sees each ask and end.
  property Process strandedCheck: Process {
    // bash's parent is this shell, the pid the helper leaves out: it is a
    // Quickshell itself, and holds no lock while it asks. A shell that
    // crashed is gone; nova-launch-shell started this one as a new process.
    command: ["bash", "-c", "nova-hyprland-session-lock-stranded \"$PPID\""]
    onExited: function(exitCode) {
      // 2: it cannot tell yet.
      if (exitCode === 2) return
      // A lock taken while the helper ran is this shell's own.
      boot.stranded = exitCode === 0 && !service.locked
      boot.takeBack()
      // Answered only once a stranded lock is taken back, so the moment
      // between never reads as an open session; one that cannot be yet
      // (the lock's PAM file not read) is asked about again.
      boot.answered = !boot.stranded
    }
  }

  Command {
    id: firstUnlockRun
    command: ["nova-session-first-unlock"]
    onExited: function(exitCode) {
      if (exitCode !== 0) service.note("first-unlock: helper exited " + exitCode)
    }
  }

  FileView {
    path: Quickshell.env("XDG_RUNTIME_DIR") + "/nova/unlocked-once"
    printErrors: false
    // A shell started again after the boot's first unlock: no boot lock to
    // come, nor to wait for (Commons/BootLock.qml).
    onLoaded: {
      boot.unlockedOnce = true
      boot.known = true
      Commons.BootLock.first = false
    }
    onLoadFailed: {
      boot.known = true
      boot.lockForAutologin()
    }
  }

  // Removable drives mount only in a session somebody has unlocked: never
  // under the lock, not before the boot's first unlock, and not while a lock
  // a crashed shell may have left is unanswered (sessionOpen). One
  // nova-automount runs at a time; a change while it runs is applied after.
  property Process automount: Command {
    readonly property bool allowed: service.sessionOpen
    // What the run under way was asked.
    property bool asked: false

    function apply() {
      if (!running) {
        asked = allowed
        command = ["nova-automount", asked ? "on" : "off"]
        run()
      }
    }

    onAllowedChanged: apply()
    onExited: if (asked !== allowed) apply()
  }

  // logind's LockedHint, as the lock is.
  LockedHint {
    secure: session.secure
  }

  Command {
    id: waker
    command: ["nova-system-wake"]
  }

  Command {
    id: blanker
    command: ["bash", "-c", "nova-brightness-keyboard off; nova-brightness-display off"]
  }

  // The stranded-lock question, every 500 ms while the compositor settles,
  // 20 times, then every 5 s until it is answered: until then the session
  // counts as locked (sessionOpen), and the helper says "cannot tell" while
  // another locker runs, or any process named like one, which must not leave
  // it so for good once that has gone. Screens coming back start the quick
  // count again.
  property Timer strandedRetry: Timer {
    interval: left > 0 ? 500 : 5000
    repeat: true
    property int left: 20
    running: !boot.answered

    function countAgain() {
      if (!boot.answered) left = 20
    }

    onTriggered: {
      if (left > 0) left -= 1
      boot.askStranded()
    }
  }

  Commons.WatchedFile {
    path: "/etc/pam.d/nova-lock-password"
    onLoaded: password.pamReady = true
    // With no PAM file there is no boot lock to wait for: the rest of the
    // shell is made, and stays out of sight (Commons/BootLock.qml).
    onLoadFailed: {
      password.pamReady = false
      Commons.BootLock.first = false
    }
  }

  Component.onCompleted: {
    if (bootLockDone) Commons.BootLock.pending = false
    // fprintd is asked at the start once the boot's first unlock is done (a
    // password login, a shell started again). An autologin's boot asks as
    // its lock is taken, as any lock with no finger known does
    // (lockSession), and again once that first unlock is done.
    if (boot.unlockedOnce) fingerprint.recheck()
    boot.askStranded()
    service.automount.apply()
  }

  IpcHandler {
    target: "lock"

    function lock(): string {
      if (!password.pamReady) return "missing-pam"
      if (!service.locked) service.lockSession()
      return "ok"
    }

    // The same lock just before a sleep (lockBeforeSleep): a lock waiting
    // for the screens is cut short once they have settled, and the
    // fingerprint reader is let be until the wake.
    function now(): string {
      if (!password.pamReady) return "missing-pam"
      service.lockBeforeSleep()
      return "ok"
    }

    // The same for nova-system-sleep-lock, which then waits for <token> in
    // $XDG_RUNTIME_DIR/nova/lock-secure (lockFor): "ok", "missing-pam", or
    // "bad-token" for one that is not 1 to 64 letters and digits.
    function sleep(token: string): string {
      return service.lockFor(token, true)
    }

    // The lock asked for again after a sleep it was not up for
    // (nova-system-sleep-lock --resumed), told the same way, with the
    // fingerprint reader not let be: the computer is awake.
    function resumed(token: string): string {
      return service.lockFor(token, false)
    }

    function isLocked(): string {
      return service.locked ? "true" : "false"
    }

    // Read by nova-session-guard: "secure" once the compositor confirms the
    // lock, "unlocked" after a real unlock, "starting" until one of those.
    function state(): string {
      if (session.secure) return "secure"
      return !service.locked && boot.unlockedOnce ? "unlocked" : "starting"
    }

    function status(): string {
      return JSON.stringify({
        locked: service.locked,
        open: service.sessionOpen,
        requested: service.wanted,
        pending: service.waiting,
        sessionLocked: session.locked,
        secure: session.secure,
        realScreens: service.screensUp(),
        coveredScreens: service.coveredScreens(),
        passwordPam: password.pamReady,
        fingerprint: fingerprint.enrolled,
        unlockedOnce: boot.unlockedOnce,
        authenticating: service.authenticating,
        lastEvent: service.last.event,
        lastEventAt: service.last.at
      })
    }

    // Something lit a screen under the lock that was no key or touch (the
    // lid opened: nova caffeine open): every screen comes on, and the time
    // to dark starts again, which nothing else would start. A lid opened on
    // a lock taken as it shut, and no sleep after (plugged in with the lid
    // set to lock), has the fingerprint reader listened to again.
    function wake(): string {
      if (!service.wanted) return "ok"
      service.wake()
      fingerprint.letGo()
      return "ok"
    }

    function preview(): string {
      fingerprint.recheck()
      service.previewing = true
      return "ok"
    }

    function hidePreview(): string {
      service.previewing = false
      return "ok"
    }
  }
}
