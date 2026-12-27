import Foundation

/// A tile the plugin hasn't returned yet: a spinner is drawn instead, and when the answer arrives
/// the menu controller replaces it (`MenuController.resolvePending`). This way a slow plugin
/// doesn't delay opening the menu.
final class PendingTile: @unchecked Sendable {
    let task: Task<Node, Error>
    init(_ task: Task<Node, Error>) { self.task = task }
}

enum Pending {
    /// How long to wait for the plugin before drawing a spinner.
    static let deadline: TimeInterval = 0.25

    /// Wait for the task, but no longer than `seconds`. nil: didn't make it (the task keeps running).
    static func value<T: Sendable>(of task: Task<T, Error>, within seconds: TimeInterval) async -> Result<T, Error>? {
        await withCheckedContinuation { (cont: CheckedContinuation<Result<T, Error>?, Never>) in
            let once = ResumeOnce(cont)
            Task { once.resume(await task.result) }
            Task {
                try? await Task.sleep(nanoseconds: UInt64(max(0, seconds) * 1_000_000_000))
                once.resume(nil)
            }
        }
    }

    /// Create tiles in parallel. What doesn't make the deadline becomes a placeholder with a spinner.
    /// `make` creates the i-th tile; `slot(i)` is its slot (for the placeholder); errors go to `onError`.
    static func resolve(count: Int, slot: (Int) -> Int?, make: @escaping @Sendable (Int) async throws -> Node,
                        onError: (Int, Error) -> Void) async -> [Node] {
        let tasks = (0..<count).map { i in Task { try await make(i) } }
        let start = Date()
        var out: [Node] = []
        for (i, t) in tasks.enumerated() {
            let left = deadline - Date().timeIntervalSince(start)
            switch await value(of: t, within: left) {
            case .success(let n)?:
                out.append(n)
            case .failure(let e)?:
                onError(i, e)
            case nil:
                var placeholder = Node(title: "", icon: nil, kind: .action(.plugin(name: "", data: nil)), slot: slot(i))
                placeholder.pending = PendingTile(t)
                out.append(placeholder)
            }
        }
        return out
    }
}

/// Wrapper for passing JSON values (Any) into concurrent tasks.
struct SendableBox: @unchecked Sendable {
    let value: Any
    init(_ value: Any) { self.value = value }
}

/// A continuation that resumes once (whichever comes first: the answer or the timeout).
final class ResumeOnce<T>: @unchecked Sendable {
    private var cont: CheckedContinuation<T, Never>?
    private let lock = NSLock()
    init(_ c: CheckedContinuation<T, Never>) { cont = c }
    func resume(_ value: T) {
        lock.lock()
        let c = cont
        cont = nil
        lock.unlock()
        c?.resume(returning: value)
    }
}
