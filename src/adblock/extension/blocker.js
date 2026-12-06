// Nova Ad Block's switch for one site, shared by the service worker
// (background.js) and the menu (popup.js).
//
// A site turned off is kept in storage.local ("off", a list of host names).
// It is the site of the page that counts, the tab's top-level document's,
// never a frame's own: on a page of a site turned off, every frame in it is
// let through and shown too, whatever its site; a site turned off and shown
// in a frame on another site's page is blocked as that page is. Two things
// follow from the list, and sync() makes both again from it:
//
//   - one dynamic rule, allowAllRequests for the pages of those sites, at a
//     priority above every rule the lists make (the build stops if a list's
//     rule reaches it). Chrome takes it for the page's whole frame tree:
//     every request of the page and of its frames loads;
//   - one registered stylesheet, off.css, on those sites' pages (the top
//     frame alone), which sets the custom property every hiding stylesheet
//     is wrapped in a container query against (src/adblock/build), so their
//     boxes show. The frames of such a page get the same sheet as each one
//     loads, from the service worker (background.js).
//
// Chrome keeps the rule across restarts and updates, and the stylesheet
// across restarts but not across an update of the extension: the service
// worker calls sync() each time Chrome loads the extension.

// Above every list rule's priority: src/adblock/build reads this line.
export const OFF_PRIORITY = 1000000;
const OFF_RULE = 1;

// The site a page belongs to, as the switch names it: its host, without a
// leading "www.". Null for what is no website (chrome://, a file, the new
// tab page) and for an address by IPv6, which no match pattern can name
// with its subdomains.
export function siteOf(url) {
  let u;
  try {
    u = new URL(url);
  } catch {
    return null;
  }
  if ((u.protocol !== "http:" && u.protocol !== "https:") || !u.hostname || u.hostname.startsWith("[")) return null;
  return u.hostname.replace(/^www\./, "");
}

// Whether <site> is <host> or one of its subdomains' parent.
function covers(site, host) {
  return host === site || host.endsWith("." + site);
}

export async function offSites() {
  const { off = [] } = await chrome.storage.local.get("off");
  return off;
}

// Whether the blocker is off for the site of <url>, by the list in storage
// or the one given.
export async function isOff(url, sites) {
  const site = siteOf(url);
  return site !== null && (sites || (await offSites())).some(s => covers(s, site));
}

// Turns the blocker off (or on again) for the site of <url>. On again, every
// site that covers it is taken out: the switch shows the state of the page
// it is opened on.
export async function setOff(url, off) {
  const site = siteOf(url);
  if (site === null) return;
  const sites = await offSites();
  const next = off ? [...new Set([...sites, site])] : sites.filter(s => !covers(s, site));
  await chrome.storage.local.set({ off: next });
  await sync(next);
}

// The rule and the stylesheet made again from the list.
export async function sync(sites) {
  sites = sites || (await offSites());
  await chrome.declarativeNetRequest.updateDynamicRules({
    removeRuleIds: [OFF_RULE],
    addRules: sites.length
      ? [{ id: OFF_RULE, priority: OFF_PRIORITY, action: { type: "allowAllRequests" },
           condition: { requestDomains: sites, resourceTypes: ["main_frame"] } }]
      : [],
  });
  const registered = await chrome.scripting.getRegisteredContentScripts({ ids: ["off"] });
  if (!sites.length) {
    if (registered.length) await chrome.scripting.unregisterContentScripts({ ids: ["off"] });
    return;
  }
  const sheet = {
    id: "off", css: ["off.css"], matches: sites.flatMap(s => [`*://${s}/*`, `*://*.${s}/*`]),
    allFrames: false, runAt: "document_start",
  };
  if (registered.length) await chrome.scripting.updateContentScripts([sheet]);
  else await chrome.scripting.registerContentScripts([sheet]);
}

// "dark" for a dark toolbar, "light" for a light one, by the color Nova's
// theme gives Chrome's toolbar (managed storage, from policy); null when
// none is given.
export async function toolbar() {
  let color;
  try {
    ({ toolbar: color } = await chrome.storage.managed.get("toolbar"));
  } catch {
    return null;
  }
  const m = /^#([0-9a-f]{2})([0-9a-f]{2})([0-9a-f]{2})$/i.exec(color || "");
  if (!m) return null;
  const [r, g, b] = m.slice(1).map(h => parseInt(h, 16) / 255).map(c => (c <= 0.04045 ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4));
  return { tone: 0.2126 * r + 0.7152 * g + 0.0722 * b > 0.18 ? "light" : "dark", color: color.toLowerCase() };
}

// The toolbar star's pictures for a toolbar of <tone>, hollow when the
// blocker is off on the page: dark on a light toolbar, light on a dark one.
export function starIcon(tone, off) {
  const name = `icons/star-${tone === "dark" ? "light" : "dark"}${off ? "-off" : ""}`;
  return { 16: `${name}-16.png`, 32: `${name}-32.png` };
}
