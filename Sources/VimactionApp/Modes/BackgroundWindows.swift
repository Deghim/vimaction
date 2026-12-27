// SPDX-License-Identifier: GPL-3.0-only

import AXKit
import AppKit
import VimactionCore

/// What the modes share when they reach into windows that do not have the keyboard focus.
@MainActor
enum BackgroundWindows {
    /// The longest a window that was brought forward is waited for before it is clicked.
    private static let settleLimit: Duration = .milliseconds(400)
    /// The most background windows read in one activation, counted from the front.
    static let limit = 12

    /// The application an element of the frontmost application's query belongs to. Most belong
    /// to the frontmost application itself; the Dock's icons are the Dock's.
    nonisolated static func owner(of element: ElementSnapshot, frontmost bundleID: String) -> String {
        element.source == .dock ? "com.apple.dock" : bundleID
    }

    /// Brings `window` and its application to the front and waits until it is there.
    ///
    /// A click on a window in the background only brings it forward in most applications,
    /// so it comes forward first, like it would under a real pointer.
    /// Returns false when it did not get there in time, in which case the mouse must not click.
    static func bringForward(_ window: BackgroundWindow) async -> Bool {
        await Blocking.run { window.raise() }
        NSRunningApplication(processIdentifier: window.pid)?.activate()
        let started = ContinuousClock.now
        // Even a window already in front needs a moment to listen.
        try? await Task.sleep(for: .milliseconds(20))
        while ContinuousClock.now - started < settleLimit {
            if NSWorkspace.shared.frontmostApplication?.processIdentifier == window.pid,
                await Blocking.run({ window.isInFront })
            {
                return true
            }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return false
    }
}
