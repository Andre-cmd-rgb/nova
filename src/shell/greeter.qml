// The login screen, which nova-greeter-session starts as the user `greeter`.
// All of it is plugins/greeter; its text is drawn as shell.qml's is.
//@ pragma NativeTextRendering

import Quickshell
import "plugins/greeter"

ShellRoot {
  Greeter {}
}
