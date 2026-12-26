// SPDX-License-Identifier: GPL-3.0-only

import AXKit
import AppKit
import InputKit
import OverlayKit
import VimactionCore
import os

/// Owns the global shortcut and makes sure at most one mode is active.
@MainActor
final class ModeCoordinator {
    private let log = Logger(subsystem: "io.github.deghim.vimaction", category: "mode")
    private let latency = Logger(subsystem: "io.github.deghim.vimaction", category: "latency")
    private let settings = Settings()
    private let memory = LabelMemory()
    private let hotkeys = GlobalHotkeys()
    private let overlay = OverlayController()
    private let interceptor = KeyInterceptor()
    private var pendingActivation: Task<Void, Never>?
    /// Leaves the active mode. Nil while no mode is active.
    private var stopActive: (@MainActor () -> Void)?

    /// Registers the shortcut. Call once the Accessibility permission is granted.
    func start() {
        overlay.style.fontSize = settings.hintFontSize
        overlay.style.cornerRadius = settings.hintCornerRadius

        let shortcut = settings.hintShortcut
        let registered = hotkeys.register(keyCode: shortcut.keyCode, modifiers: shortcut.modifiers) { [weak self] in
            self?.toggle()
        }
        if registered {
            log.notice("Registered \(shortcut.displayString, privacy: .public)")
        } else {
            log.error("Could not register \(shortcut.displayString, privacy: .public); another application may own it")
        }
    }

    /// Activates label mode, or leaves it when it is already active.
    private func toggle() {
        let hotkeyAt = ContinuousClock.now
        pendingActivation?.cancel()
        pendingActivation = nil
        if let stopActive { return stopActive() }

        guard AXPermission.isGranted else { return refuse("the Accessibility permission is missing") }
        // Event taps receive nothing while a password field holds secure input.
        guard !SecureInput.isEnabled else { return refuse("secure input is active") }

        // Mission Control belongs to no application, so the usual target would be the wrong one.
        // Asking for it is a cross-process request, which the main thread must not wait for.
        pendingActivation = Task { [weak self] in
            let isShowing = await Task.detached { MissionControlQuery.isShowing() }.value
            guard let self, !Task.isCancelled, self.stopActive == nil else { return }
            self.pendingActivation = nil
            let elapsed = (ContinuousClock.now - hotkeyAt).description
            self.latency.notice("missionControlCheck: \(elapsed, privacy: .public)")
            self.activate(inMissionControl: isShowing, hotkeyAt: hotkeyAt)
        }
    }

    private func activate(inMissionControl: Bool, hotkeyAt: ContinuousClock.Instant) {
        let onShortcut: @MainActor (KeyStroke) -> Bool = { [weak self] stroke in
            self?.handleShortcut(stroke) ?? false
        }
        let onExit: @MainActor () -> Void = { [weak self] in
            self?.stopActive = nil
        }

        let started: Bool
        let stop: @MainActor () -> Void
        if inMissionControl {
            let controller = MissionControlModeController(
                overlay: overlay, interceptor: interceptor, settings: settings, onShortcut: onShortcut, onExit: onExit
            )
            started = controller.start()
            stop = { controller.stop() }
        } else {
            guard currentTarget() != nil else { return refuse("the frontmost application is missing or is vimaction itself") }
            var query = AXElementQuery()
            query.includesDock = settings.hintDock
            query.usesEnhancedInterface = settings.compatibilityMode
            let controller = HintModeController(
                query: query, vision: VisionAugmenter(), overlay: overlay, interceptor: interceptor, settings: settings,
                memory: memory, hotkeyAt: hotkeyAt,
                target: { [weak self] in self?.currentTarget() }, onShortcut: onShortcut, onExit: onExit
            )
            started = controller.start()
            stop = { controller.stop() }
        }

        guard started else { return refuse("the keyboard could not be intercepted") }
        stopActive = stop
    }

    /// The frontmost application, unless it is this app.
    private func currentTarget() -> ModeTarget? {
        let ownPID = ProcessInfo.processInfo.processIdentifier
        guard let application = NSWorkspace.shared.frontmostApplication,
            application.processIdentifier != ownPID
        else { return nil }
        let otherPIDs = NSWorkspace.shared.runningApplications
            .map(\.processIdentifier)
            .filter { $0 != ownPID && $0 != application.processIdentifier }
        return ModeTarget(application: application, otherPIDs: otherPIDs)
    }

    /// While a mode is active its event tap sees the shortcut before the system does,
    /// so it is recognised here. Returns true when the key stroke was the shortcut.
    private func handleShortcut(_ stroke: KeyStroke) -> Bool {
        guard settings.hintShortcut.matches(stroke) else { return false }
        if !stroke.isRepeat {
            toggle()
        }
        return true
    }

    private func refuse(_ reason: String) {
        log.notice("Not activating: \(reason, privacy: .public)")
    }
}
