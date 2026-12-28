import SwiftUI

/// Menu state seen by SwiftUI.
@MainActor
final class MenuModel: ObservableObject {
    /// Level stack: [0] is the root, the last one is current.
    @Published var levels: [Level] = []
    /// Slot highlighted after a press (while a submenu is loading).
    @Published var pressed: Int?
    /// Loading takes longer than 200 ms: show a spinner on the pressed tile.
    @Published var spinner = false
    /// Slot under the mouse cursor.
    @Published var hovered: Int?
    /// Slot where an error just happened (a brief red border).
    @Published var errorSlot: Int?
    /// Mouse click on a slot (like a digit press) and on the list scroll arrows.
    var onTap: ((Int) -> Void)?
    var onScroll: ((Int) -> Void)?
}

struct MenuView: View {
    @ObservedObject var model: MenuModel

    var body: some View {
        if model.levels.isEmpty {
            Color.clear.frame(width: Theme.size, height: Theme.windowHeight)
        } else {
            let level = model.levels[model.levels.count - 1]
            let list = level.layout == .list
            VStack(spacing: 0) {
                PeekTile(visible: list && level.listOffset > 0, up: true) { model.onScroll?(-1) }
                LevelGrid(levels: model.levels, index: model.levels.count - 1, mini: false,
                          pressed: model.pressed, spinner: model.spinner, model: model)
                    .background(
                        RoundedRectangle(cornerRadius: Theme.outerRadius, style: .continuous).fill(Theme.frame)
                    )
                PeekTile(visible: list && level.hasMoreBelow, up: false) { model.onScroll?(1) }
            }
            .frame(width: Theme.size, height: Theme.windowHeight)
        }
    }
}

/// Edge of the next list tile peeking above/below the right column (as in the design):
/// shows that the list scrolls; a click scrolls.
struct PeekTile: View {
    let visible: Bool
    let up: Bool
    let action: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            Spacer(minLength: 0)
            if visible {
                Button(action: action) {
                    // The edge closest to the menu is rounded, like a tile sliding under the menu.
                    UnevenRoundedRectangle(cornerRadii: up
                        ? RectangleCornerRadii(bottomLeading: Theme.tileRadius, bottomTrailing: Theme.tileRadius)
                        : RectangleCornerRadii(topLeading: Theme.tileRadius, topTrailing: Theme.tileRadius),
                        style: .continuous)
                        .fill(Theme.tile)
                        .opacity(0.55)
                        .mask(LinearGradient(colors: [.black, .clear], startPoint: up ? .bottom : .top, endPoint: up ? .top : .bottom))
                        .frame(width: Theme.cell, height: Theme.peek - 4 * Theme.scale)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(up ? .bottom : .top, 4 * Theme.scale)
            }
        }
        // Right column: the offset from the right edge equals the menu border (gap).
        .padding(.trailing, Theme.gap)
        .frame(width: Theme.size, height: Theme.peek, alignment: up ? .bottom : .top)
    }
}

/// 3×3 grid of one level. In a submenu center: a scaled-down copy of the parent (the "back" button).
struct LevelGrid: View {
    let levels: [Level]
    let index: Int
    /// Drawn as a miniature inside the center of the child level.
    let mini: Bool
    var pressed: Int?
    var spinner = false
    /// Only the current level has it (not miniatures): mouse clicks and hover.
    var model: MenuModel?

    private static let rows = [[7, 8, 9], [4, 5, 6], [1, 2, 3]]

    var body: some View {
        let level = levels[index]
        VStack(spacing: Theme.gap) {
            ForEach(LevelGrid.rows, id: \.self) { row in
                HStack(spacing: Theme.gap) {
                    ForEach(row, id: \.self) { slot in
                        cell(level: level, slot: slot)
                            .frame(width: Theme.cell, height: Theme.cell)
                            .contentShape(Rectangle())
                            .onTapGesture { model?.onTap?(slot) }
                            .onHover { inside in
                                guard let model else { return }
                                if inside { model.hovered = slot } else if model.hovered == slot { model.hovered = nil }
                            }
                    }
                }
            }
        }
        .padding(Theme.gap)
        .frame(width: Theme.size, height: Theme.size)
    }

    @ViewBuilder
    private func cell(level: Level, slot: Int) -> some View {
        if slot == 5, index == 0, let center = level.center {
            TileView(slot: 5, node: center,
                     highlighted: mini && level.entered == .slot(5),
                     pressed: !mini && pressed == 5,
                     spinner: !mini && pressed == 5 && spinner,
                     emptyIsListGap: false, current: true,
                     hovered: model?.hovered == 5)
        } else if slot == 5 {
            if index > 0 {
                // Parent miniature: scale = cell / whole menu, as in the design.
                LevelGrid(levels: levels, index: index - 1, mini: true)
                    .scaleEffect(Theme.cell / Theme.size, anchor: .topLeading)
                    .frame(width: Theme.cell, height: Theme.cell, alignment: .topLeading)
                    .background(Theme.frame)
                    .clipShape(RoundedRectangle(cornerRadius: Theme.tileRadius, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: Theme.tileRadius, style: .continuous)
                            .strokeBorder(Theme.accent, lineWidth: model?.hovered == 5 ? 3 : 0)
                    )
            } else {
                RoundedRectangle(cornerRadius: Theme.tileRadius, style: .continuous).fill(Theme.empty)
            }
        } else {
            let isListCell = level.layout == .list && Level.listColumnSlots.contains(slot)
            if level.loadingTiles, !isListCell || slot == 6 {
                // The folder is open, but the plugin hasn't returned its contents yet.
                RoundedRectangle(cornerRadius: Theme.tileRadius, style: .continuous)
                    .fill(Theme.tile.opacity(0.35))
                    .overlay { if slot == 4 || slot == 6 { ProgressView().controlSize(.regular).tint(Theme.text) } }
            } else if isListCell, slot == 6, level.paging?.loading == true, level.node(at: slot) == nil {
                // The list is still loading.
                RoundedRectangle(cornerRadius: Theme.tileRadius, style: .continuous)
                    .fill(Theme.tile.opacity(0.35))
                    .overlay { ProgressView().controlSize(.regular).tint(Theme.text) }
            } else {
            TileView(
                slot: slot,
                node: level.node(at: slot),
                highlighted: mini && level.entered == level.entry(at: slot),
                pressed: !mini && pressed == slot,
                spinner: !mini && pressed == slot && spinner,
                emptyIsListGap: isListCell && (!level.list.isEmpty || level.paging != nil),
                hovered: model?.hovered == slot,
                error: model?.errorSlot == slot
            )
            }
        }
    }
}

struct TileView: View {
    let slot: Int
    let node: Node?
    /// The tile through which the submenu was entered (in the miniature).
    let highlighted: Bool
    let pressed: Bool
    var spinner = false
    /// An empty list cell is drawn as a faint tile, not a "hole".
    let emptyIsListGap: Bool
    /// The center tile (current app) has an accent border, as in the design.
    var current = false
    /// The tile under the mouse cursor is slightly lighter.
    var hovered = false
    var error = false
    @ObservedObject private var badges = Badges.shared

    var body: some View {
        let shape = UnevenRoundedRectangle(cornerRadii: radii, style: .continuous)
        if let node, node.pending != nil {
            // The plugin hasn't answered yet.
            shape.fill(Theme.tile).overlay { ProgressView().controlSize(.regular).tint(Theme.text) }
        } else if let node {
            let ink = highlighted ? Theme.accentInk : Theme.text
            VStack(spacing: (node.subtitle == nil ? 10 : 6) * Theme.scale) {
                IconView(icon: node.icon, ink: highlighted ? Theme.accentInk : nil)
                    .frame(width: node.icon.isText ? Theme.cell - 20 : 40 * Theme.scale, height: 40 * Theme.scale)
                    .overlay(alignment: .topTrailing) {
                        if let badge = badges.label(for: node) { BadgeView(label: badge) }
                    }
                Text(node.title)
                    .font(Theme.font(14, .medium))
                    .foregroundStyle(ink)
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 8)
                if let sub = node.subtitle {
                    Text(sub)
                        .font(Theme.font(12))
                        .foregroundStyle(highlighted ? Theme.accentInk : subtitleColor(node))
                        .lineLimit(1)
                        .padding(.horizontal, 8)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background {
                // Tile color, then a full-tile image on top (if any), then the text.
                ZStack {
                    shape.fill(fill(node))
                    if !highlighted, let bg = node.background, let img = IconCache.image(for: bg) {
                        Image(nsImage: img).resizable().interpolation(.high).clipShape(shape)
                    }
                }
            }
            .overlay(shape.strokeBorder(Theme.accent, lineWidth: pressed || (current && !highlighted) ? 2 : 0))
            .overlay(alignment: .topTrailing) {
                if node.isFolder {
                    // The "folder" corner from the design.
                    FolderCorner()
                        .fill(highlighted ? Theme.accentInk : Theme.accent)
                        .frame(width: 10 * Theme.scale, height: 10 * Theme.scale)
                        .padding(12 * Theme.scale)
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if spinner {
                    ProgressView().controlSize(.small).tint(Theme.text).padding(10)
                }
            }
            .overlay { if hovered && !highlighted { shape.fill(Theme.accent.opacity(0.12)) } }
            .overlay { if error { shape.strokeBorder(Color(nsColor: NSColor(hex: "#FF5F57")!), lineWidth: 3) } }

        } else {
            shape.fill(emptyIsListGap ? Theme.tile.opacity(0.35) : Theme.empty)
        }
    }

    private func subtitleColor(_ node: Node) -> Color {
        if let c = NSColor(hex: node.subtitleColor) { return Color(nsColor: c) }
        return Theme.subtitle
    }

    private func fill(_ node: Node) -> Color {
        if highlighted { return Theme.accent }
        var base = Theme.tile
        if let t = node.tint, let c = NSColor(hex: t) { base = Color(nsColor: c) }
        return pressed ? base.opacity(0.8) : base
    }

    /// The outer corners of the grid are rounded more, as in the design.
    private var radii: RectangleCornerRadii {
        let big = Theme.cornerTileRadius, small = Theme.tileRadius
        return RectangleCornerRadii(
            topLeading: slot == 7 ? big : small,
            bottomLeading: slot == 1 ? big : small,
            bottomTrailing: slot == 3 ? big : small,
            topTrailing: slot == 9 ? big : small
        )
    }
}

/// The app's Dock badge at the top right corner of its icon, as in the Dock.
struct BadgeView: View {
    let label: String

    var body: some View {
        let s = Theme.scale
        Text(label)
            .font(Theme.font(11, .semibold))
            .foregroundStyle(.white)
            .lineLimit(1)
            .padding(.horizontal, 5 * s)
            .frame(minWidth: 18 * s, minHeight: 18 * s)
            .background(Capsule().fill(Color(nsColor: NSColor(hex: "#FF3B30")!)))
            .fixedSize()
        // The right end of the badge sits on the icon's corner; long labels grow to the left.
        .alignmentGuide(.trailing) { $0.width - $0.height / 2 - 3 * s }
        .alignmentGuide(.top) { $0.height / 2 - 3 * s }
    }
}

struct FolderCorner: Shape {
    func path(in r: CGRect) -> Path {
        Path { p in
            p.move(to: CGPoint(x: r.minX, y: r.minY))
            p.addLine(to: CGPoint(x: r.maxX, y: r.minY))
            p.addLine(to: CGPoint(x: r.maxX, y: r.maxY))
            p.closeSubpath()
        }
    }
}

struct IconView: View {
    let icon: IconSpec?
    /// Recolor the symbol (for a highlighted tile).
    var ink: Color?

    var body: some View {
        switch icon {
        case .symbol(let name, let color):
            Image(systemName: name)
                .font(.system(size: 30 * Theme.scale, weight: .regular))
                .foregroundStyle(ink ?? Color(nsColor: NSColor(hex: color) ?? Theme.symbol))
        case .text(let s, let color):
            Text(s)
                .font(Theme.font(30, .semibold))
                .foregroundStyle(ink ?? Color(nsColor: NSColor(hex: color) ?? NSColor(Theme.text)))
                .minimumScaleFactor(0.4)
                .lineLimit(1)
        case .file, .app, .image, .svg:
            if let image = IconCache.image(for: icon!) {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
            }
        case nil:
            EmptyView()
        }
    }
}

/// Icon images are created only for visible tiles and cached.
@MainActor
enum IconCache {
    private static var cache: [IconSpec: NSImage] = [:]

    static func image(for spec: IconSpec) -> NSImage? {
        if let img = cache[spec] { return img }
        let img: NSImage?
        switch spec {
        case .file(let path): img = NSWorkspace.shared.icon(forFile: path)
        case .app(let name): img = AppLocator.find(name).map { NSWorkspace.shared.icon(forFile: $0.path) }
        case .image(let path): img = NSImage(contentsOfFile: path)
        case .svg(let source): img = NSImage(data: Data(source.utf8))
        default: img = nil
        }
        if cache.count > 2000 { cache.removeAll() }
        if let img { cache[spec] = img }
        return img
    }
}

extension Optional where Wrapped == IconSpec {
    /// A text icon takes the full tile width, not a 40×40 square.
    var isText: Bool {
        if case .text? = self { return true }
        return false
    }
}
