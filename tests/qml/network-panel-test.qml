// platform: wayland
// stub: bin/nmcli ../network-stubs/nmcli
// stub: bin/nova-launch-browser record
// stub: bin/nova-notification-send record
import QtQuick
import QtTest
import Quickshell
import Quickshell.Io
import Quickshell.Networking
import "lib"
import "plugins/panels/network"
import qs.Commons as Commons

// The network menu, the real Panel.qml on a made-up bar, with made-up networks
// for NetworkManager's and key presses and clicks (QtTest's) to its window:
// what it lists and that its rows stay put, joining with a wrong password and
// a right one, a school's network, a hidden one, VPNs, and the states with
// nothing to list. A picture of each goes to CI's artifacts.
ShellRoot {
  id: test

  // ---- what is made up -------------------------------------------------------

  // What was asked of the networks, in order.
  property var asked: []
  function note(what) { asked.push(what) }

  component FakeNetwork: QtObject {
    property string name: ""
    property bool connected: state === ConnectionState.Connected
    property bool known: false
    property int state: ConnectionState.Disconnected
    readonly property bool stateChanging: state === ConnectionState.Connecting || state === ConnectionState.Disconnecting
    property real signalStrength: 0.5
    property int security: WifiSecurityType.Wpa2Psk
    property var nmSettings: []
    property var log: null
    signal connectionFailed(int reason)
    function connect() { begin("connect") }
    function connectWithPsk(psk) { begin("connect with " + psk) }
    function begin(how) {
      log(how + " " + name)
      known = true
      state = ConnectionState.Connecting
    }
    function disconnect() {
      log("disconnect " + name)
      state = ConnectionState.Disconnected
    }
    function forget() {
      log("forget " + name)
      state = ConnectionState.Disconnected
      known = false
    }
  }

  FakeNetwork { id: home; log: test.note; name: "Home"; known: true; state: ConnectionState.Connected; signalStrength: 0.72 }
  FakeNetwork { id: phone; log: test.note; name: "Ana's phone"; known: true; signalStrength: 0.55 }
  FakeNetwork { id: school; log: test.note; name: "eduroam"; signalStrength: 0.65; security: WifiSecurityType.Wpa2Eap }
  FakeNetwork { id: cafe; log: test.note; name: "Café Centrale"; signalStrength: 0.45; security: WifiSecurityType.Open }
  FakeNetwork { id: next; log: test.note; name: "A neighbour with a very long name for a network"; signalStrength: 0.35 }
  FakeNetwork { id: far; log: test.note; name: "Vodafone-4471"; signalStrength: 0.1; security: WifiSecurityType.Sae }
  FakeNetwork { id: late; log: test.note; name: "Just found"; signalStrength: 0.95 }

  Component { id: neighbour; FakeNetwork { log: test.note; signalStrength: 0.3 } }

  QtObject {
    id: radio
    property string name: "wlan0"
    property int type: DeviceType.Wifi
    property bool connected: home.connected || phone.connected
    property bool scannerEnabled: false
    property var networks: ({ values: [home, phone, school, cafe, next, far] })
  }

  QtObject {
    id: cable
    property string name: "enp1s0"
    property int type: DeviceType.Wired
    property bool connected: false
  }

  QtObject {
    id: manager
    property int backend: NetworkBackendType.NetworkManager
    property var devices: ({ values: [radio, cable] })
    property int connectivity: NetworkConnectivity.Full
    property bool canCheckConnectivity: true
    property int checks: 0
    function checkConnectivity() { checks++ }
    property bool wifiEnabled: true
    property bool wifiHardwareEnabled: true
  }

  property QtObject fakeBar: QtObject {
    readonly property int thickness: 30
    readonly property string fontFamily: "monospace"
    readonly property color foreground: "white"
    readonly property color background: "black"
    readonly property color textColour: "white"
    readonly property color urgent: "red"
    readonly property bool textFades: false
    readonly property bool peek: false
    property var popup: null
    property var buttons: []
    property QtObject tip: QtObject {
      function ask(button, text) {}
      function withdraw(button) {}
    }
    property QtObject shell: QtObject {
      function serviceFor(id) { return null }
    }
    function listButton(button, on) {}
    function claimPopup(key, open) { popup = open ? key : null }
    function inWindow(item, window) { return false }
    function nextPanel(owner, step) { return false }
    function run(command) {}
  }

  property Item stage: Item {}
  property Panel panel: Panel { parent: test.stage; bar: test.fakeBar; networking: manager }

  // ---- what it looks at ------------------------------------------------------

  function check(what, got, want) {
    const same = JSON.stringify(got) === JSON.stringify(want)
    console.log((same ? "ok   " : "FAIL ") + what + (same ? "" : ": got " + JSON.stringify(got) + ", want " + JSON.stringify(want)))
  }

  property var card: null
  function findCard() { card = Array.from(panel.data).find(child => child.keys !== undefined && child.host !== undefined) }

  // Every shown item under <item> for which <wanted> holds.
  function all(wanted, item) {
    let found = []
    for (const child of (item || card.contentItem).children) {
      if (!child.visible) continue
      if (wanted(child)) found.push(child)
      found = found.concat(all(wanted, child))
    }
    return found
  }

  function rows() { return all(item => item.place !== undefined && item.title !== undefined) }
  function row(title) { return rows().find(one => one.title === title) || null }
  function titles() { return rows().map(one => one.title) }
  function says(text) { return all(item => item.text === text).length > 0 }
  function field(words) { return all(item => item.placeholderText === words)[0] || null }

  // QtTest's presses and clicks, to the menu's window.
  TestCase {
    id: input
    name: "input"
    when: false
  }

  function press(...keys) { for (const key of keys) input.keyClick(key) }
  function type(text) { for (const letter of text) input.keyClick(letter) }
  function click(item, x) { input.mouseClick(item, x === undefined ? item.width / 2 : x, Math.min(16, item.height / 2)) }
  function choose(title) { click(row(title)) }
  // The pointer onto <item>: the first event only says where it is.
  function point(item, y) {
    input.mouseMove(item, 100, y)
    input.mouseMove(item, 104, y)
  }
  // And off the menu.
  function away() { input.mouseMove(card.contentItem, 1200, 700) }

  Waiter { id: waiter; seconds: 10 }

  function when(ready, what, then) { waiter.when(ready, what, then) }

  // A picture of the screen, once the card has settled.
  Process {
    id: camera
    property var then: null
    onExited: then()
  }

  function picture(name, then) {
    when(() => card.visible && !shaking(), "the menu is drawn", () => {
      camera.then = then
      camera.command = ["sh", "-c", "mkdir -p /tmp/nova-shots/panels-network; sleep 0.3; grim \"/tmp/nova-shots/panels-network/$1.png\" || true", "sh", "network-" + name]
      camera.running = true
    })
  }

  function shaking() { return all(item => item.refuse !== undefined && item._off !== 0).length > 0 }

  FileView {
    id: calls
    path: Quickshell.env("HOME") + "/stub-calls"
    blockAllReads: true
    printErrors: false
  }

  // ---- what happens ----------------------------------------------------------

  // One after the other, each handed what goes on to the next.
  property var steps: [opens, stays, comesBack, many, wrong, givesUp, two, closesEarly, unknown, byItself, silent, moves, hidden, asksForServer, vpn, vpnSecrets, vpnFails, names, portal, wired, off, blocked, gone, light, large]
  function go() {
    const step = steps.shift()
    if (step) return step()
    console.log("DONE")
    Qt.quit()
  }

  Component.onCompleted: Qt.callLater(() => {
    findCard()
    go()
  })

  readonly property var first: ["Home", "Ana's phone", "Lab: second floor", "University", "eduroam", "Café Centrale", next.name, "Vodafone-4471", "Other Network…"]

  function opens() {
    check("shut, the radio does not look around", radio.scannerEnabled, false)
    panel.open()
    input.parent = card.contentItem
    when(() => titles().length === first.length, "the rows are there", () => {
      check("the user's own networks, the VPNs, the others, a hidden one", titles(), first)
      check("the radio looks around while it is open", radio.scannerEnabled, true)
      check("and NetworkManager is asked for a sign-in page", manager.checks, 1)
      check("what each says", rows().map(one => one.status), ["Connected", "", "", "", "", "", "", "", ""])
      check("a lock on what wants a password", rows().filter(one => one.mark !== "").map(one => one.title), ["Home", "Ana's phone", "eduroam", next.name, "Vodafone-4471"])
      picture("open", go)
    })
  }

  // The pointer on the list: a scan moves no row from under it.
  function stays() {
    const at = row("Café Centrale").mapToItem(null, 0, 0).y
    point(row("Café Centrale"), 10)
    const bars = row("Ana's phone").icon
    phone.signalStrength = 0.61
    next.signalStrength = 0.99
    radio.networks = { values: [home, phone, late, cafe, next, far] }
    when(() => row("Just found") !== null, "a network is found", () => {
      check("no row moved", row("Café Centrale").mapToItem(null, 0, 0).y, at)
      check("one gone keeps its place, faint, one found goes last", [titles().indexOf("eduroam"), row("eduroam").faint, row("eduroam").status, titles().indexOf("Other Network…"), titles().indexOf("Just found")], [4, true, "Out of reach", 8, 9])
      check("bars at an edge do not flicker", row("Ana's phone").icon, bars)
      picture("held", go)
    })
  }

  function comesBack() {
    away()
    radio.networks = { values: [home, phone, school, cafe, next, far] }
    panel.close()
    when(() => !card.visible, "the menu closes", () => {
      check("shut, the radio is let be", radio.scannerEnabled, false)
      panel.open()
      when(() => titles()[4] === next.name, "opened again, the rows are in order", go)
    })
  }

  // More rows than there is room for. The keys scroll the menu, past a pointer
  // that stands still; the pointer does not.
  function many() {
    const few = radio.networks
    const street = Array.from({ length: 20 }, (_, i) => neighbour.createObject(test, { name: "Flat " + (i + 10) }))
    const last = () => rows()[rows().length - 1]
    radio.networks = { values: few.values.concat(street) }
    when(() => titles().length === first.length + 20, "a street's networks", () => {
      const view = all(item => item.contentY !== undefined)[0]
      const top = one => one.mapToItem(view, 0, 0).y
      const edge = rows().find(one => top(one) < view.height - 4 && top(one) + one.height > view.height - 8)
      point(edge, 2)
      check("the pointer lights the row at the edge, and nothing moves", [edge.lit, view.contentY], [true, 0])
      for (let i = 0; i < 30; i++) press(Qt.Key_Down)
      when(() => top(last()) + last().height <= view.height, "the keys go down to the last row", () => {
        check("with the pointer left behind", [view.contentY > 0, last().lit], [true, true])
        picture("many", () => {
          away()
          panel.close()
          radio.networks = few
          panel.open()
          when(() => titles().length === first.length, "they are gone again", go)
        })
      })
    })
  }

  // A wrong password says so and is typed again at once.
  function wrong() {
    asked = []
    choose(next.name)
    when(() => field("Password")?.activeFocus === true, "a password is asked for", () => {
      type("short")
      press(Qt.Key_Return)
      check("one that cannot be is not tried", [row(next.name).status, asked], ["At least 8 characters", []])
      type("not the one")
      press(Qt.Key_Return)
      check("it is tried, and its row says so", [asked, row(next.name).status], [["connect with not the one " + next.name], "Connecting…"])
      next.state = ConnectionState.Disconnected
      next.connectionFailed(ConnectionFailReason.WifiAuthTimeout)
      when(() => row(next.name).failed, "the row says it failed", () => {
        check("as a wrong password", row(next.name).status, "Wrong password")
        check("the field is there to type it over", [field("Password").activeFocus, field("Password").selectedText.length], [true, 11])
        picture("wrong-password", () => {
          // Pasted, with the end of its line.
          field("Password").text = "the right one\n"
          press(Qt.Key_Return)
          check("tried at once", asked[1], "connect with the right one " + next.name)
          // The try before it ends only now.
          next.state = ConnectionState.Disconnected
          next.connectionFailed(ConnectionFailReason.WifiAuthTimeout)
          next.state = ConnectionState.Connecting
          check("and not taken for the one before", [row(next.name).status, row(next.name).failed], ["Connecting…", false])
          next.state = ConnectionState.Connected
          home.state = ConnectionState.Disconnected
          when(() => row(next.name).status === "Connected" && field("Password") === null, "it is joined, and the prompt gone", go)
        })
      })
    })
  }

  // Given up, a network never joined is not remembered.
  function givesUp() {
    asked = []
    choose("Vodafone-4471")
    when(() => field("Password")?.activeFocus === true, "a password is asked for again", () => {
      type("wrong")
      press(Qt.Key_Return)
      far.state = ConnectionState.Disconnected
      far.connectionFailed(ConnectionFailReason.NoSecrets)
      check("tried once", asked, ["connect with wrong Vodafone-4471"])
      press(Qt.Key_Escape)
      when(() => field("Password") === null, "Escape puts the prompt away", () => {
        check("and its room with it", row("Vodafone-4471").height, row("Café Centrale").height)
        check("and forgets it, the menu still open", [asked[1], far.known, panel.opened], ["forget Vodafone-4471", false, true])
        go()
      })
    })
  }

  // One network fails, or is joined, while the password of another is typed:
  // the rest of it is not to land in the field of the first.
  function two() {
    choose("Home")
    choose("Vodafone-4471")
    when(() => field("Password")?.activeFocus === true, "one password is typed while another network is joined", () => {
      press(Qt.Key_Escape)
      check("put away, the join goes on", row("Home").status, "Connecting…")
      choose("Vodafone-4471")
      when(() => field("Password")?.activeFocus === true, "typed again", () => {
        type("half of")
        home.state = ConnectionState.Disconnected
        home.connectionFailed(ConnectionFailReason.NoSecrets)
        when(() => row("Home").failed, "the other one fails", () => {
          check("the field stays, with what was typed", [row("Vodafone-4471").open, row("Home").open, field("Password").text, field("Password").activeFocus], [true, false, "half of", true])
          choose("Ana's phone")
          choose("Vodafone-4471")
          when(() => field("Password")?.activeFocus === true, "and again", () => {
            type("half of")
            phone.state = ConnectionState.Connected
            when(() => row("Ana's phone").status === "Connected", "the other one is joined", () => {
              check("the field stays as well", [row("Vodafone-4471").open, field("Password")?.text], [true, "half of"])
              choose("Home")
              choose("University")
              when(() => row("University").open && field("Password")?.activeFocus === true, "a VPN's password is typed", () => {
                type("half of")
                home.state = ConnectionState.Disconnected
                home.connectionFailed(ConnectionFailReason.NoSecrets)
                when(() => row("Home").failed, "a network fails", () => {
                  check("the VPN's field stays", [row("University").open, field("Password")?.text], [true, "half of"])
                  press(Qt.Key_Escape)
                  phone.state = ConnectionState.Disconnected
                  when(() => !row("University").open, "it is put away", go)
                })
              })
            })
          })
        })
      })
    })
  }

  // A new network is in reach only as long as the radio looks around.
  function closesEarly() {
    choose("Café Centrale")
    panel.close()
    check("shut while it joins, the radio looks on", radio.scannerEnabled, true)
    cafe.state = ConnectionState.Connected
    when(() => !radio.scannerEnabled, "joined, it is let be", () => {
      cafe.disconnect()
      cafe.known = false
      panel.open()
      when(() => row("Café Centrale") !== null, "the menu is back", go)
    })
  }

  // One that no password would join says so, and asks for none.
  function unknown() {
    asked = []
    cafe.security = WifiSecurityType.Leap
    choose("Café Centrale")
    when(() => row("Café Centrale").status === "Not supported", "a network of a kind it cannot join says so", () => {
      check("and nothing is asked", [field("Password"), asked], [null, []])
      cafe.security = WifiSecurityType.Open
      go()
    })
  }

  function byItself() {
    phone.state = ConnectionState.Connecting
    when(() => row("Ana's phone").status === "Connecting…", "one NetworkManager joins by itself says so", () => {
      phone.state = ConnectionState.Disconnected
      when(() => row("Ana's phone").status === "", "and no more once it is over", go)
    })
  }

  // NetworkManager gives no reason where no address was given.
  function silent() {
    choose("Ana's phone")
    when(() => row("Ana's phone").status === "Connecting…", "a phone's network connects", () => {
      phone.state = ConnectionState.Disconnected
      when(() => row("Ana's phone").status === "Failed to connect", "a failure without a word is one", () => {
        check("a known network is kept", phone.known, true)
        go()
      })
    })
  }

  // The keys: down to a row and onto its button, which forgets.
  function moves() {
    asked = []
    away()
    panel.close()
    panel.open()
    when(() => titles()[0] === next.name, "the one connected is first", () => {
      press(Qt.Key_Down)
      when(() => row(next.name).lit, "the first key lights the first row", () => {
        press(Qt.Key_Down, Qt.Key_Right, Qt.Key_Return)
        when(() => !home.known, "the button forgets", () => {
          check("that one alone", asked, ["forget Home"])
          home.known = true
          press(Qt.Key_Up, Qt.Key_Up)
          check("up from the first row is Wi-Fi's switch", all(item => item.checked !== undefined && item.hasCursor === true).length, 1)
          press(Qt.Key_Return)
          check("which turns it off", manager.wifiEnabled, false)
          press(Qt.Key_W)
          check("and w on again", manager.wifiEnabled, true)
          when(() => row("Other Network…") !== null, "the networks are back", go)
        })
      })
    })
  }

  function hidden() {
    choose("Other Network…")
    when(() => field("Network name")?.activeFocus === true, "a hidden network's name is asked for", () => {
      type("attic")
      press(Qt.Key_Return)
      check("Return goes on to the password", field("Password, if it has one").activeFocus, true)
      picture("hidden", () => {
        type("short")
        press(Qt.Key_Return)
        check("a password that cannot be is not tried, and is there to type over", [row("Other Network…").status, field("Password, if it has one").selectedText.length], ["At least 8 characters", 5])
        type("not the one")
        press(Qt.Key_Return)
        check("one that can is", row("Other Network…").status, "Connecting…")
        panel.close()
        when(() => {
          calls.reload()
          return calls.text().includes("-- Could not join attic Wrong password.")
        }, "failed with the menu shut, a notification says which network and why", () => {
          panel.open()
          when(() => row("eduroam") !== null, "the menu is back", go)
        })
      })
    })
  }

  // A username with no domain: the server's is asked for, and joining without
  // the check offered.
  function asksForServer() {
    choose("eduroam")
    when(() => field("Username, such as name@school.edu")?.activeFocus === true, "a school's network asks who it is", () => {
      type("ana")
      press(Qt.Key_Return)
      type("secret")
      press(Qt.Key_Return)
      when(() => field("Server's domain, such as school.edu")?.activeFocus === true, "and what its server is called", () => {
        check("or to join without the check", says("Join Without Checking"), true)
        type("radius")
        press(Qt.Key_Return)
        check("one that is none is said to be", [field("Server's domain, such as school.edu").selectedText, all(item => /has a dot in it/.test(item.text)).length], ["radius", 1])
        radio.networks = { values: [home, phone, cafe, next, far] }
        when(() => row("eduroam").faint, "the network drops out of reach", () => {
          check("and what was typed stays", field("Username, such as name@school.edu")?.text, "ana")
          radio.networks = { values: [home, phone, school, cafe, next, far] }
          // As join-enterprise makes a profile for the attempt, and takes it away.
          school.nmSettings = [{ read: () => ({ "802-1x": { identity: "anonymous" } }) }]
          const during = field("Username, such as name@school.edu")?.text
          school.nmSettings = []
          check("also while the join has a profile, and after it", [during, field("Username, such as name@school.edu")?.text], ["ana", "ana"])
          picture("school", () => {
            press(Qt.Key_Escape)
            when(() => field("Password") === null, "and is put away", go)
          })
        })
      })
    })
  }

  function vpn() {
    choose("University")
    when(() => field("Password")?.activeFocus === true, "a VPN's password is asked for", () => {
      type("no")
      press(Qt.Key_Return)
      when(() => row("University").status === "Wrong password", "a wrong one is", () => {
        check("the field is there to type it over", field("Password").selectedText.length, 2)
        type("right")
        press(Qt.Key_Return)
        when(() => row("University").status === "Connected", "the VPN is on", () => {
          calls.reload()
          check("its password on no command line", [calls.text().includes("connection up uuid u-uni passwd-file /dev/stdin"), calls.text().includes("right")], [true, false])
          stuck.setText("yes")
          choose("University")
          when(() => row("University").failed, "one that does not turn off", () => {
            check("says that, and not that it did not connect", row("University").status, "Could not disconnect")
            stuck.setText("no")
            choose("University")
            when(() => row("University").status === "", "and off again", go)
          })
        })
      })
    })
  }

  component Word: FileView {
    blockWrites: true
    printErrors: false
  }
  Word { id: stuck; path: Quickshell.env("HOME") + "/vpn-stuck" }
  Word { id: key; path: Quickshell.env("HOME") + "/vpn-key" }

  // Two secrets one after the other, the second given up, and another VPN
  // clicked meanwhile.
  function vpnSecrets() {
    key.setText("yes")
    choose("University")
    when(() => field("Certificate password")?.activeFocus === true, "a certificate's password is asked for as that", () => {
      type("key")
      press(Qt.Key_Return)
      when(() => field("Password") !== null, "and then the other one", () => {
        check("from the start", [field("Password").text, field("Password").activeFocus, row("University").failed], ["", true, false])
        type("slow")
        press(Qt.Key_Return)
        choose("Lab: second floor")
        check("another VPN waits for its turn", [row("University").status, row("Lab: second floor").status], ["Connecting…", "Waiting…"])
        press(Qt.Key_Escape)
        when(() => row("Lab: second floor").failed, "the first given up, it has it", () => {
          check("and the first is off, with nothing wrong", [row("University").status, field("Password")], ["", null])
          go()
        })
      })
    })
  }

  function vpnFails() {
    choose("Lab: second floor")
    when(() => row("Lab: second floor").failed, "a VPN does not connect", () => {
      check("and says why", [row("Lab: second floor").status, row("Lab: second floor").detail], ["Could not connect", "The connection attempt timed out."])
      picture("vpn", go)
    })
  }

  // Names come off the air: a row is a row whatever is in its name, and begins
  // where the others do.
  readonly property var strange: ["Free\nWi-Fi\r\n\tConnected", "<b>Bold</b> &amp; <img src=x>", "\u202eemoh ruoY", "בית קפה השכונה", "مقهى المدينة",
    "🏠 Home 👨‍👩‍👧 🦄", "\ufffd\ufffd\u0001\ufffd\u007f\ufffd", "W".repeat(32)]

  function names() {
    const few = radio.networks
    panel.close()
    radio.networks = { values: [next].concat(strange.map(name => neighbour.createObject(test, { name: name }))) }
    panel.open()
    when(() => strange.every(name => titles().includes(name)), "networks with names of all kinds", () => {
      const said = all(item => item.effectiveHorizontalAlignment !== undefined)
      check("each is as tall as the next", new Set(rows().map(one => one.height)).size, 1)
      check("with no line break, nor a mark that turns words round", said.filter(item => /[\n\r\t\u0001\u007f\u202e]/.test(item.text)).length, 0)
      check("markup is shown as it is", says("<b>Bold</b> &amp; <img src=x>"), true)
      check("and none begins at the other end", said.filter(item => item.effectiveHorizontalAlignment === Text.AlignRight).length, 0)
      picture("names", () => {
        panel.close()
        radio.networks = few
        panel.open()
        when(() => row("eduroam") !== null, "they are gone", go)
      })
    })
  }

  // Its row says so and takes the click, and nothing moves for it.
  function portal() {
    const before = titles()
    manager.connectivity = NetworkConnectivity.Portal
    when(() => row(next.name).status === "Sign in required", "a network that wants a sign-in says so", () => {
      check("the rows stay as they were", titles(), before)
      picture("portal", () => {
        choose(next.name)
        when(() => !panel.opened, "a click on it opens the page", () => {
          check("and does not leave the network", next.connected, true)
          calls.reload()
          check("the sign-in page", calls.text().includes("nova-launch-browser http://networkcheck.kde.org/"), true)
          manager.connectivity = NetworkConnectivity.Full
          panel.open()
          when(() => row(next.name) !== null, "the menu is back", go)
        })
      })
    })
  }

  function header() { return all(item => item.note !== undefined && item.title !== undefined && item.glyph !== undefined)[0] }

  function wired() {
    cable.connected = true
    when(() => header().note === "Using Ethernet", "a cable is what it is on", go)
  }

  function off() {
    cable.connected = false
    manager.wifiEnabled = false
    when(() => says("Turn on Wi-Fi to see the networks around you."), "off, it says what to do", () => {
      check("the VPNs stay", titles(), ["Lab: second floor", "University"])
      picture("off", go)
    })
  }

  function blocked() {
    manager.wifiHardwareEnabled = false
    when(() => says("Wi-Fi is turned off by a switch or a key on this computer."), "held off by the computer, it says so", () => {
      check("with no switch that would do nothing", all(item => item.checked !== undefined && item.pressable === true).length, 0)
      go()
    })
  }

  Word { id: stopped; path: Quickshell.env("HOME") + "/nm-off" }
  function saysHowToStart() { return all(item => String(item.text).includes("systemctl enable --now NetworkManager")).length === 1 }

  function gone() {
    stopped.setText("yes")
    manager.devices = { values: [] }
    panel.close()
    panel.open()
    when(saysHowToStart, "NetworkManager stopped since, it says how to start it", () => {
      check("and not that there is no network", header().note, "Not available")
      manager.backend = NetworkBackendType.None
      none()
    })
  }

  function none() {
    when(() => header().title === "Network", "with no NetworkManager", () => {
      check("it says how to start it", saysHowToStart(), true)
      check("and lists nothing", titles(), [])
      picture("none", () => {
        press(Qt.Key_Escape)
        check("Escape closes the menu", [panel.opened, fakeBar.popup], [false, null])
        go()
      })
    })
  }

  // ---- how it looks, in a light theme and with text twice the size -----------

  FileView {
    id: latte
    path: Quickshell.env("TEST_PLUGINS") + "/../../themes/catppuccin-latte/colors.toml"
    blockLoading: true
  }

  // Words cut with no ellipsis, or over others.
  function crossed() {
    const wrong = []
    const words = all(item => item.truncated !== undefined && String(item.text).trim() !== "").map(item => {
      const at = item.mapToItem(card.contentItem, 0, 0)
      return { text: item.text, x: at.x, y: at.y, width: Math.min(item.contentWidth, item.width), height: item.height, lost: !item.truncated && item.contentWidth > item.width + 1 }
    })
    words.forEach((a, i) => {
      if (a.lost) wrong.push(a.text + " is cut")
      for (const b of words.slice(i + 1)) {
        if (a.x + a.width > b.x + 1 && b.x + b.width > a.x + 1 && a.y + a.height > b.y + 2 && b.y + b.height > a.y + 2) wrong.push(a.text + " is over " + b.text)
      }
    })
    return wrong
  }

  // The states with the most in them: a wrong password, and a school's form.
  function looks(name, then) {
    stopped.setText("no")
    manager.backend = NetworkBackendType.NetworkManager
    manager.devices = { values: [radio, cable] }
    manager.wifiEnabled = manager.wifiHardwareEnabled = true
    radio.networks = { values: [next, home, school, far] }
    panel.open()
    when(() => row("eduroam") !== null && row("University") !== null, "the rows are there, " + name, () => {
      picture(name, () => {
        choose("eduroam")
        when(() => field("Username, such as name@school.edu")?.activeFocus === true, "a form, " + name, () => {
          type("ana")
          press(Qt.Key_Return)
          type("secret")
          press(Qt.Key_Return)
          when(() => says("Join Without Checking"), "with all its fields, " + name, () => {
            picture(name + "-school", () => {
              check("no words are cut or over others", crossed(), [])
              panel.close()
              panel.open()
              when(() => field("Password") === null && row("Home") !== null, "opened again, " + name, () => {
                choose("Home")
                home.state = ConnectionState.Disconnected
                home.connectionFailed(ConnectionFailReason.NoSecrets)
                when(() => field("Password")?.activeFocus === true && row("Home").failed, "a failure, " + name, () => {
                  picture(name + "-failed", () => {
                    check("nor there", crossed(), [])
                    panel.close()
                    then()
                  })
                })
              })
            })
          })
        })
      })
    })
  }

  function light() {
    Commons.Color.loadColors(latte.text())
    looks("light", go)
  }

  function large() {
    Commons.Color.shellValues = Object.assign({}, Commons.Color.shellValues, { "font.base-size": "24" })
    looks("large", go)
  }
}
