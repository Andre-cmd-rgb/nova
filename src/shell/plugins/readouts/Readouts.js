.pragma library

// The arithmetic of the bar's CPU, Graphics and Memory readouts.

// /proc/stat's first line as the time busy and the time passed, in jiffies.
// Waiting for the disk is idle time; guest time is in user time already.
function parseCpu(text) {
  var line = String(text || "").split("\n", 1)[0]
  var fields = line.trim().split(/\s+/)
  if (fields[0] !== "cpu" || fields.length < 5) return null
  var n = fields.slice(1, 9).map(function (f) { return Number(f) || 0 })
  while (n.length < 8) n.push(0)
  var idle = n[3] + n[4]
  var total = n.reduce(function (sum, value) { return sum + value }, 0)
  return { busy: total - idle, total: total }
}

// Whole percent between two parseCpu samples; -1 for none.
function cpuPercent(before, now) {
  if (!before || !now) return -1
  var total = now.total - before.total
  if (!(total > 0)) return -1
  return clamp(Math.round(100 * (now.busy - before.busy) / total))
}

// In kB. Total less available is the number free and btop show.
function parseMemory(text) {
  var total = -1, available = -1
  var lines = String(text || "").split("\n")
  for (var i = 0; i < lines.length; i++) {
    var line = lines[i]
    if (line.indexOf("MemTotal:") === 0) total = parseInt(line.slice(9), 10)
    else if (line.indexOf("MemAvailable:") === 0) available = parseInt(line.slice(13), 10)
    if (total >= 0 && available >= 0) break
  }
  if (!(total > 0) || !(available >= 0)) return null
  return { totalKb: total, usedKb: Math.max(0, total - available) }
}

function memoryPercent(memory) {
  return memory ? clamp(Math.round(100 * memory.usedKb / memory.totalKb)) : -1
}

// "7.4", "31" (1 GB = 1024 MB).
function gigabytes(kb) {
  var gb = kb / 1048576
  return gb < 10 ? gb.toFixed(1) : String(Math.round(gb))
}

function memoryWords(memory) {
  if (!memory) return ""
  return gigabytes(memory.usedKb) + " of " + gigabytes(memory.totalKb) + " GB in use"
}

// The drivers whose busy share is read (bin/drm-cards).
var readable = { i915: "Intel", xe: "Intel", amdgpu: "AMD" }

function maker(driver) {
  if (readable[driver]) return readable[driver]
  if (driver === "nvidia" || driver === "nouveau" || driver === "nova_core") return "NVIDIA"
  return ""
}

// bin/drm-cards' lines, tab-separated: name, driver, runtime power state, "1" for
// the firmware's card, "1" with a screen connected, "idle" or "busy", and the file
// to read, empty for a card that is not read.
function parseCards(text) {
  var cards = []
  String(text || "").split("\n").forEach(function (line) {
    var f = line.split("\t")
    if (f.length < 3 || f[0] === "") return
    cards.push({ name: f[0], driver: f[1], runtime: f[2], bootVga: f[3] === "1", connected: f[4] === "1",
      kind: f[5] || "", file: f[6] || "" })
  })
  return cards
}

// The card that draws the desktop: awake with a screen connected, else the one
// the firmware started on.
function chooseCard(cards) {
  var usable = cards.filter(function (c) { return c.file !== "" && c.runtime !== "suspended" })
  var driving = usable.filter(function (c) { return c.connected })
  if (driving.length > 0) return driving[0]
  var first = usable.filter(function (c) { return c.bootVga })
  return first.length > 0 ? first[0] : null
}

function otherCards(cards, chosen) {
  return cards.filter(function (c) { return !chosen || c.name !== chosen.name }).map(function (c) {
    return { name: c.name, maker: maker(c.driver), off: c.runtime === "suspended" }
  })
}

// An "idle" file holds the milliseconds the card has slept in all, a "busy" one
// the percentage. -1 for no reading.
function gpuPercent(kind, before, now, elapsedMs) {
  if (kind === "busy") return isFinite(now) ? clamp(Math.round(now)) : -1
  if (!isFinite(before) || !isFinite(now) || !(elapsedMs > 0)) return -1
  return clamp(Math.round(100 - 100 * (now - before) / elapsedMs))
}

function number(text) {
  var value = parseInt(String(text || "").trim(), 10)
  return isNaN(value) ? NaN : value
}

function graphicsWords(chosen, percent, others) {
  var lines = []
  if (chosen) {
    var name = maker(chosen.driver)
    lines.push((name !== "" ? name + " graphics" : "Graphics") + (percent >= 0 ? ": " + percent + "% in use" : ""))
  } else {
    lines.push("Graphics: no reading on this computer")
  }
  others.forEach(function (c) {
    lines.push((c.maker !== "" ? c.maker + " graphics card" : "Graphics card") + ": " + (c.off ? "off" : "on"))
  })
  return lines.join("\n")
}

function clamp(value) {
  return Math.max(0, Math.min(100, value))
}
