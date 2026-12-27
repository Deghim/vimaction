// SPDX-License-Identifier: GPL-3.0-only

/// A window that covers some point, in the order they are stacked there.
public struct StackedWindow: Sendable {
    public let pid: Int32
    public let layer: Int
    public let isPrompt: Bool
    public let isFileDialog: Bool

    public init(pid: Int32, layer: Int, isPrompt: Bool = false, isFileDialog: Bool = false) {
        self.pid = pid
        self.layer = layer
        self.isPrompt = isPrompt
        self.isFileDialog = isFileDialog
    }
}

/// The system's security prompts, which are never labelled or clicked.
public enum SystemPrompts {
    private static let bundleIDs: Set<String> = [
        "com.apple.SecurityAgent", "com.apple.UserNotificationCenter", "com.apple.coreservices.uiagent",
        "com.apple.LocalAuthentication.UIAgent", "com.apple.LocalAuthenticationRemoteService",
        "com.apple.accessibility.universalAccessAuthWarn",
    ]
    private static let executables: Set<String> = [
        "SecurityAgent", "UserNotificationCenter", "CoreServicesUIAgent", "coreauthd", "coreautha",
        "LocalAuthenticationRemoteService", "universalAccessAuthWarn",
    ]
    /// Modal panels and everything below: overlays of other tools live higher and let clicks through.
    private static let ordinaryLayers = 0...8

    /// Matches by bundle identifier, or by the name of an executable that is part of the system:
    /// anyone can give a program of their own the same name.
    public static func isPrompt(bundleID: String?, executablePath: String?) -> Bool {
        if let bundleID, bundleIDs.contains(bundleID) { return true }
        return systemExecutable(executablePath).map(executables.contains) ?? false
    }

    /// The system draws the open and save panels of sandboxed applications in a process of its own.
    public static func isFileDialog(executablePath: String?) -> Bool {
        systemExecutable(executablePath)?.contains("openAndSavePanelService") ?? false
    }

    private static func systemExecutable(_ path: String?) -> String? {
        guard let path, path.hasPrefix("/System/") else { return nil }
        return path.split(separator: "/").last.map(String.init)
    }

    /// Whether the mouse may click an element of the process `pid`, given the windows that
    /// cover the point, front to back.
    public static func allowsClick(source: ElementSource, pid: Int32, windows: [StackedWindow]) -> Bool {
        let isContent = source == .window || source == .vision
        for window in windows {
            if window.isPrompt { return false }
            if isContent {
                if window.pid == pid || window.isFileDialog { return true }
                if ordinaryLayers.contains(window.layer) { return false }
            } else if ordinaryLayers.contains(window.layer) {
                // The menu bar, the Dock, notifications and menus belong to other processes.
                return true
            }
        }
        return !isContent
    }
}
