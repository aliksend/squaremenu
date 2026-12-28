# SquareMenu plugins

A plugin is a JavaScript file `<name>.js`. It runs in JavaScriptCore, built into macOS.

- Built-in plugins live in `Plugins/` (in the `.app`: `Contents/Resources/plugins`).
- User plugins live in `~/.config/squaremenu/plugins/` (`just plugins` opens this folder). A user plugin with the same name as a built-in one replaces it.
- Plugins are reloaded automatically on save (the "Reload Config Automatically" checkbox in the menu bar).

Built-in plugins:

| Plugin | What it does |
|---|---|
| `open` | Open an app, a file/folder or a link: `{ "open": "Safari" }` |
| `app` | App menu: "Open" and the app's actions: `{ "app": "Zed" }` |
| `style` | Custom title, icon, color for any tile: `{ "style": { "title", "symbol", "color", "tint", "action": <cell> } }` |
| `folder` | A plain folder holding other tiles, including tiles from other plugins and nested folders |
| `crypto` | Crypto price, change and chart (CoinGecko) |
| `weather` | Current weather; a press shows an 8-day forecast (Open-Meteo) |
| `wallet` | Balance: BTC, SOL, ETH and EVM networks (L2 presets or a custom RPC), ERC-20 and SPL tokens |
| `command` | A quick command (`run`) or a background service toggle (`service` + `stop`/`status`, like systemd): SSH tunnels, port-forward, `caffeinate`, `docker compose` |
| `zed` | App plugin for Zed: the `{ "app": "Zed" }` tile and recent projects (local and SSH) on the right of the Zed app menu, opened via the Zed CLI |
| `pomodoro` | A work/break timer with notifications. The tile is a folder: the timer + "Start/Pause", "Skip", "Reset"; `action: "toggle"` means start/pause with one press |
| `calendar` | The next meeting (a press joins the call) or a folder of today's meetings (EventKit) |
| `fork` | App plugin for the Fork git client: the `{ "app": "Fork" }` tile shows the repository count and the latest one; the app menu lists repositories on the right (recently opened first, then by name; a press opens it via the `fork` CLI) and has **Pull** on 4 (Fork's Repository → Pull for the active repository, needs Accessibility). Reads Fork's undocumented `repositories.toml` |
| `ardia` | App plugin for the Ardia browser: the `{ "app": "Ardia" }` tile shows the tab count; the app menu has three folders on the right: 9 top pinned tiles, 6 pinned tabs (groups as folders), 3 regular tabs. A press switches to the tab (via the `ardia` CLI) |
| `t3` | App plugin for T3 Code: the `{ "app": "T3 Code (Beta)" }` tile is a live thread summary; the app menu lists active threads with branches (via `t3 thread list/show --json`), a press opens the thread. Setting: `plugins.t3.projects` |
| `keys` | A key sequence: shortcuts, media keys (play, next, prev…), typing text. Needs the Accessibility permission |
| `copy-to-clipboard` | Copy text: `{ "copy-to-clipboard": "…" }` |
| `fs` | Folder: contents as a list on the right (sorting `sort`/`order`, depth `depth`); tiles are actions from the `plugins.fs.actions` settings or the cell (none by default; `{path}`/`{name}` are substituted); a file opens |

`fs` folder actions exist only if the config sets them: without settings, a folder has no action tiles.

`t3`, `zed`, `ardia` and `fork` are app plugins: they have no `tile()` and can't be cells. Use `{ "app": "T3 Code (Beta)" }`, `{ "app": "Zed" }`, `{ "app": "Fork" }`; a cell like `{ "t3": {} }` is a config error with this hint.

## Minimal plugin

```js
plugin({
  // Tile for the config cell { "hello": <config> }. params is that config (string, object, array…).
  tile(params) {
    const name = typeof params === "string" ? params : "world";
    return { title: `Hello, ${name}`, icon: { symbol: "hand.wave", color: "#F6C453" } };
  },
  // A tile without `open` and without `folder` is an action: a press calls activate(data).
  // Any function may be async.
  activate(data) {
    sm.open("https://example.com");
  },
});
```

Config cell: `"7": { "hello": "Alex" }`. Custom title: `{ "style": { "title": "My plugin", "action": { "hello": "Alex" } } }`.

## Describing parameters (for the config schema)

The `description` and `params` fields in `plugin({...})` go into the config JSON Schema (`~/.config/squaremenu/config.schema.json`, written on every config reload). With the schema the editor suggests and validates cell configs.

```js
plugin({
  description: "Crypto price",
  params: {
    type: "object",
    additionalProperties: false,
    properties: {
      coin: { type: "string", description: "CoinGecko coin id, e.g. bitcoin" },
      currency: { type: "string", default: "usd" },
    },
    required: ["coin"],
  },
  // tile, children, …
});
```

`params` describes the whole plugin config: any JSON Schema (`{ type: "string" }`, `{ anyOf: [...] }`…). Give object configs an explicit `type: "object"` and `additionalProperties: false`, so typos are caught by the schema.

Inside `params` the whole cell can be referenced: `{ $ref: "#/definitions/cell" }`. The `folder` plugin does this.

## Actions inside apps

A plugin can extend an app menu: the `apps` field (bundle ids; `"*"` means any app, such plugins come after the plugins of a specific app) and any of these functions (`app` = `{ bundleId, name, path, running }`):

- `appTile(app)`: how to draw the `{ "app": … }` tile of this app (e.g. a live summary with `refresh`; the host calls `appTile` again after `refresh`). A press always opens the app menu. Without such a plugin the tile is the app icon and name.
- `appList(app, offset, count)`: the right-column list of the app menu (the first plugin that has it).
- `actions(app)`: an array of action tiles, each on slot 4, 1 or 2 (7 is "Open" and 8 is "Menu", both from the host; tiles on other slots are dropped and logged).

An app plugin usually has no `tile()`: then it can't be a cell, and `{ "<plugin>": … }` is a config error pointing to `{ "app": … }`.

```js
plugin({
  apps: ["dev.zed.Zed"],
  appTile(app) { return { title: app.name, subtitle: "recent projects", icon: { file: app.path } }; },
  async appList(app, offset, count) { … },
  activate(data) { … },   // a press on a list item
});
```

The app menu opens:
- with the cell `{ "app": "Zed" }` (`{ "open": "Zed" }` launches the app with one press);
- with key **5** on the root (or Mod+Num5 with the menu closed): the menu of the current frontmost app.

The app menu: **7 is "Open"**, **8 is "Menu"** (the app's menu bar items, built by the host; only for a running app), actions go on the other keys. If a plugin of the app has `appList`, the right column (9, 6, 3) is its list (projects, threads…) and actions go on 4, 1, 2; otherwise the menu is a grid and actions can also use 9, 6, 3. The center is "back" as everywhere (only the root changes the center: there it is the current app). Before any action from an app menu the host brings that app to the front, so shortcuts like ⌘T go to it and not to the currently active app. Custom actions for any app are set in the config (the `apps` section, keyed by app name or bundle id; tiles on 9, 4, 6, 1, 2, 3). A config tile wins over a plugin action on the same key; a config tile on 9/6/3 of an app with a list is not shown, with a warning after the config reloads:

```json
"apps": {
  "Safari": { "tiles": { "4": { "style": { "title": "New tab", "action": { "keys": ["cmd+t"] } } } } }
}
```

**"Menu" (key 8)** is part of the host, not a plugin. It reads the menu bar of the running app via Accessibility. Inside, the layout is fixed: **7** is the first menu (the one named after the app), **8** the last one (usually Help), the other menus (File, Edit, View…) are the list on the right; with a single menu, only 7. Submenus show their items as the list; a press brings the app to the front and presses the item. Without the Accessibility permission the tile says "access needed", and a press asks for it and opens the settings. Plugins can still read and press menu items via `sm.ax`.

## Plugin settings

Besides the cell config, a plugin can have shared settings: the `plugins` config section. The plugin reads its part as `sm.config` (`{}` if there is no section) and describes its schema with the `settings` field:

```jsonc
"plugins": {
  "fs": { "actions": { "7": { "style": { "title": "Open in Zed", "action": { "command": { "run": ["/Applications/Zed.app/Contents/MacOS/cli", "{path}"] } } } } } }
}
```

```js
plugin({
  settings: { type: "object", properties: { actions: { type: "object", additionalProperties: { $ref: "#/definitions/cell" } } } },
  children(o) { const actions = sm.config.actions || {}; return Object.entries(actions).map(([slot, cell]) => ({ cell, slot: +slot })); },
});
```

## Plugin functions

Any function can be `async` (or return a Promise). The host waits up to 15 seconds for an answer, but the menu never stalls: if the plugin hasn't answered within **250 ms**, a spinner is drawn in place of the tile (and a folder opens right away with a spinner), and the tile is replaced when the answer arrives.

Good practice for network plugins: `tile()` returns a tile right away (with the latest data or "loading…" and a `refresh`) and fetches data in the background. `weather` and `crypto` (and `t3` in `appTile`) work this way. When the data arrives, `sm.menu.redraw()` asks the host to redraw the plugin's live tiles now instead of at their next `refresh` (`t3`, `crypto` and `weather` do this; they redraw only if the tile would change, since the redraw calls `appTile`/`update` again, and keep fresh data cached for a while so that call doesn't go to the network). While there is no answer, the tile shows a spinner, and "back" cancels the wait.

| Function | When it is called | Returns |
|---|---|---|
| `tile(params)` | on config load, for the cell `{ "<name>": params }` | a tile |
| `children(data)` | when a folder of this plugin opens | tiles (each with its `slot`), as an array or `{ tiles: [...], list: [...] }` |
| `list(data, offset, count)` | optional; for folders with a list (`folder: { list: true }`), a page of the right column | `{ items: [...], hasMore }` |
| `appTile(app)` | optional, app plugins; for the `{ "app": … }` tile (and again after its `refresh`) | a tile (a press opens the app menu) |
| `appList(app, offset, count)` | optional; the list on the right in an app menu (projects, threads…) | `{ items: [...], hasMore }` |
| `actions(app)` | optional, app plugins; when the app menu opens | action tiles on free keys: 4, 1, 2, and 9, 6, 3 if there is no `appList` (config tiles win) |
| `activate(data)` | on a press on an action tile without `open` | what to do with the menu (see below) |
| `update(data)` | for a live tile (`refresh`), while the menu is open | a new tile |

`data` is whatever the plugin put into the tile's `data` field. The host doesn't read it, it only passes it back to the plugin.

## Tile

```js
{
  title: "Report.pdf",          // required
  subtitle: "Projects",         // small second line
  icon: { file: "/path" },      // system file/folder icon
     // | { app: "Safari" }        app icon
     // | { symbol: "globe", color: "#7FB2FF" }   SF Symbol
     // | { text: "42", color }    large text (full tile width)
     // | { image: "/path.png" }   image
     // | { svg: "<svg …>" }        SVG string: any drawing the plugin builds itself
  background: { svg: "…" },     // full-tile image under the text (a chart etc.); or { image }
  tint: "#1F7A4D",              // tile color instead of the default
  subtitleColor: "#4FD8B8",     // second line color
  slot: 7,                      // the tile key; required for folder tiles (without it the tile is not shown)
  refresh: 5000,                // live tile: after 5 s the host calls update(data) (minimum 250 ms)

  // Exactly one of the behaviors:
  open: "…",                    // open an app, a path (/ or ~) or a link (with a scheme); the host does it
  folder: { list: true },       // folder; list: true makes the right column a list, without it all 8 keys are tiles
  // neither: a press calls activate(data)

  data: { … },                  // any plugin data (JSON-compatible only)
}
```

A folder can be bound to an app: `folder: { list, app: "<bundle id>" }`. Then before an action in it, that app is brought to the front, as in an app menu.

Instead of a ready tile, a plugin can return **a cell in config format**: `{ cell: { open: "Safari" }, slot: 7 }`. The host builds it through the right plugin. The `folder` plugin works this way.

## What happens after a press

The host waits for the `activate(data)` answer (the tile is highlighted meanwhile), then:

| `activate()` returned | What happens |
|---|---|
| nothing or `"close"` | the menu closes |
| `"stay"` | the menu stays open |
| `"back"` | one level back (on the root the menu closes) |
| `{ after, tile }` | same as `after`, and the tile is replaced with `tile`. Without `after`, if there is a `tile`, the menu stays open |

The field is called `after`, not `then`: JavaScript treats an object with `then` as a Promise.

## Drawings and toggles

- **Custom drawing.** The plugin builds an SVG string and returns it as `icon: { svg }` (instead of the 40×40 icon) or `background: { svg }` (full tile, under the text). For a background, `viewBox="0 0 100 100" preserveAspectRatio="none"` is handy: the drawing stretches to the tile.
- **Toggle** (tunnel, VPN, "stay awake"): `activate()` returns `{ after: "stay", tile: {…} }`. The menu stays open, and the new tile (e.g. with a green `tint`) replaces the current one.

## Live tiles

If a tile returned `refresh: <ms>`, after that time the host calls the plugin's `update(data)` and replaces the tile with what it returns. If the new tile also has `refresh`, the cycle continues.

- Timers run only for visible tiles and only while the menu is open. When the menu opens, a tile that hasn't been refreshed for longer than `refresh` is refreshed right away.
- The tile position and the config overrides (`title`, `symbol`…) are kept.
- An error in `update()` is logged; the next attempt comes after the same interval. If there is no `update()` function, refreshes stop.

```js
let price = "…";
plugin({
  tile(p) { return view(p.coin); },
  async update(data) { price = await fetchPrice(data.coin); return view(data.coin); },
});
function view(coin) {
  return { title: coin, icon: { text: price }, refresh: 60000, data: { coin } };
}
```

## Folder layout

The folder says itself whether it has a list; the host doesn't guess.

- No list (`folder: true` or `folder: {}`; in the config, no `list` key): tiles on 7, 8, 9, 4, 6, 1, 2, 3.
- With a list (`folder: { list: true }`; in the config, a `list` key, even an empty one): tiles on 7, 8, 4, 1, 2. The right column is the list: keys 9, 6, 3, scrolled with `+`/`−` by 3 items.

**Tiles go only on their explicit `slot`.** The host never places anything "in order": tiles don't shift when there are more or fewer of them. A tile without a `slot`, or on an unavailable or taken key, is not shown, and the error is logged. Action sets in settings (`plugins.fs.actions` etc.) are objects "key → cell" too, not arrays.

Rule: **lists go in the right column, the 5 tiles on the left are actions** ("Open in Finder", "New thread"…).

A list can be returned in two ways:

1. **Whole**: `children()` returns `{ tiles, list }`. Simple and fine for short lists.
2. **Paged** (recommended for anything read from disk or the network): the plugin has a `list(data, offset, count)` function. The menu opens right away with the tiles from `children()`, the first page loads after opening, and until it arrives a spinner shows in the column. Then the host calls it on scrolling. It prefetches the next page, so `+` works right away. The plugin returns `{ items, hasMore }`. The plugin doesn't report "is there more above": that is always `offset > 0`. `offset` counts from the start of the list; the tiles on the left are not included.

```js
async list(data, offset, count) {
  const rows = await loadRows(data, offset, count);   // e.g. from the network
  return { items: rows.map(toTile), hasMore: rows.length === count };
}
```

The center of a submenu is always a scaled-down copy of the parent: the "back" button.

## Host API: the `sm` object

There are no Node.js or browser APIs (`require`, `fetch`). A plugin has only what the host provides:

| Function | Description |
|---|---|
| `sm.log(msg)` | write to the system log (Console.app, the SquareMenu process) |
| `sm.home` | home folder |
| `sm.config` | plugin settings from the `plugins` config section |
| `sm.path.expand(p)` | `~` → full path |
| `sm.path.join(a, b)`, `basename(p)`, `dirname(p)` | path helpers |
| `await sm.fs.read(path)` | contents of a text file (UTF-8, up to 4 MB) |
| `await sm.fs.list(dir)` | folder contents: `[{ name, displayName, path, ext, isDir, isPackage, isHidden, modified, created, added, size }]`. Read in the background; on error the Promise rejects |
| `await sm.fs.stat(path)` | the same for one path, or `null` |
| `sm.fs.listSync(dir)`, `sm.fs.statSync(path)` | the same, but synchronous. Blocks the plugin queue, so only for fast paths |
| `await sm.sleep(ms)` | pause |
| `setTimeout(fn, ms)`, `clearTimeout(id)` | timers |
| `sm.apps.find(name)` | path to an app by name / bundle id, or `null` |
| `sm.apps.dirs` | folders where apps live |
| `await sm.apps.activate(app)` | launch an app if needed and bring it to the front (name, bundle id or path) |
| `sm.open("…")` | open an app / path / link (like a tile's `open`) |
| `await sm.http.request({ url, method, headers, body, timeout })` | HTTP request → `{ status, headers, body }`. An object `body` is sent as JSON. Default timeout 15 s |
| `await sm.http.get(url, headers)` | the same, GET |
| `await sm.http.json(url \| opts)` | request + `JSON.parse`; a non-2xx status is an error |
| `sm.proc.spawn(cmd, args, { tag, env, cwd })` | start a long-running process → `id`. The program is searched in PATH, Homebrew and `~/.local/bin`. The process runs until stopped; all processes are terminated when SquareMenu quits |
| `sm.proc.status(id)` | `{ running, exitCode, output (last 8 KB), command, uptime }` or `null` |
| `sm.proc.find(tag)` | `id` of the process with this tag (survives plugin reloads) |
| `sm.proc.kill(id)` | SIGTERM, SIGKILL after 3 s |
| `await sm.proc.wait(id, ms)` | `true` if the process exited within this time |
| `await sm.proc.run(cmd, args, { env, cwd, timeout })` | a short command → `{ code, stdout, stderr }` |
| `sm.notify(title, body)` | system notification |
| `await sm.keys.send([...])` | send keys: `"cmd+c"`, `"enter"`, `"play"`, `"text:…"`, `"delay:200"` (needs the Accessibility permission) |
| `sm.keys.check([...])` | validate a sequence without sending |
| `sm.keys.trusted()` | whether the Accessibility permission is granted |
| `await sm.ax.menu(bundleId, path)` | menu bar items of a running app at level `path` (indices from the menu bar): `[{ title, index, enabled, submenu, shortcut, checked }]` |
| `await sm.ax.press(bundleId, path)` | bring the app to the front and press the menu item |
| `sm.ax.trusted()`, `sm.ax.requestAccess()` | whether the Accessibility permission is granted; request it (system dialog and Settings) |
| `await sm.menu.close()` | close the menu (e.g. so that keys go to the active app) |
| `sm.menu.redraw()` | the plugin has fresh data: its live tiles (with `refresh`) are updated now via `update(data)` / `appTile(app)`: on screen, in the parent miniatures and in the root (also while the menu is closed, so the tile is fresh when it opens) |
| `sm.clipboard.get()`, `sm.clipboard.set(text)` | clipboard |
| `sm.calendar.status()` | `authorized` / `notDetermined` / `denied` / … without asking for permission |
| `await sm.calendar.requestAccess()` | request calendar access (system dialog) |
| `await sm.calendar.events({ from, to, calendars })` | events: `{ title, start, end, allDay, location, notes, url, calendar, color }`, times in ms |

## Current limitations

- All JS of all plugins runs on one background queue. Long synchronous code (a heavy loop, `*Sync` on a slow disk) delays other plugins, but not the menu. Use `async` and `await sm.fs.*` for waiting.

## Styling only via `style`

Plugins don't take parameters like `title`, `label`, `symbol`, `color`: the title, icon and color of any tile are set by the wrapper `{ "style": { "title", "subtitle", "symbol", "color", "tint", "action": <cell> } }`. The plugin is responsible for what the tile means, and `style` for how it looks.
