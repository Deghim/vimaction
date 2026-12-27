// SPDX-License-Identifier: GPL-3.0-only

import AXKit
import AppKit
import InputKit
import OverlayKit
import ScreenVision
import VimactionCore
import os

/// Owns the global shortcut, makes sure at most one mode is active and closes it when
/// keeping the keyboard would be wrong.
@MainActor
final class ModeCoordinator {
    private static let idleLimit: Duration = .seconds(10)
    private static let secureInputMessage = "La entrada segura está activa (por ejemplo, en un campo de contraseña). No se pueden usar las etiquetas."

    private let log = Logger(subsystem: "io.github.deghim.vimaction", category: "mode")
    private let signposter = OSSignposter(subsystem: "io.github.deghim.vimaction", category: "latency")
    private let settings: Settings
    private let memory = LabelMemory()
    private let hotkeys = GlobalHotkeys()
    private let overlay = OverlayController()
    private let interceptor = KeyInterceptor()
    /// Leaves the active mode. Nil while no mode is active.
    private var stopActive: (@MainActor () -> Void)?
    private var watchdog: Task<Void, Never>?
    private var extrasScan: Task<Void, Never>?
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
        AXElement.setGlobalMessagingTimeout()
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

    /// Does ahead of time everything the first activation would otherwise wait for. Runs at
    /// launch and after waking.
    func warmUp() {
        guard stopActive == nil else { return }
        overlay.prepare(labels: HintLabelGenerator.labels(count: 300, alphabet: settings.hintAlphabet))
        guard AXPermission.isGranted else { return }
        interceptor.prepare()
        scanExtras(after: .zero)
        Task.detached(priority: .utility) { await ScreenTextDetector.warmUp() }

        guard let application = currentTarget() else { return }
        let pid = application.processIdentifier
        let includesDock = settings.hintDock
        Blocking.queue.async {
            _ = MissionControlQuery.isShowing()
            var query = AXElementQuery(deadline: .now)
            query.includesDock = includesDock
            query.enhancesEmptyTrees = false
            let flag = CancelFlag()
            for reader in query.readers(pid: pid) {
                _ = reader.read(flag)
            }
        }
    }

    /// Menu bar extras appear and go with applications, so that is when they are looked for.
    private func scanExtras(after delay: Duration) {
        extrasScan?.cancel()
        extrasScan = Task {
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            Blocking.queue.async { AXElementQuery.scanMenuBarExtras() }
        }
    }

    // MARK: Activation

    /// Activates label mode, or leaves it when it is already active.
    private func toggle() {
        let hotkeyAt = ContinuousClock.now
        signposter.emitEvent("shortcut")
        if stopActive != nil { return close("shortcut pressed again") }

        guard AXPermission.isGranted else {
            return refuse("Falta el permiso de Accesibilidad. Actívalo en Ajustes del Sistema > Privacidad y seguridad > Accesibilidad.")
        }
        // Event taps receive nothing while a password field holds secure input.
        guard !SecureInput.isEnabled else { return refuse(Self.secureInputMessage) }
        guard let application = currentTarget() else { return refuse("No hay ninguna app activa en la que mostrar etiquetas.") }
        guard !SystemProcesses.isPrompt(pid: application.processIdentifier) else {
            return refuse("No se muestran etiquetas en los avisos de seguridad del sistema.")
        }

        let controller = HintModeController(
            application: application, overlay: overlay, interceptor: interceptor, settings: settings, memory: memory,
            hotkeyAt: hotkeyAt,
            onKey: { [weak self] stroke in self?.consume(stroke) ?? false },
            onFailure: { [weak self] in self?.tapFailed() },
            onMissionControl: { [weak self] in self?.activateMissionControl(hotkeyAt: hotkeyAt) },
            onExit: { [weak self] in self?.ended() }
        )
        began(application.processIdentifier) { controller.stop() }
        guard controller.start() else {
            ended()
            return refuse("No se pudo capturar el teclado.")
        }
    }

    private func activateMissionControl(hotkeyAt: ContinuousClock.Instant) {
        let controller = MissionControlModeController(
            overlay: overlay, interceptor: interceptor, settings: settings, hotkeyAt: hotkeyAt,
            onKey: { [weak self] stroke in self?.consume(stroke) ?? false },
            onFailure: { [weak self] in self?.tapFailed() },
            onExit: { [weak self] in self?.ended() }
        )
        began(NSWorkspace.shared.frontmostApplication?.processIdentifier) { controller.stop() }
        guard controller.start() else {
            ended()
            return refuse("No se pudo capturar el teclado.")
        }
    }

    private func tapFailed() {
        close("the event tap was disabled", notice: "macOS desactivó la captura del teclado.")
    }

    private func began(_ pid: pid_t?, stop: @escaping @MainActor () -> Void) {
        stopActive = stop
        targetPID = pid
        watch()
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
        // After the activation, so that it costs the labels nothing.
        Task.detached(priority: .utility) { await ScreenTextDetector.refreshWindowListIfStale() }
        // Given a moment for the reads under way to finish.
        Task {
            try? await Task.sleep(for: .seconds(1))
            log.notice("Live hint controllers: \(HintModeController.liveCount)")
        }
    }

    /// The one way a mode is closed from outside.
    private func close(_ reason: String, notice: String? = nil) {
        guard let stopActive else { return }
        log.notice("Closing: \(reason, privacy: .public)")
        stopActive()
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
        ]
        for (center, name, reason) in closing {
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.close(reason) }
            }
        }
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) {
            [weak self] _ in
            MainActor.assumeIsolated {
                self?.close("the displays changed")
                self?.warmUp()
            }
        }
        workspace.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.warmUp() }
        }
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                if note.name == NSWorkspace.didTerminateApplicationNotification,
                    let application = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                {
                    AccessibilityActivator.forget(pid: application.processIdentifier)
                }
                // A new application needs a moment before it adds its icon.
                MainActor.assumeIsolated { self?.scanExtras(after: .seconds(2)) }
            }
        }
    }

    // MARK: Keys

    /// The frontmost application, unless it is this app.
    private func currentTarget() -> NSRunningApplication? {
        let application = NSWorkspace.shared.frontmostApplication
        return application?.processIdentifier == ProcessInfo.processInfo.processIdentifier ? nil : application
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
