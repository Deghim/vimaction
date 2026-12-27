// SPDX-License-Identifier: GPL-3.0-only

import AXKit
import AppKit
import InputKit
import OverlayKit
import VimactionCore
import os

/// Labels the windows and desktops of Mission Control: type a label to open its item.
@MainActor
final class MissionControlModeController {
    /// How often the overview is read again once it has labels.
    private static let pollInterval: Duration = .milliseconds(200)
    private static let openingInterval: Duration = .milliseconds(30)
    /// How long the overview may take to appear after the mode started.
    private static let openingGrace: Duration = .milliseconds(1500)

    private let log = Logger(subsystem: "io.github.deghim.vimaction", category: "mission-control")
    private let overlay: OverlayController
    private let interceptor: KeyInterceptor
    private let settings: Settings
    private let hotkeyAt: ContinuousClock.Instant
    private let onKey: @MainActor (KeyStroke) -> Bool
    private let onFailure: @MainActor () -> Void
    private let onExit: @MainActor () -> Void

    private var pollTask: Task<Void, Never>?
    /// The items that carry labels right now.
    private var targets: [MissionControlTarget] = []
    private var labels: [String] = []
    private var session: MissionControlSession?
    private var isActive = false

    init(
        overlay: OverlayController,
        interceptor: KeyInterceptor,
        settings: Settings,
        hotkeyAt: ContinuousClock.Instant,
        onKey: @escaping @MainActor (KeyStroke) -> Bool,
        onFailure: @escaping @MainActor () -> Void,
        onExit: @escaping @MainActor () -> Void
    ) {
        self.overlay = overlay
        self.interceptor = interceptor
        self.settings = settings
        self.hotkeyAt = hotkeyAt
        self.onKey = onKey
        self.onFailure = onFailure
        self.onExit = onExit
    }

    /// Returns false when the keyboard could not be intercepted, in which case nothing was started.
    func start() -> Bool {
        let started = interceptor.start(
            shortcut: settings.hintShortcut.modifiers,
            onKeyDown: { [weak self] stroke in self?.handle(stroke) ?? false },
            onClick: { [weak self] in self?.stop() },
            onFailure: onFailure
        )
        guard started else { return false }
        // Arrow keys and the system's shortcuts stay with Mission Control.
        interceptor.swallowOnly = MissionControlSession.keyCodes
        isActive = true
        poll()
        return true
    }

    func stop() {
        guard isActive else { return }
        isActive = false
        pollTask?.cancel()
        pollTask = nil
        session = nil
        targets = []
        labels = []
        overlay.hide()
        interceptor.stop()
        onExit()
    }

    private func poll() {
        pollTask = Task { [weak self] in
            let started = ContinuousClock.now
            var wasShowing = false
            var previous: [MissionControlTarget]?
            while !Task.isCancelled {
                let displays = await Blocking.run { MissionControlQuery.displays() }
                guard let self, !Task.isCancelled, self.isActive else { return }

                if displays.isEmpty {
                    // Closed, or it never opened.
                    if wasShowing || ContinuousClock.now - started > Self.openingGrace {
                        self.log.notice("Mission Control is not showing, leaving")
                        self.stop()
                        return
                    }
                } else {
                    wasShowing = true
                    // Every display shows its own overview, and all of them get labels at once.
                    let current = displays.flatMap(\.targets)
                    // Labels are drawn once two readings agree, so they do not chase an animation.
                    if current == previous, current != self.targets {
                        self.present(current)
                    }
                    previous = current
                }
                try? await Task.sleep(for: self.targets.isEmpty ? Self.openingInterval : Self.pollInterval)
            }
        }
    }

    private func present(_ found: [MissionControlTarget]) {
        log.notice("Labelling \(found.count) Mission Control items")
        targets = found
        labels = HintLabelGenerator.labels(count: found.count, alphabet: settings.hintAlphabet)
        guard !found.isEmpty, labels.count == found.count else {
            session = nil
            overlay.hide()
            return
        }
        session = MissionControlSession(labels: labels)
        overlay.showHints(zip(labels, found).map { HintItem(label: $0, point: $1.labelPoint) })
        let elapsed = (ContinuousClock.now - hotkeyAt).description
        log.notice("Mission Control labels after \(elapsed, privacy: .public)")
    }

    /// Returns false to let the key go on.
    private func handle(_ stroke: KeyStroke) -> Bool {
        if onKey(stroke) { return true }

        guard var current = session else {
            // Nothing is labelled yet: only leaving makes sense.
            if stroke.keyCode == KeyCode.escape {
                leaveOverview()
            } else if !stroke.modifiers.isDisjoint(with: [.command, .control, .option]) {
                stop()
                return false
            }
            return true
        }
        let event = current.handle(stroke)
        session = current

        switch event {
        case let .updated(prefix):
            overlay.update(prefix: prefix)
        case let .matched(index):
            open(targets[index])
        case .exit:
            leaveOverview()
        case .passThrough:
            stop()
            return false
        case .rejected, .ignored:
            break
        }
        return true
    }

    private func open(_ target: MissionControlTarget) {
        let log = log
        stop()
        Task {
            if await !Blocking.run({ target.press() }) {
                log.error("Mission Control did not accept the selection")
            }
        }
    }

    /// Esc ends the labels and the overview together, as it does without vimaction.
    private func leaveOverview() {
        stop()
        KeySynthesizer.press(keyCode: KeyCode.escape)
    }
}
