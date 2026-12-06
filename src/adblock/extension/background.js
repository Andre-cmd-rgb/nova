// Nova Ad Block's service worker. Chrome's own engine blocks (the rulesets
// in the manifest); this keeps the count the menu shows, draws the toolbar
// star, puts the switch for one site's stylesheet in the frames of the
// site's pages and keeps the switch in step after a start or an update, and
// measures a page's load time for the menu. It sends nothing anywhere, and
// puts no script in pages, only that stylesheet: the extension's pages and
// this worker may connect to nothing (the manifest's
// content_security_policy).
import { OFF_PRIORITY, isOff, offSites, starIcon, sync, toolbar } from "./blocker.js";

const WEB = ["http://*/*", "https://*/*"];
const OWN = chrome.runtime.getURL("");
const MEASURE_RULE = 2;
const KEPT = 2000;

// The count: each request Chrome refused (net::ERR_BLOCKED_BY_CLIENT, which
// Chrome reports for what a blocking rule stopped) or sent to a stand-in in
// the extension (a redirect rule), by the document that asked for it. A
// frame refused outright counts for the page that holds it. What an allow
// rule let through is no error and is not counted. The menu adds up the
// documents of the page shown (webNavigation.getAllFrames), and frames
// already gone by the parent each was seen with, so the number is this
// page's, not the tab's: a navigation starts a new document at nothing, a
// page back from Chrome's cache comes back with its own number. In
// storage.session, which the menu reads and Chrome empties when it quits;
// the latest KEPT documents only.
let documents = null;
// Whether the blocker was off for each page (top-level document) as it
// loaded (below). In storage.session too, the latest KEPT pages.
let pages = null;
const loaded = chrome.storage.session.get(["documents", "pages"]).then(({ documents: d = [], pages: p = [] }) => {
  documents = new Map(d);
  pages = new Map(p);
});
let writing = 0;

// <value> for <key> in <map> (documents or pages), as its newest entry, the
// oldest dropped past KEPT; both written to storage.session a moment later.
function keep(map, key, value) {
  map.delete(key);
  map.set(key, value);
  for (const old of map.keys()) {
    if (map.size <= KEPT) break;
    map.delete(old);
  }
  writing ||= setTimeout(() => {
    writing = 0;
    chrome.storage.session.set({ documents: [...documents], pages: [...pages] });
  }, 200);
}

function count(request) {
  const frame = request.type === "sub_frame";
  const doc = frame ? request.parentDocumentId : request.documentId;
  if (!doc) return;
  const parent = frame ? "" : request.parentDocumentId || "";
  loaded.then(() => {
    const [n, before] = documents.get(doc) || [0, ""];
    keep(documents, doc, [n + 1, parent || before]);
  });
}

chrome.webRequest.onErrorOccurred.addListener(request => {
  if (request.error === "net::ERR_BLOCKED_BY_CLIENT") count(request);
}, { urls: WEB });
chrome.webRequest.onBeforeRedirect.addListener(request => {
  if (request.redirectUrl.startsWith(OWN)) count(request);
}, { urls: WEB });

// The switch for one site in the frames of its pages (blocker.js): every
// frame of a page of a site the blocker is off for gets off.css as it
// loads, whatever the frame's own site, so that what the page lets through
// shows too. The page itself has the sheet from its start, registered.
// Whether the blocker is off for a page is settled as the page loads, by
// its site then, and kept for that document: a frame added later follows
// the page as it loaded, and a page back from Chrome's cache, or a
// prerendered page as it is shown, keeps what it had. The menu loads the
// page again when its switch is turned.
chrome.webNavigation.onCommitted.addListener(async nav => {
  if (nav.tabId < 0) return;
  await loaded;
  if (nav.parentFrameId === -1) {
    keep(pages, nav.documentId, pages.has(nav.documentId) ? pages.get(nav.documentId) : await isOff(nav.url));
    return;
  }
  const page = await pageOf(nav.parentDocumentId);
  if (!page || !(pages.has(page.documentId) ? pages.get(page.documentId) : await isOff(page.url))) return;
  // Refused for a frame already gone, or one no extension may reach.
  await chrome.scripting.insertCSS({ target: { tabId: nav.tabId, documentIds: [nav.documentId] }, files: ["off.css"] })
    .catch(() => {});
});

// The page (top-level document) that the document <documentId> is in, or
// is: its document and address; null for one gone.
async function pageOf(documentId) {
  for (let hops = 0; documentId && hops < 32; hops++) {
    const frame = await chrome.webNavigation.getFrame({ documentId }).catch(() => null);
    if (!frame) return null;
    if (!frame.parentDocumentId) return { documentId, url: frame.url };
    documentId = frame.parentDocumentId;
  }
  return null;
}

// The star: dark on a light toolbar, light on a dark one, as Nova's theme
// colors it; hollow on a page of a site the blocker is off for. Chrome
// forgets a tab's own picture at each navigation, so it is set again as
// each page of such a site commits.
async function hollow(tabId, tone) {
  await chrome.action.setIcon({ tabId, path: starIcon(tone, true) });
  await chrome.action.setTitle({ tabId, title: "Nova Ad Block is off on this site" });
}

// Every star: the toolbar's, and each open tab's on a site the blocker is
// off for.
async function paint() {
  const bar = await toolbar();
  await chrome.action.setIcon({ path: starIcon(bar && bar.tone, false) });
  const sites = await offSites();
  if (!sites.length) return;
  for (const tab of await chrome.tabs.query({})) {
    if (tab.url && (await isOff(tab.url, sites))) await hollow(tab.id, bar && bar.tone).catch(() => {});
  }
}

chrome.webNavigation.onCommitted.addListener(async page => {
  if (page.frameId !== 0 || !(await isOff(page.url))) return;
  const bar = await toolbar();
  await hollow(page.tabId, bar && bar.tone);
}, { url: [{ schemes: ["http", "https"] }] });

chrome.storage.onChanged.addListener((changes, area) => {
  if (area === "managed") paint();
});

// What Chrome forgets when it unloads the extension (to update it, when it
// quits, when the extension is turned off in chrome://extensions): the
// stars, and at an update the switch's stylesheet. Chrome empties
// storage.session then too, so a mark there tells each start of this
// worker whether it is the first since Chrome loaded the extension; the
// first one paints the stars and makes the switch again.
const starting = chrome.storage.session.get("started").then(async ({ started }) => {
  if (started) return;
  await chrome.storage.session.set({ started: true });
  await Promise.all([paint(), sync()]);
});
// Chrome starts the worker for these, so the first start comes at once.
chrome.runtime.onInstalled.addListener(() => starting);
chrome.runtime.onStartup.addListener(() => starting);

// A measurement cut short leaves no tab unblocked.
chrome.declarativeNetRequest.updateSessionRules({ removeRuleIds: [MEASURE_RULE] });

// The tab loaded again, bypassing the cache, and the time from the start of
// the navigation to the page's load event, in milliseconds.
function reload(tabId) {
  return new Promise((done, fail) => {
    let started = 0;
    const before = e => {
      if (e.tabId === tabId && e.frameId === 0) started = e.timeStamp;
    };
    const after = e => {
      if (e.tabId === tabId && e.frameId === 0 && started) finish(() => done(Math.round(e.timeStamp - started)));
    };
    const failed = e => {
      if (e.tabId === tabId && e.frameId === 0) finish(() => fail(new Error(e.error)));
    };
    const timer = setTimeout(() => finish(() => fail(new Error("timeout"))), 60000);
    const finish = then => {
      clearTimeout(timer);
      chrome.webNavigation.onBeforeNavigate.removeListener(before);
      chrome.webNavigation.onCompleted.removeListener(after);
      chrome.webNavigation.onErrorOccurred.removeListener(failed);
      then();
    };
    chrome.webNavigation.onBeforeNavigate.addListener(before);
    chrome.webNavigation.onCompleted.addListener(after);
    chrome.webNavigation.onErrorOccurred.addListener(failed);
    chrome.tabs.reload(tabId, { bypassCache: true });
  });
}

// The page loaded without blocking (a session rule that lets every request
// of this tab through), then with it, so it is left blocked.
async function measure(tabId) {
  await chrome.declarativeNetRequest.updateSessionRules({
    removeRuleIds: [MEASURE_RULE],
    addRules: [{ id: MEASURE_RULE, priority: OFF_PRIORITY, action: { type: "allowAllRequests" },
                 condition: { tabIds: [tabId], resourceTypes: ["main_frame", "sub_frame"] } }],
  });
  let without;
  try {
    without = await reload(tabId);
  } finally {
    await chrome.declarativeNetRequest.updateSessionRules({ removeRuleIds: [MEASURE_RULE] });
  }
  return { without, with: await reload(tabId) };
}

chrome.runtime.onMessage.addListener((message, sender, reply) => {
  if (sender.id !== chrome.runtime.id || !Number.isInteger(message.measure)) return false;
  measure(message.measure).then(reply, e => reply({ error: String(e.message || e) }));
  return true;
});
