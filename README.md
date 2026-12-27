<img src="assets/icon.svg" width="64" height="64" alt="">

# SquareMenu

A 3×3 square menu for macOS driven by the numpad: quick launch of apps, files and actions.

## Running

Requires Xcode (or the Command Line Tools) and [just](https://github.com/casey/just).

```sh
just run        # build build/SquareMenu.app and run it
just dev        # debug build in the terminal, with logs
just snapshot   # render the menu to build/menu.png
just --list     # all commands
```

After launch a grid icon appears in the menu bar: Show Menu, Open Config, Reload Config Automatically and Quit. When the checkbox is on (the default), the config, plugins and icon are reloaded a fraction of a second after saving. An error then arrives as a notification, and the menu stays as it was until the config is fixed.

## Menu bar icon

A custom icon can be placed at `~/.config/squaremenu/menubar.svg` (or `.pdf`, `.png`), and in the repository at `Resources/menubar.*`. Requirements: square, black on a transparent background. macOS tints it for the light and dark menu bar; it is drawn 18 pt high. Without a file, the built-in 3×3 grid is used.

## macOS permissions

- **Accessibility** (the "Menu" tile in app menus and the `keys` plugin): System Settings → Privacy & Security → Accessibility.
- **Calendar** (the `calendar` plugin): requested on the first press of the tile.

macOS ties a granted permission to the app signature. `just bundle` signs with the "SquareMenu Dev" certificate from the keychain. Create it once with `just cert`; on the first signing macOS asks for key access, answer "Always Allow". With it, permissions survive rebuilds. Without the certificate the build is signed ad-hoc, and the Accessibility permission has to be granted again after every rebuild.

## Controls

- **Ctrl+Num0**: open the menu; with the menu open, close it (a toggle).
- **Ctrl+Num5**: open the current app's menu.
- **Ctrl+Num1…9**: run the cell right away, without opening the menu.
- **Ctrl+Num** on a folder: open the menu directly in that folder.
- **Mouse:** a click on a tile is like pressing its digit; a click on the center goes back (on the root, opens the current app's menu). The wheel or trackpad, and clicks on the arrows, scroll the list on the right.
- In the open menu: **1…9** run a cell or open a folder, **5** goes back (on the root, opens the current app's menu), **0** or **Esc** closes the menu from any level, **+ / −** scroll the right column. **.** does nothing.

## Themes

```json
"theme": "graphite"
```

Presets: `indigo` (default, as in the design), `light`, `graphite`, `nord`, `solarized`. Any value can be overridden:

```json
"theme": { "preset": "graphite", "accent": "#FF8F80", "size": 540, "tileRadius": 10, "font": "Menlo" }
```

Colors: `frame` (background), `tile`, `empty`, `accent`, `accentInk` (text on the accent), `text`, `subtitle`, `symbol` (default SF Symbol color). Sizes: `size` (menu side, 240–1200; text and icons scale with it), `gap`, `radius`, `tileRadius`, `cornerRadius`. Also `font` and `shadow`.

## Config

`~/.config/squaremenu/config.json5`, `config.jsonc` or `config.json`: the first one found, in this order, is read. Any of the three formats works: the parser understands comments, trailing commas and unquoted keys. If there is no file, a sample `config.jsonc` is created.

A cell is `{ "<plugin>": <plugin config> }`. Only the `style` wrapper plugin sets the title, icon and color of a tile; other plugins have no such parameters. The config can be a string, an object or an array, depending on the plugin. The built-in `open`, `fs`, `app`, `folder` and `style` are plugins like any other.

Every tile has an explicit key (a config key or a plugin `slot`). Tiles are never placed "in order": a tile without a key, or on an unavailable or taken key, is not shown, and the error is logged.

```jsonc
{
  "modifier": "ctrl",                                   // or "alt", "cmd", ["ctrl", "alt"]
  "root": {
    "7": { "open": "Safari" },                          // open an app, a file (/ or ~) or a link
    "8": { "fs": "~/Downloads" },                       // folder: contents as a list on the right
    "6": { "app": "Zed" },                              // app menu: open + projects + menu items
    "4": { "crypto": "bitcoin" },
    "1": { "style": { "title": "Utilities", "action": { // custom folder with any tiles; title via style
      "folder": { "tiles": { "7": { "open": "Terminal" }, "8": { "command": { "service": ["caffeinate", "-d"] } } } }
    } } },
    "3": { "style": {                                   // custom title / icon for any tile
      "title": "GitHub", "symbol": "globe", "color": "#7FB2FF",
      "action": { "open": "https://github.com" }
    } }
  }
}
```

The schema for editor hints and validation, `~/.config/squaremenu/config.schema.json`, is written on every config reload and always matches the installed plugins. The sample config references it via `"$schema"`. To write the schema elsewhere, run `SquareMenu --schema <path>`.

- Plugins: [docs/PLUGINS.md](docs/PLUGINS.md).
- Decisions and plans: [docs/DESIGN.md](docs/DESIGN.md).
