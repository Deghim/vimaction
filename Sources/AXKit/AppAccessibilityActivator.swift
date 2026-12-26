// SPDX-License-Identifier: GPL-3.0-only

import ApplicationServices
import Foundation

/// Switches on the accessibility tree of applications that build it only on request.
public enum AccessibilityActivator {
    private static let state = State()

    /// Electron applications expose their web content only after this. Others ignore it.
    /// Asked once per process, so that it costs nothing on later activations.
    static func prepare(_ application: AXElement, pid: pid_t) {
        guard state.markPrepared(pid) else { return }
        application.setBool(true, for: "AXManualAccessibility")
    }

    /// Announces an assistive app, for applications whose tree stays empty without one. It stays
    /// on until that application or this one quits, as the tree takes a while to be built.
    static func enhance(_ application: AXElement, pid: pid_t) {
        let attribute = "AXEnhancedUserInterface"
        guard (try? application.value(of: attribute)) as? Bool != true else { return }
        if application.setBool(true, for: attribute) {
            state.enhanced(application, pid: pid)
        }
    }

    /// Whether `enhance` switched the application on at or after `instant`.
    public static func isActivating(pid: pid_t, since instant: ContinuousClock.Instant) -> Bool {
        state.enhancedAt(pid).map { $0 >= instant } ?? false
    }

    /// Drops what is known about an application that quit, as its number can be reused.
    public static func forget(pid: pid_t) {
        state.forget(pid)
    }

    /// Puts back what `enhance` changed, when this application quits.
    public static func restoreAll() {
        for application in state.takeEnhanced() {
            application.setBool(false, for: "AXEnhancedUserInterface")
        }
    }

    private final class State: @unchecked Sendable {
        private let lock = NSLock()
        private var prepared = Set<pid_t>()
        private var applications: [pid_t: (element: AXElement, at: ContinuousClock.Instant)] = [:]

        /// Returns true the first time a pid is seen.
        func markPrepared(_ pid: pid_t) -> Bool {
            lock.lock()
            defer { lock.unlock() }
            return prepared.insert(pid).inserted
        }

        func enhanced(_ element: AXElement, pid: pid_t) {
            lock.lock()
            defer { lock.unlock() }
            applications[pid] = (element, .now)
        }

        func enhancedAt(_ pid: pid_t) -> ContinuousClock.Instant? {
            lock.lock()
            defer { lock.unlock() }
            return applications[pid]?.at
        }

        func forget(_ pid: pid_t) {
            lock.lock()
            defer { lock.unlock() }
            prepared.remove(pid)
            applications[pid] = nil
        }

        func takeEnhanced() -> [AXElement] {
            lock.lock()
            defer { lock.unlock() }
            let elements = applications.values.map(\.element)
            applications = [:]
            return elements
        }
    }
}
