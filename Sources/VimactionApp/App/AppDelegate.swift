// SPDX-License-Identifier: GPL-3.0-only

import AXKit
import AppKit
import ScreenVision
import ServiceManagement
import os

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let log = Logger(subsystem: "io.github.deghim.vimaction", category: "app")
    private var statusItem: NSStatusItem?
    private var permissionTimer: Timer?
    private let modes = ModeCoordinator()
    private let accessibilityItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let loginItem = NSMenuItem(title: "Abrir al iniciar sesión", action: #selector(toggleLaunchAtLogin), keyEquivalent: "")

    func applicationDidFinishLaunching(_ notification: Notification) {
        setUpStatusItem()
        if AXPermission.request() {
            permissionGranted()
        } else {
            log.notice("Accessibility permission missing, waiting for the user to grant it")
            waitForPermission()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        permissionTimer?.invalidate()
    }

    // MARK: Status item

    private func setUpStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.image = NSImage(systemSymbolName: "keyboard", accessibilityDescription: "vimaction")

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
        modes.start()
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
