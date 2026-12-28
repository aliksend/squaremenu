# Developing SquareMenu

## Requirements

- macOS 14+, Xcode or the Command Line Tools (Swift 5.9+).
- [just](https://github.com/casey/just).

## Commands

```sh
just build      # debug build (swift build)
just dev        # run the debug build in the terminal, logs visible; Ctrl+C quits
just bundle     # release build packaged and signed as build/SquareMenu.app
just release 0.1.0   # universal release build zipped to build/SquareMenu-0.1.0.zip (CI)
just run        # bundle and run (the previous instance is closed)
just install    # bundle and copy to ~/Applications
just snapshot keys="7 + 0" out=build/menu.png   # render the menu to PNG, no window
just schema     # write the config JSON Schema next to the config
just config     # open the config in the default editor
just plugins    # open the user plugins folder
just cert       # create the self-signed signing certificate (once)
just --list     # all commands
```

## Releases

Push a version tag: `git tag v0.1.0 && git push origin v0.1.0`. The `Release` workflow (`.github/workflows/release.yml`) runs `just sign="SquareMenu Release" release <version>` on a macOS runner: a universal (arm64 + x86_64) `SquareMenu.app`, zipped. It is signed with the self-signed "SquareMenu Release" certificate from the repository secrets `SIGNING_CERT_P12` (the .p12, base64) and `SIGNING_CERT_PASSWORD`. Every release has the same signing identity, so macOS keeps granted permissions across upgrades; a copy of the certificate is in the maintainer's login keychain. It creates a GitHub release with the zip and updates `Casks/squaremenu.rb` (version and sha256) on `main`. The repository itself is the Homebrew tap: `brew tap aliksend/squaremenu https://github.com/aliksend/squaremenu`.

The app is not notarized (that needs a paid Apple Developer ID), so users remove the quarantine flag after install (see README).

## Signing and macOS permissions

macOS ties granted permissions (Accessibility, Calendar) to the app signature. `just bundle` signs with the "SquareMenu Dev" certificate from the keychain if it exists. Create it once with `just cert`; on the first signing macOS asks for key access, answer "Always Allow". With it, permissions survive rebuilds. Without the certificate the build is signed ad-hoc, and the Accessibility permission has to be granted again after every rebuild. Another certificate: `just sign="Certificate name" bundle`.

## Checking without a window

`SquareMenu --snapshot out.png --keys "7 + 0"` renders the menu after the given presses and exits. Keys: `0`–`9`, `.`, `+`, `-`; `w500` waits 500 ms (for live tiles and async lists); `h7` hovers slot 7, `c7` clicks it.

The snapshot mode is a dry run: opening apps, sending keys, pressing menu items, notifications and the clipboard are printed instead of performed, and plugin `activate()` is not called. `SQUAREMENU_SNAPSHOT_ACTIVATE=1` calls it for real; don't use it for actions that start something on the machine.

Environment variables for development:

- `SQUAREMENU_CONFIG=<path>`: use another config file (a missing file is created as the sample).
- `SQUAREMENU_FRONT_APP=<bundle id>`: pretend this app is in front (the root center and Num5).

`SquareMenu --schema [path]` writes the config JSON Schema (next to the config by default) and exits. `SquareMenu --help` lists all flags and environment variables; an unknown `--` flag is an error (exit code 2), so a typo doesn't start a second copy of the app.

## Repository layout

- `Sources/SquareMenu/`: the app (Swift, AppKit, SwiftUI).
  - `AppDelegate.swift`: status item, config reload, hotkeys.
  - `MenuPanel.swift`, `MenuView.swift`: the menu window, key handling, drawing.
  - `Model.swift`: nodes, levels, slots.
  - `Config.swift`: config loading and the sample config.
  - `Resolver.swift`, `NodeParser.swift`, `Pending.swift`: building tiles and levels from cells and plugins.
  - `PluginHost.swift`, `HostAPI.swift`: the JavaScriptCore plugin host and the `sm` API.
  - `Schema.swift`: the config JSON Schema.
  - `AXMenu.swift`, `KeySender.swift`, `CalendarAccess.swift`, `ProcessRegistry.swift`, …: system integrations.
- `Plugins/`: built-in plugins (copied to `Contents/Resources/plugins`).
- `Resources/`: `Info.plist`, optional `menubar.*` icon.
- `docs/PLUGINS.md`: writing plugins. `docs/DESIGN.md`: decisions.
