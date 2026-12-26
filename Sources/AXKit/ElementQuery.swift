// SPDX-License-Identifier: GPL-3.0-only

import AppKit
import ApplicationServices
import VimactionCore
import os

/// An element and, when it came from accessibility, the handle that can act on it.
public struct FoundElement: Sendable {
    public let snapshot: ElementSnapshot
    public let handle: AXElement?

    public init(snapshot: ElementSnapshot, handle: AXElement? = nil) {
        self.snapshot = snapshot
        self.handle = handle
    }
}

public protocol ElementQuerying: Sendable {
    /// Collects every element that should get a label.
    /// - Parameters:
    ///   - pid: the frontmost application.
    ///   - otherPIDs: every other running application, searched for menu bar extras.
    func hintableElements(pid: pid_t, otherPIDs: [pid_t]) async throws -> [FoundElement]
}

public struct AXElementQuery: ElementQuerying {
    /// The most nodes one activation may visit.
    public var nodeBudget = 5000
    /// How long requests to the frontmost application may block, in seconds.
    public var messagingTimeout: Float = 0.25
    /// How long the very first activation waits for the menu bar extras of other applications.
    public var extrasDeadline: Duration = .milliseconds(150)
    /// Whether the icons in the Dock get labels too.
    public var includesDock = true

    private let activator: AccessibilityActivator

    public init(activator: AccessibilityActivator) {
        self.activator = activator
    }

    public func hintableElements(pid: pid_t, otherPIDs: [pid_t]) async throws -> [FoundElement] {
        let start = ContinuousClock.now

        // Asking every process for its extras takes longer than an activation may. The result of
        // the previous scan is used right away, and a new scan refreshes it for next time.
        var extras = Self.extrasCache.value
        let pids = [pid] + otherPIDs
        Self.extrasCache.refreshIfIdle { Self.timed("extrasScan") { Self.menuBarExtras(pids: pids) } }

        let application = AXElement.application(pid: pid)
        application.setMessagingTimeout(seconds: messagingTimeout)
        AccessibilityActivator.prepare(application, pid: pid)

        var elements = try Self.timed("popUpMenu") { try Self.openMenuItems() }
        elements += Self.timed("menuBar") { Self.menuBarItems(of: application) }
        let focusedStarted = ContinuousClock.now
        let focused = try await focusedWindow(of: application)
        let focusedElapsed = (ContinuousClock.now - focusedStarted).description
        Self.latency.notice("focusedWindow: \(focused.count) elements in \(focusedElapsed, privacy: .public)")
        elements += focused
        elements += try Self.timed("notifications") { try Self.notificationElements() }
        if includesDock {
            elements += Self.timed("dock") { Self.dockItems() }
        }

        // Only the first activation has nothing cached and waits, up to the deadline.
        let waitStarted = ContinuousClock.now
        while extras == nil, ContinuousClock.now - start < extrasDeadline {
            try await Task.sleep(for: .milliseconds(10))
            extras = Self.extrasCache.value
        }
        let waited = (ContinuousClock.now - waitStarted).description
        Self.latency.notice("extras: \(extras?.count ?? 0) elements, waited \(waited, privacy: .public)")
        elements += extras ?? []
        return elements
    }

    private func focusedWindow(of application: AXElement) async throws -> [FoundElement] {
        guard let window = try? application.focusedWindow() else { return [] }
        var found = try Self.elements(below: window, budget: nodeBudget, source: .window)
        guard found.isEmpty else { return found }
        // The tree stayed empty: ask for it as an assistive app would, and give it a moment.
        try Task.checkCancellation()
        activator.enhance(application)
        for _ in 0..<5 where found.isEmpty {
            try await Task.sleep(for: .milliseconds(20))
            found = try Self.elements(below: window, budget: nodeBudget, source: .window)
        }
        return found
    }

    private static func elements(below root: AXElement, budget: Int, source: ElementSource) throws -> [FoundElement] {
        let traversal = TreeTraversal(budget: budget)
        guard let index = try traversal.visit(root, clip: nil) else { return [] }
        return traversal.found(root: index, source: source)
    }

    // MARK: Pop-up and context menus

    /// The items of the menus that are open, whichever application they belong to.
    private static func openMenuItems() throws -> [FoundElement] {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
        let level = Int(CGWindowLevelForKey(.popUpMenuWindow))
        let ownPID = ProcessInfo.processInfo.processIdentifier
        var result: [FoundElement] = []
        for entry in list {
            guard (entry[kCGWindowLayer as String] as? NSNumber)?.intValue == level,
                let pid = (entry[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value, pid != ownPID,
                let bounds = entry[kCGWindowBounds as String] as? NSDictionary,
                let frame = CGRect(dictionaryRepresentation: bounds)
            else { continue }
            let application = AXElement.application(pid: pid)
            application.setMessagingTimeout(seconds: 0.1)
            // The menu is found by what lies in the middle of its window.
            var hit: AXUIElement?
            guard AXUIElementCopyElementAtPosition(application.raw, Float(frame.midX), Float(frame.midY), &hit) == .success,
                let hit
            else { continue }
            var element = AXElement(hit)
            for _ in 0..<5 {
                if (try? element.role()) == "AXMenu" {
                    result += try elements(below: element, budget: 500, source: .menu)
                    break
                }
                guard let parent = try? element.element(of: kAXParentAttribute) else { break }
                element = parent
            }
        }
        return result
    }

    // MARK: Menu bar

    private static let latency = Logger(subsystem: "io.github.deghim.vimaction", category: "latency")

    /// Logs how long one source took and how many elements it gave.
    private static func timed(_ source: String, _ work: () throws -> [FoundElement]) rethrows -> [FoundElement] {
        let started = ContinuousClock.now
        let found = try work()
        let elapsed = (ContinuousClock.now - started).description
        latency.notice("\(source, privacy: .public): \(found.count) elements in \(elapsed, privacy: .public)")
        return found
    }

    private static let extrasCache = RefreshingCache<[FoundElement]>()

    private static func menuBarItems(of application: AXElement) -> [FoundElement] {
        guard let menuBar = try? application.element(of: kAXMenuBarAttribute) else { return [] }
        return children(of: menuBar, source: .menuBar)
    }

    private static func menuBarExtras(pids: [pid_t]) -> [FoundElement] {
        var result: [FoundElement] = []
        for pid in pids {
            let application = AXElement.application(pid: pid)
            // Most applications have no extras; an unresponsive one must not hold up the rest.
            application.setMessagingTimeout(seconds: 0.05)
            guard let extras = try? application.element(of: "AXExtrasMenuBar") else { continue }
            result.append(contentsOf: children(of: extras, source: .menuBarExtra))
        }
        return result
    }

    private static func children(of element: AXElement, source: ElementSource) -> [FoundElement] {
        let items = AXDecode.elements(try? element.value(of: kAXChildrenAttribute))
        return items.compactMap { item in
            let values = item.values(of: [
                kAXRoleAttribute, kAXPositionAttribute, kAXSizeAttribute,
                kAXTitleAttribute, kAXDescriptionAttribute,
            ])
            guard let role = values[0] as? String,
                let frame = AXDecode.frame(position: values[1], size: values[2]),
                frame.width > 0, frame.height > 0
            else { return nil }
            let snapshot = ElementSnapshot(role: role, frame: frame, searchText: AXDecode.searchText([values[3], values[4]]), source: source)
            return FoundElement(snapshot: snapshot, handle: item)
        }
    }

    // MARK: Dock

    /// The icons in the Dock, while it is showing.
    private static func dockItems() -> [FoundElement] {
        guard let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first else { return [] }
        let application = AXElement.application(pid: dock.processIdentifier)
        application.setMessagingTimeout(seconds: 0.1)
        let displays = activeDisplayBounds()

        var result: [FoundElement] = []
        for list in AXDecode.elements(try? application.value(of: kAXChildrenAttribute)) {
            guard (try? list.role()) == "AXList" else { continue }
            for item in AXDecode.elements(try? list.value(of: kAXChildrenAttribute)) {
                let values = item.values(of: [
                    kAXRoleAttribute, kAXSubroleAttribute, kAXPositionAttribute, kAXSizeAttribute, kAXTitleAttribute,
                ])
                guard let role = values[0] as? String, role == "AXDockItem",
                    values[1] as? String != "AXSeparatorDockItem",
                    let frame = AXDecode.frame(position: values[2], size: values[3]),
                    // A hidden Dock keeps its items, parked beyond the edge of the screen.
                    ScreenGeometry.isOnScreen(frame, displays: displays)
                else { continue }
                let snapshot = ElementSnapshot(
                    role: role, frame: frame, actions: [kAXPressAction], searchText: AXDecode.searchText([values[4]]), source: .dock)
                result.append(FoundElement(snapshot: snapshot, handle: item))
            }
        }
        return result
    }

    // MARK: Notification Center

    /// The buttons of notifications that are currently on screen.
    private static func notificationElements() throws -> [FoundElement] {
        guard
            let center =
                NSRunningApplication
                .runningApplications(withBundleIdentifier: "com.apple.notificationcenterui").first
        else { return [] }
        let application = AXElement.application(pid: center.processIdentifier)
        application.setMessagingTimeout(seconds: 0.1)

        let displays = activeDisplayBounds()
        var result: [FoundElement] = []
        for window in AXDecode.elements(try? application.value(of: kAXWindowsAttribute)) {
            // The process keeps windows parked off screen while nothing is shown.
            result += try elements(below: window, budget: 300, source: .notification).filter { element in
                displays.contains { $0.intersects(element.snapshot.clippedFrame) }
            }
        }
        return result
    }

    /// Frame of the focused window of an application, in accessibility coordinates.
    public static func focusedWindowFrame(pid: pid_t) -> CGRect? {
        let application = AXElement.application(pid: pid)
        application.setMessagingTimeout(seconds: 0.25)
        guard let window = try? application.focusedWindow() else { return nil }
        let values = window.values(of: [kAXPositionAttribute, kAXSizeAttribute])
        return AXDecode.frame(position: values[0], size: values[1])
    }

    /// Bounds of the active displays, in the coordinates accessibility uses.
    public static func activeDisplayBounds() -> [CGRect] {
        var count: UInt32 = 0
        CGGetActiveDisplayList(0, nil, &count)
        var displays = [CGDirectDisplayID](repeating: 0, count: Int(count))
        CGGetActiveDisplayList(count, &displays, &count)
        return displays.prefix(Int(count)).map(CGDisplayBounds)
    }
}

/// Holds the latest result of a slow computation and recomputes it in the background.
private final class RefreshingCache<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Value?
    private var isRefreshing = false

    var value: Value? {
        lock.lock()
        defer { lock.unlock() }
        return stored
    }

    /// Runs `compute` off the calling thread unless a refresh is already under way.
    func refreshIfIdle(_ compute: @escaping @Sendable () -> Value) {
        lock.lock()
        let shouldStart = !isRefreshing
        if shouldStart { isRefreshing = true }
        lock.unlock()
        guard shouldStart else { return }

        Task.detached(priority: .utility) {
            let result = compute()
            self.lock.withLock {
                self.stored = result
                self.isRefreshing = false
            }
        }
    }
}
