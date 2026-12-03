import QtQuick
import Quickshell
import "plugins/settings/MicrophoneModel.js" as Mic

// Settings → Dictation's Microphone: the microphones as Sound lists them,
// `nova dictation microphone --shell`'s line, the Dropdown's choices
// (Automatic with the one it takes now, and the one chosen while it is not
// connected) and the line under it. The choice itself is nova-dictationd's
// (src/dictation/src/mic.rs), tested there.
ShellRoot {
  function check(got, want, what) {
    const same = JSON.stringify(got) === JSON.stringify(want)
    console.log((same ? "ok   " : "FAIL ") + what + (same ? "" : ": got " + JSON.stringify(got) + ", want " + JSON.stringify(want)))
  }

  Component.onCompleted: Qt.callLater(function () {
    const builtIn = "alsa_input.pci-0000_00_1f.3-platform-skl_hda_dsp_generic.HiFi__Mic1__source"
    const headset = "bluez_input.00:1B:66:00:00:01"
    const nodes = [
      null,
      { name: builtIn, nickname: "Digital Microphone", description: "500 Series Chipset Family HD Audio Digital Microphone", audio: {}, isSink: false, isStream: false },
      { name: headset, nickname: "", description: "HD 450SE", audio: {}, isSink: false, isStream: false },
      { name: "bluez_output.00_1B_66_00_00_01.1", description: "HD 450SE", audio: {}, isSink: true, isStream: false },
      { name: "bluez_capture_internal.00:1B:66:00:00:01", description: "Bluetooth internal capture stream", audio: {}, isSink: false, isStream: true },
      { name: "quickshell", description: "Quickshell", audio: {}, isSink: false, isStream: false },
      { name: "v4l2_input.camera", description: "Integrated Camera", audio: null, isSink: false, isStream: false }
    ]
    const list = Mic.inputs(nodes)
    check(list, [{ value: builtIn, label: "Digital Microphone" }, { value: headset, label: "HD 450SE" }],
      "the microphones, as Sound names them: no output, stream, camera or the shell's own")

    const automatic = Mic.read("\t\t" + builtIn + "\tDigital Microphone\tHD 450SE\n")
    check(automatic, { chosen: "", chosenLabel: "", automatic: builtIn, automaticLabel: "Digital Microphone", standsInFor: "HD 450SE" },
      "the line of nova dictation microphone --shell")
    check(Mic.read(""), { chosen: "", chosenLabel: "", automatic: "", automaticLabel: "", standsInFor: "" }, "and none")

    check(Mic.choices(list, automatic).map(o => o.label), ["Automatic (Digital Microphone)", "Digital Microphone", "HD 450SE"],
      "Automatic names the microphone it takes now")
    check(Mic.choices(list, Mic.read("")).map(o => o.label), ["Automatic", "Digital Microphone", "HD 450SE"],
      "or nothing, where nova-dictationd could not say")
    check(Mic.detail(list, automatic), "HD 450SE keeps playing in full quality while you dictate",
      "the headphones it stands in for keep their music")
    check(Mic.detail(list, Mic.read("\t\t" + builtIn + "\tDigital Microphone\t")), "", "nothing to say otherwise")

    const chosen = Mic.read(headset + "\tHD 450SE\t" + builtIn + "\tDigital Microphone\tHD 450SE")
    check(Mic.choices(list, chosen).length, 3, "the one chosen is among them")
    check(Mic.detail(list, chosen), "", "and connected, says nothing")
    const gone = Mic.read("alsa_input.usb-Yeti\tYeti\t" + builtIn + "\tDigital Microphone\t")
    check(Mic.choices(list, gone).map(o => o.value + "=" + o.label).pop(), "alsa_input.usb-Yeti=Yeti (not connected)",
      "one chosen and not connected is kept as the choice")
    check(Mic.detail(list, gone), "Automatic until it is connected", "and Automatic stands in for it")
    console.log("DONE")
    Qt.quit()
  })
}
