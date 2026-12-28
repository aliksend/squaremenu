import Foundation

/// Turns config cells into tiles and loads folder contents.
enum Resolver {
    static var host: PluginHost { PluginHost.shared }

    /// The root level. Broken cells are skipped and reported in `problems`.
    /// Cells are created in parallel (network plugins don't wait for each other).
    static func root(_ cells: [String: Any]) async -> (level: Level, problems: [String]) {
        var problems: [String] = []
        let entries = cells.sorted { $0.key < $1.key }.map { (key: $0.key, cell: SendableBox($0.value)) }
        let nodes = await Pending.resolve(
            count: entries.count,
            slot: { Int(entries[$0].key) },
            make: { i in
                var n = try await node(entries[i].cell.value)
                n.slot = Int(entries[i].key)
                return n
            },
            onError: { i, e in problems.append("root.\(entries[i].key): \(e.localizedDescription)") }
        )
        return (Level(title: "Menu", layout: .grid, tiles: nodes, list: []), problems)
    }

    /// Config cell → tile. A cell is `{ "<plugin>": <plugin config> }`:
    ///   { "open": "Safari" }, { "fs": { "path": "~/Downloads" } }, { "crypto": "bitcoin" },
    ///   { "style": { "title": "…", "symbol": "…", "action": { … } } }.
    /// The plugin config is any JSON value (string, object, array); the plugin itself understands it.
    static func node(_ raw: Any) async throws -> Node {
        guard let cell = raw as? [String: Any] else {
            throw ConfigError.message("a cell must be an object { \"plugin\": config }")
        }
        let keys = Array(cell.keys)
        guard keys.count == 1, let name = keys.first else {
            throw ConfigError.message("a cell must have exactly one key, the plugin name, not \(keys.sorted().joined(separator: ", "))")
        }
        if await !host.has(name, "tile") {
            let apps = await host.apps(of: name)
            if apps.contains("*") {
                throw ConfigError.message("plugin \(name) doesn't provide a tile, it extends the menu of every app (Num5 or { \"app\": … })")
            }
            if let bundle = apps.first {
                let app = AppInfo(bundle)?.name ?? bundle
                throw ConfigError.message("plugin \(name) doesn't provide a tile, it extends the app menu: use { \"app\": \"\(app)\" }")
            }
        }
        return try await host.tile(plugin: name, params: cell[name] as Any)
    }

    /// title, subtitle, symbol/color, tint from `style` on top of what the plugin returned (also after update()).
    static func applyOverrides(to node: inout Node) {
        guard let o = node.overrides else { return }
        if let t = o["title"] as? String { node.title = t }
        if let s = o["subtitle"] as? String { node.subtitle = s }
        let color = o["color"] as? String
        if let s = o["symbol"] as? String {
            node.icon = .symbol(name: s, color: color)
        } else if let color {
            // color alone recolors the plugin's own symbol or text icon.
            switch node.icon {
            case .symbol(let name, _)?: node.icon = .symbol(name: name, color: color)
            case .text(let text, _)?: node.icon = .text(text, color: color)
            default: break
            }
        }
        if let s = o["tint"] as? String { node.tint = s }
    }

    /// Refresh a live tile: the plugin's `update(data)`. Position, id and overrides are kept.
    static func update(_ node: Node) async throws -> Node {
        guard let r = node.refresh else { return node }
        // An app tile is refreshed by calling appTile(app) again; it stays the app menu.
        if case .folder(let f) = node.kind, let app = f.app {
            let result = try await host.call(r.plugin, "appTile", [app.dict])
            var new = try await replacement(for: node, from: result, plugin: r.plugin)
            new.kind = node.kind
            return new
        }
        let result = try await host.call(r.plugin, "update", [r.data ?? NSNull()])
        return try await replacement(for: node, from: result, plugin: r.plugin)
    }

    /// Press on a plugin tile: `activate(data)`. The plugin answers what to do next:
    ///   nothing / "close" closes the menu;  "stay" keeps it;  "back" goes a level back;
    ///   { after, tile }: the same + replace the tile (after defaults to "stay" if there is a tile).
    static func activate(_ node: Node, plugin name: String, data: Any?) async throws -> (After, Node?) {
        let result = try await host.call(name, "activate", [data ?? NSNull()])
        switch result {
        case nil:
            return (.close, nil)
        case let s as String:
            guard let a = After(rawValue: s) else {
                throw ConfigError.message("\(name).activate(): unknown answer \"\(s)\" (allowed: close, stay, back)")
            }
            return (a, nil)
        case let d as [String: Any]:
            var tile: Node?
            if let t = d["tile"] { tile = try await replacement(for: node, from: t, plugin: name) }
            let afterName = d["after"] as? String ?? (tile == nil ? "close" : "stay")
            guard let a = After(rawValue: afterName) else {
                throw ConfigError.message("\(name).activate(): unknown after \"\(afterName)\" (allowed: close, stay, back)")
            }
            return (a, tile)
        default:
            throw ConfigError.message("\(name).activate() must return \"close\" | \"stay\" | \"back\" or { after, tile }")
        }
    }

    private static func replacement(for node: Node, from result: Any?, plugin: String) async throws -> Node {
        var new = try await NodeParser.node(result, plugin: plugin)
        new.id = node.id
        new.slot = node.slot
        new.overrides = node.overrides
        if new.refresh != nil { new.refresh?.updatedAt = Date() }
        applyOverrides(to: &new)
        return new
    }

    // MARK: - App menus

    /// Custom actions from the `apps` config section: bundle id → { tiles }.
    nonisolated(unsafe) static var appsConfig: [String: [String: Any]] = [:]

    /// An "app menu" tile: a press opens its actions.
    static func appNode(_ app: AppInfo) -> Node {
        Node(title: app.name, icon: .file(app.url.path),
             kind: .folder(Folder(layout: .list, plugin: "", data: nil, app: app)))
    }

    /// The app tile drawn by the first plugin of this app with `appTile(app)` (e.g. a live summary).
    /// A press still opens the app menu. nil: no such plugin, or it failed (logged).
    static func appTile(_ app: AppInfo) async -> Node? {
        for plugin in await host.plugins(forApp: app.bundleId) where await host.has(plugin, "appTile") {
            do {
                let raw = try await host.call(plugin, "appTile", [app.dict])
                var n = try await NodeParser.node(raw, plugin: plugin)
                n.kind = appNode(app).kind
                return n
            } catch {
                NSLog("SquareMenu: \(plugin).appTile(\(app.name)): \(error.localizedDescription)")
                return nil
            }
        }
        return nil
    }

    /// Level with the app actions: 7 "Open", 8 "Menu" (the menu bar, by the host); the other slots are
    /// actions from the `apps` config section and plugins with `apps: [bundleId]` (the config wins);
    /// if a plugin has `appList`, 9/6/3 is its paged list. The center is "back".
    static func appMenu(_ app: AppInfo) async throws -> Level {
        // Config cells: in parallel, slow ones become placeholders (as in the root).
        let cells = (appsConfig[app.bundleId]?["tiles"] as? [String: Any] ?? [:])
            .sorted { $0.key < $1.key }.map { (key: $0.key, cell: SendableBox($0.value)) }
        var tiles = await Pending.resolve(
            count: cells.count,
            slot: { Int(cells[$0].key) },
            make: { i in
                var n = try await node(cells[i].cell.value)
                n.slot = Int(cells[i].key)
                return n
            },
            onError: { i, e in NSLog("SquareMenu: apps.\(app.name).\(cells[i].key): \(e.localizedDescription)") }
        )
        let plugins = await host.plugins(forApp: app.bundleId)
        // The list on the right comes from the first plugin with appList(app, offset, count) (projects, threads…);
        // loaded after opening. Without it the menu is a grid and 9, 6, 3 are free for actions.
        var paging: Level.Paging?
        for plugin in plugins where await host.has(plugin, "appList") {
            paging = .init(plugin: plugin, method: "appList", data: app.dict, hasMore: true)
            break
        }
        let allowed = Level.appActionSlots.filter { paging == nil || !Level.listColumnSlots.contains($0) }
        // Plugin actions: in parallel, on the free action slots.
        let fromPlugins = await withTaskGroup(of: (Int, [Node]).self) { group in
            for (i, plugin) in plugins.enumerated() {
                group.addTask {
                    guard await host.has(plugin, "actions") else { return (i, []) }
                    do {
                        return (i, try await host.actions(plugin: plugin, app: app).filter { n in
                            guard let s = n.slot, allowed.contains(s) else {
                                NSLog("SquareMenu: \(plugin).actions(\(app.name)): \"\(n.title)\" must be on \(allowed), not \(n.slot.map(String.init) ?? "no slot")")
                                return false
                            }
                            return true
                        })
                    } catch {
                        NSLog("SquareMenu: \(plugin).actions(\(app.name)): \(error.localizedDescription)")
                        return (i, [])
                    }
                }
            }
            var out: [(Int, [Node])] = []
            for await r in group { out.append(r) }
            return out.sorted { $0.0 < $1.0 }.flatMap { $0.1 }
        }
        // The config wins over plugins: a plugin action on a slot taken in the config is dropped.
        let configSlots = Set(tiles.compactMap(\.slot))
        for n in fromPlugins {
            if let s = n.slot, configSlots.contains(s) {
                NSLog("SquareMenu: \(app.name): slot \(s) is taken in the config, plugin action \"\(n.title)\" not shown")
            } else {
                tiles.append(n)
            }
        }
        let open = Node(title: "Open", subtitle: app.name, icon: .file(app.url.path),
                        kind: .action(.open(.app(app.url))), slot: Level.appOpenSlot)
        var fixed = [open]
        if AXMenu.runningApp(app.bundleId) != nil { fixed.append(menuNode(app)) }
        var level = Level(title: app.name, layout: paging == nil ? .grid : .list, tiles: fixed + tiles, list: [], paging: paging)
        level.app = app
        return level
    }

    /// `apps.<app>.tiles` on 9, 6, 3 of an app whose plugin gives it a list: those tiles are not shown.
    /// Checked after plugins load (only then is it known which apps have a list).
    static func appListConflicts() async -> [String] {
        var problems: [String] = []
        for (bundleId, entry) in appsConfig {
            let taken = (entry["tiles"] as? [String: Any] ?? [:]).keys
                .filter { Level.listColumnSlots.contains(Int($0) ?? 0) }.sorted()
            guard !taken.isEmpty else { continue }
            for plugin in await host.plugins(forApp: bundleId) where await host.has(plugin, "appList") {
                let name = AppInfo(bundleId)?.name ?? bundleId
                problems.append("apps.\(name).tiles: \(taken.joined(separator: ", ")) not shown, the right column is the list of the \(plugin) plugin")
                break
            }
        }
        return problems
    }

    // MARK: - "Menu": the app's menu bar

    /// The "Menu" tile on 8 (only for a running app). Without the Accessibility permission
    /// a press asks for it.
    static func menuNode(_ app: AppInfo) -> Node {
        guard AXMenu.trusted() else {
            var n = Node(title: "Menu", subtitle: "access needed", icon: .symbol(name: "lock.shield", color: "#FF8F80"),
                         kind: .action(.axRequestAccess), slot: Level.appMenuSlot)
            n.subtitleColor = "#FF8F80"
            return n
        }
        var folder = Folder(layout: .list, plugin: "", data: nil)
        folder.axMenu = AXMenuPath(bundleId: app.bundleId, path: [])
        return Node(title: "Menu", subtitle: "File, Edit, View…", icon: .symbol(name: "filemenu.and.selection", color: "#7FB2FF"),
                    kind: .folder(folder), slot: Level.appMenuSlot)
    }

    /// A level of the menu bar. The top level has a fixed layout: 7 is the first menu (the app's
    /// own menu), 8 the last one (usually Help), the rest are the list. Submenus: items as the list.
    static func menuLevel(_ m: AXMenuPath, title: String) throws -> Level {
        let items = try AXMenu.menu(m.bundleId, m.path).filter { $0["enabled"] as? Bool ?? true }
        let nodes = items.map { menuItemNode(m, $0) }
        guard m.path.isEmpty, let first = nodes.first else {
            return Level(title: title, layout: .list, tiles: [], list: nodes)
        }
        var tiles = [first]
        tiles[0].slot = 7
        var list = Array(nodes.dropFirst())
        if var last = list.popLast() {
            last.slot = 8
            tiles.append(last)
        }
        return Level(title: title, layout: .list, tiles: tiles, list: list)
    }

    private static func menuItemNode(_ m: AXMenuPath, _ item: [String: Any]) -> Node {
        let title = item["title"] as? String ?? ""
        let path = m.path + [(item["index"] as? NSNumber)?.intValue ?? 0]
        if item["submenu"] as? Bool == true {
            var folder = Folder(layout: .list, plugin: "", data: nil)
            folder.axMenu = AXMenuPath(bundleId: m.bundleId, path: path)
            return Node(title: title, icon: .symbol(name: "filemenu.and.selection", color: "#7FB2FF"), kind: .folder(folder))
        }
        let checked = item["checked"] as? Bool == true
        return Node(title: title, subtitle: item["shortcut"] as? String,
                    icon: .symbol(name: checked ? "checkmark.circle.fill" : "cursorarrow.click.2", color: checked ? "#4FD8B8" : "#B8A6F7"),
                    kind: .action(.axPress(bundleId: m.bundleId, path: path)))
    }

    /// Folder contents → a new level.
    /// If the plugin has `list(data, offset, count)` and the layout is "list", the list is paged:
    /// the first page is requested right away, the rest on scrolling.
    static func open(_ folder: Folder, title: String, parentApp: AppInfo? = nil) async throws -> Level {
        if let app = folder.app { return try await appMenu(app) }
        if let m = folder.axMenu { return try menuLevel(m, title: title) }
        let paged = folder.layout == .list ? await host.has(folder.plugin, "list") : false
        if paged {
            // Action tiles right away; the list loads after opening (a spinner in the column).
            let (tiles, _) = try await host.children(plugin: folder.plugin, data: folder.data)
            var level = Level(title: title, layout: .list, tiles: tiles, list: [],
                              paging: .init(plugin: folder.plugin, data: folder.data, hasMore: true))
            level.app = folder.context ?? parentApp
            return level
        }
        let (tiles, list) = try await host.children(plugin: folder.plugin, data: folder.data)
        var level = Level(title: title, layout: folder.layout, tiles: tiles, list: list)
        level.app = folder.context ?? parentApp
        return level
    }
}
