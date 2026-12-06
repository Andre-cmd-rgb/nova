.pragma library

// Which sections of `nova-settings state` a change in Settings can alter, by
// the command that makes it: SettingsState reads those again once it is
// done (`nova-settings state <section>...`), not the whole, which starts
// hundreds of processes. A section is a key of the state (appearance, bar,
// lock, ...); a command not named here has the whole read again, as does
// one that could alter anything (nova-recovery).
//
// A section another one is made from too is read with it: everything
// shell.json holds (the bar, the clock on it, the lock's and the screen's
// times, the night light, Do Not Disturb, and the plugins switched on,
// Screen Time among them) is read again after a change by any command that
// writes shell.json (nova-time too, but it writes only the automatic zone,
// which only `time` reads, so it has that alone), as `nova bar put nova.screentime` switches Screen Time on and
// `nova-screentime on` puts it on the bar. The sections a change says it
// sets (run's <changes>, "bar.transparent") are always read again too.

// Every section, in the state's order (nova-settings' SECTIONS).
var SECTIONS = ["appearance", "battery", "performance", "radios", "bluetooth", "displays", "input", "nightlight",
  "doNotDisturb", "screenTime", "bar", "lock", "apps", "time", "locale", "clock", "updates", "about"]

// The sections made from shell.json (nova-settings' config part), and
// Screen Time, which is on as shell.json names it.
var SHELL_JSON = ["nightlight", "doNotDisturb", "screenTime", "bar", "lock", "clock"]

// By the command's name: what it writes, and so what is read again.
var BY_COMMAND = {
  // The theme, its backgrounds and the adaptive one's look; the font, the
  // text size (shell.toml) and the windows' borders (a Hyprland toggle).
  "nova-theme": ["appearance"],
  "nova-font-set": ["appearance"],
  "nova-display-text-size": ["appearance"],
  "nova-hyprland-toggle": ["appearance"],
  // shell.json.
  "nova-bar": SHELL_JSON,
  "nova-screentime": SHELL_JSON,
  "nova-idle-lock": SHELL_JSON,
  "nova-idle-screen-off": SHELL_JSON,
  "nova-nightlight-schedule": SHELL_JSON,
  "nova-nightlight-warmth": SHELL_JSON,
  "nova-notification-schedule": SHELL_JSON,
  // timedated, and the automatic zone, which nova time --json reads from
  // shell.json itself.
  "nova-time": ["time"],
  "nova-locale": ["locale"],
  "nova-input": ["input"],
  "nova-monitor": ["displays"],
  "nova-bluetooth-le": ["bluetooth"],
  // All of the battery's section is one part: the charge limit, where it
  // runs out, the lid, the power button and hibernation.
  "nova-battery": ["battery"],
  "nova-battery-limit": ["battery"],
  "nova-power-lid": ["battery"],
  "nova-power-button": ["battery"],
  "nova-power-hibernate": ["battery"],
  "nova-power-gpu": ["performance"],
  "nova-power-undervolt": ["performance"],
  "nova-default-browser": ["apps"],
  "nova-default-editor": ["apps"],
  "nova-default-terminal": ["apps"],
  "nova-update": ["updates"]
}

// The sections to read again after <argv> (the command run), and what it
// says it sets (<changes>, by path, or null): in the state's order, or
// null for the whole.
function after(argv, changes) {
  var name = argv && argv.length ? String(argv[0]) : ""
  // `nova bar ...` is nova-bar's; any other `nova` verb is unknown here.
  if (name === "nova") name = argv.length > 1 && argv[1] === "bar" ? "nova-bar" : ""
  var named = Object.prototype.hasOwnProperty.call(BY_COMMAND, name) ? BY_COMMAND[name] : null
  if (!named) return null
  var wanted = {}
  for (var i = 0; i < named.length; i++) wanted[named[i]] = true
  for (var path in changes || {}) {
    var section = String(path).split(".")[0]
    if (SECTIONS.indexOf(section) < 0) return null
    wanted[section] = true
  }
  return SECTIONS.filter(function (section) { return wanted[section] === true })
}

// <a> and <b> together, in the state's order; null (the whole) if either is.
function union(a, b) {
  if (a === null || b === null) return null
  return SECTIONS.filter(function (section) { return a.indexOf(section) >= 0 || b.indexOf(section) >= 0 })
}
