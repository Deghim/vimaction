// SPDX-License-Identifier: GPL-3.0-only

import AXKit
import AppKit
import VimactionCore

/// What the modes share when they reach into windows that do not have the keyboard focus.
@MainActor
enum BackgroundWindows {
    /// The longest a window that was brought forward is waited for before it is clicked.
    private static let settleLimit: Duration = .milliseconds(150)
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
    static func bringForward(_ window: BackgroundWindow) async {
        await Blocking.run { window.raise() }
        NSRunningApplication(processIdentifier: window.pid)?.activate()
        let started = ContinuousClock.now
        // Even a window already in front needs a moment to listen.
        try? await Task.sleep(for: .milliseconds(20))
        while ContinuousClock.now - started < settleLimit {
            if NSWorkspace.shared.frontmostApplication?.processIdentifier == window.pid,
                await Blocking.run({ window.isInFront })
            {
                return
            }
            try? await Task.sleep(for: .milliseconds(10))
        }
    }
}
