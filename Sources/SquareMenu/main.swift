import AppKit

// Entry point. An agent app: no Dock icon, lives in the background.
// `--snapshot <path.png> [--keys "4 +"]` renders the menu to PNG and exits (checks without a screen).

let args = CommandLine.arguments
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
