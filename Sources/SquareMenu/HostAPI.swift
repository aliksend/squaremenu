import AppKit
@preconcurrency import JavaScriptCore

/// API available to plugins: the global `sm` object, `setTimeout`, `clearTimeout`.
/// All blocks are called from JS, i.e. on the plugin queue.
enum HostAPI {
    /// Pool for slow work (disk, network). The result returns to JS via a Promise
    /// on the plugin queue, so the queue itself is not blocked.
    static let io = DispatchQueue(label: "squaremenu.io", qos: .userInitiated, attributes: .concurrent)

    static func install(in ctx: JSContext, pluginName: String, queue: DispatchQueue, settings: Any? = nil) {
        let sm = JSValue(newObjectIn: ctx)!
        // After a plugin reload the old context is dead: its pending timers and Promises must not run.
        let generation = PluginHost.generation
        let alive = { PluginHost.generation == generation }
        // sm.config: plugin settings from the `plugins` config section ({} if none).
        sm.setObject(settings ?? [String: Any](), forKeyedSubscript: "config" as NSString)

        /// Promise that runs `work` in the `io` pool and resolves on the plugin queue.
        /// `work` returns a JSON-compatible value (nil → null) or throws.
        func promise(_ work: @escaping () throws -> Any?) -> JSValue {
            let ctx = JSContext.current()!
            return JSValue(newPromiseIn: ctx) { resolve, reject in
                io.async {
                    let r = Result { try work() }
                    queue.async { guard alive() else { return }; 
                        switch r {
                        case .success(let v):
                            resolve?.call(withArguments: [v ?? NSNull()])
                        case .failure(let e):
                            reject?.call(withArguments: [JSValue(newErrorFromMessage: e.localizedDescription, in: ctx)!])
                        }
                    }
                }
            }
        }

        /// Synchronous version: an error becomes a JS exception.
        func sync(_ work: () throws -> Any?) -> JSValue {
            let ctx = JSContext.current()!
            do {
                let v = try work()
                return v.map { JSValue(object: $0, in: ctx) } ?? JSValue(nullIn: ctx)
            } catch {
                ctx.exception = JSValue(newErrorFromMessage: error.localizedDescription, in: ctx)
                return JSValue(undefinedIn: ctx)
            }
        }

        // sm.log, sm.home
        let log: @convention(block) (JSValue) -> Void = { v in
            NSLog("SquareMenu [\(pluginName)]: \(v.toString() ?? "")")
        }
        sm.setObject(log, forKeyedSubscript: "log" as NSString)
        sm.setObject(NSHomeDirectory(), forKeyedSubscript: "home" as NSString)

        // sm.path
        let path = JSValue(newObjectIn: ctx)!
        let expand: @convention(block) (String) -> String = { ($0 as NSString).expandingTildeInPath }
        let join: @convention(block) (String, String) -> String = { ($0 as NSString).appendingPathComponent($1) }
        let basename: @convention(block) (String) -> String = { ($0 as NSString).lastPathComponent }
        let dirname: @convention(block) (String) -> String = { ($0 as NSString).deletingLastPathComponent }
        path.setObject(expand, forKeyedSubscript: "expand" as NSString)
        path.setObject(join, forKeyedSubscript: "join" as NSString)
        path.setObject(basename, forKeyedSubscript: "basename" as NSString)
        path.setObject(dirname, forKeyedSubscript: "dirname" as NSString)
        sm.setObject(path, forKeyedSubscript: "path" as NSString)

        // sm.fs: list/stat return a Promise; listSync/statSync return right away.
        let fs = JSValue(newObjectIn: ctx)!
        let list: @convention(block) (String) -> JSValue = { p in promise { try FileEntry.list(p) } }
        let stat: @convention(block) (String) -> JSValue = { p in promise { FileEntry.stat(p) } }
        let listSync: @convention(block) (String) -> JSValue = { p in sync { try FileEntry.list(p) } }
        let statSync: @convention(block) (String) -> JSValue = { p in sync { FileEntry.stat(p) } }
        // read(path) → Promise<string> (UTF-8, up to 4 MB).
        let read: @convention(block) (String) -> JSValue = { p in
            promise {
                let url = URL(fileURLWithPath: (p as NSString).expandingTildeInPath)
                let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
                guard size <= 4 * 1024 * 1024 else { throw ConfigError.message("fs.read: file is larger than 4 MB: \(url.path)") }
                guard let s = try? String(contentsOf: url, encoding: .utf8) else {
                    throw ConfigError.message("fs.read: failed to read \(url.path)")
                }
                return s
            }
        }
        fs.setObject(read, forKeyedSubscript: "read" as NSString)
        fs.setObject(list, forKeyedSubscript: "list" as NSString)
        fs.setObject(stat, forKeyedSubscript: "stat" as NSString)
        fs.setObject(listSync, forKeyedSubscript: "listSync" as NSString)
        fs.setObject(statSync, forKeyedSubscript: "statSync" as NSString)
        sm.setObject(fs, forKeyedSubscript: "fs" as NSString)

        // sm.apps
        let apps = JSValue(newObjectIn: ctx)!
        let find: @convention(block) (String) -> JSValue = { name in sync { AppLocator.find(name)?.path } }
        apps.setObject(find, forKeyedSubscript: "find" as NSString)
        // activate(name | bundle id | path) → Promise: launch if needed and bring to front.
        let activateApp: @convention(block) (String) -> JSValue = { name in
            let ctx = JSContext.current()!
            return JSValue(newPromiseIn: ctx) { resolve, reject in
                Task {
                    do {
                        guard let info = AppInfo(name) else { throw ConfigError.message("app \"\(name)\" not found") }
                        try await AppActivator.activate(info)
                        queue.async { guard alive() else { return };  resolve?.call(withArguments: []) }
                    } catch {
                        queue.async { guard alive() else { return };  reject?.call(withArguments: [JSValue(newErrorFromMessage: error.localizedDescription, in: ctx)!]) }
                    }
                }
            }
        }
        apps.setObject(activateApp, forKeyedSubscript: "activate" as NSString)
        apps.setObject(AppLocator.searchDirs.filter { !$0.contains("CoreServices") }, forKeyedSubscript: "dirs" as NSString)
        sm.setObject(apps, forKeyedSubscript: "apps" as NSString)

        // sm.open("…" | { path | url | app })
        let open: @convention(block) (JSValue) -> Bool = { v in
            let target: OpenTarget
            do { target = try NodeParser.openTarget(v.toObject()) } catch {
                NSLog("SquareMenu [\(pluginName)]: sm.open: \(error.localizedDescription)")
                return false
            }
            DispatchQueue.main.async { ActionRunner.open(target) }
            return true
        }
        sm.setObject(open, forKeyedSubscript: "open" as NSString)

        // sm.calendar: status() without asking; requestAccess() → Promise<bool>;
        // events({ from, to, calendars? }) → Promise<[event]> (times in ms since 1970).
        let calendar = JSValue(newObjectIn: ctx)!
        let calStatus: @convention(block) () -> String = { CalendarAccess.status() }
        let calRequest: @convention(block) () -> JSValue = {
            let ctx = JSContext.current()!
            return JSValue(newPromiseIn: ctx) { resolve, _ in
                Task {
                    let ok = await CalendarAccess.requestAccess()
                    queue.async { guard alive() else { return };  resolve?.call(withArguments: [ok]) }
                }
            }
        }
        let calEvents: @convention(block) (JSValue) -> JSValue = { opts in
            let o = opts.toObject() as? [String: Any] ?? [:]
            let now = Date().timeIntervalSince1970 * 1000
            let from = (o["from"] as? NSNumber)?.doubleValue ?? now
            let to = (o["to"] as? NSNumber)?.doubleValue ?? from + 24 * 3600 * 1000
            let cals = o["calendars"] as? [String]
            return promise { try CalendarAccess.events(from: from, to: to, calendars: cals) }
        }
        calendar.setObject(calStatus, forKeyedSubscript: "status" as NSString)
        calendar.setObject(calRequest, forKeyedSubscript: "requestAccess" as NSString)
        calendar.setObject(calEvents, forKeyedSubscript: "events" as NSString)
        sm.setObject(calendar, forKeyedSubscript: "calendar" as NSString)

        // sm.keys.send([...]) → Promise: a key sequence (see KeySender).
        let keys = JSValue(newObjectIn: ctx)!
        let keysSend: @convention(block) (JSValue) -> JSValue = { list in
            let items = (list.toArray() ?? []).map { "\($0)" }
            return promise { try KeySender.send(items); return nil }
        }
        let keysTrusted: @convention(block) () -> Bool = { KeySender.trusted(prompt: false) }
        // check([...]): validate a sequence without sending (error → exception).
        let keysCheck: @convention(block) (JSValue) -> JSValue = { list in
            let items = (list.toArray() ?? []).map { "\($0)" }
            return sync { _ = try KeySender.parse(items); return nil }
        }
        keys.setObject(keysCheck, forKeyedSubscript: "check" as NSString)
        keys.setObject(keysSend, forKeyedSubscript: "send" as NSString)
        keys.setObject(keysTrusted, forKeyedSubscript: "trusted" as NSString)
        sm.setObject(keys, forKeyedSubscript: "keys" as NSString)

        // sm.ax: menu bar of a running app (needs Accessibility permission).
        //   menu(bundleId, path) → Promise<[{ title, index, enabled, submenu, shortcut, checked }]>
        //   press(bundleId, path) → Promise: bring the app to the front and press the item.
        let ax = JSValue(newObjectIn: ctx)!
        func indexPath(_ v: JSValue) -> [Int] { (v.toArray() ?? []).compactMap { ($0 as? NSNumber)?.intValue } }
        let axMenu: @convention(block) (String, JSValue) -> JSValue = { id, path in
            let p = indexPath(path)
            return promise { try AXMenu.menu(id, p) }
        }
        let axPress: @convention(block) (String, JSValue) -> JSValue = { id, path in
            let p = indexPath(path)
            return promise { try AXMenu.press(id, p); return nil }
        }
        let axRunning: @convention(block) (String) -> Bool = { AXMenu.runningApp($0) != nil }
        ax.setObject(axMenu, forKeyedSubscript: "menu" as NSString)
        ax.setObject(axPress, forKeyedSubscript: "press" as NSString)
        ax.setObject(axRunning, forKeyedSubscript: "running" as NSString)
        // trusted(): whether permission is granted (without asking); requestAccess(): system prompt + Settings.
        let axTrusted: @convention(block) () -> Bool = { AXMenu.trusted() }
        let axRequest: @convention(block) () -> Bool = { AXMenu.requestAccess() }
        ax.setObject(axTrusted, forKeyedSubscript: "trusted" as NSString)
        ax.setObject(axRequest, forKeyedSubscript: "requestAccess" as NSString)
        sm.setObject(ax, forKeyedSubscript: "ax" as NSString)

        // sm.menu.close() → Promise: close the menu (e.g. before sending keys).
        let menu = JSValue(newObjectIn: ctx)!
        let menuClose: @convention(block) () -> JSValue = {
            let ctx = JSContext.current()!
            return JSValue(newPromiseIn: ctx) { resolve, _ in
                DispatchQueue.main.async {
                    MenuController.shared?.hide()
                    queue.async { guard alive() else { return };  resolve?.call(withArguments: []) }
                }
            }
        }
        menu.setObject(menuClose, forKeyedSubscript: "close" as NSString)
        // sm.menu.redraw(): this plugin has fresh data; its live tiles on screen are updated now
        // (update(data) / appTile(app)) instead of at their next refresh. Nothing if the menu is closed.
        let menuRedraw: @convention(block) () -> Void = {
            DispatchQueue.main.async {
                guard alive() else { return }
                MenuController.shared?.redraw(plugin: pluginName)
            }
        }
        menu.setObject(menuRedraw, forKeyedSubscript: "redraw" as NSString)
        sm.setObject(menu, forKeyedSubscript: "menu" as NSString)

        // sm.clipboard: get() → string, set(text).
        let clipboard = JSValue(newObjectIn: ctx)!
        let clipGet: @convention(block) () -> String = {
            // Read directly: main.sync here could deadlock with PluginHost.reload (main → queue.sync).
            NSPasteboard.general.string(forType: .string) ?? ""
        }
        let clipSet: @convention(block) (String) -> Void = { text in
            if KeySender.dryRun { print("dry-run: to clipboard: \(text)"); return }
            DispatchQueue.main.async {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
            }
        }
        clipboard.setObject(clipGet, forKeyedSubscript: "get" as NSString)
        clipboard.setObject(clipSet, forKeyedSubscript: "set" as NSString)
        sm.setObject(clipboard, forKeyedSubscript: "clipboard" as NSString)

        // sm.notify(title, body?): system notification.
        let notify: @convention(block) (String, JSValue) -> Void = { title, body in
            let text = body.isString ? body.toString() ?? "" : ""
            DispatchQueue.main.async { Notifier.post(title: title, body: text) }
        }
        sm.setObject(notify, forKeyedSubscript: "notify" as NSString)

        // sm.sleep(ms) → Promise
        let sleep: @convention(block) (Double) -> JSValue = { ms in
            let ctx = JSContext.current()!
            return JSValue(newPromiseIn: ctx) { resolve, _ in
                queue.asyncAfter(deadline: .now() + max(0, ms) / 1000) { guard alive() else { return }; 
                    resolve?.call(withArguments: [])
                }
            }
        }
        sm.setObject(sleep, forKeyedSubscript: "sleep" as NSString)

        // sm.http.request({ url, method?, headers?, body?, timeout? }) → Promise<{ status, headers, body }>
        let http = JSValue(newObjectIn: ctx)!
        let request: @convention(block) (JSValue) -> JSValue = { opts in
            let ctx = JSContext.current()!
            var o = opts.toObject() as? [String: Any] ?? [:]
            if opts.isString { o = ["url": opts.toString()!] }
            return JSValue(newPromiseIn: ctx) { resolve, reject in
                func fail(_ msg: String) {
                    reject?.call(withArguments: [JSValue(newErrorFromMessage: msg, in: ctx)!])
                }
                guard let s = o["url"] as? String, let url = URL(string: s), url.scheme?.hasPrefix("http") == true else {
                    fail("sm.http: an http(s) url is required")
                    return
                }
                let timeout = ((o["timeout"] as? NSNumber)?.doubleValue ?? 15000) / 1000
                var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
                req.httpMethod = (o["method"] as? String)?.uppercased() ?? "GET"
                for (k, v) in o["headers"] as? [String: Any] ?? [:] { req.setValue("\(v)", forHTTPHeaderField: k) }
                if req.value(forHTTPHeaderField: "User-Agent") == nil {
                    req.setValue("SquareMenu/0.1", forHTTPHeaderField: "User-Agent")
                }
                switch o["body"] {
                case let str as String:
                    req.httpBody = Data(str.utf8)
                case let obj? where JSONSerialization.isValidJSONObject(obj):
                    req.httpBody = try? JSONSerialization.data(withJSONObject: obj)
                    if req.value(forHTTPHeaderField: "Content-Type") == nil {
                        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
                    }
                default: break
                }
                URLSession.shared.dataTask(with: req) { data, response, error in
                    queue.async { guard alive() else { return }; 
                        if let error {
                            fail("sm.http: \(url.host ?? s): \(error.localizedDescription)")
                            return
                        }
                        let r = response as? HTTPURLResponse
                        var headers: [String: String] = [:]
                        for (k, v) in r?.allHeaderFields ?? [:] { headers["\(k)".lowercased()] = "\(v)" }
                        resolve?.call(withArguments: [[
                            "status": r?.statusCode ?? 0,
                            "headers": headers,
                            "body": data.flatMap { String(data: $0, encoding: .utf8) } ?? "",
                        ]])
                    }
                }.resume()
            }
        }
        http.setObject(request, forKeyedSubscript: "request" as NSString)
        sm.setObject(http, forKeyedSubscript: "http" as NSString)

        // sm.proc: processes (tunnels etc.)
        let proc = JSValue(newObjectIn: ctx)!
        func procOpts(_ v: JSValue?) -> (tag: String?, env: [String: String]?, cwd: String?, timeout: Double) {
            let o = v?.toObject() as? [String: Any] ?? [:]
            return (o["tag"] as? String, o["env"] as? [String: String], o["cwd"] as? String,
                    (o["timeout"] as? NSNumber)?.doubleValue ?? 30000)
        }
        // spawn(cmd, args, { tag, env, cwd }) → id; the process runs until stopped.
        let spawn: @convention(block) (String, JSValue, JSValue) -> JSValue = { cmd, args, opts in
            let o = procOpts(opts)
            return sync {
                try ProcessRegistry.shared.spawn(cmd, args.toArray()?.map { "\($0)" } ?? [], tag: o.tag, env: o.env, cwd: o.cwd)
            }
        }
        let status: @convention(block) (Int) -> JSValue = { id in sync { ProcessRegistry.shared.status(id) } }
        let findProc: @convention(block) (String) -> JSValue = { tag in sync { ProcessRegistry.shared.find(tag: tag) } }
        let killProc: @convention(block) (Int) -> Void = { id in ProcessRegistry.shared.kill(id) }
        // run(cmd, args, { env, cwd, timeout }) → Promise<{ code, stdout, stderr }>, for short commands.
        let run: @convention(block) (String, JSValue, JSValue) -> JSValue = { cmd, args, opts in
            let o = procOpts(opts)
            let a = args.toArray()?.map { "\($0)" } ?? []
            return promise { try ProcessRegistry.run(cmd, a, env: o.env, cwd: o.cwd, timeout: o.timeout / 1000) }
        }
        proc.setObject(spawn, forKeyedSubscript: "spawn" as NSString)
        proc.setObject(status, forKeyedSubscript: "status" as NSString)
        proc.setObject(findProc, forKeyedSubscript: "find" as NSString)
        proc.setObject(killProc, forKeyedSubscript: "kill" as NSString)
        proc.setObject(run, forKeyedSubscript: "run" as NSString)
        // wait(id, ms) → Promise<bool>: whether the process exited within this time.
        let waitProc: @convention(block) (Int, Double) -> JSValue = { id, ms in
            promise { ProcessRegistry.shared.wait(id, timeout: ms / 1000) }
        }
        proc.setObject(waitProc, forKeyedSubscript: "wait" as NSString)
        sm.setObject(proc, forKeyedSubscript: "proc" as NSString)

        ctx.setObject(sm, forKeyedSubscript: "sm" as NSString)
        installTimers(in: ctx, pluginName: pluginName, queue: queue, alive: alive)
        ctx.evaluateScript(prelude)
    }

    /// Convenience wrappers written in JS.
    static let prelude = """
    sm.http.get = (url, headers) => sm.http.request({ url, headers });
    // JSON response; a non-2xx status is an error.
    sm.http.json = async (opts) => {
      const r = await sm.http.request(opts);
      if (r.status < 200 || r.status >= 300) {
        throw new Error(`HTTP ${r.status}: ${String(r.body).slice(0, 200)}`);
      }
      return JSON.parse(r.body);
    };
    """

    /// setTimeout / clearTimeout on top of the plugin queue.
    private static func installTimers(in ctx: JSContext, pluginName: String, queue: DispatchQueue, alive: @escaping () -> Bool) {
        var nextID = 1
        var cancelled = Set<Int>()
        let setTimeout: @convention(block) (JSValue, Double) -> Int = { fn, ms in
            let id = nextID
            nextID += 1
            queue.asyncAfter(deadline: .now() + max(0, ms) / 1000) { guard alive() else { return }; 
                if cancelled.remove(id) != nil { return }
                fn.call(withArguments: [])
                if let exc = fn.context.exception {
                    fn.context.exception = nil
                    NSLog("SquareMenu [\(pluginName)]: setTimeout: \(PluginHost.describe(exc))")
                }
            }
            return id
        }
        let clearTimeout: @convention(block) (Int) -> Void = { id in cancelled.insert(id) }
        ctx.setObject(setTimeout, forKeyedSubscript: "setTimeout" as NSString)
        ctx.setObject(clearTimeout, forKeyedSubscript: "clearTimeout" as NSString)
    }
}

enum FileEntry {
    static let keys: [URLResourceKey] = [.isDirectoryKey, .isPackageKey, .isHiddenKey, .contentModificationDateKey,
                                         .creationDateKey, .addedToDirectoryDateKey, .fileSizeKey]

    static func list(_ p: String) throws -> [[String: Any]] {
        let url = URL(fileURLWithPath: (p as NSString).expandingTildeInPath)
        do {
            return try FileManager.default
                .contentsOfDirectory(at: url, includingPropertiesForKeys: keys, options: [])
                .map(dict)
        } catch {
            throw ConfigError.message("fs.list: failed to read \(url.path)")
        }
    }

    static func stat(_ p: String) -> [String: Any]? {
        let url = URL(fileURLWithPath: (p as NSString).expandingTildeInPath)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return dict(url)
    }

    static func dict(_ url: URL) -> [String: Any] {
        let v = try? url.resourceValues(forKeys: Set(keys))
        return [
            "name": url.lastPathComponent,
            "displayName": FileManager.default.displayName(atPath: url.path),
            "path": url.path,
            "ext": url.pathExtension.lowercased(),
            "isDir": v?.isDirectory ?? false,
            "isPackage": v?.isPackage ?? false,
            "isHidden": v?.isHidden ?? url.lastPathComponent.hasPrefix("."),
            // Times in ms since 1970; added is when the file appeared in the folder (like "Date Added" in Finder).
            "modified": (v?.contentModificationDate?.timeIntervalSince1970 ?? 0) * 1000,
            "created": (v?.creationDate?.timeIntervalSince1970 ?? 0) * 1000,
            "added": ((v?.addedToDirectoryDate ?? v?.creationDate)?.timeIntervalSince1970 ?? 0) * 1000,
            "size": v?.fileSize ?? 0,
        ]
    }
}
