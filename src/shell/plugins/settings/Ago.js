.pragma library

// How long ago <then> was, seconds since 1970 as <now> is: "just now",
// "5 minutes ago", "3 hours ago", "2 days ago".
function ago(then, now) {
  const seconds = Math.max(0, now - then)
  const said = (count, unit) => count + " " + unit + (count === 1 ? "" : "s") + " ago"
  if (seconds < 60) return "just now"
  if (seconds < 3600) return said(Math.floor(seconds / 60), "minute")
  if (seconds < 86400) return said(Math.floor(seconds / 3600), "hour")
  return said(Math.floor(seconds / 86400), "day")
}
