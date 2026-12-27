// SPDX-License-Identifier: GPL-3.0-only

import Foundation
import ScreenVision
import VimactionCore

/// Finds on-screen text that the accessibility tree does not expose.
struct VisionAugmenter: Sendable {
    /// The text of `window`. Empty without the Screen Recording permission.
    func elements(in window: FrontWindow, share: Double) async throws -> [ElementSnapshot] {
        guard ScreenTextDetector.hasPermission else { return [] }
        let regions = try await ScreenTextDetector.textRegions(of: window, share: share)
        return regions.map { ElementSnapshot(role: "VisionText", frame: $0.frame, searchText: $0.text, source: .vision) }
    }
}
