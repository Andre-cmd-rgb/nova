import QtQuick
import Quickshell
import "plugins/osd/OsdModel.js" as Osd
import "plugins/services/keys" as Keys
import "plugins/services/keys/KeysModel.js" as Model

// The keys' steps, which output is which, and which display they act on.
ShellRoot {
  Component { id: made; Keys.Outputs {} }

  function check(ok, what) {
    console.log((ok ? "ok   " : "FAIL ") + what)
  }

  // A turn later: Quickshell takes Qt.quit() only once the shell is up.
  Component.onCompleted: Qt.callLater(run)

  function run() {
    volume()
    outputs()
    brightness()
    keyboard()
    console.log("DONE")
    Qt.quit()
  }

  function volume() {
    check(Model.volumeStep(0.5, 5) === 55 && Model.volumeStep(0.333, 1) === 34, "a volume step, in whole percents")
    check(Model.volumeStep(0.98, 5) === 100 && Model.volumeStep(0.02, -5) === 0, "no further than 100 or 0")
    check(Model.volumeStep(1.2, 5) === 100 && Model.volumeStep(1.2, -5) === 115, "up stops at 100 even from above; down steps")
    check(Model.volumeStep(undefined, 5) === 5, "an unread volume counts as none")
    check(Model.volumeMore(95, 5) && !Model.volumeMore(100, 5) && !Model.volumeMore(0, -1), "a held volume key stops at either end")
    const glyph = (percent, muted) => Osd.parse({ icon: Model.volumeIcon(muted), value: percent }).glyph
    check([0, 20, 50, 80].map(percent => glyph(percent, false)).every((one, i, all) => all.indexOf(one) === i), "the screen shows a speaker with more waves the louder it is")
    check(glyph(0, false) === glyph(80, true), "struck through when silent, and muted at any level")

    const speakers = { name: "alsa_output.pci.Speaker__sink" }, headset = { name: "bluez_output.AA.1" }
    const effects = { name: "easyeffects_sink" }, level = { name: "ee_soe_output_level" }
    const into = { name: "effect_input.room" }, out = { name: "effect_output.room" }
    const links = [{ source: { name: "Firefox" }, target: speakers }, { source: level, target: speakers }, null, { source: effects, target: level }, { source: out, target: headset }]
    check(Model.loudSink(headset, links) === headset && Model.loudSink(null, links) === null, "an output of its own, or none, is where its loudness is")
    check(Model.loudSink(effects, links) === speakers, "EasyEffects': the speakers its last effect plays into")
    check(Model.loudSink(into, links) === headset, "a filter chain's: what its other end plays into")
    check(Model.loudSink(effects, []) === null, "unknown while nothing plays")
  }

  // As `pactl -f json list sinks` prints them.
  function sink(name, type, availability, facts) {
    return { name: name, description: name + " sound", active_port: "out", properties: facts || { "device.bus": "pci" },
      ports: type === "" ? [] : [{ name: "out", type: type, availability: availability || "availability unknown" }] }
  }

  function outputs() {
    const speakers = sink("alsa_output.pci.HiFi__Speaker__sink", "Speaker")
    const jack = sink("alsa_output.pci.HiFi__Headphones__sink", "Headphones", "available")
    const unplugged = sink("alsa_output.pci.HiFi__HDMI1__sink", "HDMI", "not available")
    const monitor = sink("alsa_output.pci.HiFi__HDMI1__sink", "HDMI", "available")
    const earbuds = sink("bluez_output.AA.1", "Headset", "availability unknown", { "device.bus": "bluetooth", "device.form_factor": "headset" })
    const usb = sink("alsa_output.usb-Jabra.analog-stereo", "", "", { "device.bus": "usb", "device.form_factor": "headset" })
    const dock = sink("alsa_output.usb-Dock.analog-stereo", "Line", "available", { "device.bus": "usb", "device.form_factor": "internal" })
    const read = list => Model.outputs(JSON.stringify(list))

    check(Model.outputs("") === null && Model.outputs("{}") === null && Model.outputs("[]").length === 0, "no answer is not the same as no outputs")
    const ways = made.createObject(null, { met: [] })
    for (const answer of [JSON.stringify([speakers, monitor]), "", JSON.stringify([speakers, monitor])]) ways.take(Model.outputs(answer))
    check(ways.met.length === 0, "a monitor there all along has not come as the sound server starts again")
    ways.take(Model.outputs(JSON.stringify([speakers])))
    ways.take(Model.outputs(JSON.stringify([speakers, monitor])))
    check(ways.met.length === 1 && ways.met[0] === monitor.name, "one plugged in has")
    ways.destroy()
    const all = read([speakers, jack, unplugged, earbuds, usb, dock])
    check(JSON.stringify(all.map(o => [o.plugged, o.speakers, o.arrival])) === JSON.stringify(
      [[true, true, ""], [true, false, ""], [false, false, "display"], [true, false, "headset"], [true, false, "headset"], [true, false, ""]]),
      "the speakers, a jack, a monitor not there, earbuds, a USB headset and a dock's sound, each told apart")
    check(all[0].label === speakers.description, "each by its own name")

    const before = read([speakers, unplugged]), now = read([speakers, monitor])
    const came = Model.arrivals(now, before, [])
    check(came.length === 1 && came[0].name === monitor.name, "a monitor plugged in has come")
    check(Model.moveTo(came, now, speakers.name) === came[0], "the sound moves to it from the speakers")
    check(Model.arrivals(now, before, [monitor.name]).length === 0, "once: the next time it is its owner's choice")
    check(Model.arrivals(now, now, []).length === 0, "nothing comes where nothing changed")
    check(Model.moveTo(came, read([speakers, monitor, earbuds]), earbuds.name) === null, "earbuds in use keep the sound")
    check(Model.moveTo(came, now, "easyeffects_sink") === null, "and so does a program's output")
    const both = read([speakers, monitor, earbuds])
    check(Model.moveTo(Model.arrivals(both, before, []), both, speakers.name).name === earbuds.name, "a headset before a monitor")
    check(Model.arrivals(read([speakers, dock]), before, []).length === 0, "a dock's own jack, maybe with nothing in it, is left alone")

    check(Model.nextOutput(now, speakers.name).name === monitor.name && Model.nextOutput(now, monitor.name).name === speakers.name, "the next output, and round")
    check(Model.nextOutput(before, speakers.name).name === speakers.name, "past the one with nothing plugged in")
    check(Model.nextOutput([], "") === null, "none of none")
  }

  function brightness() {
    check(Model.brightnessStep(50, "up") === 55 && Model.brightnessStep(50, "down") === 45, "brightness by 5")
    check(Model.brightnessStep(3, "up") === 4 && Model.brightnessStep(5, "down") === 4 && Model.brightnessStep(5, "up") === 10, "by 1 at the dim end")
    check(Model.brightnessStep(98, "up") === 100 && Model.brightnessStep(1, "down") === 1 && Model.brightnessStep(1, "down-fine") === 1, "never past 100 or below 1")
    check(Model.brightnessStep(50, "up-fine") === 51 && Model.brightnessStep(30, "max") === 100 && Model.brightnessStep(30, "min") === 1, "by 1 with Alt, all the way with Shift")
    check(Model.brightnessMore(55, "up") && !Model.brightnessMore(100, "up") && !Model.brightnessMore(1, "down-fine") && !Model.brightnessMore(50, "max"), "a held brightness key stops at either end, and Shift's at once")
    check(Model.percentOf(150, 600) === 25 && Model.percentOf(-1, 600) === -1 && Model.percentOf(5, 0) === -1, "a level in percent, or unread")
    check(Model.rawOf(25, 600) === 150 && Model.rawOf(1, 15) === 1, "and back, never 0")

    const both = "acpi_video0,backlight,5,50%,10\namdgpu_bl1,backlight,100,39%,255\n"
    check(JSON.stringify(Model.backlight(both)) === '{"device":"amdgpu_bl1","max":255}', "the graphics card's backlight before the firmware's")
    check(Model.backlight("acpi_video0,backlight,5,50%,10").device === "acpi_video0" && Model.backlight("") === null, "the firmware's alone, or none")

    check(Model.isInternal("eDP-1") && Model.isInternal("LVDS-1") && !Model.isInternal("DP-5") && !Model.isInternal(""), "a laptop's own panel by its connector")
    check(Model.brightnessTarget("DP-5", ["eDP-1", "DP-5"]) === "DP-5", "the brightness keys act on the focused display")
    check(Model.brightnessTarget("eDP-1", ["DP-5"]) === "DP-5", "with the lid shut, on the one display in use")
    check(Model.brightnessTarget("DP-9", ["DP-5", "eDP-1"]) === "eDP-1" && Model.brightnessTarget("eDP-1", []) === "eDP-1", "else the laptop's panel, or the one named")

    check(JSON.stringify(Model.ddcAnswer("14 60 100 0\n")) === '{"bus":14,"percent":60,"max":100,"reversed":false}', "a monitor's answer")
    check(Model.ddcAnswer("3 0 50 1").percent === 100, "flipped for one that runs backwards")
    check(Model.ddcAnswer("") === null && Model.ddcAnswer("3 x 50 0") === null && Model.ddcAnswer("3 1 0 0") === null, "and none")
  }

  function keyboard() {
    check(Model.keyboardStep(0, 2, "up") === 1 && Model.keyboardStep(2, 2, "up") === 2 && Model.keyboardStep(1, 2, "down") === 0, "a keyboard light of three levels, a level at a time")
    check(Model.keyboardStep(100, 512, "up") === 151 && Model.keyboardStep(30, 512, "down") === 0, "a tenth of a long range, to the top or off")
    check(Model.keyboardStep(1, 2, "cycle") === 2 && Model.keyboardStep(2, 2, "cycle") === 0, "cycle goes round past the top to off")
    check(Model.keyboardMore(1, 2, "up") && !Model.keyboardMore(2, 2, "up") && !Model.keyboardMore(0, 2, "down") && !Model.keyboardMore(1, 2, "cycle"), "a held keyboard key stops at either end, and cycle at once")
    check(Model.micLight({ muted: true }) === "on" && Model.micLight({ muted: false }) === "off" && Model.micLight(null) === "", "the microphone's light lit while it is muted, left alone with none")
  }
}
