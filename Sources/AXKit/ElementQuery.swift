// SPDX-License-Identifier: GPL-3.0-only

import AppKit
import ApplicationServices
import VimactionCore

/// An element and, when it came from accessibility, the handle that can act on it.
public struct FoundElement: Sendable {
    public let snapshot: ElementSnapshot
    public let handle: AXElement?

    public init(snapshot: ElementSnapshot, handle: AXElement? = nil) {
        self.snapshot = snapshot
        self.handle = handle
    }
}

/// One place elements come from. Readers block, and run side by side on `Blocking.queue`.
public struct ElementReader: Sendable {
    public let name: String
    public let read: @Sendable (CancelFlag) -> [FoundElement]
    /// What `read` has collected so far, for when it is not done in time.
    public var partial: @Sendable () -> [FoundElement] = { [] }
}

public struct AXElementQuery: Sendable {
    /// The most nodes one activation may visit in the focused window.
    public var nodeBudget = 5000
    /// How long requests to the frontmost application may block, in seconds.
    public var messagingTimeout: Float = 0.25
    /// Whether the icons in the Dock get labels too.
    public var includesDock = true
    /// Whether an application with an empty tree is asked for it as an assistive app would.
    public var enhancesEmptyTrees = true

    /// When the labels are shown: waiting for a tree past this is of no use.
    private let deadline: ContinuousClock.Instant

    public init(deadline: ContinuousClock.Instant) {
        self.deadline = deadline
    }

    /// The sources of the frontmost application and the system, in the order of their labels.
    public func readers(pid: pid_t) -> [ElementReader] {
        let timeout = messagingTimeout
        let budget = nodeBudget
        let enhances = enhancesEmptyTrees
        let deadline = deadline
        let application: @Sendable () -> AXElement = {
            let application = AXElement.application(pid: pid)
            application.setMessagingTimeout(seconds: timeout)
            return application
        }

        let front = TreeTraversal(budget: budget)
        var readers = [
            ElementReader(name: "popUpMenu") { Self.openMenuItems(flag: $0) },
            ElementReader(
                name: "focusedWindow",
                read: {
                    Self.focusedWindow(of: application(), pid: pid, traversal: front, enhances: enhances, deadline: deadline, flag: $0)
                },
                partial: { front.found(source: .window) }
            ),
            ElementReader(name: "menuBar") { _ in Self.menuBarItems(of: application()) },
        ]
        if includesDock {
            readers.append(ElementReader(name: "dock") { _ in Self.dockItems() })
        }
        readers.append(ElementReader(name: "extras") { _ in Self.menuBarExtras() })
        readers.append(ElementReader(name: "notifications") { Self.notificationElements(flag: $0) })
        return readers
    }

    /// Frame of the focused window of an application, in accessibility coordinates.
    public static func focusedWindowFrame(pid: pid_t) -> CGRect? {
        let application = AXElement.application(pid: pid)
        application.setMessagingTimeout(seconds: 0.25)
        guard let window = try? application.focusedWindow() else { return nil }
        let values = window.values(of: [kAXPositionAttribute, kAXSizeAttribute])
        return AXDecode.frame(position: values[0], size: values[1])
    }

    // MARK: Focused window

    private static func focusedWindow(
        of application: AXElement, pid: pid_t, traversal: TreeTraversal, enhances: Bool,
        deadline: ContinuousClock.Instant, flag: CancelFlag
    ) -> [FoundElement] {
        AccessibilityActivator.prepare(application, pid: pid)
        guard let window = try? application.focusedWindow() else { return [] }
        traversal.flag = flag
        traversal.visit(window, clip: nil)
        var found = traversal.found(source: .window)
        // Only a window that answers and has nothing: a slow application is not an empty one.
        guard found.isEmpty, enhances, !flag.isCancelled, answers(window) else { return found }
        // The tree stayed empty: ask for it as an assistive app would, until the labels are due.
        AccessibilityActivator.enhance(application, pid: pid)
        while found.isEmpty, !flag.isCancelled, ContinuousClock.now < deadline {
            Thread.sleep(forTimeInterval: 0.03)
            found = elements(below: window, budget: 5000, source: .window, flag: flag)
        }
        return found
    }

    private static func answers(_ window: AXElement) -> Bool {
        do {
            _ = try window.value(of: kAXChildrenAttribute)
            return true
        } catch {
            return false
        }
    }

    private static func elements(below root: AXElement, budget: Int, source: ElementSource, flag: CancelFlag) -> [FoundElement] {
        let traversal = TreeTraversal(budget: budget, flag: flag)
        traversal.visit(root, clip: nil)
        return traversal.found(source: source)
    }

    // MARK: Pop-up and context menus

    /// The items of the menus that are open, whichever application they belong to.
    private static func openMenuItems(flag: CancelFlag) -> [FoundElement] {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
        let level = Int(CGWindowLevelForKey(.popUpMenuWindow))
        let ownPID = ProcessInfo.processInfo.processIdentifier
        var result: [FoundElement] = []
        for entry in list {
            guard (entry[kCGWindowLayer as String] as? NSNumber)?.intValue == level,
                let pid = (entry[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value, pid != ownPID,
                !SystemProcesses.isPrompt(pid: pid),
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
                    result += elements(below: element, budget: 500, source: .menu, flag: flag)
                    break
                }
                guard let parent = try? element.element(of: kAXParentAttribute) else { break }
                element = parent
            }
        }
        return result
    }

    // MARK: Menu bar

    /// The processes that have menu bar extras. Asking every process takes far too long for an
    /// activation, so that happens when applications start or quit.
    private static let extraOwners = ProcessList()

    /// Finds which processes have menu bar extras. Blocking and slow; call it off the main thread.
    public static func scanMenuBarExtras() {
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let owners = NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy != .prohibited && $0.processIdentifier != ownPID }
            .map(\.processIdentifier)
            .filter { pid in
                let application = AXElement.application(pid: pid)
                // An unresponsive application must not hold up the rest.
                application.setMessagingTimeout(seconds: 0.05)
                return (try? application.element(of: "AXExtrasMenuBar")) != nil
            }
        extraOwners.replace(with: owners)
    }

    private static func menuBarItems(of application: AXElement) -> [FoundElement] {
        guard let menuBar = try? application.element(of: kAXMenuBarAttribute) else { return [] }
        return children(of: menuBar, source: .menuBar)
    }

    /// Read live, so that a label is never drawn where an icon used to be.
    private static func menuBarExtras() -> [FoundElement] {
        extraOwners.value.flatMap { pid in
            let application = AXElement.application(pid: pid)
            application.setMessagingTimeout(seconds: 0.05)
            guard let extras = try? application.element(of: "AXExtrasMenuBar") else { return [FoundElement]() }
            return children(of: extras, source: .menuBarExtra)
        }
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
    private static func notificationElements(flag: CancelFlag) -> [FoundElement] {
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
            result += elements(below: window, budget: 300, source: .notification, flag: flag).filter { element in
                displays.contains { $0.intersects(element.snapshot.clippedFrame) }
            }
        }
        return result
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

private final class ProcessList: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [pid_t] = []

    var value: [pid_t] {
        lock.lock()
        defer { lock.unlock() }
        return stored
    }

    func replace(with pids: [pid_t]) {
        lock.lock()
        defer { lock.unlock() }
        stored = pids
    }
}
