import AppKit

// MARK: - Menu nodes

/// A menu tile: either an action or a folder (submenu).
struct Node: Identifiable {
    var id = UUID()
    var title: String
    var subtitle: String?
    var icon: IconSpec?
    var kind: Kind
    /// Slot of the tile (7,8,9,4,6,1,2,3). nil: the tile is not shown.
    var slot: Int?
    /// Live tile: after how many seconds to call the plugin's `update(data)`.
    var refresh: Refresh?
    /// Overrides from the config cell (title, symbol…), applied after update() too.
    var overrides: [String: Any]?
    /// Full-tile image (under the text), e.g. a chart.
    var background: IconSpec?
    /// The plugin hasn't answered yet: a spinner is drawn, then the tile is replaced.
    var pending: PendingTile?
    /// Tile color "#RRGGBB" instead of the default.
    var tint: String?
    /// Color of the second line "#RRGGBB" (e.g. green/red for a price change).
    var subtitleColor: String?

    struct Refresh {
        let plugin: String
        let data: Any?
        let interval: TimeInterval
        var updatedAt = Date()
    }

    enum Kind {
        case action(Action)
        case folder(Folder)
    }

    var isFolder: Bool {
        if case .folder = kind { return true }
        return false
    }
}

enum Action {
    /// Open an app / file / URL; the host does it.
    case open(OpenTarget)
    /// Call the plugin's `activate(data)`.
    case plugin(name: String, data: Any?)
    /// Press a menu bar item of a running app via Accessibility (the "Menu" tile).
    case axPress(bundleId: String, path: [Int])
    /// Ask for the Accessibility permission (the "Menu" tile without access).
    case axRequestAccess
}

/// A level of an app's menu bar: indices from the menu bar (see AXMenu).
struct AXMenuPath {
    let bundleId: String
    let path: [Int]
}

enum OpenTarget {
    case app(URL)
    case path(URL)
    case url(URL)
}

/// What to do with the menu after the plugin's `activate()`.
enum After: String {
    /// Close the menu (default).
    case close
    /// Keep the menu open.
    case stay
    /// Go one level back (on the root, close).
    case back
}

/// How folder contents are laid out: a folder with a list (`folder: { list: true }`,
/// or `list` in the config) is `list`, any other is `grid`.
enum Layout: String {
    /// 8 tiles around the center.
    case grid
    /// 5 tiles on the left + a scrollable list in the right column (9/6/3).
    case list
}

/// Folder: the plugin returns its contents via `children(data)`.
struct Folder {
    var layout: Layout
    var plugin: String
    var data: Any?
    /// App menu: actions come from this app's plugins and the `apps` config section.
    var app: AppInfo?
    /// App of the folder (`folder: { app }`): it is brought to the front before actions in it.
    var context: AppInfo?
    /// The "Menu" tile and its submenus: items of the app's menu bar (the host reads them).
    var axMenu: AXMenuPath?
}

/// The app for which an action menu is built.
struct AppInfo {
    let bundleId: String
    let name: String
    let url: URL

    init?(url: URL) {
        guard let id = Bundle(url: url)?.bundleIdentifier else { return nil }
        bundleId = id
        name = FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
        self.url = url
    }

    /// By name ("Zed"), bundle id ("dev.zed.Zed") or path.
    init?(_ s: String) {
        guard let url = AppLocator.find(s) else { return nil }
        self.init(url: url)
    }

    var dict: [String: Any] {
        ["bundleId": bundleId, "name": name, "path": url.path, "running": AXMenu.runningApp(bundleId) != nil]
    }
}

/// Icon description. The image is created lazily, only for visible tiles (IconCache).
enum IconSpec: Hashable {
    case file(String)
    case app(String)
    case symbol(name: String, color: String?)
    case text(String, color: String?)
    case image(String)
    case svg(String)
}

// MARK: - Menu level

/// An open menu level (root or submenu).
struct Level {
    /// Identity of an opened level (page loads check it, titles may repeat).
    let id = UUID()
    var title: String
    var layout: Layout
    var tiles: [Int: Node] = [:]
    /// Loaded list items (in paged mode, the pages received so far).
    var list: [Node] = []
    /// Index of the first visible list item.
    var listOffset = 0
    /// Paged list: items are requested from the plugin via `list(data, offset, count)`.
    var paging: Paging?

    struct Paging {
        let plugin: String
        /// Plugin function: `list(data, offset, count)` or `appList(app, offset, count)`.
        var method = "list"
        let data: Any?
        /// The plugin said there are more items after the loaded ones.
        var hasMore: Bool
        /// A page is loading and there is nothing to show yet: a spinner in the column.
        var loading = false
        /// The plugin has answered at least once. Before that, hasMore only means "needs loading", not "there is more".
        var known = false
    }

    static let pageSize = 3

    /// There are items below the visible page (loaded or not).
    var hasMoreBelow: Bool {
        listOffset + Level.pageSize < list.count || (paging.map { $0.hasMore && $0.known } ?? false)
    }
    /// The item of this level through which we went deeper; highlighted in the miniature.
    var entered: Entry?
    /// App menu: this app is brought to the front before an action.
    var app: AppInfo?
    /// The folder is open, but the plugin hasn't returned its contents yet: a spinner is drawn.
    var loadingTiles = false
    /// Center tile (key 5), only on the root: the current app.
    /// On all other levels the center is always "back" (the parent miniature); the host guarantees it.
    var center: Node?

    enum Entry: Equatable {
        case slot(Int)
        case list(Int)
    }

    static let gridSlots = [7, 8, 9, 4, 6, 1, 2, 3]
    /// App menu: 7 is "Open", 8 is "Menu" (menu bar items); actions go on the other slots
    /// (9, 6, 3 only if no plugin gives the app a list).
    static let appOpenSlot = 7
    /// "Menu": the app's menu bar items (the host puts it there).
    static let appMenuSlot = 8
    static let appActionSlots = [9, 4, 6, 1, 2, 3]
    static let listTileSlots = [7, 8, 4, 1, 2]
    /// Right column slots, top to bottom.
    static let listColumnSlots = [9, 6, 3]

    /// Tiles are placed only on their explicit slots (`slot`), no filling "in order",
    /// so tiles don't shift when their count changes. A tile without a slot, on an unavailable
    /// or occupied slot is not shown (error in the log). The list comes only from `list`.
    init(title: String, layout: Layout, tiles: [Node], list: [Node], paging: Paging? = nil) {
        self.title = title
        self.layout = layout
        self.paging = layout == .list ? paging : nil
        let allowed = layout == .grid ? Level.gridSlots : Level.listTileSlots
        for n in tiles {
            guard let s = n.slot else {
                NSLog("SquareMenu: \"\(title)\": tile \"\(n.title)\" has no slot, not shown")
                continue
            }
            guard allowed.contains(s) else {
                NSLog("SquareMenu: \"\(title)\": slot \(s) is not available\(layout == .list ? " (9, 6, 3 are the list)" : ""), \"\(n.title)\" not shown")
                continue
            }
            guard self.tiles[s] == nil else {
                NSLog("SquareMenu: \"\(title)\": slot \(s) is already taken by \"\(self.tiles[s]!.title)\", \"\(n.title)\" not shown")
                continue
            }
            self.tiles[s] = n
        }
        if layout == .list {
            self.list = list
        } else if !list.isEmpty {
            NSLog("SquareMenu: \"\(title)\": the folder has no list, \(list.count) items not shown")
        }
    }

    /// Node under key 1–9, taking list scrolling into account.
    func node(at slot: Int) -> Node? {
        if slot == 5 { return nil }  // the center is not a level tile (see center)
        if layout == .list, let row = Level.listColumnSlots.firstIndex(of: slot) {
            let i = listOffset + row
            return i < list.count ? list[i] : nil
        }
        return tiles[slot]
    }

    func entry(at slot: Int) -> Entry {
        if layout == .list, let row = Level.listColumnSlots.firstIndex(of: slot) {
            return .list(listOffset + row)
        }
        return .slot(slot)
    }

    enum ScrollResult {
        case moved
        /// Nowhere to move.
        case blocked
        /// The next page from the plugin is needed (from this offset).
        case needsPage(offset: Int)
    }

    /// Scroll by a page (3 items).
    mutating func scroll(by pages: Int) -> ScrollResult {
        guard layout == .list else { return .blocked }
        let page = Level.pageSize
        let target = max(0, listOffset + pages * page)
        if target >= list.count {
            if pages > 0, let p = paging, p.hasMore { return .needsPage(offset: list.count) }
            if pages > 0 { return .blocked }
        }
        let maxOffset = max(0, ((list.count - 1) / page) * page)
        let new = min(target, maxOffset)
        guard new != listOffset else { return .blocked }
        listOffset = new
        return .moved
    }

    /// Whether to prefetch the next page (the visible one is the last loaded).
    var wantsPrefetch: Int? {
        guard let p = paging, p.hasMore, listOffset + 2 * Level.pageSize > list.count else { return nil }
        return list.count
    }
}

// MARK: - Actions

enum AppLocator {
    /// Finds an app by bundle id ("com.apple.Safari"), path or name ("Safari").
    static func find(_ s: String) -> URL? {
        let ws = NSWorkspace.shared
        if s.hasPrefix("/") || s.hasPrefix("~") {
            let url = URL(fileURLWithPath: (s as NSString).expandingTildeInPath)
            return FileManager.default.fileExists(atPath: url.path) ? url.resolvingSymlinksInPath() : nil
        }
        if s.contains("."), !s.hasSuffix(".app"), let url = ws.urlForApplication(withBundleIdentifier: s) {
            return url.resolvingSymlinksInPath()
        }
        let name = s.hasSuffix(".app") ? s : s + ".app"
        for d in searchDirs {
            let p = (d as NSString).appendingPathComponent(name)
            if FileManager.default.fileExists(atPath: p) { return URL(fileURLWithPath: p).resolvingSymlinksInPath() }
        }
        return nil
    }

    static let searchDirs = [
        "/Applications",
        "/Applications/Utilities",
        "/System/Applications",
        "/System/Applications/Utilities",
        "/System/Library/CoreServices",
        ("~/Applications" as NSString).expandingTildeInPath,
    ]
}

enum ActionRunner {
    /// --snapshot: open nothing, only print.
    nonisolated(unsafe) static var dryRun = false

    static func open(_ target: OpenTarget) {
        if dryRun {
            print("dry-run: open \(target)")
            return
        }
        let ws = NSWorkspace.shared
        switch target {
        case .app(let url):
            let cfg = NSWorkspace.OpenConfiguration()
            cfg.activates = true
            ws.openApplication(at: url, configuration: cfg) { _, error in
                if let error { NSLog("SquareMenu: failed to open \(url.path): \(error)") }
            }
        case .path(let url):
            if !ws.open(url) { NSLog("SquareMenu: failed to open \(url.path)") }
        case .url(let url):
            if !ws.open(url) { NSLog("SquareMenu: failed to open \(url)") }
        }
    }
}

extension NSColor {
    convenience init?(hex: String?) {
        guard var s = hex?.trimmingCharacters(in: .whitespaces) else { return nil }
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.count == 6, let v = UInt32(s, radix: 16) else { return nil }
        self.init(
            srgbRed: CGFloat((v >> 16) & 0xFF) / 255,
            green: CGFloat((v >> 8) & 0xFF) / 255,
            blue: CGFloat(v & 0xFF) / 255,
            alpha: 1
        )
    }
}
