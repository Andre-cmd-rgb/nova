import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Services.Pam
import Quickshell.Services.UPower
import Quickshell.Wayland
import qs.Commons as Commons
import qs.Ui as Ui
import "../bar/widgets" as Bar
import "../../Commons/ClockFormat.js" as ClockFormat
import "../../Commons/IdleTimes.js" as IdleTimes

// The lock screen. The session is locked by Hyprland (ext-session-lock), not
// by this window: a shell that dies leaves it locked, and the next one takes
// the lock back as it starts. PAM opens it, with the password
// (nova-lock-password) or a finger (nova-lock-fingerprint).
Item {
  id: service

  // Injected by the shell.
  property var shell: null
  readonly property var config: shell && shell.shellConfig ? shell.shellConfig : ({})

  // What the rest of the shell goes by. `locked` holds from the moment a lock
  // is asked for until Hyprland has let it go; `sessionOpen` also waits for
  // Hyprland to say that no other shell left it locked.
  property bool locked: false
  readonly property bool sessionOpen: !locked && known
  property bool darkened: false

  readonly property bool secure: session.secure
  property bool known: false
  // The password was right, and the lock screen is fading out.
  property bool leaving: false
  property bool previewing: false
  property string person: ""

  // The moments of a lock, in the journal.
  function note(event) {
    console.info(`nova lock ${new Date().toISOString()} ${event}`)
  }

  // ---------------------------------------------------------------- locking

  function lock() {
    if (locked && !leaving) {
      // What was typed before it was asked for opens it no more.
      if (password.checking) password.clear()
      doubt(true)
      return true
    }
    if (locked) {
      // Asked for again while the last one fades out.
      leaving = false
      goodbye.stop()
      dark.restart()
      finger.begin()
      return true
    }
    locked = true
    previewing = false
    note("lock-requested")
    if (known) return hold()
    grace.give(0)
    return true
  }

  // Before a sleep. The password typed just before the lid shut, or the finger
  // still on the power button, would have whoever wakes the computer find the
  // desktop.
  function lockForSleep() {
    finger.rest()
    return lock()
  }

  function hold() {
    session.locked = true
    if (!session.locked) {
      end("lock-failed")
      return false
    }
    dark.restart()
    layoutBefore = layouts.at
    useLayout(0)
    return true
  }

  function unlock() {
    if (!locked || leaving) return
    const unseen = darkened
    picture = surfaces.length > 0 && !unseen ? surfaces[0].picture : ""
    leaving = true
    light()
    dark.stop()
    password.clear()
    finger.stop()
    if (unseen) letGo()
    else goodbye.restart()
  }

  // A lock Hyprland has not confirmed yet must not be ended.
  function letGo() {
    if (!leaving || !session.secure) return
    session.locked = false
    end("unlocked")
  }

  function end(event) {
    locked = false
    leaving = false
    darkened = false
    goodbye.stop()
    dark.stop()
    password.clear()
    finger.stop()
    if (layouts.several && layouts.at !== layoutBefore) useLayout(layoutBefore)
    note(event)
  }

  Timer {
    id: goodbye
    interval: Commons.Style.motion.quick
    onTriggered: service.letGo()
  }

  // The names of the screens a lock surface is on, for `nova-shell lock status`.
  property var surfaces: []
  function coveredScreens() {
    return surfaces.map(surface => surface.screen ? surface.screen.name : "").filter(name => name !== "").sort()
  }

  WlSessionLock {
    id: session

    onSecureStateChanged: {
      service.note("secure=" + secure)
      if (secure) {
        service.known = true
        if (!service.leaving) finger.begin()
        else if (!goodbye.running) service.letGo()
      } else {
        // Quickshell lets its side go only after this signal.
        Qt.callLater(service.lost)
      }
    }

    WlSessionLockSurface {
      id: surface
      contentItem { x: Commons.Style.nudge; y: Commons.Style.nudge }
      color: "black"

      Component.onCompleted: service.surfaces = service.surfaces.concat([surface])
      Component.onDestruction: service.surfaces = service.surfaces.filter(other => other !== surface)

      // One plugged in while the others are dark is lit, and its clock goes.
      property bool darkened: false
      Connections {
        target: service
        function onDarkenedChanged() { surface.darkened = service.darkened }
      }

      // The picture on it, "" without one.
      readonly property alias picture: view.found

      LockView {
        id: view
        anchors.fill: parent
        backdrop: service.backdrop
        name: service.person
        twentyFour: service.twentyFour
        fingerReady: finger.listening
        takesInput: service.locked && !service.leaving
        dark: surface.darkened
        going: service.leaving
        checking: password.checking
        prompt: password.prompt
        blank: true
        failure: password.failure
        typed: password.typed
        level: service.level
        onEdited: text => password.typed = text
        onSubmitted: text => password.submit(text)
        onFailureSeen: password.failure = ""
        onStirred: service.stir()
      }

      Ui.Button {
        visible: layouts.several
        anchors { top: parent.top; right: parent.right; margins: Commons.Style.space(24) }
        opacity: service.leaving ? 0 : 1
        iconText: "\u{F030C}"
        text: layouts.code
        Accessible.name: "Keyboard layout: " + layouts.keymap
        onHovered: service.stir()
        onClicked: {
          service.stir()
          layouts.next()
        }

        Behavior on opacity { NumberAnimation { duration: Commons.Style.motion.quick; easing.type: Easing.OutCubic } }
      }
    }
  }

  // The lock's picture once more, under it while it leaves. Hyprland fades a
  // layer out as it goes, and would cut from the lock itself to the windows.
  // Its file is kept here, as the lock's surfaces go before the layer does.
  property string picture: ""
  Variants {
    id: afterimage
    model: service.leaving && service.picture !== "" ? Quickshell.screens : []

    PanelWindow {
      required property var modelData

      screen: modelData
      color: "transparent"
      anchors { left: true; right: true; top: true; bottom: true }
      exclusionMode: ExclusionMode.Ignore
      mask: Region {}
      WlrLayershell.namespace: "nova-lock-afterimage"
      WlrLayershell.layer: WlrLayer.Overlay
      WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

      Image {
        anchors.fill: parent
        // picture-paths: nova-theme's backdrop, as LockView's
        source: Commons.Util.fileUrl(service.picture)
        fillMode: Image.PreserveAspectCrop
        cache: false
      }
    }
  }
  readonly property alias afterimages: afterimage.instances

  // What a volume or brightness key set, as the on-screen display is under the
  // lock. A level alone: no program's words come up over it.
  readonly property var osd: locked && Commons.Bottom.holder === "osd" && shell?.panels ? shell.panels.itemOf("nova.osd") : null
  readonly property var level: osd?.face.level ? osd.face : null

  readonly property string backdrop: Commons.Color.stateHome + "/nova/current/backdrop.ppm"
  readonly property bool twentyFour: ClockFormat.twentyFourIn(config)

  // ---------------------------------------------------------------- the keyboard's layout

  // The password was set in the first layout: the keys type that one as the
  // screen locks, and the one before it again after. The keys that switch
  // layouts work under the lock too, so it shows which one is in use.
  property int layoutBefore: 0
  readonly property alias layouts: layouts
  Bar.KeyboardLayoutSeat {
    id: layouts
    holders: service.known ? [service] : []
  }

  function useLayout(index) {
    Quickshell.execDetached(["hyprctl", "switchxkblayout", "all", String(index)])
  }

  // ---------------------------------------------------------------- a lock left behind

  // Hyprland ended the lock itself (its forced unlock, from a console), or
  // turned it down: it is asked how the session stands now.
  function lost() {
    if (!locked || session.locked) return
    known = false
    end("lost")
  }

  // Another locker (hyprlock, swaylock) can take the lock over and open it, and
  // neither it nor Hyprland says so here: Hyprland is asked as a window takes
  // the focus, which none can under a lock, and as the lock is asked for again.
  function doubt(wanted) {
    if (!secure || leaving) return
    other.wanted = other.wanted || wanted
    other.running = true
  }

  Connections {
    target: Quickshell.env("HYPRLAND_INSTANCE_SIGNATURE") ? Hyprland : null
    enabled: service.secure
    function onRawEvent(event) { if (event.name === "activewindow") service.doubt(false) }
  }

  Process {
    id: other
    property bool wanted: false
    command: ["hyprctl", "locked"]
    stdout: StdioCollector {
      onStreamFinished: {
        const again = other.wanted
        other.wanted = false
        if (text.trim() !== "false" || !service.secure || service.leaving) return
        session.locked = false
        service.end("opened-by-another")
        if (again) service.lock()
      }
    }
  }

  function heard(answer) {
    if (locked || known) return
    if (answer === "false") known = true
    else if (answer === "true") lock()
  }

  onKnownChanged: {
    if (!known) return
    asking.tries = 0
    if (grace.ms === 0) grace.give(1000)
  }

  Process {
    id: question
    running: true
    command: ["hyprctl", "locked"]
    stdout: StdioCollector { onStreamFinished: service.heard(text.trim()) }
  }

  Timer {
    id: asking
    property int tries: 0
    interval: Math.min(500 * Math.pow(2, tries), 5000)
    repeat: true
    running: !service.known && !service.locked
    onTriggered: {
      tries += 1
      question.running = true
    }
  }

  // Hyprland shows the desktop for up to lockdead_screen_delay while a new
  // lock draws its first frame. Taking over a lock whose screens are covered
  // already, it is not to: no delay then, and the usual one once secure.
  Process {
    id: grace
    property int ms: 1000
    function give(delay) {
      ms = delay
      command = ["timeout", "1", "hyprctl", "eval", `hl.config({ misc = { lockdead_screen_delay = ${delay} } })`]
      running = true
    }
    onRunningChanged: if (!running && service.locked && !session.locked) service.hold()
  }

  // ---------------------------------------------------------------- the screens

  // Any key, click or move under the lock: the screens come on, and the time
  // until they go dark starts again.
  function stir() {
    asleep = false
    if (!locked || leaving) return
    light()
    dark.restart()
    finger.again()
  }

  // nova-system-wake is a handful of programs: not run at every move.
  property double litAt: 0
  function light() {
    if (!darkened && Date.now() - litAt < 2000) return
    darkened = false
    litAt = Date.now()
    waker.running = true
  }

  // A property of its own, as a test cannot unplug a computer.
  property bool onBattery: UPower.onBattery
  readonly property int darkAfter: Math.min(IdleTimes.screenOff(config.idle, onBattery), 2000000) * 1000
  onDarkAfterChanged: if (locked && !leaving && !darkened) dark.restart()

  // A password left in the field goes as the screens do.
  property Timer dark: Timer {
    interval: Math.max(1, service.darkAfter)
    onTriggered: {
      if (!service.darkAfter) return
      if (password.checking) {
        restart()
        return
      }
      service.darkened = true
      password.clear()
      blanker.running = true
    }
  }

  // A volume key's work is done before the lock screen hears of it, and it
  // lights the screens all the same: under dark ones any input counts.
  IdleMonitor {
    enabled: service.darkened
    timeout: 0.5
    respectInhibitors: false
    onIsIdleChanged: if (!isIdle) service.stir()
  }

  // Dark on battery, the computer goes to sleep. What is at work keeps it
  // awake, and is asked again once the same time has passed.
  readonly property int sleepAfter: darkened ? Math.min(IdleTimes.sleep(config.idle, onBattery), 2000000) * 1000 : 0
  onSleepAfterChanged: if (!sleepAfter) sleeper.running = false

  Timer {
    interval: Math.max(1, service.sleepAfter)
    running: service.sleepAfter > 0
    repeat: true
    onTriggered: {
      service.note("unused")
      service.asleep = true
      sleeper.running = true
    }
  }

  property bool asleep: false
  Process {
    id: sleeper
    command: ["nova-system-sleep", "unused"]
    stdout: StdioCollector {
      onStreamFinished: if (text.trim()) service.note("kept-awake: " + text.trim().split("\n").join(", "))
    }
    onExited: code => { if (code) service.asleep = false }
  }

  // The time a sleep took does not count, and the reader is back.
  Connections {
    target: Commons.Wake
    function onWoke() {
      // No key may come with the wake: a power button's wakes and no more.
      if (service.asleep) service.stir()
      if (dark.running) dark.restart()
      finger.woke()
    }
  }

  Process {
    id: waker
    command: ["nova-system-wake"]
  }

  Process {
    id: blanker
    command: ["sh", "-c", "nova-brightness-keyboard off; nova-brightness-display off"]
  }

  // ---------------------------------------------------------------- the password

  property string pamFolder: "/etc/pam.d"

  property QtObject password: QtObject {
    property string typed: ""
    property string given: ""
    property bool checking: false
    property string failure: ""
    // What PAM asks for after the password (a one-time code), and what it
    // said on the way.
    property string prompt: ""
    property var said: []
    // Return with nothing typed: PAM lets an account without a password in
    // unasked. One with a password is asked for it, which ends this before it
    // counts as a wrong one.
    property bool blank: false

    function clear() {
      patience.stop()
      passwordPam.abort()
      typed = ""
      given = ""
      prompt = ""
      failure = ""
      checking = false
      blank = false
    }

    function submit(text) {
      if (!service.locked || service.leaving || checking) return
      if (text === "" && (blank || prompt !== "")) return
      if (blank) passwordPam.abort()
      blank = text === ""
      checking = !blank
      if (!blank) {
        failure = ""
        patience.restart()
      }
      if (prompt !== "") {
        prompt = ""
        passwordPam.respond(text)
        return
      }
      given = text
      said = []
      if (passwordPam.start()) return
      // Nova's own file is gone: the system's rules still open the lock.
      passwordPam.config = "system-auth"
      if (!passwordPam.start()) refuse("Could not check the password. Try again.")
    }

    function heard() {
      if (patience.running) patience.restart()
      if (blank && passwordPam.responseRequired) {
        blank = false
        passwordPam.abort()
      } else if (!passwordPam.responseRequired) {
        said = said.concat([passwordPam.message.trim()])
      } else if (given !== "") {
        passwordPam.respond(given)
        given = ""
      } else {
        patience.stop()
        prompt = passwordPam.message.trim() || "One more answer"
        checking = false
      }
    }

    function refuse(why) {
      if (blank) {
        blank = false
        return
      }
      patience.stop()
      given = ""
      prompt = ""
      failure = why
      checking = false
      service.stir()
    }

    // pam_faillock says "(9 minutes left to unlock)" in the system's language.
    function reason(result) {
      const words = said.filter(line => line !== "").join(" ")
      const minutes = /\(\D*(\d+)\D*\)/.exec(words)
      if (minutes) return `Too many tries. Try again in ${minutes[1]} ${minutes[1] === "1" ? "minute" : "minutes"}.`
      return words || (result === PamResult.Error ? "Could not check the password. Try again." : "Wrong password")
    }
  }

  property QtObject passwordPam: PamContext {
    configDirectory: service.pamFolder
    config: "nova-lock-password"
    onPamMessage: password.heard()
    onCompleted: result => {
      if (result === PamResult.Success) service.unlock()
      else password.refuse(password.reason(result))
    }
  }

  // A PAM module that never answers must not hold the field. One that waits for
  // a finger first, where the system's rules have pam_fprintd, gives up after 30 s
  // and only then is the password asked for.
  property Timer patience: Timer {
    interval: 45000
    onTriggered: {
      passwordPam.abort()
      password.refuse("Could not check the password. Try again.")
    }
  }

  // ---------------------------------------------------------------- the finger

  // PAM waits for a finger from the moment the lock is up. Where no reader
  // listens it is asked once; one that stops listening (the reader drops off
  // the bus in a sleep) is asked again, less and less often.
  property QtObject finger: QtObject {
    property bool listening: false
    property bool listened: false
    // Five wrong fingers: the password only, until the next lock.
    property bool spent: false
    property int tries: 0

    function begin() {
      spent = false
      listened = false
      tries = 0
      start()
    }

    function start() {
      if (session.secure && !service.leaving && !spent && !resting.running && !fingerPam.active && fingerRules.loaded) fingerPam.start()
    }

    function stop() {
      retry.stop()
      fingerPam.abort()
      listening = false
    }

    // Until the wake, or until no sleep came.
    function rest() {
      stop()
      resting.restart()
    }

    function again() {
      if (!listened || retry.running) return
      tries = 0
      start()
    }

    function woke() {
      justWoke.restart()
      resting.stop()
      retry.stop()
      tries = 0
      start()
    }

    function heard() {
      if (!fingerPam.messageIsError) {
        listening = true
        listened = true
        tries = 0
        return
      }
      password.failure = /failed to match/i.test(fingerPam.message) ? "Fingerprint not recognized. Try again, or use the password." : fingerPam.message.trim()
      service.stir()
    }

    function failed(result) {
      listening = false
      if (result === PamResult.MaxTries) {
        spent = true
        password.failure = "Too many tries. Use the password."
      } else if ((listened || justWoke.running) && tries < 8) {
        retry.interval = 250 * Math.pow(2, tries)
        tries += 1
        retry.restart()
      }
    }
  }

  // Taken away, the lock opens with the password only.
  FileView {
    id: fingerRules
    path: service.pamFolder + "/nova-lock-fingerprint"
    printErrors: false
  }

  PamContext {
    id: fingerPam
    configDirectory: service.pamFolder
    config: "nova-lock-fingerprint"
    onPamMessage: finger.heard()
    onCompleted: result => {
      if (result === PamResult.Success) service.unlock()
      else finger.failed(result)
    }
  }

  Timer {
    id: retry
    onTriggered: finger.start()
  }

  Timer {
    id: justWoke
    interval: 5000
  }

  Timer {
    id: resting
    interval: 5000
    onTriggered: finger.start()
  }

  // ---------------------------------------------------------------- who goes by the lock

  // A command told each time <value> changes, one at a time.
  component Told: Process {
    required property bool value
    required property var words
    property bool said: false

    function tell() {
      if (running) return
      said = value
      command = words.concat([said ? "true" : "false"])
      running = true
    }

    onValueChanged: tell()
    onExited: if (said !== value) tell()
  }

  // logind's LockedHint, which other programs read. A logind started again knows
  // nothing of it, and nova-sessiond writes this file as one comes.
  Commons.WatchedFile {
    path: service.secure && Commons.Wake.watching ? Commons.Wake.folder + "/logind" : ""
    onLoaded: hint.tell()
  }
  Told {
    id: hint
    value: service.secure
    words: ["busctl", "--system", "call", "org.freedesktop.login1", "/org/freedesktop/login1/session/auto",
      "org.freedesktop.login1.Session", "SetLockedHint", "b"]
  }

  // Drives plugged in mount only in an open session.
  Told {
    value: service.sessionOpen
    words: ["sh", "-c", "if $1; then exec nova-automount on; else exec nova-automount off; fi", "sh"]
    Component.onCompleted: tell()
  }

  Process {
    running: true
    command: ["sh", "-c", "getent passwd \"$(id -u)\""]
    stdout: StdioCollector {
      onStreamFinished: {
        const fields = text.trim().split(":")
        service.person = (fields[4] || "").split(",")[0].trim() || fields[0]
      }
    }
  }

  // The lock screen as it looks, until a key or a click.
  LazyLoader {
    active: service.previewing

    PanelWindow {
      contentItem { x: Commons.Style.nudge; y: Commons.Style.nudge }
      color: "black"
      anchors { top: true; right: true; bottom: true; left: true }
      exclusionMode: ExclusionMode.Ignore
      WlrLayershell.namespace: "nova-lock-preview"
      WlrLayershell.layer: WlrLayer.Overlay
      WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive

      LockView {
        anchors.fill: parent
        backdrop: service.backdrop
        name: service.person
        twentyFour: service.twentyFour
        takesInput: false
      }

      MouseArea {
        anchors.fill: parent
        acceptedButtons: Qt.AllButtons
        focus: true
        onClicked: service.previewing = false
        Keys.onPressed: service.previewing = false
      }
    }
  }

  IpcHandler {
    target: "lock"

    function lock(): string { return service.lock() ? "ok" : "failed" }
    // What nova-sessiond's helpers call before a sleep.
    function now(): string { return service.lockForSleep() ? "ok" : "failed" }

    function state(): string {
      return service.secure ? "secure" : service.sessionOpen ? "unlocked" : "starting"
    }

    function status(): string {
      return JSON.stringify({
        locked: service.locked,
        secure: service.secure,
        open: service.sessionOpen,
        requested: service.locked,
        coveredScreens: service.coveredScreens(),
        fingerprint: finger.listening
      })
    }

    // Something other than a key lit the screens (the lid opened).
    function wake(): string {
      service.stir()
      return "ok"
    }

    function preview(): string {
      service.previewing = !service.locked
      return "ok"
    }

    function hidePreview(): string {
      service.previewing = false
      return "ok"
    }
  }
}
