import QtQuick

// A stand-in for a notification as Quickshell's server hands it on, for the
// tests of what Nova makes of one: `service.arrive(sent.createObject(...))`.
QtObject {
  property int id: 1
  property string appName: "Chat"
  property string desktopEntry: ""
  property string appIcon: ""
  property string image: ""
  property string summary: ""
  property string body: ""
  property int urgency: 1
  property real expireTimeout: -1
  property var hints: ({})
  property var actions: []
  property bool resident: false
  property bool hasInlineReply: false
  property string inlineReplyPlaceholder: ""
  property bool tracked: false
  // The reply its sender got.
  property string told: ""
  signal closed(int reason)
  function expire() { closed(1) }
  function dismiss() { closed(2) }
  function sendInlineReply(text) {
    told = text
    closed(2)
  }
}
