// SPDX-License-Identifier: GPL-3.0-only

import AXKit
import AppKit
import InputKit
import OverlayKit
import VimactionCore
import os

/// Owns the global shortcut, makes sure at most one mode is active and closes it when
/// keeping the keyboard would be wrong.
@MainActor
final class ModeCoordinator {
    private static let idleLimit: Duration = .seconds(10)
    private static let secureInputMessage = "La entrada segura está activa (por ejemplo, en un campo de contraseña). No se pueden usar las etiquetas."

    private let log = Logger(subsystem: "io.github.deghim.vimaction", category: "mode")
    private let latency = Logger(subsystem: "io.github.deghim.vimaction", category: "latency")
    private let settings: Settings
    private let memory = LabelMemory()
    private let hotkeys = GlobalHotkeys()
    private let overlay = OverlayController()
    private let interceptor = KeyInterceptor()
    private var pendingActivation: Task<Void, Never>?
    /// Leaves the active mode. Nil while no mode is active.
    private var stopActive: (@MainActor () -> Void)?
    private var watchdog: Task<Void, Never>?
    private var lastKey = ContinuousClock.now
    /// The application that was in front when the shortcut was pressed.
    private var targetPID: pid_t?

    init(settings: Settings) {
        self.settings = settings
    }

    /// Registers the shortcut and watches for what closes a mode.
    /// Returns what the user should be told about the shortcut, if anything.
    func start() -> String? {
        overlay.style.fontSize = settings.hintFontSize
        overlay.style.cornerRadius = settings.hintCornerRadius
        observe()

        let shortcut = settings.hintShortcut
        let taken = GlobalHotkeys.isUsedBySystem(keyCode: shortcut.keyCode, modifiers: shortcut.modifiers)
        let registered = hotkeys.register(keyCode: shortcut.keyCode, modifiers: shortcut.modifiers) { [weak self] in
            self?.toggle()
        }
        log.notice("Shortcut \(shortcut.displayString, privacy: .public): registered \(registered), used by the system \(taken)")
        guard taken || !registered else { return nil }
        return "El atajo \(shortcut.displayString) ya lo usa macOS u otra app. Cámbialo en ~/.config/vimaction/config.json."
    }

    // MARK: Activation

    /// Activates label mode, or leaves it when it is already active.
    private func toggle() {
        let hotkeyAt = ContinuousClock.now
        if stopActive != nil || pendingActivation != nil { return close("shortcut pressed again") }

        guard AXPermission.isGranted else {
            return refuse("Falta el permiso de Accesibilidad. Actívalo en Ajustes del Sistema > Privacidad y seguridad > Accesibilidad.")
        }
        // Event taps receive nothing while a password field holds secure input.
        guard !SecureInput.isEnabled else { return refuse(Self.secureInputMessage) }
        targetPID = NSWorkspace.shared.frontmostApplication?.processIdentifier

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
        let onKey: @MainActor (KeyStroke) -> Bool = { [weak self] stroke in self?.consume(stroke) ?? false }
        let onFailure: @MainActor () -> Void = { [weak self] in
            self?.close("the event tap was disabled", notice: "macOS desactivó la captura del teclado.")
        }
        let onExit: @MainActor () -> Void = { [weak self] in self?.ended() }

        let start: @MainActor () -> Bool
        let stop: @MainActor () -> Void
        if inMissionControl {
            let controller = MissionControlModeController(
                overlay: overlay, interceptor: interceptor, settings: settings, onKey: onKey, onFailure: onFailure, onExit: onExit
            )
            start = { controller.start() }
            stop = { controller.stop() }
        } else {
            guard currentTarget() != nil else { return refuse("No hay ninguna app activa en la que mostrar etiquetas.") }
            let activator = AccessibilityActivator()
            var query = AXElementQuery(activator: activator)
            query.includesDock = settings.hintDock
            let controller = HintModeController(
                query: query, vision: VisionAugmenter(), overlay: overlay, interceptor: interceptor, settings: settings,
                memory: memory, hotkeyAt: hotkeyAt, activator: activator,
                target: { [weak self] in self?.currentTarget() }, onKey: onKey, onFailure: onFailure, onExit: onExit
            )
            start = { controller.start() }
            stop = { controller.stop() }
        }

        // Set before starting, so that nothing the mode does finds the coordinator half ready.
        stopActive = stop
        watch()
        guard start() else {
            ended()
            return refuse("No se pudo capturar el teclado.")
        }
    }

    /// Closes the mode when secure input starts or nothing is typed for too long.
    private func watch() {
        lastKey = .now
        watchdog?.cancel()
        watchdog = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(200))
                guard let self, !Task.isCancelled else { return }
                if SecureInput.isEnabled {
                    self.close("secure input started", notice: Self.secureInputMessage)
                } else if ContinuousClock.now - self.lastKey >= Self.idleLimit {
                    self.close("idle")
                }
            }
        }
    }

    private func ended() {
        stopActive = nil
        watchdog?.cancel()
        watchdog = nil
    }

    /// The one way a mode is closed from outside.
    private func close(_ reason: String, notice: String? = nil) {
        guard stopActive != nil || pendingActivation != nil else { return }
        log.notice("Closing: \(reason, privacy: .public)")
        pendingActivation?.cancel()
        pendingActivation = nil
        stopActive?()
        if let notice { Toast.show(notice) }
    }

    private func refuse(_ message: String) {
        log.notice("Not activating: \(message, privacy: .public)")
        Toast.show(message)
    }

    // MARK: What closes a mode

    private func observe() {
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            let pid = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.processIdentifier
            MainActor.assumeIsolated {
                if let self, pid != self.targetPID { self.close("another application came forward") }
            }
        }
        let closing: [(NotificationCenter, Notification.Name, String)] = [
            (workspace, NSWorkspace.activeSpaceDidChangeNotification, "the Space changed"),
            (workspace, NSWorkspace.willSleepNotification, "going to sleep"),
            (workspace, NSWorkspace.screensDidSleepNotification, "the screens went to sleep"),
            (.default, NSApplication.didChangeScreenParametersNotification, "the displays changed"),
        ]
        for (center, name, reason) in closing {
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.close(reason) }
            }
        }
    }

    // MARK: Keys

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

    /// Every key of an active mode passes here first. While the event tap sees the shortcut
    /// before the system does, it is recognised here. Returns true when the key was the shortcut.
    private func consume(_ stroke: KeyStroke) -> Bool {
        lastKey = .now
        guard settings.hintShortcut.matches(stroke) else { return false }
        if !stroke.isRepeat {
            close("shortcut pressed again")
        }
        return true
    }
}
