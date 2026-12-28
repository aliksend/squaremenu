import AppKit

// Entry point. An agent app: no Dock icon, lives in the background.
// Command line flags: see `usage`.

let args = CommandLine.arguments

let usage = """
Usage: SquareMenu [flags]

Without flags, starts the menu (an agent app in the menu bar).

Flags:
  --snapshot <out.png> [--keys "<presses>"]
                      Render the menu from the current config to a PNG and exit.
                      Actions are printed instead of run.
                      Presses, separated by spaces: 0-9, ".", "+", "-",
                      w500 (wait 500 ms), h7 (hover slot 7), c7 (click slot 7).
  --schema [path]     Write the config JSON Schema (default: next to the config) and exit.
  --help, -h          Show this help and exit.

Environment:
  SQUAREMENU_CONFIG             Config file instead of ~/.config/squaremenu/config.{json5,jsonc,json}.
  SQUAREMENU_FRONT_APP          The app to treat as frontmost (name or bundle id), for checks.
  SQUAREMENU_SNAPSHOT_ACTIVATE  --snapshot: set to 1 to call plugin activate() on presses.

"""

if args.contains("--help") || args.contains("-h") {
    print(usage, terminator: "")
    exit(0)
}

// An unknown flag must not start a second copy of the app. Only "--" flags are checked:
// macOS may pass its own single-dash arguments (-psn_…, -NSDocumentRevisionsDebugMode).
let known: Set = ["--snapshot", "--keys", "--schema"]
let valued: Set = ["--snapshot", "--keys", "--schema"]
var skipNext = false
for (i, a) in args.enumerated().dropFirst() {
    if skipNext { skipNext = false; continue }
    guard a.hasPrefix("--") else { continue }
    guard known.contains(a) else {
        FileHandle.standardError.write(Data("SquareMenu: unknown flag \(a)\n\n\(usage)".utf8))
        exit(2)
    }
    skipNext = valued.contains(a) && i + 1 < args.count && !args[i + 1].hasPrefix("--")
}

if let i = args.firstIndex(of: "--snapshot"), i + 1 < args.count {
    var keys: [String] = []
    if let k = args.firstIndex(of: "--keys"), k + 1 < args.count {
        keys = args[k + 1].split(separator: " ").map(String.init)
    }
    Task { @MainActor in
        await Snapshot.run(to: args[i + 1], keys: keys)
        ProcessRegistry.shared.killAll()
        exit(0)
    }
    RunLoop.main.run()
}

// `--schema [path]` writes the config JSON Schema and exits.
if let i = args.firstIndex(of: "--schema") {
    let path = i + 1 < args.count && !args[i + 1].hasPrefix("--") ? args[i + 1] : nil
    Task { @MainActor in
        await Schema.run(to: path)
        exit(0)
    }
    RunLoop.main.run()
}

let app = NSApplication.shared
let delegate = MainActor.assumeIsolated { AppDelegate() }
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
