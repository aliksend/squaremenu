import Carbon.HIToolbox

/// Global hotkeys via Carbon `RegisterEventHotKey`.
/// Work without Accessibility permission. The press is intercepted: other apps don't receive it.
@MainActor
final class HotKeys {
    static let shared = HotKeys()

    private var refs: [EventHotKeyRef] = []
    private var handlers: [UInt32: () -> Void] = [:]
    private var nextID: UInt32 = 1
    private var handlerInstalled = false

    /// Signature of our hotkeys ('SQMN').
    private let signature: OSType = 0x5351_4D4E

    func register(keyCode: Int, modifiers: UInt32, handler: @escaping () -> Void) -> Bool {
        installHandlerIfNeeded()
        let id = nextID
        nextID += 1
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(
            UInt32(keyCode), modifiers,
            EventHotKeyID(signature: signature, id: id),
            GetApplicationEventTarget(), 0, &ref
        )
        guard status == noErr, let ref else { return false }
        refs.append(ref)
        handlers[id] = handler
        return true
    }

    func unregisterAll() {
        for r in refs { UnregisterEventHotKey(r) }
        refs.removeAll()
        handlers.removeAll()
    }

    fileprivate func fire(id: UInt32) {
        handlers[id]?()
    }

    private func installHandlerIfNeeded() {
        guard !handlerInstalled else { return }
        handlerInstalled = true
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ -> OSStatus in
            var hk = EventHotKeyID()
            let err = GetEventParameter(
                event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                nil, MemoryLayout<EventHotKeyID>.size, nil, &hk
            )
            guard err == noErr else { return err }
            let id = hk.id
            MainActor.assumeIsolated { HotKeys.shared.fire(id: id) }
            return noErr
        }, 1, &spec, nil, nil)
    }

    /// Modifier names from the config → Carbon mask.
    static func carbonModifiers(_ names: [String]) -> UInt32 {
        var m: UInt32 = 0
        for n in names {
            switch n {
            case "ctrl": m |= UInt32(controlKey)
            case "alt": m |= UInt32(optionKey)
            case "cmd": m |= UInt32(cmdKey)
            case "shift": m |= UInt32(shiftKey)
            default: break
            }
        }
        return m
    }
}

/// Numpad key codes (macOS virtual codes differ from the top-row digits).
enum Keypad {
    static let digits: [Int: Int] = [
        kVK_ANSI_Keypad0: 0, kVK_ANSI_Keypad1: 1, kVK_ANSI_Keypad2: 2, kVK_ANSI_Keypad3: 3,
        kVK_ANSI_Keypad4: 4, kVK_ANSI_Keypad5: 5, kVK_ANSI_Keypad6: 6, kVK_ANSI_Keypad7: 7,
        kVK_ANSI_Keypad8: 8, kVK_ANSI_Keypad9: 9,
    ]
    static let topRowDigits: [Int: Int] = [
        kVK_ANSI_0: 0, kVK_ANSI_1: 1, kVK_ANSI_2: 2, kVK_ANSI_3: 3, kVK_ANSI_4: 4,
        kVK_ANSI_5: 5, kVK_ANSI_6: 6, kVK_ANSI_7: 7, kVK_ANSI_8: 8, kVK_ANSI_9: 9,
    ]
    static let decimal = kVK_ANSI_KeypadDecimal
    static let plus = kVK_ANSI_KeypadPlus
    static let minus = kVK_ANSI_KeypadMinus
    /// The "=/+" key of the top row.
    static let topRowPlus = kVK_ANSI_Equal
    static let topRowMinus = kVK_ANSI_Minus
    static let escape = kVK_Escape
}
