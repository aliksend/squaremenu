import AppKit

/// Menu bar icon (template: macOS tints it for the light/dark theme).
///
/// Custom image: ~/.config/squaremenu/menubar.{svg,pdf,png} or Resources/menubar.* in the bundle;
/// black on transparent, square; drawn 18 pt high.
enum MenuBarIcon {
    static let size: CGFloat = 18

    static func make() -> NSImage {
        let img = custom() ?? drawn()
        img.size = NSSize(width: size * img.size.width / max(img.size.height, 1), height: size)
        img.isTemplate = true
        return img
    }

    private static func custom() -> NSImage? {
        var dirs = [ConfigLoader.directory]
        if let res = Bundle.main.resourceURL { dirs.append(res) }
        for dir in dirs {
            for ext in ["svg", "pdf", "png"] {
                let url = dir.appendingPathComponent("menubar.\(ext)")
                if FileManager.default.fileExists(atPath: url.path), let img = NSImage(contentsOf: url) { return img }
            }
        }
        return nil
    }

    /// A 3×3 grid of rounded squares, the center outlined ("you are here"), like the menu itself.
    private static func drawn() -> NSImage {
        NSImage(size: NSSize(width: size, height: size), flipped: false) { _ in
            let gap = size * 0.1, cell = (size - gap * 2) / 3, radius = cell * 0.28
            NSColor.black.setFill()
            NSColor.black.setStroke()
            for row in 0..<3 {
                for col in 0..<3 where !(row == 1 && col == 1) {
                    let r = NSRect(x: CGFloat(col) * (cell + gap), y: CGFloat(row) * (cell + gap), width: cell, height: cell)
                    NSBezierPath(roundedRect: r, xRadius: radius, yRadius: radius).fill()
                }
            }
            let c = NSRect(x: cell + gap, y: cell + gap, width: cell, height: cell).insetBy(dx: size * 0.04, dy: size * 0.04)
            let p = NSBezierPath(roundedRect: c, xRadius: radius, yRadius: radius)
            p.lineWidth = size * 0.07
            p.stroke()
            return true
        }
    }
}
