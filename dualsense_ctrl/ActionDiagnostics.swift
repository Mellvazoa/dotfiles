import Foundation

/// Shared by main-thread input synthesis and the serial subprocess queue.
final class ActionDiagnostics {
    private let lock = NSLock()
    private var value = "none"

    var lastAction: String {
        lock.lock()
        defer { lock.unlock() }
        return value
    }

    func record(_ action: String) {
        lock.lock()
        value = action
        lock.unlock()
    }
}
