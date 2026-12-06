// platform: wayland
// scale: 1.6
import QtQuick
import Quickshell
import "lib"
import "plugins/dictation"
import "plugins/osd"

// Every pill at the bottom of the screen looks the size of the volume's
// card, as drawn, on a screen at a scale of 1.6, as the P1's panel is,
// where a logical pixel is not a whole one of the screen's: the dictation's
// pill once came out a pixel taller than the volume's there, and every
// pill's lower edge soft. lib/PillSizes.qml says what it measures, and
// pill-size-test.qml measures the same at a scale of 1.
ShellRoot {
  Osd { id: osd }
  Dictation { id: dictation }
  PillSizes { osd: osd; dictation: dictation }
}
