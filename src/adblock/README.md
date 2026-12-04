# Nova Ad Block

Nova's own ad blocker for Chrome (and Chromium): a Manifest V3 extension with no script. Chrome's own engine (declarativeNetRequest) matches every request against static rulesets made from filter lists when Nova is built, and a stylesheet hides the room pages keep for ads. It makes no request of its own and sends nothing anywhere.

| File | What it is |
|---|---|
| `lists/` | EasyList, EasyPrivacy and EasyList Italy, as their authors publish them (`tools/adblock-lists`) |
| `src/` | `nova-adblock-rules`: each list made into one of Chrome's rulesets, and the sites the stylesheet stays off |
| `extension/` | the manifest, the stylesheet (`hide.css`) and the icon |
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

The CRX is checked once it is built (`tests/unit/browser/adblock.bats`: the format, the signature, the ID), and in Chrome itself by `tools/adblock-check`, which opens a page of known ads and ordinary requests in this computer's Chrome, in a sandbox: first without Nova's policies, where all of it must load, then with Nova's policies and files in place of the computer's, as an update leaves them.

The signing key is in the repository on purpose: a CRX3 must be signed, and the key fixes the ID. It is safe because of `override_update_url`: Chrome takes the extension, and every update of it, only from the file the policy names, under `/usr`, which only root writes. A copy signed with the same key elsewhere is never offered to it. GitHub may flag the key as a leaked secret; it is not one.

## The rules

`nova-adblock-rules` reads each list's network filters (Adblock Plus syntax) and writes Chrome's rules:

- `||site^` with the same options become one rule with every site in `requestDomains`. That is most of each list, and what fits them under Chrome's limit: the three lists' ~110,000 network filters are some 14,000 rules. Chrome enables an extension's rulesets for sure only up to 30,000 rules in all, so the build fails above that.
- Any other pattern is a `urlFilter`, written as the list writes it. The options become their conditions: the resource types, `third-party`, `domain=`, `match-case`, `method=`.
- An exception (`@@`) is an `allow` rule of the same priority, which Chrome prefers to a block; `$document` exceptions allow all a page loads (`allowAllRequests`); `$important` blocks win over exceptions.
- Left out, never guessed at: element hiding (the stylesheet does its own), regular expressions, popups, whole pages blocked (`$document`), redirects, `csp=`, `rewrite=`, and a filter whose site is no plain name (`example.*`). A filter is left out whole rather than made broader. The build says how many of each.

What is left out loads as it would without the blocker. The redirects and rewrites are the ones that matter, because the lists answer those requests with a stand-in (an empty script, a blank video) where blocking them would break the page, and Chrome's rules could only redirect to a stand-in the extension carried. In the lists of 3 December 2026 they are 37 (`grep -E '\$(.*,)?(redirect|redirect-rule|rewrite)=' lists/*.txt` names them):

- EasyList, 7: video ads swapped for a blank video, on laurelberninteriors.com (2mdn.net's and googlevideo.com's), ktla.com (innovid.com's) and four adult sites.
- EasyPrivacy, 30: trackers' scripts swapped for empty ones. Chartbeat's (`chartbeat.js`, everywhere); Google's tag on redstoneonline.jp; Bitdefender's statistics; a Rakuten pixel; a fingerprinting script on curos.ca; voici.fr's, pcoptimizedsettings.com's, metrics.streaks.jp and ipcheck.blogsys.jp; a CloudFront tracker; and 18 small sites that serve a tracker from their own name (askdriver.com, backtension.com, curbneon.com, …). One more, `@@…$redirect-rule`, takes back a redirect, and has none to take back.

Carrying those stand-ins in the extension, and redirecting to them, is a later step.

## The stylesheet

`hide.css` hides what an ad network's own markup names (`ins.adsbygoogle`, Google's `div-gpt-ad` slots, AMP's `amp-ad`, Taboola's and Outbrain's widgets), never a class a site may use for its own content, such as `ad` or `banner`.

It is on every page except where the lists say not to hide such boxes, which the build makes into the content script's `exclude_matches` and `exclude_globs` (`src/hiding.rs`): a site with `@@||site^$generichide` (or `$elemhide`, or `$document`, nothing at all), and a site with a `#@#` exception that names elements the stylesheet hides too: the same selector, a narrower one (`amazon.com,mit.edu,olx.pl#@#[id^="div-gpt-ad"]`, `apkmirror.com,…#@#ins.adsbygoogle[data-ad-slot]`, `indianexpress.com#@##taboola-below-article-1`) or a broader one (`xdpedia.com#@#div[id^="ezoic-pub-ad-"]`). An exception for one path is taken for its whole site: the stylesheet is off on more pages, never on more. What a match pattern cannot name (`||music.amazon.`, `||www.google.*/search?`, `://192.168.`) becomes a glob, with the list's `^` and `?` as `*`. In the lists of 3 December 2026 that is 212 sites and 8 globs. Two things stop the build instead: an exception for no one site, which would turn the stylesheet off on every page of a domain or on all of them, and a list that stops hiding one of the stylesheet's selectors everywhere, where the selector comes out. An exception names no one site when its host is a top-level domain alone (`@@||com^`, `@@*.info^`), a registry's second level under a country code (`@@||co.uk^`, `domain=com.au`), a label many sites share before any domain (`@@|https://www.`), a name of one character on any top-level domain (`@@||a.*^`), or nothing (`@@|https://`, `@@.online/`). A label with a wildcard in it names nothing of its own (`@@||www*.`, `@@||x*.co.uk^`), and neither does the first of a pattern with no `||` or `://`, which may be the end of a longer name (`a.co` is in every nvidia.com address; `@@ads.example.com/` names example.com). The registries' labels are a short rule in `src/hiding.rs` (co, com, net, org, ac, gov, ne, or, …), not the Public Suffix List, so a hosting service's domain is a site to it: easylist's `@@||github.io^$generichide` turns the stylesheet off on every github.io page, as the list means and as uBlock Origin does too.

There is no switch for one site yet. To see a site as it is, turn the extension off in `chrome://extensions`, reload the page, and turn it back on; a button that lets one site's ads through (an `allowAllRequests` rule of its own, and the stylesheet off there) is a later step.

## New lists

Before each release candidate (`docs/releasing.md`):

```sh
cargo build --release -p nova-adblock
tools/adblock-lists      # the lists, checked, and the version moved on
tools/adblock-check      # in Chrome: ads blocked, the page's own things not
```

Chrome takes a new copy only when the version grows. It looks at each start (in a sandboxed test, a new copy was in 4 seconds after Chrome started) and every five hours while it runs. `tools/adblock-lists` sets it to the day (`2026.12.3`, then `2026.12.3.1` the same day). A change between lists to anything the extension is made from (the stylesheet, the manifest, the build, `nova-adblock-rules`) needs a new version too: `version-sum` pairs the version with a sum of all of them, and `tools/adblock-lists --new-version` moves the version on and writes the sum. `tools/adblock-lists --check-version` fails when they no longer pair (`tests/unit/browser/adblock.bats` runs it), and when the sum is not the last tag's while the version is not newer than that tag's; that needs the tags, which CI's shallow clone has not, and candidate.yml's checkout has.

The lists are brought up to date before each candidate, every 14 days. `candidate.yml` runs `tools/adblock-lists --check`, which fails when a list was last modified more than 21 days ago (or names a day to come), and `--check-version`, in a job that waits for nothing: it fails in seconds, and no candidate is tagged without it.
