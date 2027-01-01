pragma Singleton
import QtQuick

// Nothing waits for a lock as a session starts any more: the greeter is the
// login. These stay until the last of the shell's parts has stopped asking.
QtObject {
  property bool pending: false
  property bool first: false
  property bool unlocked: true
}
