.pragma library

// fprintd's fingers, and the words of its tools.

const FINGERS = [
  "right-index-finger", "right-thumb", "right-middle-finger", "right-ring-finger", "right-little-finger",
  "left-index-finger", "left-thumb", "left-middle-finger", "left-ring-finger", "left-little-finger"
]

// Says the fingers added, whether sudo takes one, and how many touches the
// reader wants.
const READ = `fprintd-list "$(id -un)"
grep -s '^auth.*pam_fprintd' /etc/pam.d/sudo
device=$(busctl --system call net.reactivated.Fprint /net/reactivated/Fprint/Manager net.reactivated.Fprint.Manager GetDefaultDevice | cut -d '"' -f 2)
busctl --system get-property net.reactivated.Fprint "$device" net.reactivated.Fprint.Device num-enroll-stages`

// "Right index", "Left thumb"
function label(finger) {
  const name = String(finger).replace(/-finger$/, "").replace(/-/g, " ")
  return name.charAt(0).toUpperCase() + name.slice(1)
}

// The fingers, as fprintd-list has them: " - #0: left-thumb".
function enrolled(text) {
  const found = String(text).split("\n").map(line => (/^\s*-\s*#\d+:\s*([a-z-]+)\s*$/.exec(line) || [])[1])
  return FINGERS.filter(finger => found.indexOf(finger) >= 0)
}

// How many touches the reader wants for a finger: 0 where it does not say,
// -1 where there is no reader to ask.
function stages(text) {
  const match = /^i (-?\d+)\s*$/m.exec(String(text))
  return match ? Math.max(0, Number(match[1])) : -1
}

function sudo(text) {
  return /^auth.*pam_fprintd/m.test(String(text))
}

// How far an enrolment is, 0 to 1, where the reader does not say how many
// touches it wants: each goes a part of the way that is left.
function share(touches, stages) {
  return stages > 0 ? Math.min(1, touches / stages) : 1 - Math.pow(0.8, touches)
}

const HINTS = {
  "enroll-stage-passed": "Lift your finger, and touch again",
  "enroll-retry-scan": "Lift your finger, and touch again",
  "enroll-remove-and-retry": "Lift your finger, and touch again",
  "enroll-swipe-too-short": "That was too short: touch again",
  "enroll-too-fast": "That was too fast: touch again",
  "enroll-finger-not-centered": "Move your finger to the middle"
}
const FAILURES = {
  "enroll-data-full": "The reader is full. Remove a finger first.",
  "enroll-duplicate": "This finger is added already. Use another.",
  "enroll-disconnected": "The reader was disconnected. Plug it in again."
}

// What a line of fprintd-enroll's means: {passed, done, hint, error}; null
// for one that means nothing here.
function heard(line) {
  const match = /Enroll result: (enroll-[a-z-]+)/.exec(line)
  if (match) {
    const result = match[1]
    if (result === "enroll-completed") return { passed: true, done: true }
    if (HINTS[result]) return { passed: result === "enroll-stage-passed", hint: HINTS[result] }
    return { error: FAILURES[result] || "The finger could not be added. Try again." }
  }
  if (/AlreadyInUse|already in use/i.test(line)) return { error: "The reader is busy. Try again in a moment." }
  if (/PermissionDenied|not authorized/i.test(line)) return { error: "Adding a finger needs your password. Try again." }
  return null
}
