import AppKit
import JavaScriptCore

/// JS plugin host on JavaScriptCore.
///
/// A plugin is a file `<name>.js` that calls `plugin({ tile, children, activate })`.
/// Built-in plugins live in the app resources, user plugins in
/// ~/.config/squaremenu/plugins/ (a user plugin with the same name replaces the built-in one).
///
/// All JS runs on a single background queue `queue`; each plugin has its own JSContext.
/// Plugin functions may be `async` / return a Promise: the queue is not blocked by that,
/// and slow work (disk, network) goes to `HostAPI.io` and returns via a Promise.
/// Thread safety: all mutable state is touched only on `queue`.
final class PluginHost: @unchecked Sendable {
    static let shared = PluginHost()

    let queue = DispatchQueue(label: "squaremenu.plugins", qos: .userInteractive)
    /// Incremented on every reload (only on `queue`); contexts of older generations are dead.
    nonisolated(unsafe) static var generation = 0

    /// How long to wait for a plugin answer.
    static let timeout: TimeInterval = 15

    private let vm: JSVirtualMachine
    private var plugins: [String: Plugin] = [:]

    private struct Plugin {
        let name: String
        let context: JSContext
        let def: JSValue
    }

    private init() {
        vm = queue.sync { JSVirtualMachine()! }
    }

    /// Built-in plugins folder: Contents/Resources/plugins in the .app; when run
    /// from `.build`, the Plugins folder at the repo root.
    static var builtinDirectory: URL? {
        if let res = Bundle.main.resourceURL?.appendingPathComponent("plugins"),
           FileManager.default.fileExists(atPath: res.path) {
            return res
        }
        var dir = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath().deletingLastPathComponent()
        for _ in 0..<5 {
            let candidate = dir.appendingPathComponent("Plugins")
            if FileManager.default.fileExists(atPath: candidate.appendingPathComponent("fs.js").path) {
                return candidate
            }
            dir.deleteLastPathComponent()
        }
        return nil
    }

    /// (Re)loads all plugins. Returns error descriptions.
    /// settings: the `plugins` config section, plugin name → its settings (`sm.config` in the plugin).
    func reload(settings: [String: Any] = [:]) -> [String] {
        queue.sync {
            plugins.removeAll()
            PluginHost.generation += 1
            var problems: [String] = []
            var files: [String: URL] = [:]
            for dir in [PluginHost.builtinDirectory, ConfigLoader.pluginsDirectory].compactMap({ $0 }) {
                let items = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
                for f in items where f.pathExtension == "js" {
                    files[f.deletingPathExtension().lastPathComponent] = f
                }
            }
            if files.isEmpty { problems.append("no plugins found") }
            for (name, url) in files.sorted(by: { $0.key < $1.key }) {
                do {
                    plugins[name] = try load(name: name, url: url, settings: settings[name])
                } catch {
                    problems.append("plugin \(name): \(error.localizedDescription)")
                }
            }
            return problems
        }
    }

    // MARK: - Plugin calls (from any thread, async)

    /// A tile from the cell parameters in the config.
    func tile(plugin name: String, params: Any) async throws -> Node {
        let result = try await call(name, "tile", [params])
        return try await NodeParser.node(result, plugin: name)
    }

    /// Folder contents. The plugin returns an array of tiles or `{ tiles: [...], list: [...] }`.
    func children(plugin name: String, data: Any?) async throws -> (tiles: [Node], list: [Node]) {
        let result = try await call(name, "children", [data ?? NSNull()])
        let tilesRaw: [Any]
        let listRaw: [Any]
        if let a = result as? [Any] {
            tilesRaw = a
            listRaw = []
        } else if let d = result as? [String: Any] {
            tilesRaw = d["tiles"] as? [Any] ?? []
            listRaw = d["list"] as? [Any] ?? []
        } else {
            throw ConfigError.message("\(name).children() must return an array or { tiles, list }")
        }
        return (
            await NodeParser.nodes(tilesRaw, plugin: name),
            await NodeParser.nodes(listRaw, plugin: name)
        )
    }

    /// A list page: `list(data, offset, count)` → `{ items: [...], hasMore }` or an array
    /// (then hasMore = exactly count items arrived).
    func page(plugin name: String, method: String = "list", data: Any?, offset: Int, count: Int) async throws -> (items: [Node], hasMore: Bool) {
        let result = try await call(name, method, [data ?? NSNull(), offset, count])
        let raw: [Any]
        let hasMore: Bool
        if let a = result as? [Any] {
            raw = a
            hasMore = a.count >= count
        } else if let d = result as? [String: Any] {
            raw = d["items"] as? [Any] ?? []
            hasMore = (d["hasMore"] as? Bool) ?? false
        } else {
            throw ConfigError.message("\(name).list() must return { items, hasMore } or an array")
        }
        return (await NodeParser.nodes(raw, plugin: name), hasMore)
    }

    /// `description` and `params` (JSON Schema of the cell parameters) of each plugin.
    func schemas() async -> [String: (description: String?, params: [String: Any]?, settings: [String: Any]?, tile: Bool)] {
        await withCheckedContinuation { cont in
            queue.async {
                var out: [String: (description: String?, params: [String: Any]?, settings: [String: Any]?, tile: Bool)] = [:]
                for (name, p) in self.plugins {
                    let d = p.def.forProperty("description")
                    let params = p.def.forProperty("params")
                    let settings = p.def.forProperty("settings")
                    out[name] = (
                        d?.isString == true ? d?.toString() : nil,
                        params?.isObject == true ? params?.toObject() as? [String: Any] : nil,
                        settings?.isObject == true ? settings?.toObject() as? [String: Any] : nil,
                        p.def.objectForKeyedSubscript("tile")?.isObject ?? false
                    )
                }
                cont.resume(returning: out)
            }
        }
    }

    /// The `apps: [...]` a plugin declared (empty if none or no such plugin).
    func apps(of name: String) async -> [String] {
        await withCheckedContinuation { cont in
            queue.async {
                let a = self.plugins[name]?.def.forProperty("apps")
                cont.resume(returning: a?.isArray == true ? (a?.toArray() as? [String] ?? []) : [])
            }
        }
    }

    /// Plugins that declared `apps: [...]` with this bundle id.
    func plugins(forApp bundleId: String) async -> [String] {
        await withCheckedContinuation { cont in
            queue.async {
                func apps(_ p: Plugin) -> [String] {
                    let a = p.def.forProperty("apps")
                    return a?.isArray == true ? (a?.toArray() as? [String] ?? []) : []
                }
                // First the plugins of exactly this app, then the universal ones ("*").
                let specific = self.plugins.filter { apps($0.value).contains(bundleId) }.keys.sorted()
                let wildcard = self.plugins.filter { apps($0.value).contains("*") && !specific.contains($0.key) }.keys.sorted()
                cont.resume(returning: specific + wildcard)
            }
        }
    }

    /// App actions: `actions(app)` → an array of tiles (the list comes from `appList`).
    func actions(plugin name: String, app: AppInfo) async throws -> [Node] {
        guard let a = try await call(name, "actions", [app.dict]) as? [Any] else {
            throw ConfigError.message("\(name).actions() must return an array of tiles")
        }
        return await NodeParser.nodes(a, plugin: name)
    }

    /// Whether the plugin has a function `method`.
    func has(_ name: String, _ method: String) async -> Bool {
        await withCheckedContinuation { cont in
            queue.async {
                let fn = self.plugins[name]?.def.objectForKeyedSubscript(method)
                cont.resume(returning: fn?.isObject ?? false)
            }
        }
    }

    /// Call `def[method](...args)`. If a Promise is returned, wait for it.
    /// The result is plain Swift values (dictionaries, arrays, strings, numbers).
    func call(_ name: String, _ method: String, _ args: [Any]) async throws -> Any? {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Any?, Error>) in
            queue.async {
                let once = Once(cont)
                self.queue.asyncAfter(deadline: .now() + PluginHost.timeout) {
                    once.resume(.failure(ConfigError.message("\(name).\(method)(): no answer within \(Int(PluginHost.timeout)) s")))
                }
                do {
                    let p = try self.plugin(name)
                    try self.invoke(p, method, args, once)
                } catch {
                    once.resume(.failure(error))
                }
            }
        }
    }

    // MARK: - Internals (only on `queue`)

    /// A continuation that can be called only once (answer or timeout, whichever comes first).
    private final class Once {
        private var cont: CheckedContinuation<Any?, Error>?
        init(_ c: CheckedContinuation<Any?, Error>) { cont = c }
        func resume(_ r: Result<Any?, Error>) {
            guard let c = cont else { return }
            cont = nil
            c.resume(with: r)
        }
    }

    private func plugin(_ name: String) throws -> Plugin {
        guard let p = plugins[name] else { throw ConfigError.message("no plugin \"\(name)\"") }
        return p
    }

    private func invoke(_ p: Plugin, _ method: String, _ args: [Any], _ once: Once) throws {
        dispatchPrecondition(condition: .onQueue(queue))
        guard let fn = p.def.objectForKeyedSubscript(method), fn.isObject else {
            throw ConfigError.message("plugin \(p.name) has no function \(method)()")
        }
        p.context.exception = nil
        let result = p.def.invokeMethod(method, withArguments: args)
        if let exc = p.context.exception {
            p.context.exception = nil
            throw ConfigError.message("\(p.name).\(method)(): \(PluginHost.describe(exc))")
        }
        guard let result, !result.isUndefined, !result.isNull else {
            once.resume(.success(nil))
            return
        }
        // Promise: wait for then/catch. JSC runs microtasks after each call from Swift.
        if result.isObject, let then = result.forProperty("then"), then.isObject {
            let label = "\(p.name).\(method)()"
            let onOk: @convention(block) (JSValue) -> Void = { v in
                once.resume(.success(v.isUndefined || v.isNull ? nil : v.toObject()))
            }
            let onErr: @convention(block) (JSValue) -> Void = { e in
                once.resume(.failure(ConfigError.message("\(label): \(PluginHost.describe(e))")))
            }
            result.invokeMethod("then", withArguments: [onOk, onErr])
            return
        }
        once.resume(.success(result.toObject()))
    }

    static func describe(_ exc: JSValue) -> String {
        let msg = exc.toString() ?? "error"
        if let line = exc.objectForKeyedSubscript("line"), line.isNumber {
            return "\(msg) (line \(line.toInt32()))"
        }
        return msg
    }

    private func load(name: String, url: URL, settings: Any?) throws -> Plugin {
        let source = try String(contentsOf: url, encoding: .utf8)
        guard let ctx = JSContext(virtualMachine: vm) else { throw ConfigError.message("failed to create JSContext") }
        ctx.name = "SquareMenu: \(name)"
        HostAPI.install(in: ctx, pluginName: name, queue: queue, settings: settings)

        var def: JSValue?
        let register: @convention(block) (JSValue) -> Void = { v in def = v }
        ctx.setObject(register, forKeyedSubscript: "plugin" as NSString)

        ctx.evaluateScript(source, withSourceURL: url)
        if let exc = ctx.exception {
            throw ConfigError.message(PluginHost.describe(exc))
        }
        guard let def, def.isObject else {
            throw ConfigError.message("the file did not call plugin({ … })")
        }
        return Plugin(name: name, context: ctx, def: def)
    }
}
