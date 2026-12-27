import AppKit
import ApplicationServices

/// Menu bar of a running app via Accessibility (`sm.ax.*`).
/// An item is addressed by a path of indices from the menu bar: [2, 0, 3] = 3rd menu → 1st item → 4th submenu item.
/// Read one level at a time (the whole menu bar is hundreds of IPC calls).
enum AXMenu {
    nonisolated(unsafe) static var dryRun = false

    static func runningApp(_ bundleId: String) -> NSRunningApplication? {
        NSRunningApplication.runningApplications(withBundleIdentifier: bundleId).first { !$0.isTerminated }
    }

    private static func attr(_ el: AXUIElement, _ name: String) -> AnyObject? {
        var v: AnyObject?
        return AXUIElementCopyAttributeValue(el, name as CFString, &v) == .success ? v : nil
    }

    private static func children(_ el: AXUIElement) -> [AXUIElement] {
        (attr(el, kAXChildrenAttribute) as? [AXUIElement]) ?? []
    }

    /// Item elements of a level: for the menu bar, its menus; for an item, the items of its submenu.
    private static func items(of el: AXUIElement, isMenuBar: Bool) -> [AXUIElement] {
        if isMenuBar { return children(el) }
        // Item with a submenu: child is AXMenu, its children are the items.
        return children(el).flatMap { children($0) }
    }

    private static func element(_ bundleId: String, _ path: [Int]) throws -> (AXUIElement, NSRunningApplication) {
        guard KeySender.trusted(prompt: false) else {
            throw ConfigError.message("Accessibility permission required: System Settings → Privacy & Security → Accessibility → SquareMenu")
        }
        guard let app = runningApp(bundleId) else { throw ConfigError.message("app is not running") }
        let axApp = AXUIElementCreateApplication(app.processIdentifier)
        guard let bar = attr(axApp, kAXMenuBarAttribute) else { throw ConfigError.message("app has no menu bar") }
        var el = bar as! AXUIElement
        var isBar = true
        for i in path {
            let level = items(of: el, isMenuBar: isBar)
            guard i >= 0, i < level.count else { throw ConfigError.message("menu item not found (menu changed?)") }
            el = level[i]
            isBar = false
        }
        return (el, app)
    }

    /// Items of level `path`: [{ title, index, enabled, submenu, shortcut, checked }].
    /// Separators and empty items are skipped; the menu bar level skips the Apple menu ().
    static func menu(_ bundleId: String, _ path: [Int]) throws -> [[String: Any]] {
        let (el, _) = try element(bundleId, path)
        let level = items(of: el, isMenuBar: path.isEmpty)
        var out: [[String: Any]] = []
        for (i, item) in level.enumerated() {
            let title = (attr(item, kAXTitleAttribute) as? String ?? "").trimmingCharacters(in: .whitespaces)
            if title.isEmpty { continue } // separator
            if path.isEmpty && i == 0 { continue } // Apple menu
            let submenu = !children(item).isEmpty
            var d: [String: Any] = [
                "title": title,
                "index": i,
                "enabled": (attr(item, kAXEnabledAttribute) as? Bool) ?? true,
                "submenu": submenu,
            ]
            if let s = shortcut(item) { d["shortcut"] = s }
            if let mark = attr(item, kAXMenuItemMarkCharAttribute) as? String, !mark.isEmpty { d["checked"] = true }
            out.append(d)
        }
        return out
    }

    /// Whether the Accessibility permission is granted (without asking).
    static func trusted() -> Bool { KeySender.trusted(prompt: false) }

    /// System permission prompt; if not granted, also open the Accessibility settings.
    @discardableResult
    static func requestAccess() -> Bool {
        if dryRun { print("dry-run: request Accessibility permission"); return false }
        let ok = KeySender.trusted(prompt: true)
        if !ok {
            DispatchQueue.main.async {
                ActionRunner.open(.url(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!))
            }
        }
        return ok
    }

    /// Press an item: the app is brought to the front first.
    static func press(_ bundleId: String, _ path: [Int]) throws {
        let (el, app) = try element(bundleId, path)
        if dryRun {
            print("dry-run: menu item \(bundleId) \(path)")
            return
        }
        DispatchQueue.main.sync { _ = app.activate() }
        Thread.sleep(forTimeInterval: 0.15)
        let err = AXUIElementPerformAction(el, kAXPressAction as CFString)
        guard err == .success else { throw ConfigError.message("failed to press menu item (AX \(err.rawValue))") }
    }

    /// "⌃⌥⇧⌘S" from AXMenuItemCmdChar / CmdModifiers (bits: 1 ⇧, 2 ⌥, 4 ⌃, 8 = no ⌘).
    private static func shortcut(_ item: AXUIElement) -> String? {
        guard let ch = attr(item, kAXMenuItemCmdCharAttribute) as? String, !ch.isEmpty else { return nil }
        let mods = (attr(item, kAXMenuItemCmdModifiersAttribute) as? Int) ?? 0
        var s = ""
        if mods & 4 != 0 { s += "⌃" }
        if mods & 2 != 0 { s += "⌥" }
        if mods & 1 != 0 { s += "⇧" }
        if mods & 8 == 0 { s += "⌘" }
        let special: [String: String] = ["\u{1B}": "⎋", "\r": "↩", "\t": "⇥", " ": "Space", "\u{7F}": "⌫", "\u{8}": "⌫"]
        return s + (special[ch] ?? ch.uppercased())
    }
}
