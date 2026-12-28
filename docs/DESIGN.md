# SquareMenu: decisions

Design: the "3×3 square menu" design canvas (claude.ai artifact `e998933a-61f3-4597-a8d7-d720f10309d8`).

## Idea

A 3×3 square menu driven by the numpad. The numpad keys mirror the grid:

```
7 8 9
4 5 6
1 2 3
```

## Controls

| Keys | Menu closed | Menu open |
|---|---|---|
| Mod+Num0 | open the root | close (a toggle) |
| Mod+Num5 | menu of the current app | as Num5 |
| Mod+Num1…9 | run the cell without showing the menu; a folder opens the menu in that submenu | as Num1…9 |
| Num1…9 | — | run the cell / open the submenu |
| Num0 | — | close, from any level |
| Num5 | — | back; on the root, the current app's menu |
| Num+ / Num− | — | scroll the right column by 3 items (+ down, − up) |
| Esc | — | close |
| Enter | not used (search is deferred) | |

- Mod is configurable (`modifier` in the config), Ctrl by default.
- Until there is search, with the menu open the top-row digits and `-`/`=` work like the numpad.
- While a submenu is loading, presses are ignored (except 0/Esc and back).
- `.` has no action.

## Tiles

- A config cell is `{ "<plugin>": <config> }`. Everything is a plugin, including `open`, `fs`, `app`, `folder` and `style` (title/icon on top of any cell).
- **Action**: open an app, a file, a URL, or the plugin's `activate()`. `{ "open": "Safari" }` launches an app with one press; `{ "app": "Safari" }` opens its app menu.
- The standard action is `open`: an app by name/bundle id, a path (`/`, `~`) or a link (has a scheme).
- Other tiles are created by plugins (`docs/PLUGINS.md`).
- **A folder (submenu)** says itself whether it has a list: with a list (`folder: { list: true }` from a plugin, a `list` key in the config, even empty) the right column 9/6/3 is the scrollable list and tiles go on 7, 8, 4, 1, 2; without it all 8 keys are tiles.
- The center (key 5) is always "back": a scaled-down copy of the parent menu with the entry tile highlighted. The only exception is the root, where the center is the current (frontmost) app; 5 / Mod+Num5 opens its action menu. Plugins and the config cannot override the center.
- App menu (`{ "app": "…" }`, Num5): 7 is "Open", 8 is "Menu" (the menu bar via Accessibility, part of the host, only for a running app; inside: 7 the app's own menu, 8 the last menu, usually Help, the rest as the list), the other keys are actions from the `apps` config section and plugins with `apps: [bundleId]` (a config tile wins over a plugin action on the same key). If a plugin has `appList`, 9/6/3 is its list (projects, threads…) and config tiles there are not shown (a warning after reload); otherwise the menu is a grid and 9/6/3 are free. The center is "back".
- A plugin either provides a tile (`tile()`, used as `{ "<plugin>": … }`) or extends an app (`apps` + `appTile`/`appList`/`actions`). An app plugin is used only via `{ "app": "…" }`: its `appTile` draws the tile (e.g. the T3 thread summary), a press opens the app menu (the same as Num5). `{ "t3": … }` is a config error with a hint.
- Dock badges: the host draws the Dock badge of a running app on its tiles (`{ "app": … }` and tiles that open an app), at the top right corner of the icon, as in the Dock. Read with `lsappinfo info -only StatusLabel` (no permission needed), only for tiles on screen and every 2 s while the menu is open. An empty label is no badge. Config: top-level `"badges": true/false` (default true); `apps.<app>.badges` overrides it for one app.
- Every tile has an explicit key (`slot` / config key); nothing is placed "in order", so tiles never shift. A tile without a key, or on an unavailable or taken key, is not shown and the error is logged.

## Technology

- Swift + AppKit (window, hotkeys, menu bar) + SwiftUI (drawing the grid). macOS 14+ only.
- Hotkeys: Carbon `RegisterEventHotKey`, no Accessibility permission needed.
- Window: an `NSPanel` with `.nonactivatingPanel`: it gets the keyboard without taking activation from the current app.
- Config: `~/.config/squaremenu/config.{json5,jsonc,json}`, the first one found; one parser (`JSONSerialization` with `.json5Allowed`). The sample is created as `config.jsonc` (editors understand it together with the schema). The file path can be overridden with `SQUAREMENU_CONFIG`.
- Plugins: JavaScript on JavaScriptCore (a system framework), one JSContext per plugin, all calls on one background queue. There is no Node API: the host gives plugins `sm.fs`, `sm.open` etc. See `docs/PLUGINS.md`.
- Build: SwiftPM + Justfile; the `.app` is assembled and signed by `just bundle`; `Plugins/` is copied to `Contents/Resources/plugins`.
- Checking without a window: `SquareMenu --snapshot out.png --keys "7 + 0"` renders the menu after the presses; actions are not run.

## Known limitations

- Actions that send keys or press menu items need the Accessibility permission. macOS resets it when the signature changes, so a stable certificate is needed (`just cert` creates a self-signed one).
- Distribution without Gatekeeper warnings requires a Developer ID ($99/year). The App Store doesn't fit (sandbox).
- On keyboards without a numpad the global (numpad) hotkeys are unavailable; a fallback hotkey is not implemented.
