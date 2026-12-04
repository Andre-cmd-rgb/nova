import QtQuick
import Quickshell
import "plugins/settings/MicrophoneModel.js" as Mic

// Settings → Dictation's Microphone: the microphones as Sound lists them,
// `nova dictation microphone --shell`'s line, the Dropdown's choices
// (Automatic with the one it takes now, and the one chosen while it is not
// connected) and the line under it (a muted one first, and a headset's
// music paused). The choice itself is nova-dictationd's
// (src/dictation/src/mic.rs), tested there.
ShellRoot {
  function check(got, want, what) {
    const same = JSON.stringify(got) === JSON.stringify(want)
    console.log((same ? "ok   " : "FAIL ") + what + (same ? "" : ": got " + JSON.stringify(got) + ", want " + JSON.stringify(want)))
  }

  Component.onCompleted: Qt.callLater(function () {
    const builtIn = "alsa_input.pci-0000_00_1f.3-platform-skl_hda_dsp_generic.HiFi__Mic1__source"
    const jack = "alsa_input.pci-0000_00_1f.3-platform-skl_hda_dsp_generic.HiFi__Mic2__source"
    const headset = "bluez_input.00:1B:66:00:00:01"
    const nodes = [
      null,
      { name: builtIn, nickname: "Digital Microphone", description: "500 Series Chipset Family HD Audio Digital Microphone", audio: {}, isSink: false, isStream: false },
      { name: jack, nickname: "Stereo Microphone", description: "500 Series Chipset Family HD Audio Stereo Microphone", audio: {}, isSink: false, isStream: false },
      { name: headset, nickname: "", description: "HD 450SE", audio: {}, isSink: false, isStream: false },
      // Its own microphone, in a call, which the stand-in lists in its place.
      { name: "bluez_input.00_1B_66_00_00_01.0", nickname: "", description: "HD 450SE", audio: {}, isSink: false, isStream: false },
      { name: "bluez_output.00_1B_66_00_00_01.1", description: "HD 450SE", audio: {}, isSink: true, isStream: false },
      { name: "bluez_capture_internal.00:1B:66:00:00:01", description: "Bluetooth internal capture stream", audio: {}, isSink: false, isStream: true },
      { name: "quickshell", description: "Quickshell", audio: {}, isSink: false, isStream: false },
      { name: "v4l2_input.camera", description: "Integrated Camera", audio: null, isSink: false, isStream: false }
    ]
    const list = Mic.inputs(nodes)
    check(list, [{ value: builtIn, label: "Digital Microphone" }, { value: jack, label: "Stereo Microphone" }, { value: headset, label: "HD 450SE" }],
      "the microphones, as Sound names them: no output, stream, camera or the shell's own, and a headset once")

    const automatic = Mic.read("\t\t" + builtIn + "\t" + builtIn + "\tDigital Microphone\tHD 450SE\n")
    check(automatic, { chosen: "", chosenLabel: "", inUse: builtIn, automatic: builtIn, automaticLabel: "Digital Microphone", standsInFor: "HD 450SE" },
      "the line of nova dictation microphone --shell")
    check(Mic.read(""), { chosen: "", chosenLabel: "", inUse: "", automatic: "", automaticLabel: "", standsInFor: "" }, "and none")

    check(Mic.choices(list, automatic).map(o => o.label), ["Automatic (Digital Microphone)", "Digital Microphone", "Stereo Microphone", "HD 450SE"],
      "Automatic names the microphone it takes now")
    check(Mic.choices(list, Mic.read("")).map(o => o.label), ["Automatic", "Digital Microphone", "Stereo Microphone", "HD 450SE"],
      "or nothing, where nova-dictationd could not say")
    check(Mic.detail(list, automatic), "HD 450SE keeps playing in full quality while you dictate",
      "the headphones it stands in for keep their music")
    check(Mic.detail(list, Mic.read("\t\t" + builtIn + "\t" + builtIn + "\tDigital Microphone\t")), "", "nothing to say otherwise")

    const chosen = Mic.read(headset + "\tHD 450SE\t" + headset + "\t" + builtIn + "\tDigital Microphone\tHD 450SE")
    check(Mic.choices(list, chosen).length, 4, "the one chosen is among them")
    check(Mic.detail(list, chosen), "HD 450SE pauses its music while you dictate, and hears you after a second or two",
      "a headset chosen gives up its music, and is a moment late")
    check(Mic.detail(list, Mic.read("\t\t" + headset + "\t" + headset + "\tHD 450SE\t")),
      "HD 450SE pauses its music while you dictate, and hears you after a second or two",
      "and so does Automatic's, with the lid closed and no other")
    check(Mic.detail(list, automatic, "Digital Microphone"), "Digital Microphone is muted", "a muted one is said first, by its name")
    check(Mic.detail(list, Mic.read(builtIn + "\tDigital Microphone\t" + builtIn + "\t" + builtIn + "\tDigital Microphone\t")), "",
      "another one chosen, and connected, says nothing")

    // The headset jack, chosen with nothing plugged in: PipeWire has it,
    // but dictation records from Automatic's.
    const unplugged = Mic.read(jack + "\tStereo Microphone\t" + builtIn + "\t" + builtIn + "\tDigital Microphone\t")
    check(Mic.choices(list, unplugged).map(o => o.label)[2], "Stereo Microphone (not connected)", "a jack with nothing in it is not connected")
    check(Mic.detail(list, unplugged), "While it is not connected, dictation uses Automatic", "and Automatic stands in for it")

    const gone = Mic.read("alsa_input.usb-Yeti\tYeti\t" + builtIn + "\t" + builtIn + "\tDigital Microphone\t")
    check(Mic.choices(list, gone).map(o => o.value + "=" + o.label).pop(), "alsa_input.usb-Yeti=Yeti (not connected)",
      "one chosen and gone is kept as the choice")
    check(Mic.detail(list, gone), "While it is not connected, dictation uses Automatic", "and Automatic stands in for it too")
    check(Mic.detail(list, Mic.read("alsa_input.usb-Yeti\tYeti\t\t\t\t")), "While it is not connected, dictation uses Automatic",
      "as PipeWire's own list says, where nova-dictationd could not")
    console.log("DONE")
    Qt.quit()
  })
}
