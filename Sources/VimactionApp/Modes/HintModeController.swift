// SPDX-License-Identifier: GPL-3.0-only

import AXKit
import AppKit
import InputKit
import OverlayKit
import ScreenVision
import VimactionCore
import os

/// Runs one activation of label click mode: read every source at once, show all the labels
/// together, read keys, click.
///
/// The labels appear once, `deadline` after the shortcut at the latest. A source that has not
/// answered by then gets no labels.
@MainActor
final class HintModeController {
    /// The labels appear this long after the shortcut at the latest. Drawing takes the rest of 150 ms.
    private static let deadline: Duration = .milliseconds(130)
    /// The front window is where the user is looking, so it may use the time drawing leaves.
    private static let frontDeadline: Duration = .milliseconds(140)
    private static var budget = RecognitionBudget()
    /// How many controllers have not been released, to tell a leak on the running app.
    nonisolated private static let live = OSAllocatedUnfairLock(initialState: 0)

    static var liveCount: Int { live.withLock { $0 } }

    /// An element with a label, and what is needed to click it.
    private struct Target: Sendable {
        let element: ElementSnapshot
        /// Acts on the element through accessibility. Nil for recognised text.
        let handle: AXElement?
        /// The process whose window has to be on top for the mouse to click it.
        let pid: pid_t
        /// The application the element belongs to, for label memory.
        let bundleID: String
        /// Set when the element sits in a window that has to come forward before it takes a click.
        let window: BackgroundWindow?
        /// The window recognised text was read from, as it was then.
        var readFrom: FrontWindow?
    }

    private let latency = Logger(subsystem: "io.github.deghim.vimaction", category: "latency")
    private let signposter = OSSignposter(subsystem: "io.github.deghim.vimaction", category: "latency")
    private let application: NSRunningApplication
    private let overlay: OverlayController
    private let interceptor: KeyInterceptor
    private let settings: Settings
    private let memory: LabelMemory
    /// When the shortcut was pressed: the origin of the deadline and of the latency log.
    private let hotkeyAt: ContinuousClock.Instant
    private let onKey: @MainActor (KeyStroke) -> Bool
    private let onFailure: @MainActor () -> Void
    private let onMissionControl: @MainActor () -> Void
    private let onExit: @MainActor () -> Void
    private let flag = CancelFlag()

    private var batch = RevealBatch<Target>()
    /// The name of each source still to answer, by rank.
    private var names: [Int: String] = [:]
    /// What each source still reading has so far, by rank.
    private var partials: [Int: @Sendable () -> [Target]] = [:]
    private var order = FrontFirst<@MainActor () -> Void>()
    private var frontRank = 0
    private var textTask: Task<Void, Never>?
    /// The window whose text is being recognised, when being late would be down to its size.
    private var recognising: UInt32?
    private var timer: Task<Void, Never>?
    private var revealedAt = ContinuousClock.now
    private var targets: [Target] = []
    private var labels: [String] = []
    private var session: HintSession?
    private var isActive = false

    init(
        application: NSRunningApplication,
        overlay: OverlayController,
        interceptor: KeyInterceptor,
        settings: Settings,
        memory: LabelMemory,
        hotkeyAt: ContinuousClock.Instant,
        onKey: @escaping @MainActor (KeyStroke) -> Bool,
        onFailure: @escaping @MainActor () -> Void,
        onMissionControl: @escaping @MainActor () -> Void,
        onExit: @escaping @MainActor () -> Void
    ) {
        self.application = application
        self.overlay = overlay
        self.interceptor = interceptor
        self.settings = settings
        self.memory = memory
        self.hotkeyAt = hotkeyAt
        self.onKey = onKey
        self.onFailure = onFailure
        self.onMissionControl = onMissionControl
        self.onExit = onExit
        Self.live.withLock { $0 += 1 }
    }

    deinit {
        Self.live.withLock { $0 -= 1 }
    }

    /// Returns false when the keyboard could not be intercepted, in which case nothing was started.
    func start() -> Bool {
        // Keys are swallowed from the first moment so that nothing typed during the query reaches the application.
        let started = interceptor.start(
            shortcut: settings.hintShortcut.modifiers,
            onKeyDown: { [weak self] stroke in self?.handle(stroke) ?? false },
            onClick: { [weak self] in self?.stop() },
            onFailure: onFailure
        )
        guard started else { return false }
        isActive = true
        collect()
        return true
    }

    /// The only way out of the mode.
    func stop() {
        guard isActive else { return }
        isActive = false
        flag.cancel()
        textTask?.cancel()
        timer?.cancel()
        if !batch.isRevealed {
            latency.notice("activation: closed before the labels")
        }
        for name in names.values {
            latency.notice("\(name, privacy: .public): cancelled before it answered")
        }
        names = [:]
        // What waits or is half read holds on to this controller or to whole trees.
        order = FrontFirst()
        partials = [:]
        batch = RevealBatch()
        textTask = nil
        timer = nil
        session = nil
        targets = []
        labels = []
        overlay.hide()
        interceptor.stop()
        onExit()
    }

    // MARK: Sources

    private func collect() {
        let pid = application.processIdentifier
        let bundleID = application.bundleIdentifier ?? ""
        signposter.emitEvent("first read")

        // The capture starts first, as it takes longest.
        expect("textRecognition", rank: 1000)
        textTask = Task(priority: .userInitiated) {
            await self.recognise(pid: pid, bundleID: bundleID)
        }

        var query = AXElementQuery(deadline: hotkeyAt + Self.frontDeadline)
        query.includesDock = settings.hintDock
        for (index, reader) in query.readers(pid: pid).enumerated() {
            if reader.name == "focusedWindow" { frontRank = 1 + index }
            let target: @Sendable (FoundElement) -> Target = { found in
                let owner = BackgroundWindows.owner(of: found.snapshot, frontmost: bundleID)
                return Target(element: found.snapshot, handle: found.handle, pid: pid, bundleID: owner, window: nil)
            }
            gather(reader.name, rank: 1 + index, partial: { reader.partial().map(target) }) { flag in
                reader.read(flag).map(target)
            }
        }

        if settings.hintAllWindows {
            listBackgroundWindows(focusedPID: pid)
        }
        checkMissionControl()

        let due = hotkeyAt + Self.deadline
        let frontDue = hotkeyAt + Self.frontDeadline
        timer = Task { [weak self] in
            try? await Task.sleep(until: due, tolerance: .zero, clock: .continuous)
            if self?.isFrontPending == true {
                try? await Task.sleep(until: frontDue, tolerance: .zero, clock: .continuous)
            }
            guard !Task.isCancelled else { return }
            self?.reveal()
        }
    }

    private func recognise(pid: pid_t, bundleID: String) async {
        guard isActive, let window = ScreenTextDetector.frontWindow(pid: pid) else { return arrived([], rank: 1000) }
        guard let share = Self.budget.share(window: window.id, size: window.frame.size) else {
            latency.notice("textRecognition: skipped after repeated misses")
            return arrived([], rank: 1000)
        }
        // A window not listed yet is late because of that, not because of its size.
        recognising = ScreenTextDetector.isListed(window) ? window.id : nil
        let elements = (try? await VisionAugmenter().elements(in: window, share: share)) ?? []
        guard !Task.isCancelled, isActive else { return }
        if let recognising { Self.budget.arrived(window: recognising) }
        recognising = nil
        arrived(elements.map { Target(element: $0, handle: nil, pid: pid, bundleID: bundleID, window: nil, readFrom: window) }, rank: 1000)
    }

    /// Mission Control belongs to no application, so it has labels of its own.
    private func checkMissionControl() {
        expect("missionControlCheck", rank: 0)
        Blocking.queue.async { [weak self] in
            let isShowing = MissionControlQuery.isShowing()
            Task { @MainActor [weak self] in
                guard let self, self.isActive else { return }
                if isShowing {
                    self.stop()
                    self.onMissionControl()
                } else {
                    self.arrived([], rank: 0)
                }
            }
        }
    }

    private func listBackgroundWindows(focusedPID: pid_t) {
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let limit = BackgroundWindows.limit
        expect("windowList", rank: 99)
        Blocking.queue.async { [weak self] in
            let windows = VisibleWindowsQuery.backgroundWindows(focusedPID: focusedPID, excludedPIDs: [ownPID], limit: limit)
            Task { @MainActor [weak self] in
                guard let self, self.isActive, !self.batch.isRevealed else { return }
                for (index, window) in windows.enumerated() {
                    let bundleID = NSRunningApplication(processIdentifier: window.pid)?.bundleIdentifier ?? ""
                    let reader = VisibleWindowsQuery.reader(for: window)
                    let target: @Sendable (FoundElement) -> Target = {
                        Target(element: $0.snapshot, handle: $0.handle, pid: window.pid, bundleID: bundleID, window: window)
                    }
                    self.gather(
                        "otherWindow \(index)", rank: 100 + index, sameApplication: window.pid == focusedPID,
                        partial: { reader.partial().map(target) }
                    ) { flag in
                        reader.read(flag).map(target)
                    }
                }
                self.arrived([], rank: 99)
            }
        }
    }

    private func expect(_ name: String, rank: Int) {
        names[rank] = name
        batch.expect(rank)
    }

    private var isFrontPending: Bool { names[frontRank] != nil }

    /// Reads one source on a thread of its own, after the front window when both belong to
    /// the same application.
    private func gather(
        _ name: String, rank: Int, sameApplication: Bool = false, partial: (@Sendable () -> [Target])? = nil,
        _ read: @escaping @Sendable (CancelFlag) -> [Target]
    ) {
        expect(name, rank: rank)
        partials[rank] = partial
        let flag = flag
        let start: @MainActor () -> Void = { [weak self] in
            Blocking.queue.async { [weak self] in
                let found = read(flag)
                Task { @MainActor [weak self] in self?.arrived(found, rank: rank) }
            }
        }
        order.submit(start, sameApplication: sameApplication)?()
    }

    private func arrived(_ found: [Target], rank: Int) {
        guard isActive, let name = names.removeValue(forKey: rank) else { return }
        signposter.emitEvent("source ready", "\(name, privacy: .public): \(found.count)")
        if batch.add(found, rank: rank) {
            if rank == frontRank {
                order.frontFinished().forEach { $0() }
            }
            if batch.isComplete || (rank == frontRank && ContinuousClock.now >= hotkeyAt + Self.deadline) { reveal() }
        } else {
            let lateness = (ContinuousClock.now - revealedAt).description
            latency.notice("\(name, privacy: .public): dropped \(found.count) elements, late by \(lateness, privacy: .public)")
        }
    }

    // MARK: Labels

    private func reveal() {
        guard isActive, !batch.isRevealed else { return }
        timer?.cancel()
        let isComplete = names.isEmpty
        var missed: [String] = []
        // Recognition that did not make it is of no use any more.
        if names.removeValue(forKey: 1000) != nil {
            textTask?.cancel()
            if let recognising { Self.budget.missed(window: recognising) }
            latency.notice("textRecognition: cancelled at the deadline")
            missed.append("textRecognition")
        }
        // A source that is not done gives what it has.
        for (rank, name) in names.sorted(by: { $0.key < $1.key }) {
            let found = partials[rank]?() ?? []
            if found.isEmpty {
                missed.append(name)
            } else {
                batch.add(found, rank: rank)
                names[rank] = nil
                latency.notice("\(name, privacy: .public): partial: \(found.count)")
                missed.append("\(name) (partial)")
            }
        }
        guard let arrivedInTime = batch.reveal() else { return }
        // The walks still going on are of no use now.
        flag.cancel()
        revealedAt = .now
        let summary = missed.joined(separator: ", ")
        let found = VisionMerge.unique(arrivedInTime.map(\.element)).map { arrivedInTime[$0] }
        // An application that was just switched on has nothing to show yet.
        let isActivating =
            AccessibilityActivator.isActivating(pid: application.processIdentifier, since: hotkeyAt)
            && !found.contains { $0.element.source == .window && $0.window == nil }
        let activatingMessage = "Esta app está activando su accesibilidad. Vuelve a intentarlo."
        guard !found.isEmpty else {
            latency.notice("activation: 0 labels, missed: \(summary, privacy: .public)")
            let message =
                isActivating
                ? activatingMessage
                : isComplete
                    ? "No hay elementos en los que hacer clic."
                    : "Los elementos no estuvieron listos a tiempo. Vuelve a intentarlo."
            stop()
            Toast.show(message)
            return
        }

        labels = memory.book.assign(
            to: found.map(\.element), bundleIDs: found.map(\.bundleID), alphabet: settings.hintAlphabet,
            useMemory: settings.stableLabels
        )
        targets = found
        session = HintSession(labels: labels)

        let latency = latency
        let signposter = signposter
        let hotkeyAt = hotkeyAt
        let count = found.count
        let drawing = signposter.beginInterval("drawing")
        overlay.showHints(zip(labels, found).map { HintItem(label: $0, point: $1.element.clickPoint) }) {
            signposter.emitEvent("first frame committed")
            let elapsed = (ContinuousClock.now - hotkeyAt).description
            latency.notice("activation: \(count) labels in \(elapsed, privacy: .public), missed: \(summary, privacy: .public)")
        }
        signposter.endInterval("drawing", drawing)
        if isActivating { Toast.show(activatingMessage) }
    }

    // MARK: Keys

    /// Returns false to let the key reach the application.
    private func handle(_ stroke: KeyStroke) -> Bool {
        if onKey(stroke) { return true }

        guard var current = session else {
            // Still collecting: only leaving the mode makes sense.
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
            if settings.stableLabels {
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
        let element = target.element
        let handle = target.handle
        let window = target.window
        let pid = target.pid
        let readFrom = target.readFrom
        let failure = "No se pudo hacer clic."
        Task {
            // Something that is not there any more is left alone: what took its place must not be clicked.
            if let handle, await Blocking.run({ handle.isGone }) { return Toast.show(failure) }
            // A window in the background comes forward first, like it would under a real pointer.
            var reached = true
            if let window { reached = await BackgroundWindows.bringForward(window) }
            let isInFront = reached
            // A password field may have taken the keyboard meanwhile.
            guard !SecureInput.isEnabled else { return Toast.show(failure) }
            if !element.clicksWithMouse, let handle, await Blocking.run({ handle.perform(action) }) { return }
            // The element may have moved since it was read, and something may now cover it.
            let point = await Blocking.run { () -> CGPoint? in
                // Recognised text has nothing to ask again: its window has to be as it was read.
                if element.source == .vision, ScreenTextDetector.frontWindow(pid: pid) != readFrom { return nil }
                let point = element.mousePoint(
                    isInFront: isInFront, hasHandle: handle != nil, currentFrame: handle?.currentFrame,
                    windowFrame: element.source == .window ? handle?.windowFrame : nil,
                    displays: AXElementQuery.activeDisplayBounds())
                guard let point,
                    SystemPrompts.allowsClick(source: element.source, pid: pid, windows: SystemProcesses.windows(at: point))
                else { return nil }
                return point
            }
            guard let point, !SecureInput.isEnabled else { return Toast.show(failure) }
            MouseSynthesizer.perform(action, at: point)
        }
    }
}
