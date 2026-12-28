import Foundation

/// Parsing tiles returned by a plugin (plain Swift values after JS).
enum NodeParser {
    /// A tile can't refresh more often than this.
    static let minRefreshMs: Double = 250

    /// Folder tiles. A broken tile is skipped (and logged) instead of breaking the whole folder.
    /// Tiles are created in parallel; slow ones (e.g. { cell } with a network plugin) become
    /// placeholders with a spinner (see Pending).
    static func nodes(_ raw: [Any], plugin: String) async -> [Node] {
        let items = raw.map { SendableBox($0) }
        return await Pending.resolve(
            count: items.count,
            slot: { i in ((items[i].value as? [String: Any])?["slot"] as? NSNumber)?.intValue },
            make: { i in try await node(items[i].value, plugin: plugin) },
            onError: { i, e in NSLog("SquareMenu: \(plugin): tile #\(i) skipped: \(e.localizedDescription)") }
        )
    }

    /// { title, subtitle?, icon?, slot?, folder?: { list?, app? } | true, open?: "…" | { path|url|app }, data? }
    /// or { cell: <cell in config format>, slot? }: the host builds the tile (through any plugin).
    static func node(_ raw: Any?, plugin: String) async throws -> Node {
        guard let d = raw as? [String: Any] else {
            throw ConfigError.message("\(plugin): a tile must be an object")
        }
        if let cell = d["cell"] {
            var n = try await Resolver.node(cell)
            n.slot = (d["slot"] as? NSNumber)?.intValue
            // Overrides next to cell (this is how the style plugin works).
            let o = d.filter { ["title", "subtitle", "symbol", "color", "tint"].contains($0.key) && !($0.value is NSNull) }
            if !o.isEmpty {
                n.overrides = (n.overrides ?? [:]).merging(o) { _, new in new }
                Resolver.applyOverrides(to: &n)
            }
            return n
        }
        guard let title = d["title"] as? String else {
            throw ConfigError.message("\(plugin): tile has no title")
        }
        let data = d["data"]
        // App menu: { title, appMenu: "Zed" }: actions from plugins and the apps config section.
        // The tile itself comes from the first plugin of this app with appTile(app), if any.
        if let name = d["appMenu"] as? String {
            guard let info = AppInfo(name) else { throw ConfigError.message("\(plugin): app \"\(name)\" not found") }
            if let n = await Resolver.appTile(info) { return n }
            var n = Resolver.appNode(info)
            n.title = title
            if let i = icon(d["icon"]) { n.icon = i }
            n.subtitle = d["subtitle"] as? String
            return n
        }
        let kind: Node.Kind
        if let f = d["folder"], !(f is NSNull), (f as? Bool) != false {
            // { list: true }: the right column (9, 6, 3) is a list; otherwise all 8 slots are tiles.
            let fd = f as? [String: Any] ?? [:]
            for key in fd.keys where key != "list" && key != "app" {
                throw ConfigError.message("\(plugin): folder: unknown key \"\(key)\" (allowed: list, app)")
            }
            if let l = fd["list"], !(l is Bool) {
                throw ConfigError.message("\(plugin): folder.list must be true or false")
            }
            var folder = Folder(layout: fd["list"] as? Bool == true ? .list : .grid, plugin: plugin, data: data)
            if let app = fd["app"] as? String { folder.context = AppInfo(app) }
            kind = .folder(folder)
        } else if let o = d["open"] {
            kind = .action(.open(try openTarget(o)))
        } else {
            kind = .action(.plugin(name: plugin, data: data))
        }
        var refresh: Node.Refresh?
        if let ms = (d["refresh"] as? NSNumber)?.doubleValue, ms > 0 {
            refresh = .init(plugin: plugin, data: data, interval: max(ms, minRefreshMs) / 1000)
        }
        var node = Node(
            title: title,
            subtitle: d["subtitle"] as? String,
            icon: icon(d["icon"]),
            kind: kind,
            slot: (d["slot"] as? NSNumber)?.intValue,
            refresh: refresh
        )
        node.background = icon(d["background"])
        node.tint = d["tint"] as? String
        node.subtitleColor = d["subtitleColor"] as? String
        return node
    }

    /// What to open: a string (type detected automatically) or { path | url | app }.
    ///   "https://…", "mailto:…" is a link; "/…", "~/…" is a file/folder (".app" is an app);
    ///   otherwise an app by name ("Safari") or bundle id ("com.apple.Safari").
    static func openTarget(_ raw: Any?) throws -> OpenTarget {
        if let s = raw as? String { return try openTarget(string: s) }
        guard let d = raw as? [String: Any] else { throw ConfigError.message("open: a string or { path | url | app } is required") }
        if let app = d["app"] as? String {
            guard let url = AppLocator.find(app) else { throw ConfigError.message("app \"\(app)\" not found") }
            return .app(url)
        }
        if let path = d["path"] as? String {
            return .path(URL(fileURLWithPath: (path as NSString).expandingTildeInPath))
        }
        if let s = d["url"] as? String {
            guard let url = URL(string: s), url.scheme != nil else { throw ConfigError.message("invalid url \"\(s)\"") }
            return .url(url)
        }
        throw ConfigError.message("open: path, url or app is required")
    }

    static func openTarget(string s: String) throws -> OpenTarget {
        let t = s.trimmingCharacters(in: .whitespaces)
        if t.hasPrefix("/") || t.hasPrefix("~") {
            let url = URL(fileURLWithPath: (t as NSString).expandingTildeInPath)
            guard FileManager.default.fileExists(atPath: url.path) else {
                throw ConfigError.message("no such path: \(url.path)")
            }
            return url.pathExtension == "app" ? .app(url.resolvingSymlinksInPath()) : .path(url)
        }
        if let url = URL(string: t), let scheme = url.scheme, !scheme.isEmpty {
            return .url(url)
        }
        guard let app = AppLocator.find(t) else {
            throw ConfigError.message("app \"\(t)\" not found (for a file use a path with / or ~, for a link use a scheme like https://)")
        }
        return .app(app)
    }

    /// { file } | { app } | { symbol, color? } | { text } | { image } | { svg }
    static func icon(_ raw: Any?) -> IconSpec? {
        guard let d = raw as? [String: Any] else { return nil }
        if let s = d["symbol"] as? String { return .symbol(name: s, color: d["color"] as? String) }
        if let s = d["file"] as? String { return .file((s as NSString).expandingTildeInPath) }
        if let s = d["app"] as? String { return .app(s) }
        if let s = d["text"] as? String { return .text(s, color: d["color"] as? String) }
        if let s = d["image"] as? String { return .image((s as NSString).expandingTildeInPath) }
        if let s = d["svg"] as? String { return .svg(s) }
        return nil
    }
}
