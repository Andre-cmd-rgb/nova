pragma Singleton
import Quickshell

// Whether Nova's own card (plugins/prompts/PromptCard.qml) asks for something
// now. A window's sheet goes out of sight behind it (Ui/Sheet.qml): it is
// hardly larger, and its edge would show all round as a second frame.
Singleton {
  property int cards: 0
  readonly property bool now: cards > 0
}
