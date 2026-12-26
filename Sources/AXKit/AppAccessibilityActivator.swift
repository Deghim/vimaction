// SPDX-License-Identifier: GPL-3.0-only

import ApplicationServices
import Foundation

/// Switches on the accessibility tree of applications that build it only on request.
///
/// One instance lives as long as one layer of labels.
public final class AccessibilityActivator: @unchecked Sendable {
    private let lock = NSLock()
    /// The applications this layer announced an assistive app to.
    private var enhanced: [AXElement] = []
    private var isClosed = false

    public init() {}

    private static let prepared = PreparedSet()

    /// Electron applications expose their web content only after this. Others ignore it.
    /// Asked once per process, so that it costs nothing on later activations.
    static func prepare(_ application: AXElement, pid: pid_t) {
        guard prepared.insert(pid) else { return }
        application.setBool(true, for: "AXManualAccessibility")
    }

    private final class PreparedSet: @unchecked Sendable {
        private let lock = NSLock()
        private var pids = Set<pid_t>()

        /// Returns true the first time a pid is seen.
        func insert(_ pid: pid_t) -> Bool {
            lock.lock()
            defer { lock.unlock() }
            return pids.insert(pid).inserted
        }
    }

    /// Announces an assistive app, for applications whose tree stays empty without one. Some
    /// window managers misplace windows in this state, so it is undone when the layer closes.
    func enhance(_ application: AXElement) {
        lock.lock()
        defer { lock.unlock() }
        let attribute = "AXEnhancedUserInterface"
        guard !isClosed, (try? application.value(of: attribute)) as? Bool != true else { return }
        if application.setBool(true, for: attribute) {
            enhanced.append(application)
        }
    }

    /// Puts back what `enhance` changed. Blocking; call it off the main thread.
    public func restore() {
        lock.lock()
        defer { lock.unlock() }
        isClosed = true
        enhanced.forEach { $0.setBool(false, for: "AXEnhancedUserInterface") }
        enhanced = []
    }
}
