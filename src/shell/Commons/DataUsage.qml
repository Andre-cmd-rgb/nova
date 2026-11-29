pragma Singleton
import QtQuick

// The month's data on the mobile network as the shell shows it, on the bar's
// card and in Settings → Mobile Data alike: how much was used, and the day
// the count starts again (the `mobile-data` CLI keeps both). Each had a way
// of its own, and 1.5 MB on the card was 2 MB in Settings;
// tests/unit/shell/single-source.bats finds another.
QtObject {
  // A count of bytes, decimal, as a plan's allowance is counted and as the
  // Finder says sizes: "999 B", "1.5 KB", "2.5 MB", "1.00 GB". Not a count,
  // or less than none, is none.
  function bytes(value) {
    var n = Number(value)
    if (!isFinite(n) || n < 0) n = 0
    if (n < 1000) return Math.round(n) + " B"
    if (n < 1e6) return (n / 1e3).toFixed(1) + " KB"
    if (n < 1e9) return (n / 1e6).toFixed(1) + " MB"
    return (n / 1e9).toFixed(2) + " GB"
  }

  // The day the count starts again, "2026-12-01" as "Dec 1"; "" for none.
  function resetDay(iso) {
    var d = new Date(String(iso || "") + "T00:00:00")
    return isNaN(d.getTime()) ? "" : Qt.formatDate(d, "MMM d")
  }
}
