---
name: firefox-tabs
description: Query open Firefox tabs, list tab groups, open tabs in groups, and manage Firefox Multi-Account Containers via the Tab Share extension HTTP API on localhost:8765. Use when user asks about open tabs, browser tabs, tab groups, opening URLs in tab groups, or wants to organize tabs into groups.
---

# Firefox Tabs

Interact with Firefox tabs, tab groups, and containers via the Tab Share extension's local HTTP API.

## Prerequisites

The Tab Share extension must be installed and running. The native host serves on
`http://localhost:8765` for **Firefox** (the default) and `http://localhost:8766` for
**Chromium**.

### Browser / port selection

- **Default to Firefox (`:8765`).** Use it unless the user explicitly asks for Chromium
  (or Chrome/Brave/Edge), or Firefox's host is unreachable.
- **Use Chromium (`:8766`)** only when the user explicitly requests it. Note that Firefox
  Multi-Account Containers are NOT available on Chromium, so `/containers` returns an empty
  list there.
- All `curl` examples below use `:8765`. To target Chromium, swap the port to `:8766`.
- Quick probe to see which is live:
  ```bash
  for p in 8765 8766; do curl -s --connect-timeout 1 http://localhost:$p/tabs >/dev/null && echo "$p up"; done
  ```

## Available Endpoints

### List Open Tabs

```bash
curl -s http://localhost:8765/tabs | jq .
```

Returns `activeTab` (currently focused) and `tabs` (all open tabs in the current window), each with `id`, `title`, `url`, `active`, and `index`.

### List Tab Groups

```bash
curl -s http://localhost:8765/groups | jq .
```

Returns `groups` array, each with `id`, `title`, and `color`.

### List Containers (Firefox Multi-Account Containers)

```bash
curl -s http://localhost:8765/containers | jq .
```

Returns `containers` array, each with `name`, `cookieStoreId`, and `color`.

### Open URL in Tab Group (preferred method)

```bash
curl -s -X POST http://localhost:8765/open \
  -H 'Content-Type: application/json' \
  -d '{"url": "https://example.com", "groupName": "My Group"}' | jq .
```

Opens a new tab with the given URL and places it in the named group (created automatically if it doesn't exist).

Optional `cookieStoreId` parameter opens the tab in a specific Firefox container (look up
IDs via `/containers`):

```bash
curl -s -X POST http://localhost:8765/open \
  -H 'Content-Type: application/json' \
  -d '{"url": "https://example.com", "groupName": "My Group", "cookieStoreId": "firefox-container-6"}' | jq .
```

Returns `ok: true`, `groupId`, and `tabId` on success.

### Add Existing Tab to Group

```bash
curl -s -X POST http://localhost:8765/group \
  -H 'Content-Type: application/json' \
  -d '{"tabUrl": "EXACT_TAB_URL", "groupName": "Group Name"}' | jq .
```

- `tabUrl`: must exactly match a URL from the `/tabs` response
- `groupName`: name of the group; created automatically if it doesn't exist

Returns `ok: true` and `groupId` on success.

### Close Tabs (safety-gated)

```bash
curl -s -X POST http://localhost:8765/close \
  -H 'Content-Type: application/json' \
  -d '{"tabId": 12, "expectHost": "example.com", "expectGroup": "Scratch"}' | jq .
```

Closes tabs, but only ones matching **all** guards (prevents closing the wrong tab):

- `tabId` (`int`/`int[]`) and/or `url` (`string`/`string[]`, `prefix:true` for startswith) — the selector.
- `expectHost` (**required**): the tab URL's hostname must equal this.
- `expectGroup` (**required**): group title must match; `null`/`""` = must be ungrouped; `"*"` = skip the group check.

A concrete `expectGroup` (a real name) with no `tabId`/`url` closes **every tab in that group**.
Returns `{ ok, closed:[ids], rejected:[{id, why}] }`.

### Read Page Content (default read path)

```bash
curl -s -X POST http://localhost:8765/extract \
  -H 'Content-Type: application/json' \
  -d '{"tabId": 12}' | jq .
```

Returns `url`, `title`, the visible `text` (capped at 20 KB), visible `links` and `buttons`,
and `inputs` (names and types, never values), from the top frame. Always open; prefer it
over `/query` for reading a page.

### Super access (`/query`, `/click`, `/eval`, `/screenshot`)

These are **off by default**. To use them:

1. Ask the user to click **Allow 1h** under *Super access* in the Tab Share toolbar popup and
   tell you the **4-letter code** it shows (e.g. `KXQM`).
2. Send that code in a `super_token` header on **every** call to these endpoints:
   ```bash
   curl -s -D - -X POST http://localhost:8765/query -H 'super_token: KXQM' \
     -H 'Content-Type: application/json' -d '{"selector": "title"}'
   ```
3. Successful responses include a `super_until` header (ISO 8601 UTC): the time super
   access ends. Use `curl -D -` (or `-D /tmp/h` with `-o` for `/screenshot`) to see it. If
   you'll need longer, ask the user to click **Extend** (same code, new hour).

Errors: `SUPER_ACCESS_OFF` means it isn't on (ask the user to allow it, or use `/extract`);
`SUPER_TOKEN_INVALID` means the code is missing or wrong. Never guess codes: 5 wrong codes
during one grant turn super access off. Only the user can turn it on; don't try to work around it.

### Read Element Markup by CSS Selector (super access)

```bash
curl -s -X POST http://localhost:8765/query -H 'super_token: KXQM' \
  -H 'Content-Type: application/json' \
  -d '{"tabId": 12, "selector": "a.result-link"}' | jq .
```

- `selector` (**required**): CSS selector to match.
- `tabId`: tab to read (from `/tabs`); defaults to the active tab.
- `allFrames`: `true` to search every frame, iframes included; `result` is then a list of
  `{ frameId, frame, count, items, ready }`, one per frame that matched.

Returns `{ ok, result: { count, items, ready } }`, where `items` is the `outerHTML` of each
match in document order, taken from the live DOM. Target the narrowest element you need — a
selector pointing at a container returns its entire subtree. `ready` is the tab's
`document.readyState`. An invalid selector returns `{ error: "invalid selector: ..." }`.

### Scroll (lazy-loaded lists)

```bash
curl -s -X POST http://localhost:8765/scroll \
  -H 'Content-Type: application/json' \
  -d '{"tabId": 12, "selector": "[data-testid=list-item]"}' | jq .
```

- `tabId`: tab to scroll; defaults to the active tab.
- `selector`: omit to scroll the **window**; with one, scrolls the innermost scrollable
  ancestor of the first match (the list container) instead.
- `mode`: `"wiggle"` nudges up ~600px before jumping to the bottom, restarting a stalled
  lazy-loader.

Returns `{ ok, position, ready }` — `position` is `"scrollTop/scrollHeight"`, or
`"no-match"` when the selector matched nothing.

### Click an Element (super access)

```bash
curl -s -X POST http://localhost:8765/click -H 'super_token: KXQM' \
  -H 'Content-Type: application/json' \
  -d '{"tabId": 12, "text": "Save"}' | jq .
```

- `selector` and/or `text` (at least one): CSS selector (defaults to buttons, links and
  submit inputs) and visible text / `aria-label` to match, case-insensitive substring.
- `index`: which match within the frame; `frameIndex`: which matching frame;
  `frameUrlPrefix`: only frames whose URL starts with this.

Works in iframes and on strict-CSP pages. Clicks in exactly one frame and returns
`{ ok, result: { clicked, tag, label, frame, frameId, framesWithMatches } }`. Clicking acts as
the user: confirm with them before clicking anything that submits, sends, deletes or buys.

> **Access:** only non-browser clients (`curl`, agents) reach the API. Any request with an `Origin` (websites, `localhost` pages, `file://`, `null`, extensions) and any browser request without an `Origin` gets 403; pages use `TabShareFetch` (see README) instead.

### Screenshot a Tab (super access)

```bash
curl -s -X POST http://localhost:8765/screenshot -H 'super_token: KXQM' \
  -H 'Content-Type: application/json' \
  -d '{"tabId": 12}' -o /tmp/shot.png
```

- `format`: `"png"` (default) or `"jpeg"` with `quality` 1–100.
- `fullPage`: `true` for the whole document (Firefox only).
- `as`: `"json"` returns `{ ok, dataUrl, ... }` instead of the image bytes.

The body is the image; errors come back as JSON, so check the file isn't a JSON error
(`file /tmp/shot.png`). Read the saved image to look at it. On Chromium only the active tab
of a window can be captured.

## Workflow for Opening Tabs in Groups

1. Use `POST /open` to open URLs directly in a tab group — this is the preferred method.
2. To open a tab in a specific Firefox container, look up its `cookieStoreId` via
   `/containers` and pass it to `/open`.

## Error Handling

- If the native host is not running, curl will get connection refused
- If a tab URL doesn't match any open tab, the response contains `"error": "Tab not found"`
- If the extension hasn't sent data yet, `/tabs` returns `{}`
- Timeout responses (504) mean the extension didn't respond within 5 seconds
- Invalid `cookieStoreId` returns an error from the extension
- `SUPER_ACCESS_OFF` / `SUPER_TOKEN_INVALID`: `/query`, `/click`, `/eval` and `/screenshot` need super access on and its 4-letter code in a `super_token` header (see Super access)
