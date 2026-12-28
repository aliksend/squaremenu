import AppKit
import Combine
import SwiftUI

/// Menu window. An `NSPanel` with `.nonactivatingPanel`: takes the keyboard
/// but doesn't make our app active, so the current app stays in front.
final class MenuPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    init(content: NSView) {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: Theme.size, height: Theme.windowHeight),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isFloatingPanel = true
        acceptsMouseMovedEvents = true
        level = .popUpMenu
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        contentView = content
    }
}

/// Shows/hides the menu, keeps the level stack and handles keys.
@MainActor
final class MenuController: NSObject, NSWindowDelegate {
    /// The current controller (for sm.menu.close from plugins).
    static weak var shared: MenuController?

    let model = MenuModel()
    /// Root level (built from the config).
    var root = Level(title: "Menu", layout: .grid, tiles: [], list: []) {
        didSet { resolvePending() }
    }
    /// --snapshot mode: no window, actions are printed instead of run.
    var dryRun = false

    /// A submenu is loading (digit presses are ignored).
    private var loadTask: Task<Void, Never>?
    private var loading: Bool { loadTask != nil }
    private var keyMonitor: Any?
    private var levelsWatch: AnyCancellable?
    private lazy var panel: MenuPanel = {
        let host = NSHostingView(rootView: MenuView(model: model))
        host.frame = NSRect(x: 0, y: 0, width: Theme.size, height: Theme.windowHeight)
        let p = MenuPanel(content: host)
        p.delegate = self
        return p
    }()

    var isVisible: Bool { !dryRun && panel.isVisible }

    override init() {
        super.init()
        MenuController.shared = self
        // Mouse: a click on a tile is like pressing its digit; the list arrows scroll.
        model.onTap = { [weak self] slot in self?.press(digit: slot) }
        model.onScroll = { [weak self] pages in self?.scroll(pages) }
        // New tiles on screen: read their badges now. $levels fires before the change, hence the hop.
        levelsWatch = model.$levels.receive(on: RunLoop.main).sink { _ in Badges.shared.poke() }
    }

    /// Accumulated wheel/trackpad scroll (a page every `scrollStep` points).
    private var wheelAccumulator: CGFloat = 0
    private let scrollStep: CGFloat = 30

    private func handleWheel(_ event: NSEvent) {
        let dy = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY : event.scrollingDeltaY * 10
        wheelAccumulator += dy
        while abs(wheelAccumulator) >= scrollStep {
            // Down (dy < 0 with normal scrolling) is the next page.
            scroll(wheelAccumulator < 0 ? 1 : -1)
            wheelAccumulator += wheelAccumulator < 0 ? scrollStep : -scrollStep
        }
        if event.phase == .ended || event.momentumPhase == .ended { wheelAccumulator = 0 }
    }

    /// Reset to the root.
    func reset() {
        cancelLoading()
        var r = root
        r.center = frontmostAppNode()
        model.levels = [r]
        restartRefresh()
    }

    private func cancelLoading() {
        loadTask?.cancel()
        loadTask = nil
        pageTasks.values.forEach { $0.cancel() }
        pageTasks.removeAll()
        model.pressed = nil
        model.spinner = false
    }

    /// Wait for the current load to finish (for --snapshot).
    func settle() async {
        while !busy.isEmpty { try? await Task.sleep(nanoseconds: 10_000_000) }
        await loadTask?.value
        for t in pageTasks.values { await t.value }
        await Task.yield()
    }

    func show() {
        reset()
        // Size comes from the theme (it may have changed on config reload).
        panel.setContentSize(NSSize(width: Theme.size, height: Theme.windowHeight))
        panel.contentView?.frame = NSRect(x: 0, y: 0, width: Theme.size, height: Theme.windowHeight)
        panel.hasShadow = Theme.spec.shadow
        // Center on the screen where the cursor is.
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
        if let vf = screen?.visibleFrame {
            panel.setFrameOrigin(NSPoint(x: vf.midX - Theme.size / 2, y: vf.midY - Theme.windowHeight / 2))
        }
        panel.makeKeyAndOrderFront(nil)
        restartRefresh()
        Badges.shared.start { [weak self] in self?.visibleNodes() ?? [] }
        if keyMonitor == nil {
            keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .scrollWheel]) { [weak self] event in
                guard let self, self.panel.isKeyWindow else { return event }
                if event.type == .scrollWheel {
                    self.handleWheel(event)
                    return nil
                }
                return self.handleKey(event) ? nil : event
            }
        }
    }

    func hide() {
        if let m = keyMonitor {
            NSEvent.removeMonitor(m)
            keyMonitor = nil
        }
        if !dryRun { panel.orderOut(nil) }
        cancelLoading()
        stopRefresh()
        Badges.shared.stop()
    }

    /// Tiles on screen: every level (the parents are drawn as miniatures) and the root center.
    func visibleNodes() -> [Node] {
        model.levels.flatMap { level in
            (1...9).compactMap { level.node(at: $0) } + [level.center].compactMap { $0 }
        }
    }

    /// Mod+NumN with the menu closed: an action runs right away, a folder opens the menu in it.
    func activateFromClosed(slot: Int) {
        guard let node = root.node(at: slot) else { return }
        if node.isFolder {
            show()
            activate(slot: slot)
        } else {
            reset()
            activate(slot: slot)
        }
    }

    /// Press of a digit 0–9. 0 closes the menu from any level; 5 is "back"
    /// (on the root, the current app's menu).
    func press(digit: Int) {
        switch digit {
        case 0: hide()
        // 5: on the root, the center tile (current app); elsewhere, back.
        case 5 where model.levels.count == 1 && model.levels[0].center != nil: activateCenter()
        case 5: back()
        default: activate(slot: digit)
        }
    }

    /// Tile of the current (frontmost) app for the root center.
    private func frontmostAppNode() -> Node? {
        if let forced = ProcessInfo.processInfo.environment["SQUAREMENU_FRONT_APP"] {
            return AppInfo(forced).map(Resolver.appNode)
        }
        guard let app = NSWorkspace.shared.frontmostApplication,
              app.processIdentifier != ProcessInfo.processInfo.processIdentifier,
              app.activationPolicy == .regular, // not background processes (loginwindow etc.)
              let url = app.bundleURL, let info = AppInfo(url: url) else { return nil }
        return Resolver.appNode(info)
    }

    func activate(slot: Int) {
        guard !loading, let level = model.levels.last, let node = level.node(at: slot), node.pending == nil else { return }
        run(node, in: level, slot: slot)
    }

    /// The root center is the current app (its menu). On other levels the center is "back".
    private func activateCenter() {
        guard !loading, model.levels.count == 1, let node = model.levels[0].center else { return }
        run(node, in: model.levels[0], slot: 5)
    }

    private func run(_ node: Node, in level: Level, slot: Int) {
        switch node.kind {
        case .action(.plugin(let name, let data)):
            activatePlugin(node, plugin: name, data: data, slot: slot)
        case .action(.open(let target)):
            hide()
            if dryRun { print("dry-run: open \"\(node.title)\": \(target)") } else { ActionRunner.open(target) }
        case .action(.axPress(let bundleId, let path)):
            // Close first, so the item acts on the app and not on the menu. AXMenu.press is dry-run in --snapshot.
            hide()
            let title = node.title
            Task.detached {
                do { try AXMenu.press(bundleId, path) } catch {
                    NSLog("SquareMenu: menu item \"\(title)\": \(error.localizedDescription)")
                }
            }
        case .action(.axRequestAccess):
            hide()
            AXMenu.requestAccess()
        case .folder(let folder):
            open(folder, title: node.title, entry: level.entry(at: slot), slot: slot)
        }
    }

    /// Action error: the tile briefly flashes red (instead of a sound).
    private func flashError(_ slot: Int) {
        model.errorSlot = slot
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 800_000_000)
            if self?.model.errorSlot == slot { self?.model.errorSlot = nil }
        }
    }

    /// "Back": cancel loading; otherwise one level up; on the root, close.
    func back() {
        if loading {
            cancelLoading()
            // The folder is already open with a spinner: close it too.
            if model.levels.count > 1, model.levels[model.levels.count - 1].loadingTiles {
                model.levels.removeLast()
                model.levels[model.levels.count - 1].entered = nil
            }
            return
        }
        if model.levels.count > 1 {
            model.levels.removeLast()
            model.levels[model.levels.count - 1].entered = nil
            restartRefresh()
        } else {
            hide()
        }
    }

    /// Scroll the right column by a page: +1 down, −1 up.
    func scroll(_ pages: Int) {
        guard !loading, !model.levels.isEmpty else { return }
        let top = model.levels.count - 1
        switch model.levels[top].scroll(by: pages) {
        case .moved:
            prefetchIfNeeded()
            restartRefresh()
        case .blocked:
            break
        case .needsPage(let offset):
            // The page hasn't arrived yet (prefetch was too slow): wait for it, then scroll.
            loadPage(offset: offset) { [weak self] in
                guard let self, self.model.levels.count - 1 == top else { return }
                if case .moved = self.model.levels[top].scroll(by: pages) {
                    self.prefetchIfNeeded()
                    self.restartRefresh()
                }
            }
        }
    }

    /// Tiles whose activate() is running right now (repeated presses are ignored).
    private var busy = Set<UUID>()

    /// The plugin decides what to do with the menu after activate(): close, stay or back.
    /// While waiting, the tile is highlighted (a spinner after 200 ms).
    private func activatePlugin(_ node: Node, plugin: String, data: Any?, slot: Int) {
        guard !busy.contains(node.id) else { return }
        busy.insert(node.id)
        let appForAction = model.levels.last?.app
        model.pressed = slot
        Task { [weak self] in
            let spinner = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 200_000_000)
                if !Task.isCancelled, self?.model.pressed == slot { self?.model.spinner = true }
            }
            let result: Result<(After, Node?), Error>
            do {
                // An action from an app menu: first bring the app itself to the front
                // (otherwise e.g. ⌘T would go to the currently active app).
                if let app = appForAction { try await AppActivator.activate(app) }
                if self?.dryRun == true, ProcessInfo.processInfo.environment["SQUAREMENU_SNAPSHOT_ACTIVATE"] != "1" {
                    // --snapshot: plugin actions don't run (they may launch programs).
                    print("dry-run: press \"\(node.title)\" (activate not called; set SQUAREMENU_SNAPSHOT_ACTIVATE=1 to call it)")
                    result = .success((.close, nil))
                } else {
                    result = .success(try await Resolver.activate(node, plugin: plugin, data: data))
                }
            } catch { result = .failure(error) }
            spinner.cancel()
            guard let self else { return }
            self.busy.remove(node.id)
            if self.model.pressed == slot {
                self.model.pressed = nil
                self.model.spinner = false
            }
            switch result {
            case .success(let (after, new)):
                if self.dryRun { print("dry-run: \"\(node.title)\" → \(after.rawValue)") }
                if let new { self.replaceEverywhere(new) }
                switch after {
                case .close: self.hide()
                case .back: self.back()
                case .stay: self.restartRefresh()
                }
            case .failure(let error):
                NSLog("SquareMenu: \"\(node.title)\": \(error.localizedDescription)")
                if self.dryRun { print("error: \"\(node.title)\": \(error.localizedDescription)") }
                self.flashError(slot)
            }
        }
    }

    // MARK: - Live tiles

    private var refreshTasks: [UUID: Task<Void, Never>] = [:]

    /// Restart refresh timers for the visible tiles of the current level.
    /// Stale ones (older than `refresh`) are refreshed right away.
    private func restartRefresh() {
        stopRefresh()
        guard dryRun || panel.isVisible, let level = model.levels.last else { return }
        for slot in 1...9 where slot != 5 {
            guard let n = level.node(at: slot), let r = n.refresh else { continue }
            let due = max(0, r.interval - Date().timeIntervalSince(r.updatedAt))
            scheduleRefresh(id: n.id, after: due)
        }
    }

    /// `sm.menu.redraw()` from a plugin: update its live tiles now. On the current level through the
    /// refresh timers (they restart from now); elsewhere (parent levels drawn as miniatures, the root
    /// while the menu is closed) in place, so the tile is already fresh when it shows up.
    func redraw(plugin: String) {
        var current = Set<UUID>()
        if dryRun || panel.isVisible, let level = model.levels.last {
            for slot in 1...9 where slot != 5 {
                guard let n = level.node(at: slot), n.refresh?.plugin == plugin else { continue }
                current.insert(n.id)
                refreshTasks[n.id]?.cancel()
                scheduleRefresh(id: n.id, after: 0)
            }
        }
        var others: [UUID: Node] = [:]
        for n in root.tiles.values + model.levels.flatMap({ Array($0.tiles.values) + $0.list })
        where n.refresh?.plugin == plugin && !current.contains(n.id) {
            others[n.id] = n
        }
        for n in others.values {
            Task { [weak self] in
                do {
                    var new = try await Resolver.update(n)
                    new.refresh?.updatedAt = Date()
                    self?.replaceEverywhere(new)
                } catch {
                    NSLog("SquareMenu: redraw \"\(n.title)\": \(error.localizedDescription)")
                }
            }
        }
    }

    private func stopRefresh() {
        refreshTasks.values.forEach { $0.cancel() }
        refreshTasks.removeAll()
    }

    private func scheduleRefresh(id: UUID, after delay: TimeInterval) {
        refreshTasks[id] = Task { [weak self] in
            if delay > 0 { try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000)) }
            guard !Task.isCancelled, let self, let node = self.findVisible(id), let r = node.refresh else { return }
            var next = r.interval
            do {
                var new = try await Resolver.update(node)
                guard !Task.isCancelled else { return }
                new.refresh?.updatedAt = Date()
                self.replaceEverywhere(new)
                guard let nr = new.refresh else {
                    self.refreshTasks[id] = nil
                    return
                }
                next = nr.interval
            } catch {
                NSLog("SquareMenu: refresh \"\(node.title)\": \(error.localizedDescription)")
                // No update(): retrying is pointless.
                if !(await PluginHost.shared.has(r.plugin, "update")) {
                    self.refreshTasks[id] = nil
                    return
                }
            }
            guard !Task.isCancelled else { return }
            self.scheduleRefresh(id: id, after: next)
        }
    }

    private func findVisible(_ id: UUID) -> Node? {
        guard let level = model.levels.last else { return nil }
        return (1...9).lazy.compactMap { level.node(at: $0) }.first { $0.id == id }
    }

    /// Replace the tile with the same id on all levels (and in the root, so the new value
    /// is visible the next time the menu opens).
    private func replaceEverywhere(_ node: Node) {
        func patch(_ level: inout Level) {
            for (slot, n) in level.tiles where n.id == node.id { level.tiles[slot] = node }
            if let i = level.list.firstIndex(where: { $0.id == node.id }) { level.list[i] = node }
        }
        for i in model.levels.indices { patch(&model.levels[i]) }
        patch(&root)
    }

    /// Page loads by level and offset, so the same page is not requested twice.
    private struct PageKey: Hashable { let level: UUID; let offset: Int }
    private var pageTasks: [PageKey: Task<Void, Never>] = [:]

    /// Prefetch the next page so that `+` works right away.
    private func prefetchIfNeeded() {
        guard let level = model.levels.last, let offset = level.wantsPrefetch else { return }
        loadPage(offset: offset, then: nil)
    }

    private func loadPage(offset: Int, then: (() -> Void)?) {
        let top = model.levels.count - 1
        guard top >= 0, let paging = model.levels[top].paging else { return }
        let key = PageKey(level: model.levels[top].id, offset: offset)
        if let running = pageTasks[key] {
            if let then { Task { await running.value; then() } }
            return
        }
        let levelTitle = model.levels[top].title
        let levelID = model.levels[top].id
        // The visible rows are still empty: show a spinner in the column.
        if model.levels[top].list.count <= model.levels[top].listOffset {
            model.levels[top].paging?.loading = true
        }
        let task = Task { [weak self] in
            let r: Result<(items: [Node], hasMore: Bool), Error>
            do {
                r = .success(try await PluginHost.shared.page(plugin: paging.plugin, method: paging.method, data: paging.data,
                                                              offset: offset, count: Level.pageSize))
            } catch { r = .failure(error) }
            guard let self else { return }
            self.pageTasks[key] = nil
            // The level may have changed while waiting.
            guard self.model.levels.count - 1 == top, self.model.levels[top].id == levelID,
                  self.model.levels[top].list.count == offset else { return }
            self.model.levels[top].paging?.loading = false
            self.model.levels[top].paging?.known = true
            switch r {
            case .success(let (items, hasMore)):
                self.model.levels[top].list += items
                self.model.levels[top].paging?.hasMore = hasMore && !items.isEmpty
                self.restartRefresh()
                self.resolvePending()
                if offset == 0 { self.prefetchIfNeeded() }
            case .failure(let error):
                self.model.levels[top].paging?.hasMore = false
                NSLog("SquareMenu: \"\(levelTitle)\": page \(offset): \(error.localizedDescription)")
            }
        }
        pageTasks[key] = task
        if let then { Task { await task.value; then() } }
    }

    private func open(_ folder: Folder, title: String, entry: Level.Entry, slot: Int) {
        model.pressed = slot
        let depth = model.levels.count
        loadTask = Task { [weak self] in
            let parentApp = self?.model.levels.last?.app
            let task = Task { try await Resolver.open(folder, title: title, parentApp: parentApp) }
            // The plugin didn't answer within 250 ms: open the folder right away, with a spinner.
            var result = await Pending.value(of: task, within: Pending.deadline)
            if result == nil {
                guard let self, !Task.isCancelled, self.model.levels.count == depth else { task.cancel(); return }
                var placeholder = Level(title: title, layout: folder.layout, tiles: [], list: [])
                placeholder.loadingTiles = true
                self.model.pressed = nil
                self.model.levels[depth - 1].entered = entry
                self.model.levels.append(placeholder)
                result = await task.result
            }
            guard let self, !Task.isCancelled, let result else { return }
            // The user may have gone back while waiting.
            let placeholderShown = self.model.levels.count == depth + 1 && self.model.levels[depth].loadingTiles
            guard self.model.levels.count == depth || placeholderShown else { return }
            self.loadTask = nil
            self.model.pressed = nil
            self.model.spinner = false
            switch result {
            case .success(let level):
                self.model.levels[depth - 1].entered = entry
                if placeholderShown { self.model.levels[depth] = level } else { self.model.levels.append(level) }
                self.prefetchIfNeeded()
                self.restartRefresh()
                self.resolvePending()
            case .failure(let error):
                if placeholderShown { self.model.levels.removeLast() }
                NSLog("SquareMenu: \"\(title)\": \(error.localizedDescription)")
                if self.dryRun { print("error: \"\(title)\": \(error.localizedDescription)") }
                self.flashError(slot)
            }
        }
    }

    // MARK: - Tiles the plugin hasn't returned yet

    /// Placeholders whose answer we are already waiting for.
    private var awaitingPending = Set<UUID>()

    /// For each placeholder (on all levels and in the root), wait for the plugin and replace it.
    func resolvePending() {
        var all: [Node] = root.tiles.values + root.list
        for l in model.levels { all += l.tiles.values; all += l.list }
        for n in all {
            guard let p = n.pending, !awaitingPending.contains(n.id) else { continue }
            awaitingPending.insert(n.id)
            Task { [weak self] in
                let r = await p.task.result
                guard let self else { return }
                self.awaitingPending.remove(n.id)
                switch r {
                case .success(var real):
                    real.id = n.id
                    real.slot = n.slot ?? real.slot
                    self.replaceEverywhere(real)
                    self.restartRefresh()
                    self.resolvePending() // the new tile could have its own placeholders: never happens, but cheap
                case .failure(let error):
                    NSLog("SquareMenu: tile skipped: \(error.localizedDescription)")
                    self.removeEverywhere(n.id)
                }
            }
        }
    }

    private func removeEverywhere(_ id: UUID) {
        func patch(_ level: inout Level) {
            for (slot, n) in level.tiles where n.id == id { level.tiles[slot] = nil }
            level.list.removeAll { $0.id == id }
        }
        for i in model.levels.indices { patch(&model.levels[i]) }
        patch(&root)
    }

    /// Keys in the open menu. Returns true if the press was handled.
    @discardableResult
    func handleKey(_ event: NSEvent) -> Bool {
        handleKey(code: Int(event.keyCode))
    }

    @discardableResult
    func handleKey(code: Int) -> Bool {
        switch code {
        case Keypad.escape: hide()
        case Keypad.decimal: break // no action
        case Keypad.plus, Keypad.topRowPlus: scroll(1)
        case Keypad.minus, Keypad.topRowMinus: scroll(-1)
        default:
            // Until there is search, top-row digits work too: handy without a numpad.
            guard let d = Keypad.digits[code] ?? Keypad.topRowDigits[code] else { return false }
            press(digit: d)
        }
        return true
    }

    // A click outside the menu or a switch to another window closes it.
    func windowDidResignKey(_ notification: Notification) {
        hide()
    }
}
