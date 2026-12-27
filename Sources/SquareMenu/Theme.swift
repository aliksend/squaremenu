import SwiftUI

/// Menu appearance: colors and sizes. Set in the config with the `theme` key:
///   "theme": "light"                                  — a preset
///   "theme": { "preset": "graphite", "accent": "#FF8F80", "size": 540 } — a preset + custom values
struct ThemeSpec {
    var frame = "#CFCFDB"        // background around the tiles
    var tile = "#221D55"         // tile
    var empty = "#E4E4EC"        // empty cell
    var accent = "#B8A6F7"       // accent: folder corner, press border, highlight in the miniature
    var accentInk = "#1A1640"    // text on the accent highlight
    var text = "#FFFFFF"         // tile title
    var subtitle = "#A9A3D6"     // second line
    var symbol = "#B8A6F7"       // default SF Symbol color
    var size: Double = 480       // menu side, pt
    var gap: Double = 6          // space between tiles
    var radius: Double = 22      // menu corner radius
    var tileRadius: Double = 6   // tile corner radius
    var cornerRadius: Double = 14 // outer corner radius of the corner tiles
    var font: String?            // font family (system by default)
    var shadow = true            // shadow under the menu

    static let presets: [String: [String: Any]] = [
        // The theme from the design.
        "indigo": [:],
        "light": [
            "frame": "#E4E4EA", "tile": "#FFFFFF", "empty": "#F2F2F5", "accent": "#5B4BB8", "accentInk": "#FFFFFF",
            "text": "#1C1B29", "subtitle": "#6B6880", "symbol": "#5B4BB8",
        ],
        "graphite": [
            "frame": "#1C1C1E", "tile": "#2C2C2E", "empty": "#242426", "accent": "#0A84FF", "accentInk": "#FFFFFF",
            "text": "#F2F2F7", "subtitle": "#98989F", "symbol": "#64D2FF",
        ],
        "nord": [
            "frame": "#2E3440", "tile": "#3B4252", "empty": "#353B48", "accent": "#88C0D0", "accentInk": "#2E3440",
            "text": "#ECEFF4", "subtitle": "#A3ACBC", "symbol": "#88C0D0",
        ],
        "solarized": [
            "frame": "#EEE8D5", "tile": "#FDF6E3", "empty": "#F5EFDC", "accent": "#268BD2", "accentInk": "#FDF6E3",
            "text": "#073642", "subtitle": "#657B83", "symbol": "#268BD2",
        ],
    ]

    static let colorKeys = ["frame", "tile", "empty", "accent", "accentInk", "text", "subtitle", "symbol"]
    static let numberKeys = ["size", "gap", "radius", "tileRadius", "cornerRadius"]

    /// Parse the `theme` value from the config.
    static func parse(_ raw: Any?) throws -> ThemeSpec {
        var overrides: [String: Any] = [:]
        var presetName = "indigo"
        switch raw {
        case nil: break
        case let s as String: presetName = s
        case let d as [String: Any]:
            presetName = d["preset"] as? String ?? "indigo"
            overrides = d
        default: throw ConfigError.message("theme: a string (theme name) or an object")
        }
        guard let preset = presets[presetName] else {
            throw ConfigError.message("theme: no theme \"\(presetName)\" (available: \(presets.keys.sorted().joined(separator: ", ")))")
        }
        var t = ThemeSpec()
        for (k, v) in preset.merging(overrides, uniquingKeysWith: { _, o in o }) {
            if k == "preset" { continue }
            if colorKeys.contains(k) {
                guard let s = v as? String, NSColor(hex: s) != nil else { throw ConfigError.message("theme.\(k): color #RRGGBB") }
                t.setColor(k, s)
            } else if numberKeys.contains(k) {
                guard let n = (v as? NSNumber)?.doubleValue, n >= 0 else { throw ConfigError.message("theme.\(k): number") }
                t.setNumber(k, n)
            } else if k == "font" {
                t.font = v as? String
            } else if k == "shadow" {
                t.shadow = v as? Bool ?? true
            } else {
                throw ConfigError.message("theme: unknown key \"\(k)\"")
            }
        }
        guard (240...1200).contains(t.size) else { throw ConfigError.message("theme.size: from 240 to 1200") }
        return t
    }

    private mutating func setColor(_ k: String, _ v: String) {
        switch k {
        case "frame": frame = v
        case "tile": tile = v
        case "empty": empty = v
        case "accent": accent = v
        case "accentInk": accentInk = v
        case "text": text = v
        case "subtitle": subtitle = v
        case "symbol": symbol = v
        default: break
        }
    }

    private mutating func setNumber(_ k: String, _ v: Double) {
        switch k {
        case "size": size = v
        case "gap": gap = v
        case "radius": radius = v
        case "tileRadius": tileRadius = v
        case "cornerRadius": cornerRadius = v
        default: break
        }
    }
}

/// The current theme for drawing. Changes when the config is loaded.
@MainActor
enum Theme {
    static var spec = ThemeSpec()

    private static func c(_ hex: String) -> Color { Color(nsColor: NSColor(hex: hex) ?? .magenta) }

    static var size: CGFloat { spec.size }
    static var gap: CGFloat { spec.gap }
    static var cell: CGFloat { (size - gap * 4) / 3 }
    static var outerRadius: CGFloat { spec.radius }
    static var cornerTileRadius: CGFloat { spec.cornerRadius }
    static var tileRadius: CGFloat { spec.tileRadius }
    /// Margin above and below the menu, where the edge of the next list tile peeks out.
    static var peek: CGFloat { 30 * scale }
    /// Window height: the menu + margins for the peeking tiles.
    static var windowHeight: CGFloat { size + peek * 2 }
    /// Text and icon sizes grow with the menu.
    static var scale: CGFloat { size / 480 }

    static let background = Color(nsColor: NSColor(hex: "#EFEFF3")!)
    static var frame: Color { c(spec.frame) }
    static var tile: Color { c(spec.tile) }
    static var empty: Color { c(spec.empty) }
    static var accent: Color { c(spec.accent) }
    static var accentInk: Color { c(spec.accentInk) }
    static var text: Color { c(spec.text) }
    static var subtitle: Color { c(spec.subtitle) }
    static var symbol: NSColor { NSColor(hex: spec.symbol) ?? .white }

    static func font(_ points: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        let s = points * scale
        if let name = spec.font { return .custom(name, size: s).weight(weight) }
        return .system(size: s, weight: weight)
    }
}
