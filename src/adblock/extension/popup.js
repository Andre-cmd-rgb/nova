// Nova Ad Block's menu: the site of the tab it is opened on, what was
// blocked on the page shown, a measurement of its load time with and
// without blocking, and the switch that turns the blocker off for the site.
import { isOff, setOff, siteOf, toolbar } from "./blocker.js";

const $ = id => document.getElementById(id);
const show = (id, on) => { $(id).hidden = !on; };
const seconds = ms => `${(ms / 1000).toFixed(1)} s`;

// The number of requests blocked for the page shown: the documents
// background.js counted that are this page's, its frames', or frames' that
// were in it and are gone.
async function blocked(tabId) {
  const frames = await chrome.webNavigation.getAllFrames({ tabId });
  const page = new Set((frames || []).map(f => f.documentId));
  const { documents = [] } = await chrome.storage.session.get("documents");
  const parents = new Map(documents.map(([doc, [, parent]]) => [doc, parent]));
  let n = 0;
  for (const [doc, [count]] of documents) {
    let at = doc;
    for (let hops = 0; at && !page.has(at) && hops < 16; hops++) at = parents.get(at);
    if (at && page.has(at)) n += count;
  }
  return n;
}

async function showCount(tabId) {
  const n = await blocked(tabId);
  $("count").textContent = String(n);
  $("count").dataset.n = String(n);
  $("count-label").textContent = n === 1 ? "ad or tracker blocked on this page" : "ads and trackers blocked on this page";
}

function showSpeed(state, result) {
  for (const s of ["before", "busy", "after", "failed"]) show(`speed-${s}`, s === state);
  if (state === "after") {
    $("with").textContent = seconds(result.with);
    $("without").textContent = seconds(result.without);
    const gain = result.without - result.with;
    $("result").textContent = Math.abs(gain) < 50 ? "About as fast this time"
      : gain > 0 ? `${seconds(gain)} faster this time` : `${seconds(-gain)} slower this time`;
  }
}

async function measure(tabId) {
  showSpeed("busy");
  const result = await chrome.runtime.sendMessage({ measure: tabId });
  if (!result || result.error) showSpeed("failed");
  else showSpeed("after", result);
}

async function main() {
  const bar = await toolbar();
  if (bar) {
    document.documentElement.classList.add("themed", bar.tone);
    document.documentElement.style.setProperty("--toolbar", bar.color);
  }
  const [tab] = await chrome.tabs.query({ active: true, lastFocusedWindow: true });
  const site = tab && tab.url ? siteOf(tab.url) : null;
  if (site === null) {
    $("status").textContent = "Blocks ads and trackers on websites";
    return;
  }
  $("site").textContent = site;
  show("switch", true);
  const off = await isOff(tab.url);
  document.body.classList.toggle("off", off);
  $("switch").setAttribute("aria-checked", String(!off));
  $("status").textContent = off ? "Off on this site" : "Blocking ads and trackers";
  show("page", !off);
  show("speed", !off);
  show("offnote", off);
  const flip = async () => {
    await setOff(tab.url, !off);
    await chrome.tabs.reload(tab.id);
    location.reload();
  };
  $("switch").addEventListener("click", flip);
  $("switch").addEventListener("keydown", e => {
    if (e.key === " " || e.key === "Enter") flip();
  });
  if (off) return;
  await showCount(tab.id);
  // Live while the menu is open: the page goes on loading.
  chrome.storage.onChanged.addListener((changes, area) => {
    if (area === "session" && changes.documents) showCount(tab.id);
  });
  for (const id of ["measure", "again", "retry"]) $(id).addEventListener("click", () => measure(tab.id));
}

main();
