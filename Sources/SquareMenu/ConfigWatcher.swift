import Foundation

/// Watches the config folder (FSEvents): config, plugins, menu bar icon.
/// Changes are coalesced: `onChange` is called `delay` after the last save.
@MainActor
final class ConfigWatcher {
    private var stream: FSEventStreamRef?
    private var pending: DispatchWorkItem?
    private let delay: TimeInterval = 0.3
    private let onChange: () -> Void

    /// Which files matter (editor temp files, .DS_Store etc. don't).
    private static let extensions: Set = ["json5", "jsonc", "json", "js", "svg", "pdf", "png"]

    init(onChange: @escaping () -> Void) {
        self.onChange = onChange
    }


    func start(paths: [String]) {
        stop()
        let existing = paths.filter { FileManager.default.fileExists(atPath: $0) }
        guard !existing.isEmpty else { return }
        var ctx = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(),
                                       retain: nil, release: nil, copyDescription: nil)
        let callback: FSEventStreamCallback = { _, info, count, rawPaths, _, _ in
            guard let info else { return }
            let watcher = Unmanaged<ConfigWatcher>.fromOpaque(info).takeUnretainedValue()
            let paths = (unsafeBitCast(rawPaths, to: NSArray.self) as? [String]) ?? []
            MainActor.assumeIsolated { watcher.changed(paths.prefix(count).map { $0 }) }
        }
        let flags = UInt32(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagNoDefer)
        guard let s = FSEventStreamCreate(nil, callback, &ctx, existing as CFArray,
                                          FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.1, flags) else { return }
        FSEventStreamSetDispatchQueue(s, .main)
        FSEventStreamStart(s)
        stream = s
    }

    func stop() {
        pending?.cancel()
        pending = nil
        guard let s = stream else { return }
        FSEventStreamStop(s)
        FSEventStreamInvalidate(s)
        FSEventStreamRelease(s)
        stream = nil
    }

    private func changed(_ paths: [String]) {
        // We write the schema ourselves on reload; its changes are no reason to reload again.
        guard paths.contains(where: {
            ConfigWatcher.extensions.contains(($0 as NSString).pathExtension.lowercased())
                && ($0 as NSString).lastPathComponent != "config.schema.json"
        }) else { return }
        pending?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.onChange() }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }
}
