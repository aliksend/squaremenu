import AppKit

/// Dock badges ("3", "New") of running apps, drawn on their tiles.
/// Read with `lsappinfo` (no permission needed), only for visible tiles and only while the menu is open.
@MainActor
final class Badges: ObservableObject {
    static let shared = Badges()

    /// bundle id → badge text. Apps without a badge are not here.
    @Published private(set) var labels: [String: String] = [:]

    /// The top-level `badges` config key, and `apps.<app>.badges` that overrides it for one app.
    nonisolated(unsafe) static var enabled = true
    nonisolated(unsafe) static var perApp: [String: Bool] = [:]

    nonisolated static func isOn(_ bundleId: String) -> Bool { perApp[bundleId] ?? enabled }

    static let interval: TimeInterval = 2

    private var loop: Task<Void, Never>?
    private var visible: (@MainActor () -> [Node])?
    /// Only the latest read is applied (reads may overlap: the timer and level changes).
    private var seq = 0

    func label(for node: Node) -> String? {
        guard let id = Badges.bundleId(of: node) else { return nil }
        return labels[id]
    }

    /// Poll the badges of `visible()` apps until `stop()`: right away, then every `interval`.
    /// Labels from the previous opening stay until the first read, so badges show at once.
    func start(visible: @escaping @MainActor () -> [Node]) {
        stop()
        self.visible = visible
        loop = Task { [weak self] in
            while !Task.isCancelled {
                await self?.poll()
                try? await Task.sleep(nanoseconds: UInt64(Badges.interval * 1_000_000_000))
            }
        }
    }

    /// The visible tiles changed (a submenu opened, a list scrolled): read now, not on the next tick.
    func poke() {
        guard visible != nil else { return }
        Task { await poll() }
    }

    func stop() {
        loop?.cancel()
        loop = nil
        visible = nil
    }

    private func poll() async {
        guard let visible else { return }
        await refresh(visible())
    }

    func refresh(_ nodes: [Node]) async {
        seq += 1
        let mine = seq
        guard Badges.enabled || Badges.perApp.values.contains(true) else {
            if !labels.isEmpty { labels = [:] }
            return
        }
        let ids = Set(nodes.compactMap(Badges.bundleId(of:)))
            .filter { Badges.isOn($0) && AXMenu.runningApp($0) != nil }
        let fresh = await Task.detached {
            var result: [String: String] = [:]
            for id in ids { if let l = Badges.read(id) { result[id] = l } }
            return result
        }.value
        guard mine == seq else { return }
        if fresh != labels { labels = fresh }
    }

    /// The app a tile stands for: an app menu tile or a tile that opens an app.
    nonisolated static func bundleId(of node: Node) -> String? {
        switch node.kind {
        case .folder(let f): return f.app?.bundleId
        case .action(.open(.app(let url))): return bundleIds.id(for: url)
        default: return nil
        }
    }

    private nonisolated static let bundleIds = BundleIdCache()

    /// `lsappinfo info -only StatusLabel <id>` prints `"StatusLabel"={ "label"="3" }`,
    /// or `[ NULL ]` without a badge.
    nonisolated static func read(_ bundleId: String) -> String? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/lsappinfo")
        p.arguments = ["info", "-only", "StatusLabel", bundleId]
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return nil }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        guard let s = String(data: data, encoding: .utf8),
              let r = s.range(of: #""label"="(.*)""#, options: .regularExpression) else { return nil }
        let label = String(s[r].dropFirst(9).dropLast()).trimmingCharacters(in: .whitespaces)
        // Some apps leave an empty label instead of clearing it: no badge then.
        return label.isEmpty ? nil : label
    }
}

/// App URL → bundle id (reading Info.plist on every redraw is wasteful).
private final class BundleIdCache: @unchecked Sendable {
    private var map: [URL: String] = [:]
    private let lock = NSLock()

    func id(for url: URL) -> String? {
        lock.lock(); defer { lock.unlock() }
        if let id = map[url] { return id }
        guard let id = Bundle(url: url)?.bundleIdentifier else { return nil }
        map[url] = id
        return id
    }
}
