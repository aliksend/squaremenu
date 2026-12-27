import Foundation

/// Processes started by plugins (`sm.proc.*`): tunnels, port-forward etc.
///
/// The registry lives in Swift, not in JS, so it survives plugin reloads: a plugin finds
/// its process by `tag`. All processes are terminated when the app quits.
final class ProcessRegistry: @unchecked Sendable {
    static let shared = ProcessRegistry()

    private let lock = NSLock()
    private var items: [Int: Item] = [:]
    private var nextID = 1
    /// How many trailing bytes of output to keep.
    private static let outputLimit = 8 * 1024

    private final class Item {
        let process: Process
        let tag: String?
        let command: String
        var output = Data()
        var exitCode: Int32?
        let started = Date()

        init(process: Process, tag: String?, command: String) {
            self.process = process
            self.tag = tag
            self.command = command
        }
    }

    /// Folders to search for programs: the app's PATH + common locations (apps launched from Finder
    /// have a short PATH without Homebrew).
    static var searchPath: [String] {
        let home = NSHomeDirectory()
        let extra = ["/opt/homebrew/bin", "/opt/homebrew/sbin", "/usr/local/bin", "/usr/bin", "/bin",
                     "/usr/sbin", "/sbin", "\(home)/.local/bin", "\(home)/bin"]
        let env = (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: ":").map(String.init)
        var seen = Set<String>()
        // Absolute paths only: relative ones (./node_modules/.bin) would resolve against the current folder.
        return (env + extra).filter { $0.hasPrefix("/") && seen.insert($0).inserted }
    }

    static func resolve(_ cmd: String) throws -> URL {
        if cmd.contains("/") {
            let p = (cmd as NSString).expandingTildeInPath
            guard FileManager.default.isExecutableFile(atPath: p) else { throw ConfigError.message("program not found: \(p)") }
            return URL(fileURLWithPath: p)
        }
        for dir in searchPath {
            let p = (dir as NSString).appendingPathComponent(cmd)
            if FileManager.default.isExecutableFile(atPath: p) { return URL(fileURLWithPath: p) }
        }
        throw ConfigError.message("program \"\(cmd)\" not found in PATH, Homebrew or ~/.local/bin")
    }

    private static func makeProcess(_ cmd: String, _ args: [String], env: [String: String]?, cwd: String?) throws -> Process {
        let p = Process()
        p.executableURL = try resolve(cmd)
        p.arguments = args
        var e = ProcessInfo.processInfo.environment
        e["PATH"] = searchPath.joined(separator: ":")
        for (k, v) in env ?? [:] { e[k] = v }
        p.environment = e
        if let cwd { p.currentDirectoryURL = URL(fileURLWithPath: (cwd as NSString).expandingTildeInPath) }
        p.standardInput = FileHandle.nullDevice
        return p
    }

    /// Start a long-running process. Returns its id.
    func spawn(_ cmd: String, _ args: [String], tag: String?, env: [String: String]?, cwd: String?) throws -> Int {
        let p = try ProcessRegistry.makeProcess(cmd, args, env: env, cwd: cwd)
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        let item = Item(process: p, tag: tag, command: ([p.executableURL!.lastPathComponent] + args).joined(separator: " "))

        lock.lock()
        let id = nextID
        nextID += 1
        // Finished processes with the same tag are no longer needed.
        if let tag {
            for (k, v) in items where v.tag == tag && v.exitCode != nil { items[k] = nil }
        }
        items[id] = item
        lock.unlock()

        pipe.fileHandleForReading.readabilityHandler = { [weak self] h in
            let chunk = h.availableData
            guard let self, !chunk.isEmpty else {
                h.readabilityHandler = nil
                return
            }
            self.lock.lock()
            item.output.append(chunk)
            if item.output.count > ProcessRegistry.outputLimit {
                item.output.removeFirst(item.output.count - ProcessRegistry.outputLimit)
            }
            self.lock.unlock()
        }
        p.terminationHandler = { [weak self] proc in
            self?.lock.lock()
            item.exitCode = proc.terminationStatus
            self?.lock.unlock()
        }
        do {
            try p.run()
        } catch {
            lock.lock()
            items[id] = nil
            lock.unlock()
            throw ConfigError.message("failed to start \(item.command): \(error.localizedDescription)")
        }
        return id
    }

    /// { id, running, exitCode, output, command, tag, uptime } or nil.
    func status(_ id: Int) -> [String: Any]? {
        lock.lock()
        defer { lock.unlock() }
        guard let item = items[id] else { return nil }
        var d: [String: Any] = [
            "id": id,
            "running": item.exitCode == nil,
            "output": String(decoding: item.output, as: UTF8.self),
            "command": item.command,
            "uptime": Date().timeIntervalSince(item.started),
        ]
        if let c = item.exitCode { d["exitCode"] = Int(c) }
        if let t = item.tag { d["tag"] = t }
        return d
    }

    /// The latest process with this tag (running ones first).
    func find(tag: String) -> Int? {
        lock.lock()
        defer { lock.unlock() }
        let matching = items.filter { $0.value.tag == tag }
        return matching.filter { $0.value.exitCode == nil }.keys.max() ?? matching.keys.max()
    }

    /// Wait for exit (up to `timeout` seconds). true: it exited.
    func wait(_ id: Int, timeout: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            lock.lock()
            let done = items[id].map { $0.exitCode != nil } ?? true
            lock.unlock()
            if done { return true }
            Thread.sleep(forTimeInterval: 0.05)
        }
        return false
    }

    /// SIGTERM, then SIGKILL after 3 s. The record is removed.
    func kill(_ id: Int) {
        lock.lock()
        let item = items.removeValue(forKey: id)
        lock.unlock()
        guard let item, item.process.isRunning else { return }
        item.process.terminate()
        let pid = item.process.processIdentifier
        DispatchQueue.global().asyncAfter(deadline: .now() + 3) {
            if item.process.isRunning { Darwin.kill(pid, SIGKILL) }
        }
    }

    func killAll() {
        lock.lock()
        let all = items.values.map(\.process)
        items.removeAll()
        lock.unlock()
        for p in all where p.isRunning { p.terminate() }
        // On quit: give them a second, then SIGKILL whatever ignored SIGTERM.
        let deadline = Date().addingTimeInterval(1)
        while all.contains(where: \.isRunning) && Date() < deadline { usleep(50_000) }
        for p in all where p.isRunning { Darwin.kill(p.processIdentifier, SIGKILL) }
    }

    /// A short command, whole: { code, stdout, stderr }. Blocks the calling thread (call in the background).
    static func run(_ cmd: String, _ args: [String], env: [String: String]?, cwd: String?, timeout: TimeInterval) throws -> [String: Any] {
        let p = try makeProcess(cmd, args, env: env, cwd: cwd)
        let out = Pipe(), err = Pipe()
        p.standardOutput = out
        p.standardError = err
        try p.run()
        // Read to the end in the background so the process doesn't stall on a full pipe buffer.
        var outData = Data(), errData = Data()
        let group = DispatchGroup()
        group.enter()
        DispatchQueue.global().async { outData = out.fileHandleForReading.readDataToEndOfFile(); group.leave() }
        group.enter()
        DispatchQueue.global().async { errData = err.fileHandleForReading.readDataToEndOfFile(); group.leave() }
        if group.wait(timeout: .now() + timeout) == .timedOut {
            p.terminate()
            throw ConfigError.message("\(cmd): did not finish within \(Int(timeout)) s")
        }
        p.waitUntilExit()
        return [
            "code": Int(p.terminationStatus),
            "stdout": String(decoding: outData, as: UTF8.self),
            "stderr": String(decoding: errData, as: UTF8.self),
        ]
    }
}
