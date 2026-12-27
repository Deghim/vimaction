// SPDX-License-Identifier: GPL-3.0-only

import CoreGraphics
import VimactionCore

/// Marks the keyboard events this app posts, so its own event taps let them through.
enum SyntheticEvent {
    /// New on every launch, so that no other program can pass its events off as ours.
    private static let marker = Int64.random(in: 1...Int64.max)

    static func isOurs(_ event: CGEvent) -> Bool {
        event.getIntegerValueField(.eventSourceUserData) == marker
    }

    static func post(_ event: CGEvent) {
        event.setIntegerValueField(.eventSourceUserData, value: marker)
        event.post(tap: .cghidEventTap)
    }
}
