// platform: wayland
// scale: 1.6
import QtQuick
import Quickshell
import "lib"
import "plugins/dictation"
import "plugins/osd"

// As pill-size-test.qml, at a scale of 1.6, where a logical pixel is not a whole
// one of the screen's (lib/PillSizes.qml).
ShellRoot {
  Osd { id: osd }
  Dictation { id: dictation }
  PillSizes { osd: osd; dictation: dictation }
}
