// SPDX-License-Identifier: GPL-3.0-only

import Foundation

/// Tells a blocking read that nobody wants its result any more.
public final class CancelFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false

    public init() {}

    public var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }

    public func cancel() {
        lock.lock()
        defer { lock.unlock() }
        cancelled = true
    }
}

/// Accessibility requests block their thread, so they run here and not on Swift's small
/// cooperative pool, where a slow application would hold up everything else.
public enum Blocking {
    public static let queue = DispatchQueue(label: "io.github.deghim.vimaction.blocking", qos: .userInteractive, attributes: .concurrent)

    /// Runs blocking work off the cooperative pool and waits for it.
    public static func run<Value: Sendable>(_ work: @escaping @Sendable () -> Value) async -> Value {
        await withCheckedContinuation { continuation in
            queue.async { continuation.resume(returning: work()) }
        }
    }
}
