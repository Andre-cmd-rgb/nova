.pragma library

// What the keyboard layout widget makes of xkb's and Hyprland's answers,
// kept apart from Qt.

// Devices Hyprland counts as keyboards that nobody types on: fcitx5's
// virtual keyboard, kept on the US layout, and the power button, sleep key,
// lid and tablet switches, video bus, the headphone jack's, and a laptop's
// extra buttons, hotkeys and camera keys, as each maker's driver in the
// kernel names them (ThinkPad Extra Buttons, Ideapad extra buttons, Dell WMI
// hotkeys, Asus Wireless Radio Control, Intel HID events, HP WMI camera
// shutter, AMD's PMF-TA output events, ...), which carry the seat's layouts
// all the same. Any of them can be Hyprland's "main" keyboard, and each
// switches layouts with the rest. (A mouse with keys, as Logitech's are, has
// no name to tell it by.)
// The jacks' are named after the sound card (sound/core/jack.c): sof-hda-dsp
// and hda-intel on Intel, hd-audio-generic (sound/hda/controllers/intel.c's
// AZX_DRIVER_GENERIC) and hda-ati-hdmi on AMD.
const untyped = new RegExp("^(hl-virtual-keyboard|power-button|sleep-button|video-bus|sof-hda-dsp-|hda-intel-|hd-audio-generic-|hda-ati-hdmi-" +
  "|intel-hid-|intel-virtual-|pmf-ta-output-events$|dell-privacy-driver$|toshiba-input-device$|surface-pro-3/4-buttons$)" +
  "|-(extra-buttons|hotkeys|wmi-keys|radio-control|switch|camera-shutter|camera-button|camera-lens-cover)$")

// xkb's code for each layout, by the description Hyprland names a keymap
// with: { "English (US)": "en" }. `xkbcli list` writes a YAML block for
// each layout and variant,
//
//   - layout: 'us'
//     variant: ''
//     brief: 'en'
//     description: English (US)
//
// and a description takes the brief above it in its own block. Models and
// option groups have none at that depth, and give nothing.
function codes(listing) {
  const found = {}
  for (const block of String(listing || "").split(/^(?=\s*- )/m)) {
    const brief = /^  brief: (.*)$/m.exec(block)
    const named = /^  description: (.*)$/m.exec(block)
    const code = brief ? brief[1].replace(/^'|'$/g, "") : ""
    if (code && named && named.index > brief.index) found[named[1]] = code
  }
  return found
}

// The widget's text for a keymap, three letters at most: xkb's code without
// a script after it (Burmese Zawgyi's my-zwg is MY), a language code as
// GNOME shows one (EO for Esperanto, AR for Arabic), or where xkb has none,
// the first word of the description (ENG, POR).
function label(keymap, known) {
  if (!keymap) return ""
  // Its own key only: "constructor" would find Object's.
  const code = Object.prototype.hasOwnProperty.call(known || {}, keymap) ? known[keymap] : ""
  return (code ? code.split("-")[0] : keymap.split(/\s+/)[0]).slice(0, 3).toUpperCase()
}

// The keyboard an activelayout event names, or "" for fcitx5's virtual
// one. The event is cut in two, so a layout with a comma in its name stays
// whole.
function named(event) {
  const name = String(event.parse(2)[0] || "")
  return name.startsWith("hl-virtual-keyboard") ? "" : name
}

// What `hyprctl -j devices` says of the keyboards typed on: how many there
// are, and the one the widget speaks for while it has a keymap, else null.
// That is the one the last switch named, while it is there, else the one
// furthest along its layouts, the first of a tie: only the keyboard typed
// on moves along, and one gone round past its last layout to the first is
// still the one named, where its place would lose it. An answer that is no
// list, a reading cut short, says nothing at all: null.
function seat(answer, lastNamed) {
  let listed
  try {
    listed = JSON.parse(answer || "{}").keyboards
  } catch (error) {
    return null
  }
  if (!Array.isArray(listed)) return null

  const typed = listed.filter(device => !untyped.test(String(device.name || "")))
  let speaker = typed.find(device => device.name === lastNamed)
  if (!speaker) {
    for (const device of typed) {
      if (!speaker || along(device) > along(speaker)) speaker = device
    }
  }
  return { count: typed.length, keyboard: speaker && speaker.active_keymap ? speaker : null }
}

function along(keyboard) {
  return keyboard.active_layout_index || 0
}
