import AppKit
import SwiftUI

/// Renders the menu from the current config to PNG: checks layout and navigation without a window.
///   SquareMenu --snapshot out.png [--keys "4 + +"]
/// --keys: presses separated by spaces: 0–9, ".", "+", "-", "w500" (500 ms pause).
/// Actions are printed instead of run.
@MainActor
enum Snapshot {
    static func run(to path: String, keys: [String]) async {
        let menu = MenuController()
        menu.dryRun = true
        Notifier.dryRun = true
        KeySender.dryRun = true
        ActionRunner.dryRun = true
        AXMenu.dryRun = true
        AppActivator.dryRun = true
        var problems: [String] = []
        do {
            let config = try ConfigLoader.load()
            problems = PluginHost.shared.reload(settings: config.plugins) + config.warnings
            Theme.spec = config.theme
            Resolver.appsConfig = config.apps
            Badges.enabled = config.badges
            Badges.perApp = config.appBadges
            let (root, rootProblems) = await Resolver.root(config.root)
            menu.root = root
            problems += rootProblems + (await Resolver.appListConflicts())
        } catch {
            fail(error.localizedDescription)
        }
        for p in problems { warn(p) }
        menu.reset()

        let codes: [String: Int] = [
            ".": Keypad.decimal, "+": Keypad.plus, "-": Keypad.minus,
        ].merging(Keypad.digits.map { (String($0.value), $0.key) }, uniquingKeysWith: { a, _ in a })
        for k in keys {
            // "w500": wait 500 ms (for live tiles).
            if k.hasPrefix("w"), let ms = UInt64(k.dropFirst()) {
                try? await Task.sleep(nanoseconds: ms * 1_000_000)
                continue
            }
            // "h7": mouse cursor over slot 7; "c7": click on slot 7.
            if k.hasPrefix("h"), let slot = Int(k.dropFirst()) {
                menu.model.hovered = slot
                continue
            }
            if k.hasPrefix("c"), let slot = Int(k.dropFirst()) {
                menu.model.onTap?(slot)
                await menu.settle()
                continue
            }
            guard let code = codes[k] else { fail("unknown key \"\(k)\"") }
            menu.handleKey(code: code)
            await menu.settle()
        }
        await Badges.shared.refresh(menu.visibleNodes())
        let levels = menu.model.levels.map(\.title).joined(separator: " › ")
        print("levels: \(levels)")

        let view = MenuView(model: menu.model).padding(40).background(Theme.background)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        guard let cg = renderer.cgImage,
              let png = NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:]) else {
            fail("failed to render")
        }
        do { try png.write(to: URL(fileURLWithPath: path)) } catch { fail(error.localizedDescription) }
    }

    private static func warn(_ s: String) {
        FileHandle.standardError.write(Data("warning: \(s)\n".utf8))
    }

    private static func fail(_ s: String) -> Never {
        FileHandle.standardError.write(Data("error: \(s)\n".utf8))
        exit(1)
    }
}
