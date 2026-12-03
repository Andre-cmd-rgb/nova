.pragma library

// The rules of Settings' Keyboard Shortcuts page, apart from its QML: the
// keys pressed for a new shortcut, as Hyprland writes them, and the
// shortcuts `nova shortcuts --json` lists, by section.

// Qt's modifiers as Hyprland names them, in the order Nova writes them, and
// as their key caps say.
const MODIFIERS = [
  { mask: 0x10000000, name: "SUPER", cap: "Super" },
  { mask: 0x02000000, name: "SHIFT", cap: "Shift" },
  { mask: 0x04000000, name: "CTRL", cap: "Ctrl" },
  { mask: 0x08000000, name: "ALT", cap: "Alt" },
]

// Qt's keys that are a modifier alone, which wait for the key they go with:
// Shift, Control, Meta, Alt, Caps Lock, Num Lock, Super, Hyper, AltGr.
const ALONE = [0x01000020, 0x01000021, 0x01000022, 0x01000023, 0x01000024, 0x01000025,
  0x01000053, 0x01000054, 0x01000056, 0x01000057, 0x01001103]

// Keys that type nothing, by their keysym's name, which every layout gives
// them: Escape, Tab (Shift + Tab is Qt's Backtab), Backspace, Return, Enter,
// Insert, Delete, Pause, Print, Home, End, the arrows, Page Up and Down,
// Scroll Lock, Space, and F1 to F12. Any other key goes by its place on the
// keyboard (code:<n>), as Nova binds the number row: punctuation and a
// layout's own letters, whose names change with Shift and the layout, and
// the media keys, whose names Qt does not keep.
const NAMED = {
  0x01000000: "ESCAPE", 0x01000001: "TAB", 0x01000002: "TAB", 0x01000003: "BACKSPACE",
  0x01000004: "RETURN", 0x01000005: "KP_ENTER", 0x01000006: "INSERT", 0x01000007: "DELETE",
  0x01000008: "PAUSE", 0x01000009: "PRINT", 0x01000010: "HOME", 0x01000011: "END",
  0x01000012: "LEFT", 0x01000013: "UP", 0x01000014: "RIGHT", 0x01000015: "DOWN",
  0x01000016: "PRIOR", 0x01000017: "NEXT", 0x01000026: "SCROLL_LOCK", 0x20: "SPACE",
}
const ESCAPE = 0x01000000
const F1 = 0x01000030

function isModifier(key) {
  return ALONE.indexOf(key) >= 0
}

// The modifiers held, as Hyprland names them.
function held(modifiers) {
  return MODIFIERS.filter(m => (modifiers & m.mask) !== 0).map(m => m.name)
}

// The same, as key caps.
function heldCaps(modifiers) {
  return MODIFIERS.filter(m => (modifiers & m.mask) !== 0).map(m => m.cap)
}

// The key of a key press as Hyprland takes it: a letter A to Z by its name,
// a key that types nothing by its keysym's, any other by its keycode, which
// Qt gives as the scan code; "" for a modifier alone or a key it cannot
// place.
function keyName(key, scanCode) {
  if (isModifier(key)) return ""
  if (key >= 0x41 && key <= 0x5a) return String.fromCharCode(key)
  if (NAMED[key]) return NAMED[key]
  if (key >= F1 && key < F1 + 12) return "F" + (key - F1 + 1)
  return scanCode > 0 ? "code:" + scanCode : ""
}

// A key press as the keys of a shortcut ("SUPER + SHIFT + Q"); "" for a
// modifier alone, or a key Hyprland could not be given.
function keysOf(key, modifiers, scanCode) {
  const name = keyName(key, scanCode)
  if (name === "") return ""
  return held(modifiers).concat([name]).join(" + ")
}

// Escape with nothing held stops the recording, and is no shortcut.
function cancels(key, modifiers) {
  return key === ESCAPE && held(modifiers).length === 0
}

// The shortcuts in sections, in the order the list has them: [{ name,
// shortcuts }]. The sections are the config's (nova.section), so one Nova adds
// shows without a change here.
function sections(shortcuts) {
  const found = []
  for (const shortcut of shortcuts || []) {
    let section = found.find(s => s.name === shortcut.section)
    if (!section) {
      section = { name: String(shortcut.section || ""), shortcuts: [] }
      found.push(section)
    }
    section.shortcuts.push(shortcut)
  }
  return found
}

// Whether any shortcut is not as Nova has it.
function changed(shortcuts) {
  return (shortcuts || []).some(s => s.state !== "default")
}

// Whether Restore All Defaults has anything to do: a shortcut changed, a
// file of changes (one with a mistake changes none), or a problem to clear.
function restorable(listing) {
  return changed(listing.shortcuts) || listing.changes === true || String(listing.problem || "") !== ""
}

// What a row says under its name: why its last change was refused, else
// whether Hyprland does not have its keys (it refused them, and the
// shortcut is on the keys it comes with), else what is not as Nova has it.
function detail(shortcut, refusal) {
  if (refusal) return refusal
  if (shortcut.taken === false) return "Hyprland has not taken these keys"
  switch (shortcut.state) {
  case "changed": return "Comes as " + (shortcut.defaultCaps || []).join(" + ")
  case "off": return "Off"
  case "removed": return "Unbound in your Hyprland config"
  default: return ""
  }
}
