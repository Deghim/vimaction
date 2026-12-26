// SPDX-License-Identifier: GPL-3.0-only

import AXKit
import AppKit
import OverlayKit
import ScreenVision
import ServiceManagement
import VimactionCore
import os

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let log = Logger(subsystem: "io.github.deghim.vimaction", category: "app")
    private var statusItem: NSStatusItem?
    private var permissionTimer: Timer?
    private var modes: ModeCoordinator?
    private let accessibilityItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let loginItem = NSMenuItem(title: "Abrir al iniciar sesión", action: #selector(toggleLaunchAtLogin), keyEquivalent: "")

    func applicationDidFinishLaunching(_ notification: Notification) {
        setUpStatusItem()
        let (settings, configNotice) = loadSettings()
        let modes = ModeCoordinator(settings: settings)
        self.modes = modes
        var notices = [configNotice, modes.start()].compactMap { $0 }

        if AXPermission.request() {
            permissionGranted()
        } else {
            log.notice("Accessibility permission missing, waiting for the user to grant it")
            notices.append("Falta el permiso de Accesibilidad. Actívalo en Ajustes del Sistema > Privacidad y seguridad > Accesibilidad.")
            waitForPermission()
        }
        if !ScreenTextDetector.hasPermission {
            notices.append("Sin el permiso de Grabación de pantalla no se etiqueta el texto en pantalla.")
        }
        if !notices.isEmpty {
            Toast.show(notices.joined(separator: "\n"), for: .seconds(8))
        }
    }

    // MARK: Config file

    /// Reads `~/.config/vimaction/config.json`, creating it with the defaults when it is missing.
    private func loadSettings() -> (Settings, String?) {
        let manager = FileManager.default
        let url = manager.homeDirectoryForCurrentUser.appendingPathComponent(".config/vimaction/config.json")
        do {
            if !manager.fileExists(atPath: url.path) {
                try manager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try Settings.defaultFile.write(to: url, atomically: true, encoding: .utf8)
            }
            let loaded = try Settings.load(Data(contentsOf: url))
            if loaded.isUnreadable {
                return (loaded.settings, "config.json no es un JSON válido. Se usan los valores por defecto.")
            }
            guard !loaded.invalidFields.isEmpty else { return (loaded.settings, nil) }
            let fields = loaded.invalidFields.joined(separator: ", ")
            return (loaded.settings, "Campos no válidos en config.json: \(fields). Se usa el valor por defecto.")
        } catch {
            log.error("Could not read the config file: \(error.localizedDescription, privacy: .public)")
            return (Settings(), "No se pudo leer config.json. Se usan los valores por defecto.")
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        permissionTimer?.invalidate()
    }

    // MARK: Status item

    private func setUpStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.image = NSImage(systemSymbolName: "v.square", accessibilityDescription: "vimaction")

        let menu = NSMenu()
        menu.delegate = self
        menu.addItem(accessibilityItem)
        menu.addItem(.separator())
        loginItem.target = self
        menu.addItem(loginItem)
        menu.addItem(NSMenuItem(title: "Salir de vimaction", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        item.menu = menu
        statusItem = item
    }

    @objc private func toggleLaunchAtLogin() {
        let service = SMAppService.mainApp
        do {
            switch service.status {
            case .enabled: try service.unregister()
            case .requiresApproval: SMAppService.openSystemSettingsLoginItems()
            default: try service.register()
            }
        } catch {
            log.error("Could not change launch at login: \(error.localizedDescription, privacy: .public)")
        }
    }

    // MARK: Permission

    private func waitForPermission() {
        permissionTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, AXPermission.isGranted else { return }
                self.permissionTimer?.invalidate()
                self.permissionTimer = nil
                self.permissionGranted()
            }
        }
    }

    private func permissionGranted() {
        log.notice("Accessibility permission granted")
        if !ScreenTextDetector.hasPermission {
            ScreenTextDetector.requestPermission()
        }
        // Loads the recognition model in the background, so the first activation does not wait for it.
        Task.detached(priority: .utility) {
            await ScreenTextDetector.warmUp()
        }
    }
}

extension AppDelegate: NSMenuDelegate {
    func menuNeedsUpdate(_ menu: NSMenu) {
        accessibilityItem.title = AXPermission.isGranted ? "Accesibilidad: concedida" : "Accesibilidad: sin permiso"
        loginItem.state = SMAppService.mainApp.status == .enabled ? .on : .off
    }
}
