import AppKit

/// Bring an app to the front (launching it if needed) and wait for it.
/// Needed before "in-app" shortcuts: otherwise they go to the currently active app.
enum AppActivator {
    nonisolated(unsafe) static var dryRun = false

    static func activate(_ app: AppInfo, timeout: TimeInterval = 3) async throws {
        if dryRun {
            print("dry-run: bring \"\(app.name)\" to front")
            return
        }
        if let running = AXMenu.runningApp(app.bundleId) {
            _ = await MainActor.run { running.activate() }
        } else {
            let cfg = NSWorkspace.OpenConfiguration()
            cfg.activates = true
            _ = try await NSWorkspace.shared.openApplication(at: app.url, configuration: cfg)
        }
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            let front = await MainActor.run { NSWorkspace.shared.frontmostApplication?.bundleIdentifier }
            if front == app.bundleId { return }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        throw ConfigError.message("\"\(app.name)\" did not come to the front within \(Int(timeout)) s")
    }
}
