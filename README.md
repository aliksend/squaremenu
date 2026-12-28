# SquareMenu

A 3×3 launcher menu for macOS, driven by the numpad. Press Ctrl+Num0, then a digit: the keys of the numpad match the tiles on screen. Open apps, files and links, browse folders, run commands, control media, see live prices and weather, and reach any app's own actions and menu items.

<p>
  <img src="assets/screenshots/root.png" width="32%" alt="The root menu: apps, a folder, a live price tile">
  <img src="assets/screenshots/folder.png" width="32%" alt="A folder: actions on the left, contents as a list on the right">
  <img src="assets/screenshots/widgets.png" width="32%" alt="A custom folder with live tiles: crypto, weather, pomodoro">
</p>

## Install

Requires macOS 14 (Sonoma) or newer.

### Homebrew

```sh
brew tap aliksend/squaremenu https://github.com/aliksend/squaremenu
brew install --cask squaremenu
# Remove the app from quarantine: macOS blocks downloaded apps that aren't notarized by Apple
xattr -dr com.apple.quarantine /Applications/SquareMenu.app
```

Run the `xattr` line again after each `brew upgrade --cask squaremenu`.

### From source

You need the Xcode Command Line Tools (`xcode-select --install`) and [just](https://github.com/casey/just) (`brew install just`).

```sh
git clone https://github.com/aliksend/squaremenu.git && cd squaremenu
just install    # builds SquareMenu.app, copies it to ~/Applications and starts it
```

A grid icon appears in the menu bar: Show Menu, Open Config, Reload Config Automatically, Quit. On the first launch a sample config is created, so the menu works right away.

## Controls

The numpad keys mirror the grid:

```
7 8 9
4 5 6
1 2 3
```

- **Ctrl+Num0**: open the menu; press again to close it.
- **Ctrl+Num1…9**: run that root tile without opening the menu (a folder opens the menu in it).
- **Ctrl+Num5**: the menu of the app in front.
- In the open menu:
  - **1…9**: run a tile or open a folder;
  - **5**: back (on the root: the menu of the app in front);
  - **+ / −**: scroll the list in the right column;
  - **0** or **Esc**: close.
- **Mouse**: click a tile, scroll the list with the wheel or trackpad.

The modifier is configurable (`ctrl`, `alt`, `cmd`, `shift` or a combination).

## How the menu works

- **Tiles** open an app, a file or a link, run an action, or open a **folder** (a submenu).
- In a submenu the **center** shows a small copy of the parent menu: that's the "back" button.
- In folders with a list, the **right column** (9, 6, 3) is a scrollable list, and the five tiles on the left are actions.
- **App menu** (Ctrl+Num5, or an app tile): 7 opens the app, 8 is "Menu" with the app's menu bar items (File, Edit, View…), the other keys are your own actions for this app. Apps with a plugin (T3 Code, Zed, Ardia, Fork) show a list in the right column (threads, recent projects, tabs, repositories); for other apps 9, 6, 3 are free for your tiles too. Before an action the app is brought to the front, so shortcuts go to it.
- **Badges**: a tile of a running app shows its Dock badge (e.g. the unread count in a messenger).
- Slow tiles never block the menu: they show a spinner and fill in when ready.

## Configuration

The config is `~/.config/squaremenu/config.jsonc` (also `config.json5` or `config.json`). Open it from the menu bar icon. Comments and trailing commas are allowed. When "Reload Config Automatically" is on (the default), the menu updates a moment after you save. Errors arrive as a notification, and the menu keeps working with the previous config.

A JSON Schema, `config.schema.json`, is written next to the config, so editors like VS Code autocomplete and check it.

Each tile is `{ "<plugin>": <settings> }` on a numpad key:

```jsonc
{
  "modifier": "ctrl",
  "root": {
    "7": { "open": "Safari" },                     // an app, a file (/ or ~) or a link
    "8": { "fs": "~/Downloads" },                  // a folder: contents as a list on the right
    "9": { "app": "Zed" },                         // the app menu: open, menu items, recent projects
    "4": { "crypto": "bitcoin" },                  // live price with a chart
    "6": { "weather": "London" },
    "1": { "style": { "title": "Utilities", "symbol": "wrench.and.screwdriver", "action": {
      "folder": { "tiles": {                       // your own folder with any tiles
        "7": { "command": { "service": ["caffeinate", "-d"] } },
        "8": { "keys": ["play"] }
      } }
    } } },
    "3": { "style": { "title": "GitHub", "symbol": "globe", "action": { "open": "https://github.com" } } }
  },

  // Dock badges (unread counts) on app tiles: true (default) or false.
  "badges": true,

  // Per app: your own actions in its menu (9, 4, 6, 1, 2, 3; 9/6/3 only if the app has no list) and its badge on or off.
  "apps": {
    "Safari": { "tiles": { "4": { "style": { "title": "New tab", "action": { "keys": ["cmd+t"] } } } } },
    "Mail": { "badges": false }
  },

  // Plugin settings, e.g. actions for every fs folder ({path} and {name} are filled in).
  "plugins": {
    "fs": { "actions": { "7": { "style": { "title": "Open in Finder", "action": { "open": "{path}" } } } } }
  }
}
```

`style` sets a custom title, subtitle, SF Symbol (`symbol`), symbol `color` and tile `tint` for any tile; `action` is the tile being styled.

### Built-in plugins

| Plugin | What it does |
|---|---|
| `open` | Open an app, a file or folder, or a link |
| `fs` | A folder: actions on the left, contents on the right; sorting (`sort`, `order`), depth (`depth`) |
| `folder` | Your own folder with any tiles; with `list`, the right column is a list |
| `app` | The menu of an app. T3 Code, Zed, Ardia and Fork get a live tile and a list of threads / recent projects / tabs / repositories |
| `style` | A custom title, icon and color for any tile |
| `command` | Run a command, or toggle a background service (SSH tunnel, `caffeinate`, `docker compose`) |
| `keys` | Send keys: shortcuts, media keys (play, next…), typed text |
| `copy-to-clipboard` | Copy a text |
| `crypto` | Crypto price, 24h change and a chart (CoinGecko) |
| `wallet` | Wallet balance: BTC, SOL, ETH and EVM networks, ERC-20 and SPL tokens |
| `weather` | Current weather; press for an 8-day forecast (Open-Meteo) |
| `calendar` | The next meeting (press to join the call) or today's meetings |
| `pomodoro` | A work/break timer with notifications |

You can write your own plugins in JavaScript: see [docs/PLUGINS.md](docs/PLUGINS.md).

### Themes

```jsonc
"theme": "graphite"   // indigo (default), light, graphite, nord, solarized
"theme": { "preset": "graphite", "accent": "#FF8F80", "size": 540, "font": "Menlo" }
```

Colors: `frame`, `tile`, `empty`, `accent`, `accentInk`, `text`, `subtitle`, `symbol`. Sizes: `size` (240–1200), `gap`, `radius`, `tileRadius`, `cornerRadius`. Also `font` and `shadow`.

## Permissions

- **Accessibility**: for the "Menu" tile in app menus and the `keys` plugin. System Settings → Privacy & Security → Accessibility → SquareMenu.
- **Calendar**: for the `calendar` plugin, asked on the first press.
- **Notifications**: for command results and the pomodoro timer.

Hotkeys themselves need no permission.

## License

[MIT](LICENSE). Development notes: [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md).
