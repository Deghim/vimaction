// SPDX-License-Identifier: GPL-3.0-only

import AXKit
import AppKit
import InputKit
import OverlayKit
import VimactionCore
import os

/// The application a mode acts on.
struct ModeTarget {
    let application: NSRunningApplication
    /// Every other running application, searched for menu bar extras.
    let otherPIDs: [pid_t]
}

/// Runs one activation of label click mode: query, show labels, read keys, click.
///
/// The focused window comes first. With `hintAllWindows` on, the other visible windows are read
/// alongside it: those on the display under the pointer share the short labels and appear
/// together with the focused window, the rest follow with longer labels of their own.
@MainActor
final class HintModeController {
    /// How long the first labels wait for the other windows on the pointer's display once the
    /// focused window is known. A window that takes longer joins the later ones.
    private static let nearbyDeadline: Duration = .milliseconds(300)
    /// How long the windows on other displays may take before they go without labels.
    private static let distantDeadline: Duration = .milliseconds(2500)

    /// How many text regions detection found last time, per application. It sizes the block of
    /// labels set aside for detection, which has to be decided before detection finishes.
    private static var detectedCounts: [String: Int] = [:]
    private static let defaultReserve = 40

    /// An element with a label, and what is needed to click it.
    private struct Target {
        let element: ElementSnapshot
        /// Acts on the element through accessibility. Nil for recognised text.
        let handle: AXElement?
        /// The application the element belongs to, for label memory.
        let bundleID: String
        /// Set when the element sits in a window that has to come forward before it takes a click.
        let window: BackgroundWindow?
        /// Whether its label came from the block for later windows, which is not remembered.
        var isSecondary = false
    }

    /// What one background window turned out to hold.
    private struct WindowResult {
        let window: BackgroundWindow
        let bundleID: String
        let elements: [FoundElement]
    }

    private let log = Logger(subsystem: "io.github.deghim.vimaction", category: "hint")
    private let latency = Logger(subsystem: "io.github.deghim.vimaction", category: "latency")
    private let query: any ElementQuerying
    private let vision: VisionAugmenter
    private let overlay: OverlayController
    private let interceptor: KeyInterceptor
    private let settings: Settings
    private let memory: LabelMemory
    /// When the shortcut was pressed, the origin of the latency log.
    private let hotkeyAt: ContinuousClock.Instant
    private var queryStarted = ContinuousClock.now
    private let target: @MainActor () -> ModeTarget?
    private let activator: AccessibilityActivator
    private let onKey: @MainActor (KeyStroke) -> Bool
    private let onFailure: @MainActor () -> Void
    private let onExit: @MainActor () -> Void

    private var queryTask: Task<Void, Never>?
    private var visionTask: Task<Void, Never>?
    private var windowTasks: [Task<Void, Never>] = []
    private var deadlineTask: Task<Void, Never>?
    /// Counts the queries, so results of an abandoned one are recognised and dropped.
    private var generation = 0

    /// The focused window's elements, once known.
    private var focused: (elements: [FoundElement], pid: pid_t)?
    /// The background windows of this query, or nil while they are still being listed.
    private var windows: [BackgroundWindow]?
    /// Results by position in `windows`.
    private var windowResults: [Int: WindowResult] = [:]
    /// Positions in `windows` that are on the display under the pointer.
    private var nearby = Set<Int>()
    /// Positions in `windows` whose elements already carry labels.
    private var labelled = Set<Int>()
    private var nearbyExpired = false
    private var distantExpired = false
    private var hasShownFirstLabels = false
    private var hasAddedDistantLabels = false

    private var targets: [Target] = []
    private var labels: [String] = []
    /// Labels generated together with the shown ones and kept for elements that detection adds.
    private var reservedLabels: [String] = []
    /// The frontmost application of this query.
    private var bundleID = ""
    private var session: HintSession?
    private var isActive = false

    /// - Parameters:
    ///   - vision: adds on-screen text after the first labels are shown.
    ///   - target: returns the frontmost application, or nil when no mode may act on it.
    init(
        query: any ElementQuerying,
        vision: VisionAugmenter,
        overlay: OverlayController,
        interceptor: KeyInterceptor,
        settings: Settings,
        memory: LabelMemory,
        hotkeyAt: ContinuousClock.Instant,
        activator: AccessibilityActivator,
        target: @escaping @MainActor () -> ModeTarget?,
        onKey: @escaping @MainActor (KeyStroke) -> Bool,
        onFailure: @escaping @MainActor () -> Void,
        onExit: @escaping @MainActor () -> Void
    ) {
        self.query = query
        self.vision = vision
        self.overlay = overlay
        self.interceptor = interceptor
        self.settings = settings
        self.memory = memory
        self.hotkeyAt = hotkeyAt
        self.target = target
        self.activator = activator
        self.onKey = onKey
        self.onFailure = onFailure
        self.onExit = onExit
    }

    /// Returns false when the keyboard could not be intercepted, in which case nothing was started.
    func start() -> Bool {
        // Keys are swallowed from the first moment so that nothing typed during the query reaches the application.
        let started = interceptor.start(
            shortcut: settings.hintShortcut.modifiers,
            onKeyDown: { [weak self] stroke in self?.handle(stroke) ?? false },
            onFailure: onFailure
        )
        guard started else { return false }
        isActive = true
        runQuery()
        return true
    }

    func stop() {
        guard isActive else { return }
        isActive = false
        cancelTasks()
        clearState()
        let activator = activator
        Task.detached { activator.restore() }
        overlay.hide()
        interceptor.stop()
        onExit()
    }

    private func cancelTasks() {
        generation += 1
        queryTask?.cancel()
        queryTask = nil
        visionTask?.cancel()
        visionTask = nil
        windowTasks.forEach { $0.cancel() }
        windowTasks = []
        deadlineTask?.cancel()
        deadlineTask = nil
    }

    private func clearState() {
        session = nil
        targets = []
        labels = []
        reservedLabels = []
        focused = nil
        windows = nil
        windowResults = [:]
        nearby = []
        labelled = []
        nearbyExpired = false
        distantExpired = false
        hasShownFirstLabels = false
        hasAddedDistantLabels = false
    }

    // MARK: Query

    private func runQuery() {
        cancelTasks()
        let generation = generation
        queryTask = Task { [weak self, query] in
            guard let self, !Task.isCancelled, self.isActive, self.generation == generation else { return }
            guard let target = self.target() else {
                self.stop()
                return
            }
            let application = target.application
            let pid = application.processIdentifier
            let name = application.localizedName ?? "pid \(pid)"
            let started = ContinuousClock.now
            self.queryStarted = started
            self.bundleID = application.bundleIdentifier ?? ""
            self.queryBackgroundWindows(focusedPID: pid, generation: generation)

            let found: [FoundElement]
            do {
                found = try await query.hintableElements(pid: pid, otherPIDs: target.otherPIDs)
            } catch is CancellationError {
                return
            } catch {
                self.log.error("Query failed: \(error.localizedDescription, privacy: .public)")
                self.stop()
                Toast.show("No se pudieron leer los elementos.")
                return
            }
            guard !Task.isCancelled, self.isActive, self.generation == generation else { return }
            let elapsed = ContinuousClock.now - started
            self.log.notice("Found \(found.count) elements in \(name, privacy: .public) after \(elapsed.description, privacy: .public)")

            self.focused = (found, pid)
            self.startDeadline(Self.nearbyDeadline, generation: generation) { $0.nearbyExpired = true }
            self.advance()
        }
    }

    /// Lists the other visible windows and reads each of them on its own thread.
    private func queryBackgroundWindows(focusedPID: pid_t, generation: Int) {
        guard settings.hintAllWindows else {
            windows = []
            return
        }
        let excluded: Set<pid_t> = [ProcessInfo.processInfo.processIdentifier]
        let pointer = CGEvent(source: nil)?.location ?? .zero
        let displays = AXElementQuery.activeDisplayBounds()
        let limit = BackgroundWindows.limit

        let listing = Task { [weak self] in
            let found = await Task.detached {
                VisibleWindowsQuery.backgroundWindows(focusedPID: focusedPID, excludedPIDs: excluded, limit: limit)
            }.value
            guard let self, !Task.isCancelled, self.generation == generation else { return }
            self.windows = found
            let pointerDisplay = displays.firstIndex { $0.contains(pointer) }
            for (index, window) in found.enumerated() {
                if ScreenGeometry.indexOfScreen(containing: window.frame, screenFrames: displays) == pointerDisplay {
                    self.nearby.insert(index)
                }
                self.read(window, at: index, generation: generation)
            }
            self.advance()
        }
        windowTasks.append(listing)
    }

    private func read(_ window: BackgroundWindow, at index: Int, generation: Int) {
        let bundleID = NSRunningApplication(processIdentifier: window.pid)?.bundleIdentifier ?? ""
        let task = Task { [weak self] in
            let started = ContinuousClock.now
            let elements = await Task.detached { VisibleWindowsQuery.elements(in: window) }.value
            let elapsed = (ContinuousClock.now - started).description
            self?.latency.notice("otherWindow: \(elements.count) elements in \(elapsed, privacy: .public)")
            guard let self, !Task.isCancelled, self.generation == generation else { return }
            self.windowResults[index] = WindowResult(window: window, bundleID: bundleID, elements: elements)
            self.advance()
        }
        windowTasks.append(task)
    }

    private func startDeadline(_ duration: Duration, generation: Int, expire: @escaping @MainActor (HintModeController) -> Void) {
        deadlineTask?.cancel()
        deadlineTask = Task { [weak self] in
            try? await Task.sleep(for: duration)
            guard let self, !Task.isCancelled, self.generation == generation else { return }
            expire(self)
            self.advance()
        }
    }

    /// Shows whatever has become ready. Called whenever a result or a deadline arrives.
    private func advance() {
        guard isActive, let focused else { return }

        if !hasShownFirstLabels {
            // Wait for the windows next to the focused one, but not for long.
            let nearbyReady = windows != nil && nearby.allSatisfy { windowResults[$0] != nil }
            guard nearbyReady || nearbyExpired else { return }
            hasShownFirstLabels = true
            let ready = nearby.sorted().compactMap { index in windowResults[index].map { (index, $0) } }
            labelled.formUnion(ready.map(\.0))
            showFirstLabels(focused: focused.elements, nearby: ready.map(\.1))
            guard isActive else { return }
            detectText(pid: focused.pid, existing: focused.elements.map(\.snapshot))
            startDeadline(Self.distantDeadline, generation: generation) { $0.distantExpired = true }
        }

        guard !hasAddedDistantLabels, let windows else { return }
        let allRead = windows.indices.allSatisfy { windowResults[$0] != nil }
        guard allRead || distantExpired else { return }
        hasAddedDistantLabels = true
        deadlineTask?.cancel()
        let count = windowResults.values.reduce(0) { $0 + $1.elements.count }
        let elapsed = (ContinuousClock.now - queryStarted).description
        latency.notice("otherWindows: \(count) elements from \(self.windowResults.count) of \(windows.count) windows in \(elapsed, privacy: .public)")
        let rest = windows.indices.filter { !labelled.contains($0) }.compactMap { windowResults[$0] }
        addDistantLabels(rest)
    }

    // MARK: Labels

    /// The letter kept out of the first labels so later windows can have labels of their own.
    /// Only needed when later windows can exist at all.
    private var secondaryLead: Character? {
        settings.hintAllWindows ? StableLabels.secondaryLead(alphabet: settings.hintAlphabet) : nil
    }

    private func showFirstLabels(focused: [FoundElement], nearby: [WindowResult]) {
        var found = focused.map {
            let owner = BackgroundWindows.owner(of: $0.snapshot, frontmost: bundleID)
            return Target(element: $0.snapshot, handle: $0.handle, bundleID: owner, window: nil)
        }
        for result in nearby {
            found.append(
                contentsOf: result.elements.map {
                    Target(element: $0.snapshot, handle: $0.handle, bundleID: result.bundleID, window: result.window)
                })
        }

        // All labels are generated at once, including a block for detection, so the ones added
        // later can never be a prefix of the ones already on screen, or the other way round.
        let reserve = (Self.detectedCounts[bundleID] ?? Self.defaultReserve) + 10
        let all = assignLabels(to: found, reserve: reserve)

        targets = found
        labels = Array(all.prefix(found.count))
        reservedLabels = Array(all.dropFirst(found.count))
        session = HintSession(labels: labels)
        overlay.showHints(zip(labels, found).map { HintItem(label: $0, point: $1.element.clickPoint) })
        if !found.isEmpty { logShown("firstLabels", count: found.count) }
    }

    private func assignLabels(to found: [Target], reserve: Int) -> [String] {
        memory.book.assign(
            to: found.map(\.element), bundleIDs: found.map(\.bundleID), alphabet: settings.hintAlphabet, reserve: reserve,
            useMemory: settings.stableLabels, excludedLead: secondaryLead
        )
    }

    private func logShown(_ what: String, count: Int) {
        let elapsed = (ContinuousClock.now - hotkeyAt).description
        latency.notice("\(what, privacy: .public): \(count) labels \(elapsed, privacy: .public) after the shortcut")
    }

    /// Adds labels for the windows that were not part of the first labels: those on other
    /// displays, and any on the pointer's display that took too long.
    private func addDistantLabels(_ results: [WindowResult]) {
        let added = results.flatMap { result in
            result.elements.map {
                Target(element: $0.snapshot, handle: $0.handle, bundleID: result.bundleID, window: result.window, isSecondary: true)
            }
        }
        guard !added.isEmpty, let lead = secondaryLead, var current = session else {
            finishIfEmpty()
            return
        }
        let newLabels = StableLabels.secondaryLabels(
            count: added.count, alphabet: settings.hintAlphabet, lead: lead, avoiding: labels + reservedLabels
        )
        guard newLabels.count == added.count else {
            finishIfEmpty()
            return
        }
        log.notice("Adding \(added.count) elements from \(results.count) more windows")
        append(added, labels: newLabels, to: &current)
    }

    /// Adds labels for on-screen text once recognition finishes. The labels already shown do not change.
    /// Only the focused window is read this way: recognition is too slow to run on every window.
    private func detectText(pid: pid_t, existing: [ElementSnapshot]) {
        let generation = generation
        visionTask = Task { [weak self, vision] in
            let extras = await vision.additionalElements(pid: pid, existing: existing)
            guard let self, !Task.isCancelled, self.isActive, self.generation == generation, var current = self.session else { return }

            Self.detectedCounts[self.bundleID] = extras.count
            // More regions than reserved labels: the rest go without, and the reserve grows next time.
            let added = extras.prefix(self.reservedLabels.count).map { Target(element: $0, handle: nil, bundleID: self.bundleID, window: nil) }
            self.visionTask = nil
            guard !added.isEmpty else {
                self.finishIfEmpty()
                return
            }
            let newLabels = Array(self.reservedLabels.prefix(added.count))
            self.reservedLabels.removeFirst(added.count)
            self.append(added, labels: newLabels, to: &current)
        }
    }

    private func append(_ added: [Target], labels newLabels: [String], to current: inout HintSession) {
        targets.append(contentsOf: added)
        labels.append(contentsOf: newLabels)
        current.append(labels: newLabels)
        session = current
        overlay.appendHints(
            zip(newLabels, added).map { HintItem(label: $0, point: $1.element.clickPoint) },
            typedPrefix: current.prefix
        )
        logShown("laterLabels", count: added.count)
    }

    /// Leaves the mode once nothing has a label and nothing more can arrive.
    private func finishIfEmpty() {
        guard targets.isEmpty, visionTask == nil, hasAddedDistantLabels else { return }
        stop()
        Toast.show("No hay elementos en los que hacer clic.")
    }

    // MARK: Keys

    /// Returns false to let the key reach the application.
    private func handle(_ stroke: KeyStroke) -> Bool {
        if onKey(stroke) { return true }

        guard var current = session else {
            // Still querying: only leaving the mode makes sense.
            if stroke.keyCode == KeyCode.escape {
                stop()
            } else if !stroke.modifiers.isDisjoint(with: [.command, .control, .option]) {
                stop()
                return false
            }
            return true
        }

        let event = current.handle(stroke)
        session = current

        switch event {
        case let .updated(prefix, _):
            overlay.update(prefix: prefix)
        case .rotate:
            overlay.rotate()
        case let .matched(index, action):
            let target = targets[index]
            if settings.stableLabels, !target.isSecondary {
                memory.remember(labels[index], for: target.element, bundleID: target.bundleID)
            }
            perform(action, on: target)
        case .exit:
            stop()
        case .passThrough:
            stop()
            return false
        case .rejected, .ignored:
            break
        }
        return true
    }

    private func perform(_ action: ClickAction, on target: Target) {
        stop()
        let point = target.element.clickPoint
        let handle = target.handle
        let window = target.window
        Task {
            // A window in the background comes forward first, like it would under a real pointer.
            if let window { await BackgroundWindows.bringForward(window) }
            if let handle, await Task.detached(operation: { handle.perform(action) }).value { return }
            MouseSynthesizer.perform(action, at: point)
        }
    }
}
