# Nova Ad Block

Nova's own ad blocker for Chrome (and Chromium): a Manifest V3 extension that runs no script in pages and sends nothing anywhere. Chrome's own engine (declarativeNetRequest) matches every request against static rulesets made from filter lists when Nova is built, and stylesheets made from the same lists hide what is left of ads on the page. Its star in the toolbar opens a small menu: what was blocked on the page, how much faster it loads, and a switch that turns it off for one site.

| File | What it is |
|---|---|
| `lists/` | EasyList, EasyPrivacy and EasyList Italy, as their authors publish them (`tools/adblock-lists`) |
| `src/` | `nova-adblock-rules`: each list made into one of Chrome's rulesets, and the lists' element hiding into stylesheets |
| `extension/` | the manifest, Nova's own selectors (`hide.css`), the stand-ins requests are redirected to, the star (`star.svg`), the service worker (`background.js`), the menu (`popup.*`) and what both share (`blocker.js`) |
| `signing-key.pem` | the key the CRX is signed with, which fixes the extension's ID |
| `build` | the extension built, packed as a CRX3, signed, with its update manifest and policy |
| `version-sum` | the extension's version, and a sum of what it is made from (`tools/adblock-lists`) |

## How Chrome takes it

Chrome on Linux installs an extension from outside its Web Store only by policy. Its `ExtensionSettings` (or `ExtensionInstallForcelist`) names the extension's ID and an update URL, which may be `http`, `https` or `file`; Chrome reads the update manifest there, fetches the CRX it names, checks the CRX's signature against the ID, and installs it in every profile. Windows and macOS refuse an extension from outside the store unless the computer is managed; Linux does not. Without more, later updates would come from the `update_url` in the installed copy's own manifest; the policy's `override_update_url: true` makes Chrome take every update from the policy's URL instead, so the manifest names the same file only for tidiness.

Nova installs:

- `/usr/share/nova/browser/adblock/nova-adblock.crx` and `updates.xml`;
- `/etc/opt/chrome/policies/managed/nova-adblock.json` (and Chromium's): `installation_mode: normal_installed`, on in every profile from the start, and turned off in `chrome://extensions` by whoever wants it off. It cannot be removed there. `override_update_url: true`: updates come only from Nova's file.

`ExtensionSettings` is one policy, taken from one file: Chrome does not merge it across the folder's files, takes the one whose name sorts last, and says so in `chrome://policy`. Settings of your own for other extensions go into `nova-adblock.json`, beside Nova's entry (pacman keeps the edited file across updates). A second file with its own `ExtensionSettings` either loses to Nova's or replaces it, and the ad blocker is then not installed.

Other routes, and why not: `--load-extension` is gone from Google's builds since Chrome 137; a file in `/usr/share/google-chrome/extensions` installs an extension as another program's, which each profile can remove for good, where the policy keeps it in every profile and says why it is there.

The CRX is checked once it is built (`tests/unit/browser/adblock.bats`: the format, the signature, the ID, the icons, the wrapped sheets), and in Chrome itself by `tools/adblock-check`, which opens a page of known ads and ordinary requests in this computer's Chrome, in a sandbox: first without Nova's policies, where all of it must load, then with Nova's policies and files in place of the computer's, as an update leaves them. It then drives the menu over Chrome's DevTools protocol: its count against what the page saw blocked, the theme's color, the switch off and on through a restart and an update, and Measure.

The signing key is in the repository on purpose: a CRX3 must be signed, and the key fixes the ID. It is safe because of `override_update_url`: Chrome takes the extension, and every update of it, only from the file the policy names, under `/usr`, which only root writes. A copy signed with the same key elsewhere is never offered to it. GitHub may flag the key as a leaked secret; it is not one.

## The rules

`nova-adblock-rules` reads each list's network filters (Adblock Plus syntax) and writes Chrome's rules:

- `||site^` with the same options become one rule with every site in `requestDomains`. That is most of each list, and what fits them under Chrome's limit: the three lists' ~110,000 network filters are some 14,000 rules. Chrome enables an extension's rulesets for sure only up to 30,000 rules in all, so the build fails above that.
- Any other pattern is a `urlFilter`, written as the list writes it. The options become their conditions: the resource types, `third-party`, `domain=`, `match-case`, `method=`.
- A regular expression (`/^https?:\/\/.*\.(club|xyz)\//`) is a `regexFilter` when Chrome takes it: RE2's syntax (no lookarounds, no backreferences), and under the memory Chrome gives each one. `src/regex.rs` reads the expression and estimates its size, fitted to what Chrome 158 says of the lists' own (its tests hold them). Of the 34 in the lists of 3 December 2026, 13 are rules, 16 are too big for Chrome (`\w{30,}`, `.{100,}`, 25 alternatives) and 5 are popups. Chrome takes 1,000 at most, and the build fails above that.
- A redirect (`$redirect=noop.js`, `$rewrite=abp-resource:blank-mp4`) sends the request to a stand-in in the extension (below).
- A redirect wins over a block of the same request, an exception (`@@`) over both, and `$important` over exceptions, its redirect over its block: the rules' priorities are 1 to 5 in that order. `$document` exceptions allow all a page loads (`allowAllRequests`).
- Left out, never guessed at: popups, whole pages blocked (`$document`), `csp=`, `redirect-rule=`, and a filter whose site is no plain name (`example.*`). A filter is left out whole rather than made broader. The build says how many of each.

What is left out loads as it would without the blocker.

## Redirects

A page that waits for a tracker's script, or plays a video ad before its own, breaks when the request is blocked; the lists answer it with a stand-in instead. Nova's are in `extension/stand-ins`, and each does nothing:

| Stand-in | For the lists' names |
|---|---|
| `noop.js`, a script that is only a comment | `noop.js`, `noopjs`, `abp-resource:blank-js`, and `chartbeat.js`, `googletagmanager_gtm.js`, `fingerprint2.js` |
| `noop.json`, `{}` | `noopjson` |
| `noop.txt`, empty | `noop.txt`, `nooptext` |
| `1x1.gif`, a clear pixel | `1x1.gif` |
| `blank.mp4`, one black frame (made with ffmpeg) | `abp-resource:blank-mp4` |

Other ad blockers answer `chartbeat.js` and the two after it with a script that stands in for the tracker's own, so that a page that calls it goes on; Nova runs no script on pages, so they get the empty one. A name with no stand-in stops the build (`src/filter.rs` maps them). In the lists of 3 December 2026, 37 filters redirect, all taken: 7 in EasyList, video ads swapped for a blank video, and 30 in EasyPrivacy, trackers' scripts swapped for empty ones (Chartbeat's everywhere, 18 small sites that serve a tracker from their own name, Bitdefender's statistics, …). One more, `@@…$redirect-rule`, takes back a redirect it has none of, and is left out.

Chrome redirects a request only when the extension may reach both the site asked and the page asking, so the manifest asks for every site (`host_permissions`), and `chrome://extensions` says it may read and change all data on all websites. It runs no script in pages, so it reads nothing of them (what its service worker sees is under The menu, below). Without it, Chrome would drop the redirect, and since the redirect outranks the block, the request would load. Chrome gives an extension its policy installs a new permission without asking: an update from 2026.12.3, which had none, stays on, with every site granted (tested in a sandbox). The stand-ins are `web_accessible_resources`, which a redirect needs: a page can load one, and so tell that Nova Ad Block is there, as it can for any extension that has them.

## Hiding

The lists' element hiding (`##`) is made into stylesheets in the extension's `hiding/`, and `hiding.json` says where each goes, in the form of a manifest's `content_scripts`; the build makes it the manifest's. Chrome injects the CSS itself: no script runs. `src/hiding.rs`:

- A generic rule (`##.ad-banner`, some 14,000) hides on every page, in `hiding/generic.css`. It is off on the sites whose generic hiding the lists turn off: `@@||site^$generichide` (or `$elemhide`, or `$document`), 187 sites and 8 globs.
- A site's exception (`site#@#.ad_box`) takes one selector off on that site. Some 300 generic selectors have one, from about 480 sites. They go into four small sheets (`generic-1.css` to `generic-4.css`), sorted so that the sites that except them together share one; each is off on the sites that except one of its selectors. Such a site loses the other selectors of that small sheet too (89 at most), never the generic sheet's, and gets them back in its own sheet when it has one. An exception with no site (`#@#.ad_box`) takes the selector off everywhere.
- A site's rule (`msn.com,bing.com##.box`, `~m.site.com` for where not) hides on its sites only, in a sheet for the site; sites with the same rules share one. Each sheet is an entry of the manifest, which costs every Chrome page process memory and Chrome's start time (below), so only the 150 sites with the most rules have one: msn.com, yahoo.com, bing.com, youtube.com, x.com, linkedin.com, nytimes.com, corriere.it, subito.it, and 14 more Italian ones among them. The other 10,450 sites' rules, some 19,000 selectors, are left out: their ads are blocked all the same, and an empty box may stay.
- `#?#` rules whose only extended syntax is `:-abp-has()` become CSS's own `:has()`. The rest of the extended syntax (`:has-text()`, `:xpath()`, style changes) needs a script, and is left out with rules for `example.*` sites, which a match pattern cannot name, and scripts (`##+js()`).
- Every selector is read as Chrome reads it (`src/selector.rs`), and one Chrome would refuse (a `:has()` inside another, a pseudo-class it has not) is left out alone: in CSS one bad selector drops the whole rule. A rule of a sheet holds 50 selectors at most.
- A generic selector whose subject is the page itself or any element at all (`body`, `html`, `:root`, `*`, `:not(.a)` alone, `*:has(+ .b)`) is left out too (`selector::page_wide`): one from a list in error would blank every page until the next update. A site's own rule (`site.com##body`) stays, as it hides that site only.

In the lists of 3 December 2026 that is 14,082 generic selectors, 150 sites' sheets in 146 files, 151 entries and 350 KB; left out, 370 selectors with extended syntax, 5 Chrome would refuse, 40 scripts, 244 rules for `example.*` sites and 19,347 site selectors past the 150.

`hide.css` holds Nova's own selectors, which go into the generic sheet: what the lists do not hide on every page. They are the boxes of ad frames the rules block, which Chrome would fill with an error page (`iframe[src*="googlesyndication.com"]`, `doubleclick.net`'s, `amazon-adsystem.com`'s), AMP's `amp-embed` and `amp-sticky-ad`, and Taboola's `[id^="taboola-"]`: an ad network's own markup, never a class a site may use for its own content, such as `ad` or `banner`. The others it had are the lists' own now, often narrower (`ins.adsbygoogle[data-ad-client]` for `ins.adsbygoogle`), as the lists' exceptions are written for them.

### Where hiding stays off

`src/exempt.rs` makes the lists' exceptions into `exclude_matches` and `exclude_globs`. An exception for one path is taken for its whole site: hiding is off on more pages, never on more. What a match pattern cannot name (`||music.amazon.`, `||www.google.*/search?`, `://192.168.`) becomes a glob, with the list's `^` and `?` as `*`. The exceptions count for `hide.css` too: a `#@#` that names one of its selectors, or a narrower or broader one (`indianexpress.com#@##taboola-below-article-1`), takes it off there.

Two things stop the build instead: an exception for no one site, which would turn hiding off on every page of a domain or on all of them, and a list that stops hiding one of `hide.css`'s selectors everywhere, where the selector comes out. An exception names no one site when its host is a top-level domain alone (`@@||com^`, `@@*.info^`), a registry's second level under a country code (`@@||co.uk^`, `domain=com.au`), a label many sites share before any domain (`@@|https://www.`), a name of one character on any top-level domain (`@@||a.*^`), or nothing (`@@|https://`, `@@.online/`). A label with a wildcard in it names nothing of its own (`@@||www*.`, `@@||x*.co.uk^`), and neither does the first of a pattern with no `||` or `://`, which may be the end of a longer name (`a.co` is in every nvidia.com address; `@@ads.example.com/` names example.com). The registries' labels are a short rule in `src/exempt.rs` (co, com, net, org, ac, gov, ne, or, …), not the Public Suffix List, so a hosting service's domain is a site to it: easylist's `@@||github.io^$generichide` turns hiding off on every github.io page, as the list means and as uBlock Origin does too. A country's government and schools (`gov.uk`, `edu.au`) are one site to an exception of one selector, which costs only that selector there, but not to one that turns all hiding off.

The build puts each entry of `hiding.json` into the manifest as a content script: unlike one registered while Chrome runs, it can be kept off pages by globs. It wraps each sheet so that the menu's switch can turn hiding off for one site (below).

## The menu

The star is Nova's own (Material Design Icons' star-four-points, as in the bar), pinned in the toolbar by the policy (`toolbar_pin: force_pinned`). It is dark on a light toolbar and light on a dark one: Chrome tells an extension nothing of its theme, so `nova-browser-theme`, which gives Chrome's toolbar the theme's color, gives the extension the same color as policy of its own (`3rdparty`, read as managed storage), and the menu takes it too. On a site the blocker is off for, the star is hollow. The menu shows:

- **The site**, and the switch that turns the blocker off there. It goes by the site of the page, the one in the address bar, never by a frame's own: off, the site's pages load as without the blocker, with every frame in them, of any site, while the site in a frame on another site's page is blocked as that page is. Chrome lets every request of such a page through, its frames' too (one `allowAllRequests` rule on the site's pages, which Chrome takes for the whole frame tree, above every list rule; the build stops if a list's rule reaches it), and the stylesheets stop hiding: each is wrapped in a container query on a custom property (`@container not style(--nova-off-…: 1)`, a name of each version's) that only `off.css` sets. The switch registers `off.css` on the site's pages, from their start, and the service worker puts it in each frame of such a page as the frame loads (`scripting.insertCSS`, a stylesheet, no script), a moment later. Whether the blocker is off for a page is settled as the page loads, and holds for it: a frame added later follows it, and so does the page back from Chrome's cache. A site is its host without `www.`, with its subdomains. The page reloads; another page of the site already open changes when it loads again. Chrome keeps the rule across restarts and updates, and the registered sheet across restarts; an update wipes it, and the service worker registers it again from the list in `storage.local`.
- **How many ads and trackers were blocked on this page**: each request Chrome refused (`net::ERR_BLOCKED_BY_CLIENT`, which `webRequest.onErrorOccurred` reports) or sent to one of the extension's stand-ins, counted by the document that asked for it, summed over the page's frames (`webNavigation.getAllFrames`). A navigation starts at nothing; a page back from Chrome's cache has its own count. Chrome's own `getMatchedRules` would count the allow rules too, and answers 20 calls in 10 minutes, the menu's included.
- **Speed**: Measure loads the page without blocking (a session rule for that tab alone), then with it, and shows both load times, from the navigation's start to the page's load event. Load times only: what was saved in bytes cannot be told for other sites' requests.

The extension asks for what this needs and no more: declarativeNetRequest, scripting (the switch's sheet), storage, webRequest (the count; it only watches), webNavigation (the frames, the hollow star, Measure), and every site (`<all_urls>`, which the redirects need too, above). Chrome sums them up in one warning, in `chrome://extensions` → Nova Ad Block → Details: "Read and change all your data on all websites", for every site, which takes in what webNavigation (your browsing history) and declarativeNetRequest (blocking content on any page) would warn of alone (`tools/adblock-check` asks Chrome for it). It needs every site: the count watches every site's requests, and the switch's sheet goes into frames of any site. So it sees the address of every page and of every request it blocks. It keeps only what the menu shows: each page's count, for the session (`storage.session`, which Chrome empties when it quits), and the sites turned off (`storage.local`). Nothing leaves the computer: its pages and service worker may connect to nothing (`connect-src 'none'`), and its code uses no API that sends (`tests/unit/browser/adblock.bats`).

## What it costs

Measured in Chrome 158, sandboxed as `tools/adblock-check` runs it, on a page of 7,200 elements, twice each, against the version before hiding (2026.12.3, one sheet of 15 selectors):

- Chrome's start, to the page's first request: 0.17 seconds before, 0.20 with the 151 entries. With a sheet for each of the 10,600 sites the lists name it was over 40 seconds, and every page process took 55 MB more: the reason for the 150. The build stops at more than 1,000 entries (`MAX_ENTRIES` in `src/hiding.rs`), with which Chrome took 0.8 seconds to start.
- Every page process holds the entries and their 1,500 exclusions, whether it shows a page or not: 1.9 MB more (5.9 MB to 7.8 MB for one with no page yet).
- Every document, a page or a frame in it, parses the generic sheet again. The page with no frames took 4.7 MB more (40.4 MB to 45.1 MB); with 20 small frames of its own site, 31 MB more (59.6 MB to 91.0 MB), about 1.3 MB a frame.
- With no frames, the page was ready and loaded as fast as before (65 ms and 356 ms). With 20 frames it was ready 13% later (116 ms to 131 ms) and loaded 1% later (392 ms to 397 ms). Styling the whole page again took 2.9 ms more (9.7 ms to 12.6 ms).
- The menu's service worker and the wrapping of every sheet for the switch for one site (2026.12.6.1) moved none of these past the runs' own spread, measured the same way against 2026.12.6: the start 0.20 s with and without, the page 44 MB with no frames and 89 MB with 20, and styling the whole page again 12 to 14 ms both.

## New lists

Before each release candidate (`docs/releasing.md`):

```sh
cargo build --release -p nova-adblock
tools/adblock-lists      # the lists, checked, and the version moved on
tools/adblock-check      # in Chrome: ads blocked, hidden and redirected, the page's own things not
```

Chrome takes a new copy only when the version grows. It looks at each start, unless it looked a short while before, and every five hours while it runs; it installs what it found once the extension is idle, or at its next start (in a sandboxed test, a new copy was in 4 seconds after Chrome started). `tools/adblock-lists` sets it to the day (`2026.12.3`, then `2026.12.3.1` the same day). A change between lists to anything the extension is made from (`hide.css`, the stand-ins, the star, the menu, the manifest, the build, `nova-adblock-rules`) needs a new version too: `version-sum` pairs the version with a sum of all of them, and `tools/adblock-lists --new-version` moves the version on and writes the sum. `tools/adblock-lists --check-version` fails when they no longer pair (`tests/unit/browser/adblock.bats` runs it), and when the sum is not the last tag's while the version is not newer than that tag's; that needs the tags, which CI's shallow clone has not, and candidate.yml's checkout has.

The lists are brought up to date before each candidate, every 14 days. `candidate.yml` runs `tools/adblock-lists --check`, which fails when a list was last modified more than 21 days ago (or names a day to come), and `--check-version`, in a job that waits for nothing: it fails in seconds, and no candidate is tagged without it.
