// stub: bin/nova-update-check answers
// stub: bin/nova-update-run answers
// stub: bin/nova-firmware-job answers
// stub: bin/nova-doctor answers
// stub: bin/nova-privacy answers
// stub: bin/nova-network-status answers
// stub: bin/nova-dns answers
// stub: bin/nova-locale nova-locale
// stub: bin/nova-time nova-time
// stub: bin/fprintd-list answers
// stub: bin/busctl answers
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Networking
import qs.Commons
import qs.Commons as Commons
import "lib"
import "plugins/settings" as Settings

// The pages and sheets that no picture of the session shows, as it has no
// updates, no fingerprint reader and no Wi-Fi: at Settings' own width, at its
// narrowest, and with text twice as big on a small screen, no word is cut off
// and none stands out of the page. Two pictures of each go beside the
// installed tree, in nova-shots/settings-system, which CI keeps: dark, and
// light with the big text.
ShellRoot {
  id: root

  readonly property string shots: Quickshell.env("TEST_PLUGINS") + "/../../../../../../nova-shots/settings-system"
  property int at: -1
  property bool big: false

  // What the commands answer.
  readonly property var answers: ({
    "nova-network-status": "iface\twlp1s0\ntype\twifi\nip\t192.0.2.20\ngateway\t192.0.2.1\ndns\t9.9.9.9 2620:fe::fe\n",
    "nova-dns": "Custom\n",
    "fprintd-list": " - #0: right-index-finger\n - #1: left-thumb\n",
    "busctl": "i 8\n",
    "nova-privacy.--json": JSON.stringify(listing)
  })

  readonly property var updates: ({
    checked: Date.now() / 1000 - 300, download: 482000000, restart: true, error: null,
    news: [{ title: "linux-firmware is split into a package for each maker", url: "https://archlinux.org/news/", date: "2026-12-30" }],
    updates: [
      { name: "nova", old: "2.0.0-1", new: "2.0.1-1", size: 21000000, kind: "nova" },
      { name: "firefox", old: "145.0-1", new: "146.0-1", size: 70000000, kind: "app" },
      { name: "Spotify", old: "", new: "", size: 0, kind: "flatpak" },
      { name: "linux-cachyos", old: "7.0.1-1", new: "7.0.2-1", size: 200000000, kind: "system" },
      { name: "mesa", old: "1:26.3.1-1", new: "1:26.3.2-1", size: 91000000, kind: "system" },
      { name: "qt6-base", old: "6.12.0-1", new: "6.12.0-2", size: 60000000, kind: "system" },
      { name: "visual-studio-code-bin", old: "1.107.0-1", new: "1.108.1-1", size: 0, kind: "aur" }
    ]
  })
  readonly property var bios: ({ id: "a1", name: "System Firmware", current: "1.59", version: "1.60", summary: "Keeps the fan quiet while the computer charges", needsReboot: true, status: "available", progress: 0 })

  function press(under, text) { test.button(under, text).clicked() }

  readonly property var scenes: [
    { name: "updates", view: updatesView, show: view => { view.take(JSON.stringify(updates)); view.versions = true } },
    { name: "up-to-date", view: updatesView, show: view => view.take(JSON.stringify({ checked: updates.checked, updates: [], news: [], error: null })) },
    { name: "updating", view: updatesView, show: view => view.hear('{"phase":"install","percent":62,"text":"Installing 4 of 6: linux-cachyos"}') },
    { name: "update-failed", view: updatesView, show: view => {
      view.hear('{"phase":"download","percent":10,"text":"Downloading"}')
      view.hear(JSON.stringify({ phase: "failed", percent: 62, text: "The new version of a package could not be installed.", detail: "error: failed to commit transaction (conflicting files)\nmesa: /usr/lib/libEGL_mesa.so.0 exists in filesystem", back: "To go back: restart, open Snapshots in the boot menu and choose number 41.", restart: false, pacnew: [] }))
    } },
    { name: "updated", view: updatesView, show: view => view.hear('{"phase":"done","percent":100,"text":"6 packages updated. Restart to finish.","detail":"","back":"","restart":true,"pacnew":["/etc/pacman.conf.pacnew"]}') },
    { name: "firmware-question", view: firmwareView, show: view => { view.take(JSON.stringify({ checked: true, devices: [bios] })); view.asking = bios } },
    { name: "firmware-installing", view: firmwareView, show: view => view.take(JSON.stringify({ checked: true, running: true, devices: [Object.assign({}, bios, { status: "installing", progress: 40 })] })) },
    { name: "doctor", view: doctorView, show: view => view.take(JSON.stringify({ problems: [
      { id: "portal", title: "Screen sharing does not work", detail: "xdg-desktop-portal-hyprland is not installed.", fix: ["true"] },
      { id: "graphics", title: "The graphics card is not used", detail: "Windows are drawn by the processor. CachyOS's hardware tool can install the driver.", fix: null }] })) },
    { name: "privacy", view: privacyView, ready: view => view.listing.apps, show: view => {
      view.using = { camera: [{ key: "firefox", name: "Firefox", icon: "" }], microphone: [{ key: "firefox", name: "Firefox", icon: "" }], screen: [] }
      view.recent = [{ kind: "screen", key: "obs", name: "OBS Studio", icon: "", until: Date.now() / 1000 - 1500 }]
    } },
    { name: "privacy-app", view: privacyView, ready: view => view.listing.apps, show: view => { view.chosen = "com.discordapp.Discord" } },
    { name: "wifi", view: wifiView, ready: view => test.row(view, "DNS") !== null, show: view => {} },
    { name: "wifi-password", view: wifiView, show: view => { view.askingSsid = view.failedSsid = "Corner Café"; view.failure = "Wrong password" } },
    { name: "bluetooth", view: bluetoothView, show: view => { Commons.BluetoothPower.asked = true } },
    { name: "dns", view: networkView, ready: view => view.provider !== "" && view.there, show: view => test.all(view, item => item.options !== undefined && typeof item.changed === "function")[0].changed("Custom") },
    { name: "notifications", view: notificationsView, show: view => {} },
    { name: "language", view: regionView, show: view => {} },
    { name: "language-choice", view: regionView, ready: view => view.listRead, show: view => press(test.row(view, "Language for apps"), "Change…") },
    { name: "time", view: timeView, show: view => {} },
    { name: "time-by-hand", view: timeView, show: view => press(view, "Set…") },
    { name: "password", view: passwordView, show: view => { view.sheet.open(); view.sheet.error = "The current password is not right." } },
    { name: "fingerprints", view: fingerprintView, ready: view => view.enrolled.length === 2, show: view => {} },
    { name: "fingerprint-choice", view: fingerView, show: view => view.sheet.open() },
    { name: "fingerprint-touch", view: fingerView, show: view => {
      view.sheet.open()
      view.sheet.enrolling = true
      for (let i = 0; i < 5; i++) view.sheet.hear("Enroll result: enroll-stage-passed")
    } },
    { name: "fingerprint-added", view: fingerView, show: view => {
      view.sheet.open()
      view.sheet.enrolling = true
      view.sheet.hear("Enroll result: enroll-completed")
    } }
  ]

  readonly property var listing: ({
    store: true,
    apps: [
      { id: "com.discordapp.Discord", flatpak: true, direct: { network: true, files: false, devices: true, sound: true }, permissions: { notifications: "yes", background: "yes", screenshot: "ask" } },
      { id: "org.gnome.Maps", flatpak: true, direct: { network: true }, permissions: { location: "yes" } },
      { id: "org.gnome.Snapshot", flatpak: true, direct: {}, permissions: { camera: "yes", microphone: "no" } },
      { id: "org.kde.krita", flatpak: false, direct: {}, permissions: { wallpaper: "yes" } }],
    location: { service: true, weather: "", nightlight: "Zurich" }
  })

  PageTest { id: test }

  component Network: QtObject {
    property string name
    property bool connected: false
    property bool known: false
    property bool stateChanging: false
    property real signalStrength: 0.9
    property int security: WifiSecurityType.Wpa2Psk
    signal connectionFailed(int reason)
  }
  QtObject {
    id: radio
    property string name: "wlp1s0"
    property int type: DeviceType.Wifi
    property bool connected: true
    property bool scannerEnabled: false
    property list<QtObject> near: [
      Network { name: "Lake House"; connected: true; known: true },
      Network { name: "Office"; known: true; signalStrength: 0.5 },
      Network { name: "Corner Café"; signalStrength: 0.7 },
      Network { name: "Station"; security: WifiSecurityType.Open; signalStrength: 0.4 },
      Network { name: "eduroam"; security: WifiSecurityType.Wpa2Eap; signalStrength: 0.2 }
    ]
    property var networks: ({ values: Array.from(near) })
  }
  QtObject { id: wireless; property var devices: ({ values: [radio] }); property bool wifiEnabled: true }

  component Device: QtObject {
    property string address
    property string deviceName
    property bool connected: false
    property bool paired: false
    property bool batteryAvailable: false
    property real battery: 0
  }
  QtObject {
    id: blueZ
    property list<QtObject> near: [
      Device { address: "AA:BB:CC:00:00:01"; deviceName: "WH-1000XM5"; paired: true; connected: true; batteryAvailable: true; battery: 0.8 },
      Device { address: "AA:BB:CC:00:00:02"; deviceName: "Keyboard K380"; paired: true },
      Device { address: "AA:BB:CC:00:00:03"; deviceName: "Kitchen speaker" }
    ]
    property var defaultAdapter: ({ enabled: true, discovering: true })
    property var devices: ({ values: Array.from(near) })
  }

  Component { id: updatesView; Settings.UpdatesView { info: ({ version: "2.0.0" }) } }
  Component { id: firmwareView; Settings.FirmwareView { overlayParent: over } }
  Component { id: doctorView; Settings.DoctorView {} }
  Component { id: privacyView; Settings.PrivacyView { overlayParent: over; info: ({ schedule: "sunset" }) } }
  Component { id: wifiView; Settings.WifiView { overlayParent: over; networking: wireless } }
  Component { id: bluetoothView; Settings.BluetoothView { bluez: blueZ } }
  Component { id: networkView; Settings.NetworkView { overlayParent: over; networking: wireless } }
  Component {
    id: notificationsView
    Settings.NotificationsView {
      shell: ({ shellConfig: {}, serviceFor: id => ({ doNotDisturb: true }) })
      info: ({ schedule: "hours", from: "22:00", to: "07:00" })
    }
  }
  Component {
    id: regionView
    Settings.RegionView {
      overlayParent: over
      info: ({ language: { locale: "en_US.UTF-8", language: "English", territory: "United States" },
        region: { locale: "de_DE.UTF-8", language: "German", territory: "Germany" }, session: { language: "en_US.UTF-8", region: "en_US.UTF-8" } })
    }
  }
  Component {
    id: timeView
    Settings.DateTimeView {
      overlayParent: over
      info: ({ zone: "America/Argentina/ComodRivadavia", city: "Comodoro Rivadavia", country: "Argentina", ntp: false, canNtp: true, synced: false, automaticZone: false })
      sections: ({ clock: { format: "dddd HH:mm" }, bar: { shown: ["nova.clock"] } })
    }
  }
  Component {
    id: passwordView
    Item { readonly property alias sheet: password; Settings.PasswordSheet { id: password; parent: over; anchors.fill: parent } }
  }
  Component { id: fingerprintView; Settings.FingerprintSettings { overlayParent: over } }
  Component {
    id: fingerView
    Item { readonly property alias sheet: finger; Settings.FingerprintSheet { id: finger; parent: over; anchors.fill: parent; stages: 8 } }
  }

  FloatingWindow {
    implicitWidth: 720
    implicitHeight: 1520
    Rectangle {
      id: paper
      width: stage.width
      height: 760 * (root.big ? 2 : 1)
      color: Commons.Color.background
      Item {
        id: stage
        width: 640
        height: parent.height
        Loader {
          id: page
          x: 24
          y: 24
          width: parent.width - 48
        }
        Item { id: over; anchors.fill: parent }
      }
    }
  }

  Process {
    running: true
    command: ["sh", "-c", 'mkdir -p "$1"; shift; while [ $# -gt 0 ]; do printf %s "$2" >"$HOME/$1"; shift 2; done', "answers", root.shots]
      .concat(Object.entries(root.answers).reduce((all, one) => all.concat(one), []))
    onExited: root.next()
  }

  // The words that stand out of the page.
  function out() {
    return test.all(stage, item => {
      if (!item.text || item.font === undefined) return false
      const left = item.mapToItem(stage, 0, 0).x
      return left < 0 || left + item.width > stage.width + 0.5
    }).map(item => item.text)
  }
  function fits(what) {
    test.same([test.cut(stage), out()], [[], []], what)
  }

  readonly property var dark: ({ background: "#101315", foreground: "#cacccc", _accent: "#cacccc", _urgent: "#a55555" })
  readonly property var light: ({ background: "#eff1f5", foreground: "#4c4f69", _accent: "#1e66f5", _urgent: "#d20f39" })
  property var values: null
  function dress(big) {
    if (!values) values = Commons.Color.shellValues
    root.big = big
    Object.assign(Commons.Color, big ? light : dark)
    Commons.Color.shellValues = big ? Object.assign({}, values, { "font.base-size": "24" }) : values
    stage.width = big ? 720 : 640
  }

  function picture(name, then) {
    paper.grabToImage(result => {
      test.same(result.saveToFile(shots + "/" + String(at + 1).padStart(2, "0") + "-" + name + ".png"), true, "a picture of it")
      then()
    })
  }

  function next() {
    at++
    page.sourceComponent = null
    if (at === scenes.length) return test.done()
    const scene = scenes[at]
    stage.width = 460
    page.sourceComponent = scene.view
    test.when(() => !scene.ready || scene.ready(page.item), scene.name + " is ready", () => {
      scene.show(page.item)
      test.stays(() => page.item !== null, scene.name + " stands, at its narrowest", () => {
        fits("and its words fit")
        dress(true)
        test.stays(() => page.item !== null, "with big text on a small screen", () => {
          fits("they fit there")
          picture(scene.name + "-big", () => {
            dress(false)
            test.stays(() => page.item !== null, "and at its own width", () => {
              fits("and there")
              picture(scene.name, next)
            })
          })
        })
      })
    })
  }
}
