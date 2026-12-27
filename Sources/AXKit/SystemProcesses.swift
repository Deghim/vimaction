// SPDX-License-Identifier: GPL-3.0-only

import AppKit
import VimactionCore

/// Tells which processes and windows belong to the system's security prompts.
public enum SystemProcesses {
    public static func isPrompt(pid: pid_t) -> Bool {
        SystemPrompts.isPrompt(
            bundleID: NSRunningApplication(processIdentifier: pid)?.bundleIdentifier, executablePath: executablePath(pid))
    }

    /// The windows of other applications that cover `point`, front to back.
    public static func windows(at point: CGPoint) -> [StackedWindow] {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
        let ownPID = ProcessInfo.processInfo.processIdentifier
        return list.compactMap { entry in
            guard let pid = (entry[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value, pid != ownPID,
                let layer = (entry[kCGWindowLayer as String] as? NSNumber)?.intValue,
                let bounds = entry[kCGWindowBounds as String] as? NSDictionary,
                let frame = CGRect(dictionaryRepresentation: bounds), frame.contains(point),
                ((entry[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 1) > 0
            else { return nil }
            return StackedWindow(
                pid: pid, layer: layer, isPrompt: isPrompt(pid: pid),
                isFileDialog: SystemPrompts.isFileDialog(executablePath: executablePath(pid)))
        }
    }

    private static func executablePath(_ pid: pid_t) -> String? {
        var buffer = [UInt8](repeating: 0, count: 4096)
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        return length > 0 ? String(decoding: buffer.prefix(Int(length)), as: UTF8.self) : nil
    }
}
