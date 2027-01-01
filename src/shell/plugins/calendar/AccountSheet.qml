import QtQuick
import Quickshell
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// An account: added (iCloud, Google, another CalDAV server, or a
// subscription to an iCal link), then the calendars it brought, each shown or
// not; or one already there, synced now or removed. The password goes to
// nova-calendar-sync on its stdin, and from there to the keyring.
Card {
  id: sheet

  required property var calendar

  readonly property var store: calendar.store
  // "add", "found" (what adding found), or "account".
  property string mode: "add"
  property string type: "icloud"
  property var account: null
  property var found: []
  property string error: ""
  property bool confirming: false
  readonly property bool adding: mode === "add"
  readonly property bool busy: store !== null && store.adding
  readonly property bool noGoogle: type === "google" && store !== null && !store.googleReady

  title: adding ? "Add Account" : mode === "found" && type === "subscription" ? "Subscribed" : account ? account.name : ""
  cardWidth: Style.space(460)
  onCanceled: close()

  property alias appleId: appleIdField.input
  property alias applePassword: applePasswordField.input
  property alias server: serverField.input
  property alias user: userField.input
  property alias password: passwordField.input
  property alias address: addressField.input

  function start(how, which) {
    mode = how
    account = which
    error = ""
    confirming = false
    opened = true
  }

  function add() {
    appleId.text = applePassword.text = server.text = user.text = password.text = address.text = ""
    if (store) store.checkGoogle()
    start("add", null)
    Qt.callLater(focusFirst)
  }

  function manage(a) {
    start("account", a)
  }

  function close() {
    if (busy) store.cancelAdding()
    applePassword.text = password.text = ""
    opened = false
  }

  function focusFirst() {
    var first = { icloud: appleId, caldav: server, subscription: address }[type]
    if (first) first.forceActiveFocus()
  }

  function submit() {
    if (busy || !store || noGoogle) return
    var request = type === "icloud" ? { type: type, user: appleId.text.trim(), password: applePassword.text.replace(/\s+/g, "") }
      : type === "caldav" ? { type: type, url: server.text.trim(), user: user.text.trim(), password: password.text }
      : type === "google" ? { type: type }
      : { type: type, url: address.text.trim() }
    error = request.url === "" ? "An address is needed."
      : request.user !== "" && request.password !== "" ? ""
      : type === "icloud" ? "The Apple ID and an app-specific password are needed." : "A user name and a password are needed."
    if (!error) store.addAccount(request)
  }

  Connections {
    target: sheet.store
    function onAdded(result) {
      if (!sheet.opened) return
      applePassword.text = password.text = ""
      sheet.account = result.account || null
      sheet.found = (result.calendars || [result.calendar]).map(function (c) { return c.id })
      sheet.mode = "found"
    }
    function onFailed(words) {
      if (sheet.opened) sheet.error = words
    }
  }

  Keys.onReturnPressed: if (adding) submit(); else if (mode === "found") close()
  Keys.onEnterPressed: if (adding) submit(); else if (mode === "found") close()

  component Ask: Field {
    property string type: ""
    property alias input: input
    property alias hint: input.placeholderText
    property bool secret: false
    visible: sheet.adding && sheet.type === type
    TextField {
      id: input
      width: parent.width
      height: Style.space(32)
      echoMode: parent.parent.secret ? TextInput.Password : TextInput.Normal
      enabled: !sheet.busy
      Accessible.name: parent.parent.label
    }
  }

  // ---- adding

  ButtonGroup {
    visible: sheet.adding
    name: "Kind of account"
    options: [{ value: "icloud", label: "iCloud" }, { value: "google", label: "Google" }, { value: "caldav", label: "CalDAV" },
      { value: "subscription", label: sheet.width < Style.space(420) ? "Link" : "Subscription" }]
    value: sheet.type
    onChanged: function (value) {
      if (sheet.busy) return
      sheet.type = value
      sheet.error = ""
      Qt.callLater(sheet.focusFirst)
    }
  }

  Ask { id: appleIdField; type: "icloud"; label: "Apple ID"; hint: "name@icloud.com" }
  Ask { id: applePasswordField; type: "icloud"; label: "Password"; hint: "App-specific password"; secret: true }
  Field {
    visible: sheet.adding && sheet.type === "icloud"
    Button {
      tabStop: true
      text: "Make an App-Specific Password"
      fontSize: Style.font.bodySmall
      foreground: Commons.Color.accent
      onClicked: Quickshell.execDetached(["xdg-open", "https://account.apple.com/account/manage"])
    }
  }

  Words {
    visible: sheet.adding && sheet.type === "google"
    width: parent.width
    text: sheet.noGoogle ? "Google sign-in is not set up on this computer." : sheet.busy ? "Continue in the browser." : "Sign in with Google in the browser."
    wrapMode: Text.Wrap
  }

  Ask { id: serverField; type: "caldav"; label: "Server"; hint: "https://caldav.example.com" }
  Ask { id: userField; type: "caldav"; label: "User name" }
  Ask { id: passwordField; type: "caldav"; label: "Password"; secret: true }
  Ask { id: addressField; type: "subscription"; label: "Address"; hint: "webcal://example.com/calendar.ics" }

  // ---- what adding found, or an account already there

  Words {
    visible: sheet.mode === "account" && text !== ""
    width: parent.width
    text: sheet.account ? [sheet.account.user, sheet.account.type === "caldav" ? sheet.account.url : ""].filter(function (s) { return s && s !== sheet.account.name }).join(" · ") : ""
    quiet: true
    font.pixelSize: Style.font.bodySmall
    elide: Text.ElideMiddle
  }
  Words {
    visible: sheet.mode === "account" && text !== ""
    width: parent.width
    text: sheet.account && sheet.store ? sheet.store.stateWords(sheet.account.id) : ""
    color: Commons.Color.urgent
    font.pixelSize: Style.font.bodySmall
    wrapMode: Text.Wrap
  }

  Column {
    id: brought
    readonly property var list: !sheet.store ? [] : sheet.store.list.filter(function (c) {
      return sheet.mode === "found" ? sheet.found.indexOf(c.id) >= 0 : sheet.account !== null && c.account === sheet.account.id
    })
    visible: !sheet.adding
    width: parent.width

    Repeater {
      model: brought.list.length

      CalendarLine {
        required property int index
        entry: brought.list[index] || sheet.store.localEntry
        store: sheet.store
      }
    }
  }

  Words {
    visible: text !== ""
    width: parent.width
    text: sheet.error || (!sheet.busy || sheet.type === "google" ? "" : sheet.type === "subscription" ? "Subscribing…" : "Signing in…")
    color: sheet.error ? Commons.Color.urgent : Commons.Color.mutedText
    wrapMode: Text.Wrap
  }

  Words {
    readonly property string unsent: sheet.confirming && sheet.store ? sheet.store.unsent(sheet.account.id) : ""
    visible: sheet.confirming
    width: parent.width
    text: "Remove this account from this computer?" + (unsent ? " It has " + unsent.replace(" not sent", "") + " the server has not got, which will be lost." : "")
    wrapMode: Text.Wrap
  }

  buttons: [
    Button {
      visible: sheet.mode === "account"
      tabStop: true
      text: sheet.confirming ? "Remove" : "Remove Account"
      foreground: Commons.Color.urgent
      bordered: true
      selected: sheet.confirming
      onClicked: {
        if (!sheet.confirming) {
          sheet.confirming = true
          return
        }
        sheet.store.remove(sheet.account.id)
        sheet.close()
      }
    },
    Row {
      anchors.right: parent.right
      spacing: Style.space(8)
      Button {
        visible: sheet.adding || sheet.confirming
        tabStop: true
        text: "Cancel"
        bordered: true
        onClicked: sheet.confirming ? sheet.confirming = false : sheet.close()
      }
      Button {
        visible: sheet.mode === "account" && !sheet.confirming
        tabStop: true
        text: "Sync Now"
        bordered: true
        enabled: sheet.store !== null && !sheet.store.syncing
        opacity: enabled ? 1 : 0.5
        onClicked: sheet.store.sync()
      }
      Button {
        visible: !sheet.confirming
        tabStop: true
        enabled: !sheet.adding || (!sheet.busy && !sheet.noGoogle)
        opacity: enabled ? 1 : 0.5
        text: !sheet.adding ? "Done" : sheet.type === "subscription" ? "Subscribe" : "Sign In"
        bordered: true
        selected: true
        onClicked: sheet.adding ? sheet.submit() : sheet.close()
      }
    }
  ]
}
