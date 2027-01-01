import QtQuick

// Whether the words and icons of a window read on what is drawn behind them:
// faint() says, a line each, which do at less than WCAG asks: 4.5:1, and 3:1
// for large words and icons. Not asked are what is off, what is over a
// picture, and a tick cut out of its box: the box is filled, or is not.
QtObject {
  function luminance(c) {
    const lin = v => v <= 0.03928 ? v / 12.92 : Math.pow((v + 0.055) / 1.055, 2.4)
    return 0.2126 * lin(c.r) + 0.7152 * lin(c.g) + 0.0722 * lin(c.b)
  }

  function over(top, alpha, under) {
    return Qt.rgba(under.r + (top.r - under.r) * alpha, under.g + (top.g - under.g) * alpha, under.b + (top.b - under.b) * alpha, 1)
  }

  function ratio(one, other) {
    const a = luminance(one), b = luminance(other)
    return (Math.max(a, b) + 0.05) / (Math.min(a, b) + 0.05)
  }

  // In the order Qt paints: an item, then its children by their z, but those
  // below 0 before it.
  function faint(content, paper) {
    const fills = [], said = []

    // The colour behind <x>, <y>, or null where there is a picture.
    const behind = (x, y) => fills.filter(one => x >= one.at.x && x < one.at.right && y >= one.at.y && y < one.at.bottom)
      .reduce((face, one) => one.color === null ? null : one.alpha >= 1 ? one.color : face && over(one.color, one.alpha, face), paper)

    const paint = (item, opacity) => {
      const at = item.mapToItem(content, 0, 0, item.width, item.height)
      const wordy = typeof item.text === "string" && item.font !== undefined && item.color !== undefined
      if (wordy && item.enabled && item.text.trim() !== "" && item.width > 0) {
        const icon = /^[\ue000-\uf8ff\u{f0000}-\u{fffff}]+$/u.test(item.text.trim())
        const face = icon && Qt.colorEqual(item.color, paper) ? null : behind(at.x + at.width / 2, at.y + at.height / 2)
        const large = icon || item.font.pixelSize >= (item.font.bold ? 18.5 : 24)
        const reads = face && ratio(over(item.color, item.color.a * opacity, face), face)
        if (face && reads < (large ? 3 : 4.5)) said.push("“" + item.text.trim().slice(0, 40) + "” is " + reads.toFixed(2) + ":1, " + item.color + " on " + face)
      } else if (item.radius !== undefined && item.color !== undefined) {
        fills.push({ at: at, color: item.color, alpha: item.color.a * opacity })
      } else if (item.source !== undefined && item.status === Image.Ready && item.sourceSize !== undefined) {
        fills.push({ at: at, color: null })
      }
    }

    const visit = (item, opacity) => {
      if (!item.visible || item.opacity === 0 || item.faded === true) return
      const here = opacity * item.opacity
      const children = Array.from(item.children).sort((a, b) => a.z - b.z)
      children.filter(child => child.z < 0).forEach(child => visit(child, here))
      paint(item, here)
      children.filter(child => child.z >= 0).forEach(child => visit(child, here))
    }

    visit(content, 1)
    return Array.from(new Set(said))
  }
}
