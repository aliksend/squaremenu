import AppKit
import ApplicationServices
import Carbon.HIToolbox

/// Sending key presses (`sm.keys.send`). Needs Accessibility permission
/// (System Settings → Privacy & Security → Accessibility).
///
/// Sequence items:
///   "cmd+shift+4", "ctrl+c", "enter", "f5", "left"   — a shortcut (keys by physical
///                                                      US layout, like system shortcuts)
///   "play", "next", "prev", "volup", "voldown", "mute",
///   "brightness_up", "brightness_down"                — media keys
///   "text:Hello"                                       — type text (any characters)
///   "delay:200"                                        — pause, ms
enum KeySender {
    nonisolated(unsafe) static var dryRun = false

    enum Step {
        case combo(key: CGKeyCode, flags: CGEventFlags)
        case media(Int32)
        case text(String)
        case delay(TimeInterval)
    }

    static func trusted(prompt: Bool) -> Bool {
        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: prompt] as CFDictionary
        return AXIsProcessTrustedWithOptions(opts)
    }

    /// Parse a sequence (errors come before anything is sent).
    static func parse(_ items: [String]) throws -> [Step] {
        try items.map { raw in
            let item = raw.trimmingCharacters(in: .whitespaces)
            let lower = item.lowercased()
            if lower.hasPrefix("text:") { return .text(String(item.dropFirst(5))) }
            if lower.hasPrefix("delay:") || lower.hasPrefix("wait:") {
                guard let ms = Double(lower.split(separator: ":")[1]) else { throw ConfigError.message("keys: invalid delay \"\(item)\"") }
                return .delay(ms / 1000)
            }
            if let m = media[lower] { return .media(m) }
            var parts = lower.split(separator: "+").map(String.init)
            // "cmd++": plus as a key
            if lower.hasSuffix("++") { parts = parts.filter { !$0.isEmpty } + ["="] }
            guard let keyName = parts.last, let key = keys[keyName] else {
                throw ConfigError.message("keys: unknown key in \"\(item)\"")
            }
            var flags: CGEventFlags = []
            for m in parts.dropLast() {
                guard let f = modifiers[m] else { throw ConfigError.message("keys: unknown modifier \"\(m)\" in \"\(item)\"") }
                flags.insert(f)
            }
            return .combo(key: CGKeyCode(key), flags: flags)
        }
    }

    /// Send (blocks the thread during pauses; call in the background).
    static func send(_ items: [String]) throws {
        let steps = try parse(items)
        if dryRun {
            print("dry-run: keys \(items)")
            return
        }
        guard trusted(prompt: true) else {
            throw ConfigError.message("Accessibility permission required: System Settings → Privacy & Security → Accessibility → SquareMenu")
        }
        let src = CGEventSource(stateID: .hidSystemState)
        for step in steps {
            switch step {
            case .combo(let key, let flags):
                let down = CGEvent(keyboardEventSource: src, virtualKey: key, keyDown: true)
                let up = CGEvent(keyboardEventSource: src, virtualKey: key, keyDown: false)
                down?.flags = flags
                up?.flags = flags
                down?.post(tap: .cghidEventTap)
                up?.post(tap: .cghidEventTap)
                Thread.sleep(forTimeInterval: 0.01)
            case .media(let code):
                postMedia(code, down: true)
                postMedia(code, down: false)
            case .text(let s):
                // In chunks: apps sometimes truncate a long string in a single event.
                var chunk: [UniChar] = []
                for u in s.utf16 {
                    chunk.append(u)
                    if chunk.count == 16 { typeChunk(chunk, src); chunk.removeAll() }
                }
                if !chunk.isEmpty { typeChunk(chunk, src) }
            case .delay(let t):
                Thread.sleep(forTimeInterval: t)
            }
        }
    }

    private static func typeChunk(_ chars: [UniChar], _ src: CGEventSource?) {
        for down in [true, false] {
            let e = CGEvent(keyboardEventSource: src, virtualKey: 0, keyDown: down)
            e?.keyboardSetUnicodeString(stringLength: chars.count, unicodeString: chars)
            e?.post(tap: .cghidEventTap)
        }
        Thread.sleep(forTimeInterval: 0.01)
    }

    /// Media keys are NX_SYSDEFINED system events (subtype 8).
    private static func postMedia(_ code: Int32, down: Bool) {
        let flags = NSEvent.ModifierFlags(rawValue: down ? 0xA00 : 0xB00)
        let data1 = Int((code << 16) | ((down ? 0xA : 0xB) << 8))
        let e = NSEvent.otherEvent(with: .systemDefined, location: .zero, modifierFlags: flags, timestamp: 0,
                                   windowNumber: 0, context: nil, subtype: 8, data1: data1, data2: -1)
        e?.cgEvent?.post(tap: .cghidEventTap)
    }

    static let media: [String: Int32] = [
        "play": 16, "playpause": 16, "next": 17, "prev": 18, "previous": 18,
        "volup": 0, "volumeup": 0, "voldown": 1, "volumedown": 1, "mute": 7,
        "brightness_up": 2, "brightness_down": 3,
    ]

    static let modifiers: [String: CGEventFlags] = [
        "cmd": .maskCommand, "command": .maskCommand,
        "ctrl": .maskControl, "control": .maskControl,
        "alt": .maskAlternate, "option": .maskAlternate, "opt": .maskAlternate,
        "shift": .maskShift, "fn": .maskSecondaryFn,
    ]

    static let keys: [String: Int] = {
        var k: [String: Int] = [
            "a": kVK_ANSI_A, "b": kVK_ANSI_B, "c": kVK_ANSI_C, "d": kVK_ANSI_D, "e": kVK_ANSI_E, "f": kVK_ANSI_F,
            "g": kVK_ANSI_G, "h": kVK_ANSI_H, "i": kVK_ANSI_I, "j": kVK_ANSI_J, "k": kVK_ANSI_K, "l": kVK_ANSI_L,
            "m": kVK_ANSI_M, "n": kVK_ANSI_N, "o": kVK_ANSI_O, "p": kVK_ANSI_P, "q": kVK_ANSI_Q, "r": kVK_ANSI_R,
            "s": kVK_ANSI_S, "t": kVK_ANSI_T, "u": kVK_ANSI_U, "v": kVK_ANSI_V, "w": kVK_ANSI_W, "x": kVK_ANSI_X,
            "y": kVK_ANSI_Y, "z": kVK_ANSI_Z,
            "0": kVK_ANSI_0, "1": kVK_ANSI_1, "2": kVK_ANSI_2, "3": kVK_ANSI_3, "4": kVK_ANSI_4,
            "5": kVK_ANSI_5, "6": kVK_ANSI_6, "7": kVK_ANSI_7, "8": kVK_ANSI_8, "9": kVK_ANSI_9,
            "-": kVK_ANSI_Minus, "=": kVK_ANSI_Equal, "[": kVK_ANSI_LeftBracket, "]": kVK_ANSI_RightBracket,
            ";": kVK_ANSI_Semicolon, "'": kVK_ANSI_Quote, ",": kVK_ANSI_Comma, ".": kVK_ANSI_Period,
            "/": kVK_ANSI_Slash, "\\": kVK_ANSI_Backslash, "`": kVK_ANSI_Grave,
            "enter": kVK_Return, "return": kVK_Return, "tab": kVK_Tab, "space": kVK_Space,
            "esc": kVK_Escape, "escape": kVK_Escape, "backspace": kVK_Delete, "delete": kVK_ForwardDelete,
            "left": kVK_LeftArrow, "right": kVK_RightArrow, "up": kVK_UpArrow, "down": kVK_DownArrow,
            "home": kVK_Home, "end": kVK_End, "pageup": kVK_PageUp, "pagedown": kVK_PageDown,
        ]
        let f = [kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10,
                 kVK_F11, kVK_F12, kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20]
        for (i, code) in f.enumerated() { k["f\(i + 1)"] = code }
        return k
    }()
}
