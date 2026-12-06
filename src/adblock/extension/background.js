// Nova Ad Block's service worker. Chrome's own engine blocks (the rulesets
// in the manifest); this keeps the count the menu shows, draws the toolbar
// star, keeps the switch for one site in step after a start or an update,
// and measures a page's load time for the menu. It sends nothing anywhere:
// the extension's pages and this worker may connect to nothing (the
// manifest's content_security_policy).
import { OFF_PRIORITY, isOff, starIcon, sync, toolbar } from "./blocker.js";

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
const loaded = chrome.storage.session.get("documents").then(({ documents: kept = [] }) => {
  documents = new Map(kept);
});
let writing = 0;

function count(request) {
  const frame = request.type === "sub_frame";
  const doc = frame ? request.parentDocumentId : request.documentId;
  if (!doc) return;
  const parent = frame ? "" : request.parentDocumentId || "";
  loaded.then(() => {
    const [n, before] = documents.get(doc) || [0, ""];
    documents.delete(doc);
    documents.set(doc, [n + 1, parent || before]);
    for (const old of documents.keys()) {
      if (documents.size <= KEPT) break;
      documents.delete(old);
    }
    writing ||= setTimeout(() => {
      writing = 0;
      chrome.storage.session.set({ documents: [...documents] });
    }, 200);
  });
}

chrome.webRequest.onErrorOccurred.addListener(request => {
  if (request.error === "net::ERR_BLOCKED_BY_CLIENT") count(request);
}, { urls: WEB });
chrome.webRequest.onBeforeRedirect.addListener(request => {
  if (request.redirectUrl.startsWith(OWN)) count(request);
}, { urls: WEB });

// The star: dark on a light toolbar, light on a dark one, as Nova's theme
// colors it; hollow on a page of a site the blocker is off for. Chrome
// forgets a tab's own picture at each navigation, so it is set again as
// each page of such a site commits.
async function paint() {
  const bar = await toolbar();
  await chrome.action.setIcon({ path: starIcon(bar && bar.tone, false) });
}

chrome.webNavigation.onCommitted.addListener(async page => {
  if (page.frameId !== 0 || !(await isOff(page.url))) return;
  const bar = await toolbar();
  await chrome.action.setIcon({ tabId: page.tabId, path: starIcon(bar && bar.tone, true) });
  await chrome.action.setTitle({ tabId: page.tabId, title: "Nova Ad Block is off on this site" });
}, { url: [{ schemes: ["http", "https"] }] });

chrome.storage.onChanged.addListener((changes, area) => {
  if (area === "managed") paint();
});

function start() {
  paint();
  sync();
}
chrome.runtime.onInstalled.addListener(start);
chrome.runtime.onStartup.addListener(start);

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
