.import "../../Commons/ThemeThumbnails.js" as ThemeThumbnails

// The picture picker's list: the pictures a request brings, what each is
// called, which of them a filter keeps, and the colours one gives a theme.

function fileOf(path) {
  return String(path || "").split("/").pop()
}

function nameOf(path) {
  return fileOf(path).replace(/\.[^.]+$/, "")
}

// "/w/tokyo-night+folds.jpg" is "Tokyo Night · Folds".
function captionOf(path) {
  return nameOf(path).replace(/\+/g, " · ").replace(/[-_]+/g, " ").replace(/(^|\s)\S/g, letter => letter.toUpperCase())
}

// The pictures in <text>, a line each: the path and, after a tab each, its
// thumbnail's and the name of the added folder it is in. One with no
// thumbnail named is shown as itself; one whose thumbnail is empty
// (nova-theme could make none) is not decoded at all, and shows its name.
function parse(text) {
  return merge([], String(text || "").split("\n").map(line => line.split("\t")).filter(([path]) => !!path)
    .map(([path, thumbnail = path, folder = ""]) => {
      const caption = captionOf(path)
      return { path, thumbnail, folder, caption, words: (caption + " " + nameOf(path) + " " + folder).toLowerCase() }
    }))
}

// <images>, and those of <more> that are not in them yet.
function merge(images, more) {
  const paths = new Set(images.map(image => image.path))
  return images.concat(more.filter(({ path }) => !paths.has(path) && !!paths.add(path)))
}

// Whether <thumbnail> is one of nova-theme's own, shown as it is. Any other
// path may be anything (a pipe, an SVG naming one): a copy is shown.
function isThemeThumbnail(thumbnail, stateHome, share) {
  return ThemeThumbnails.isThumbnail(thumbnail, stateHome, share)
}

// Each image's place among those <filter> keeps, -1 for one it drops: "lake
// at" keeps lake_at_dawn.png, as its name and its caption are looked in.
function positions(images, filter) {
  const typed = String(filter || "").toLowerCase()
  let kept = 0
  return images.map(image => image.words.includes(typed) ? kept++ : -1)
}

// Where the image at <path> is in <images>; the first for one not there.
function indexOf(images, path) {
  return Math.max(0, images.findIndex(image => image.path === path))
}

// A request for backgrounds, rather than for themes, whose pictures are
// nova-theme's previews.
function areBackgrounds(images) {
  return !images.some(image => image.path.includes("/nova/theme-previews/"))
}

// What a colors.toml has for <key>, "" for nothing.
function valueOf(toml, key) {
  const found = new RegExp("^" + key + "\\s*=\\s*\"([^\"]*)\"", "m").exec(String(toml || ""))
  return found ? found[1] : ""
}

// How the theme with this colors.toml reads its picture: "auto", "dark" or
// "light"; "" for a theme with colours of its own. <chosen> is the word
// `nova-theme adaptive` keeps, over the theme's.
function adaptiveMode(toml, chosen) {
  const written = valueOf(toml, "adaptive")
  const word = written && (String(chosen || "").trim() || written)
  return word === "daylight" ? valueOf(toml, "mode") : word
}

// The colours `nova-theme palette` took from a picture, null for none.
function swatch(toml) {
  const ground = valueOf(toml, "background")
  const hues = ["accent", "red", "orange", "yellow", "green", "cyan", "blue", "magenta"].map(key => valueOf(toml, key)).filter(Boolean)
  return ground && hues.length > 0 ? { ground, ink: valueOf(toml, "foreground"), hues } : null
}
