import Foundation
import UserNotifications

/// System notifications for plugins (`sm.notify`).
/// In the built .app: UserNotifications (macOS asks for permission on the first notification);
/// without a bundle (`swift run`, --snapshot): via osascript.
@MainActor
enum Notifier {
    private static var authorized: Bool?
    /// --snapshot: print instead of showing.
    static var dryRun = false

    static func post(title: String, body: String) {
        if dryRun {
            print("dry-run: notification \"\(title)\": \(body)")
            return
        }
        guard Bundle.main.bundleIdentifier != nil, Bundle.main.bundlePath.hasSuffix(".app") else {
            fallback(title: title, body: body)
            return
        }
        let center = UNUserNotificationCenter.current()
        let send = {
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            content.sound = .default
            center.add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
        }
        if authorized == true {
            send()
            return
        }
        center.requestAuthorization(options: [.alert, .sound]) { ok, _ in
            Task { @MainActor in
                authorized = ok
                if ok { send() } else { fallback(title: title, body: body) }
            }
        }
    }

    private static func fallback(title: String, body: String) {
        func esc(_ s: String) -> String { s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        p.arguments = ["-e", "display notification \"\(esc(body))\" with title \"\(esc(title))\""]
        try? p.run()
    }
}
