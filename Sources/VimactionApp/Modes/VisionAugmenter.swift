// SPDX-License-Identifier: GPL-3.0-only

import Foundation
import ScreenVision
import VimactionCore

/// Finds on-screen text that the accessibility tree does not expose.
struct VisionAugmenter: Sendable {
    /// The text of the frontmost window of `pid`. Empty without the Screen Recording permission.
    func elements(pid: pid_t) async throws -> [ElementSnapshot] {
        guard ScreenTextDetector.hasPermission else { return [] }
        let regions = try await ScreenTextDetector.textRegions(pid: pid)
        return regions.map { ElementSnapshot(role: "VisionText", frame: $0.frame, searchText: $0.text, source: .vision) }
    }
}
