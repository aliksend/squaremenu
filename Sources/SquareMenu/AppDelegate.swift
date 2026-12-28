import AppKit
import Carbon.HIToolbox

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let menu = MenuController()
    private var statusItem: NSStatusItem?

    private var sigterm: DispatchSourceSignal?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Plugin processes (tunnels) are terminated both on normal quit and on SIGTERM (pkill).
        signal(SIGTERM, SIG_IGN)
        let src = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        src.setEventHandler {
            ProcessRegistry.shared.killAll()
            exit(0)
        }
        src.resume()
        sigterm = src
        setupStatusItem()
        reload()
        updateWatcher()
    }

    // MARK: - Auto-reload

    private lazy var watcher = ConfigWatcher { [weak self] in self?.reload(interactive: false) }
    private var autoReloadItem: NSMenuItem?
    private static let autoReloadKey = "autoReload"

    /// Reload config and plugins on save (on by default, remembered).
    private var autoReload: Bool {
        get { UserDefaults.standard.object(forKey: Self.autoReloadKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: Self.autoReloadKey) }
    }

    private func updateWatcher() {
        autoReloadItem?.state = autoReload ? .on : .off
        guard autoReload else {
            watcher.stop()
            return
        }
        var paths = [ConfigLoader.directory.path]
        // During development (run from .build), also the built-in plugins from the repo.
        if let builtin = PluginHost.builtinDirectory, !builtin.path.hasPrefix(Bundle.main.bundlePath + "/") {
            paths.append(builtin.path)
        }
        watcher.start(paths: paths)
    }

    @objc private func toggleAutoReload() {
        autoReload.toggle()
        updateWatcher()
        if autoReload { reload(interactive: true) }
    }

    /// Reload plugins and config, re-register hotkeys.
    @objc func reload() {
        reload(interactive: true)
    }

    /// Incremented on every reload; an older reload finishing late must not overwrite the menu.
    private var reloadGeneration = 0

    /// interactive: errors in an alert; on auto-reload, as a notification (don't get in the way of editing).
    func reload(interactive: Bool) {
        let showError: (String, String) -> Void = { [weak self] title, text in
            if interactive {
                self?.showError(title, text)
            } else {
                NSLog("SquareMenu: \(title): \(text)")
                Notifier.post(title: "SquareMenu: \(title)", body: text)
            }
        }
        statusItem?.button?.image = MenuBarIcon.make()
        let config: Config
        do {
            config = try ConfigLoader.load()
        } catch {
            if !interactive {
                // The config is being edited right now: keep the last working menu.
                showError("Config error (menu not changed)", error.localizedDescription)
                return
            }
            menu.hide()
            HotKeys.shared.unregisterAll()
            var problems = PluginHost.shared.reload()
            problems.append(error.localizedDescription)
            showError("Config error", problems.joined(separator: "\n"))
            // Register hotkeys anyway with the default modifier; the menu will be empty.
            registerHotKeys(modifiers: HotKeys.carbonModifiers(["ctrl"]))
            menu.root = Level(title: "Menu", layout: .grid, tiles: [], list: [])
            return
        }

        menu.hide()
        HotKeys.shared.unregisterAll()
        var problems = PluginHost.shared.reload(settings: config.plugins) + config.warnings
        registerHotKeys(modifiers: HotKeys.carbonModifiers(config.modifier))
        reloadGeneration += 1
        let generation = reloadGeneration
        Task {
            Theme.spec = config.theme
            Resolver.appsConfig = config.apps
            Badges.enabled = config.badges
            Badges.perApp = config.appBadges
            let (root, rootProblems) = await Resolver.root(config.root)
            // A newer reload started meanwhile: its result wins.
            guard generation == reloadGeneration else { return }
            menu.root = root
            problems += rootProblems + (await Resolver.appListConflicts())
            NSLog("SquareMenu: config loaded (\(ConfigLoader.fileName)), tiles: \(root.tiles.count)")
            do { try await Schema.write() } catch { NSLog("SquareMenu: schema: \(error.localizedDescription)") }
            if !problems.isEmpty {
                showError("Some cells were skipped", problems.sorted().joined(separator: "\n"))
            }
        }
    }

    private func registerHotKeys(modifiers: UInt32) {
        var failed: [String] = []
        for (code, digit) in Keypad.digits {
            let ok = HotKeys.shared.register(keyCode: code, modifiers: modifiers) { [weak self] in
                self?.hotKey(digit: digit)
            }
            if !ok { failed.append("Num\(digit)") }
        }
        if !failed.isEmpty {
            showError("Hotkeys are taken", "Failed to register: \(failed.sorted().joined(separator: ", ")). Another app may be using them.")
        }
    }

    /// Mod+Num with the menu closed:
    ///   0 — open the menu; 5 — menu of the current app; 1–9 — run the cell.
    /// With the menu open, the hotkey works as a regular digit press (so Mod+Num0 toggles the menu).
    private func hotKey(digit: Int) {
        if menu.isVisible {
            menu.press(digit: digit)
            return
        }
        switch digit {
        case 0: menu.show()
        case 5:
            // Straight to the current app's menu.
            menu.show()
            menu.press(digit: 5)
        default: menu.activateFromClosed(slot: digit)
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        ProcessRegistry.shared.killAll()
    }

    // MARK: - Menu bar

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = MenuBarIcon.make()
        item.button?.image?.accessibilityDescription = "SquareMenu"
        let m = NSMenu()
        m.addItem(withTitle: "Show Menu", action: #selector(showMenu), keyEquivalent: "").target = self
        m.addItem(.separator())
        m.addItem(withTitle: "Open Config", action: #selector(openConfig), keyEquivalent: "").target = self
        let auto = NSMenuItem(title: "Reload Config Automatically", action: #selector(toggleAutoReload), keyEquivalent: "")
        auto.target = self
        m.addItem(auto)
        autoReloadItem = auto
        m.addItem(.separator())
        m.addItem(withTitle: "Quit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        item.menu = m
        statusItem = item
    }

    @objc private func showMenu() {
        menu.show()
    }

    @objc private func openConfig() {
        _ = try? ConfigLoader.load() // creates the sample if there is no file
        NSWorkspace.shared.open(ConfigLoader.fileURL)
    }

    private func showError(_ title: String, _ text: String) {
        NSLog("SquareMenu: \(title): \(text)")
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        alert.alertStyle = .warning
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }
}
