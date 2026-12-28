# Tab Share

A browser extension (Firefox + Chromium) that exposes a small local HTTP API on
`localhost` for querying and driving your open browser tabs — list tabs, read tab groups,
open/navigate tabs, and extract page content. The extension talks to a pure-stdlib Python
native-messaging host that serves the HTTP endpoints.

It powers the `firefox-tabs` and `amazon-internal-website-fetch` Kiro skills, but the
extension is self-contained and can be used on its own.

The matching Kiro skill lives in this repo too, under [`kiro-skill/`](kiro-skill/), so the
extension and its skill travel together. See [Kiro skill](#kiro-skill) below.

## Architecture

```text
┌─────────────────────────────────────────────────────────┐
│ Browser (Firefox / Chromium)                            │
│  ┌──────────────┐  native messaging  ┌──────────────┐  │
│  │ background.js │ ◄──────────────► │ native_host  │  │
│  │ (extension)   │   stdin/stdout    │ .py          │  │
│  └──────────────┘                    └──────────────┘  │
└─────────────────────────────────────────────────────────┘
                                          ▲
                                          │ HTTP (:8765 / :8766)
                                     curl / any client
```

- `background.js` pushes tab data to `native_host.py`
- `native_host.py` caches the data and serves it over HTTP
- Commands (like grouping tabs) are relayed back from the HTTP API through native messaging to the extension

## Builds

| Folder | Browser | Extension ID | Port |
|---|---|---|---|
| [`firefox/`](firefox/)   | Firefox (MV2)   | `tab-share@yoavdim.github.io` | **8765** |
| [`chromium/`](chromium/) | Chromium (MV3)  | assigned at load time     | **8766** |

Different ports let both browsers run at the same time.

## Install

See [`INSTALL.md`](INSTALL.md) for the full guide, including the snap-confined Firefox and
Chromium paths on Linux.

Quick start:

```bash
# Interactive setup (auto-detects Snap vs non-Snap, Firefox vs Chromium):
./install.sh

# Or specify browser target directly:
./install.sh chrome
./install.sh firefox
./install.sh both
```

Or run directly via curl:

```bash
curl -sSL https://raw.githubusercontent.com/yoavdim/tab-share/master/install.sh | bash
```

Verify:

```bash
curl -s http://localhost:8765/tabs | jq   # Firefox
curl -s http://localhost:8766/tabs | jq   # Chromium
```

## HTTP API

### `GET /tabs`

Returns all open tabs in the current window.

```bash
curl -s http://localhost:8765/tabs | jq
```

```json
{
  "activeTab": { "id": 3, "title": "Example", "url": "https://example.com", "active": true, "index": 0 },
  "tabs": [
    { "id": 3, "title": "Example", "url": "https://example.com", "active": true, "index": 0 },
    { "id": 7, "title": "Other", "url": "https://other.com", "active": false, "index": 1 }
  ]
}
```

### `POST /group`

Moves a tab into a tab group by URL. Creates the group if it doesn't exist.

```bash
curl -s -X POST http://localhost:8765/group \
  -H 'Content-Type: application/json' \
  -d '{"tabUrl": "https://example.com", "groupName": "My Group"}' | jq
```

```json
{ "ok": true, "groupId": 42, "type": "result", "id": "..." }
```

| Field | Type | Description |
|---|---|---|
| `tabUrl` | `string` | Exact URL of the tab to group |
| `groupName` | `string` | Name of the group (created if it doesn't exist) |

## Super access (`/eval`, `/click`, `/query`, `/screenshot`)

These endpoints can run code in a tab, act in it, or read its raw content, so they are **off by default**:

| Endpoint | Why it is gated |
|---|---|
| `/eval` | Runs arbitrary JavaScript in the page. |
| `/click` | Acts in the page as you. |
| `/query` | Returns raw `outerHTML` from any frame, including `<meta>` tokens, hidden elements and `data-*` attributes. |
| `/screenshot` | Returns an image of the tab, including anything visible in it. |

To allow them, open the Tab Share toolbar popup and click **Allow 1h** under *Super access*.
The popup then shows a random **4-letter code** (e.g. `KXQM`). Every request to these
endpoints must send it in a `super_token` header:

```bash
curl -s -X POST http://localhost:8765/screenshot -H 'super_token: KXQM' \
  -H 'Content-Type: application/json' -d '{}' -o shot.png
```

- **Extend** restarts the hour and keeps the same code; **Revoke** turns it off now.
- Each successful super response carries a `super_until` header: when super access will be
  revoked, as an ISO 8601 UTC time (e.g. `super_until: 2026-12-28T20:36:00.000Z`).
- 5 wrong codes during one grant turn super access off, so the code can't be brute-forced
  (correct codes don't reset the count; a new **Allow 1h** does).
- The grant and code are held in memory only: off again after a browser or extension
  restart. While on, the toolbar badge shows a red `SU`. Only the popup can turn it on.

Errors (JSON): `SUPER_ACCESS_OFF` while it's off, `SUPER_TOKEN_INVALID` for a missing or
wrong code. For read-only access, use `/extract`, which stays open: it returns the visible
text (capped at 20 KB), visible links and buttons, and input names (never values), from
the top frame only.

### `POST /query` (super access)

Returns the `outerHTML` of every element matching a CSS selector, without the caller
supplying any JavaScript. Requires [super access](#super-access-eval-click-query-screenshot).

```bash
curl -s -X POST http://localhost:8765/query -H 'super_token: KXQM' \
  -H 'Content-Type: application/json' \
  -d '{"tabId": 12, "selector": "a.result-link"}' | jq
```

```json
{ "ok": true, "tabId": 12, "result": {
    "count": 2,
    "items": [ "<a class=\"result-link\" href=\"/items/1\">First result</a>",
               "<a class=\"result-link\" href=\"/items/2\">Second result</a>" ],
    "ready": "complete" } }
```

| Field      | Type     | Description                                             |
| ------------| ----------| ---------------------------------------------------------|
| `selector` | `string` | **Required.** CSS selector to match.                    |
| `tabId`    | `int`    | Tab to read (from `/tabs`). Defaults to the active tab. |
| `allFrames` | `bool`  | Search every frame, iframes included. `result` is then a list with one `{ frameId, frame, count, items, ready }` entry per frame that matched. |

`items` holds the serialized markup of each match, in document order, reflecting the live
DOM after any scripts have run. Attributes come back as authored, so relative URLs stay
relative. `ready` is the tab's `document.readyState`, so one call can both read elements and
check whether the page has finished loading. An invalid selector comes back as
`{ "error": "invalid selector: ..." }`.

Target the narrowest element you need: a selector pointing at a container returns that
container's entire subtree.

### `POST /scroll`

Scrolls to the bottom — useful for lazy-loading lists that only fetch more on scroll.

```bash
curl -s -X POST http://localhost:8765/scroll \
  -H 'Content-Type: application/json' \
  -d '{"tabId": 12, "selector": "[data-testid=list-item]"}' | jq
```

| Field      | Type     | Description                                                                                                                         |
| ------------| ----------| -------------------------------------------------------------------------------------------------------------------------------------|
| `tabId`    | `int`    | Tab to scroll (from `/tabs`). Defaults to the active tab.                                                                           |
| `selector` | `string` | Omit to scroll the **window**. With one, scrolls the innermost scrollable ancestor of the first match (the list container) instead. |
| `mode`     | `string` | `"wiggle"` nudges up ~600px before jumping to the bottom, which restarts a lazy-loader that has stalled.                            |

Returns `{ ok, position, ready }`, where `position` is `"scrollTop/scrollHeight"`, or
`"no-match"` when the selector matched nothing.

### `POST /click` (super access)

Clicks an element in the page, in any frame, without running page-world JavaScript, so it
works on strict-CSP pages where `/eval` fails. Requires
[super access](#super-access-eval-click-query-screenshot).

```bash
curl -s -X POST http://localhost:8765/click -H 'super_token: KXQM' \
  -H 'Content-Type: application/json' \
  -d '{"tabId": 12, "text": "Save"}' | jq
```

| Field | Type | Description |
|---|---|---|
| `selector` | `string` | CSS selector. Defaults to buttons, links and submit inputs. |
| `text` | `string` | Visible text, value, `aria-label` or title to match (case-insensitive, substring). |
| `index` | `int` | Which match to click within the chosen frame (default `0`). |
| `frameIndex` | `int` | Which matching frame to click in (default: the first). |
| `frameUrlPrefix` | `string` | Only consider frames whose URL starts with this. |
| `tabId` / `url` | | Target tab. Defaults to the active tab. |

At least one of `selector` or `text` is required. Disabled and invisible elements are
skipped. The extension first finds matches in every frame, then clicks in exactly one.
Returns `{ ok, result: { clicked, tag, label, frame, frameId, framesWithMatches } }`.

### `POST /screenshot` (super access)

Captures a tab as an image. Requires [super access](#super-access-eval-click-query-screenshot).

```bash
curl -s -X POST http://localhost:8765/screenshot -H 'super_token: KXQM' \
  -H 'Content-Type: application/json' \
  -d '{"tabId": 12}' -o shot.png
```

| Field | Type | Description |
|---|---|---|
| `tabId` / `url` | | Target tab. Defaults to the active tab. |
| `format` | `string` | `"png"` (default) or `"jpeg"`. |
| `quality` | `int` | JPEG quality, 1–100 (default 80). |
| `fullPage` | `bool` | Capture the whole document instead of the visible viewport. **Firefox only.** |
| `as` | `string` | `"json"` returns `{ ok, tabId, url, format, dataUrl }` instead of the image bytes. |

By default the response body is the image itself (`Content-Type: image/png` or
`image/jpeg`); errors come back as JSON. Firefox can capture any tab, including background
ones. Chromium can only capture the **active tab of its window**: activate it first, or you
get an error.

The host also exposes `/open`, `/navigate`, `/extract`, `/eval` (super access), `/groups`,
`/containers`, and the safety-gated `/close` (below).

### `POST /close` (safety-gated)

Closes tabs, but only ones matching **all** the required guards, so a stale `tabId` or a
broad URL match can't nuke the wrong tab.

```bash
curl -s -X POST http://localhost:8765/close \
  -H 'Content-Type: application/json' \
  -d '{"tabId": 12, "expectHost": "example.com", "expectGroup": "Scratch"}' | jq
```

| Field | Type | Description |
|---|---|---|
| `tabId` | `int` \| `int[]` | Tab(s) to close (from `/tabs`). |
| `url` | `string` \| `string[]` | Alternative selector by exact URL (`prefix:true` for startswith). |
| `expectHost` | `string` | **Required.** The tab URL's hostname must equal this. |
| `expectGroup` | `string` \| `null` | **Required.** Group title must match; `null`/`""` = must be ungrouped; `"*"` = skip the group check. |

A concrete `expectGroup` (a real name) with no `tabId`/`url` closes **every tab in that
group**. Returns `{ ok, closed:[ids], rejected:[{id, why}] }`.

## Differences (Firefox MV2 vs Chromium MV3)

The HTTP API and `native_host.py` are identical across both versions. The skills require no changes (except pointing to the right port).

| Area | Firefox | Chromium |
|---|---|---|
| Manifest | MV2, `browser_specific_settings.gecko` | MV3, `service_worker` |
| API namespace | `browser.*` (promises) | `chrome.*` (promises) |
| Page extraction | `tabs.executeScript({code})` | `chrome.scripting.executeScript({func})` |
| `/eval` | arbitrary code string | injected via `world:"MAIN"`; may fail on strict-CSP pages |
| Containers | Multi-Account Containers | **Not supported** — `/containers` returns `[]`, `cookieStoreId` ignored |
| Host registration | `~/.mozilla/native-messaging-hosts/`, `allowed_extensions` | per-browser `NativeMessagingHosts/`, `allowed_origins` with the extension ID |

## Security

The host binds to `127.0.0.1` only. REST access policy (both builds behave the same):

- **`localhost` / `127.0.0.1` origins** — allowed on every endpoint.
- **`curl` / non-browser clients** (no `Origin`, non-browser `User-Agent`) — allowed.
- **Browser-looking requests with no `Origin`** (e.g. a `no-cors` GET) — blocked (403).
- **Everything else** (`file://` pages / `Origin: null`, public websites) — blocked on all endpoints.

### `TabShareFetch` (pages: file://, yoavdim.github.io, localhost)

Web pages never call the REST host. Instead the content script (top frame only, never in
iframes) exposes `window.TabShareFetch(endpoint, params)` -> `Promise<{ok, ...}>`. The
extension identifies the caller from the browser-supplied message sender (real tab id and
URL), so a page cannot fake either one, and no tab ids of the page or its split partner are
exposed.

| endpoint | params | result | notes |
|---|---|---|---|
| `get_split` | – | `{ok, url}` (`url` is `null` if no split) | callable from either pane |
| `set_split` | `{url}` (http/https/file) | `{ok}` | caller must be the active pane; never opens a new tab |
| `get_timers` | `{include_log?}` | `{ok, timers}` | caller must be the active tab |
| `timer_action` | `{action, value?, tabId?}` | `{ok, ...}` | caller must be the active tab |
| `create_timer` | `{value?, direction?}` | `{ok, tabId}` | caller must be the active tab |

## Kiro skill

The `firefox-tabs` Kiro skill that drives this extension ships here at
[`kiro-skill/firefox-tabs/SKILL.md`](kiro-skill/firefox-tabs/SKILL.md). Keeping it in this
repo means the skill and the extension it depends on stay in sync.

Kiro discovers skills at `~/.kiro/skills/<name>/SKILL.md` and does **not** follow a
symlinked skill *folder* (see [kirodotdev/Kiro#6401](https://github.com/kirodotdev/Kiro/issues/6401)).
A real folder containing a symlinked `SKILL.md`, however, **is** discovered — so point a
real `~/.kiro/skills/firefox-tabs/` folder at this repo's `SKILL.md`:

```bash
mkdir -p ~/.kiro/skills/firefox-tabs
ln -sf /path/to/tab-share/kiro-skill/firefox-tabs/SKILL.md ~/.kiro/skills/firefox-tabs/SKILL.md
```

Reload Kiro afterwards; the `firefox-tabs` skill should appear.

## Notes

- The native host is pure Python stdlib — no pip installs.
- Firefox Multi-Account Containers have no Chromium equivalent; on Chromium `/containers`
  returns an empty list.

## License

Licensed under the [GNU GPL v3](LICENSE) © 2026 Yoav Dim. If you use, modify, or
redistribute this software, please retain the notice and credit the original author
([@yoavdim](https://github.com/yoavdim)).
