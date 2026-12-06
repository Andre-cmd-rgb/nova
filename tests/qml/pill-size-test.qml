// platform: wayland
import QtQuick
import Quickshell
import "lib"
import "plugins/dictation"
import "plugins/osd"

// Every pill at the bottom of the screen looks the size of the volume's
// card, as drawn, on a screen at a scale of 1, as Andre's 1440p monitor
// is: lib/PillSizes.qml says what it measures, and pill-size-p1-test.qml
// measures the same at the P1's 1.6.
ShellRoot {
  Osd { id: osd }
  Dictation { id: dictation }
  PillSizes { osd: osd; dictation: dictation }
}
