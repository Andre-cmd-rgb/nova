.pragma library

// What the views of before pages.json take, by names of their own, until
// each takes `info` and `run` (README.md). Then its line here can go, and
// with the last one this file.

// By view: its properties, each from the page; and the section it is about,
// where that is not the page's first.
const VIEWS = {
  DisplaysView: { listing: page => page.section("displays") },
  NightLightView: { section: "nightlight", settings: page => page.section("nightlight") },
  KeyboardView: { input: page => page.section("input") },
  PrintersView: { focusPrinter: page => String(page.args.printer || ""), focusJob: page => String(page.args.job || "") },
  FirmwareView: { monitor: page => page.section("has").firmware === true }
}

function sectionOf(name) {
  return VIEWS[name] ? VIEWS[name].section : undefined
}

function adopt(name, view, page, run) {
  const old = VIEWS[name] || {}
  for (const key in old) if (typeof old[key] === "function") page.give(view, key, () => old[key](page))
  const on = (signal, then) => {
    if (view[signal] && view[signal].connect) view[signal].connect(then)
  }
  on("command", run)
  on("discoveryStarted", () => page.discoveryStarted())
  for (const signal of ["expired", "reread", "finished"]) on(signal, () => page.settings.load())
  on("checking", () => page.viewOf("FirmwareView")?.check())
}
