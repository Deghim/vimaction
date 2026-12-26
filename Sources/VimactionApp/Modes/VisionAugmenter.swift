// SPDX-License-Identifier: GPL-3.0-only

import AXKit
import Foundation
import ScreenVision
import VimactionCore
import os

/// Finds on-screen text that the accessibility tree does not expose.
///
/// Recognition takes a while, so it runs after the regular labels are already on screen
/// and its results are added to them.
struct VisionAugmenter: Sendable {
    /// Extra elements for the focused window of `pid`, excluding anything `existing` already covers.
    /// Returns nothing when detection is not permitted or fails.
    func additionalElements(pid: pid_t, existing: [ElementSnapshot]) async -> [ElementSnapshot] {
        let log = Logger(subsystem: "io.github.deghim.vimaction", category: "latency")

        guard ScreenTextDetector.hasPermission else {
            log.notice("textRecognition: skipped, no Screen Recording permission")
            return []
        }
        guard let windowFrame = AXElementQuery.focusedWindowFrame(pid: pid) else { return [] }

        let started = ContinuousClock.now
        let regions: [TextRegion]
        do {
            regions = try await ScreenTextDetector.textRegions(pid: pid, windowFrame: windowFrame)
        } catch is CancellationError {
            return []
        } catch {
            log.error("textRecognition failed: \(error.localizedDescription, privacy: .public)")
            return []
        }

        let windowFrames = existing.filter { $0.source == .window }.map(\.clippedFrame)
        let kept = VisionMerge.newRegions(regions.map(\.frame), existing: windowFrames)
        let elapsed = (ContinuousClock.now - started).description
        log.notice("textRecognition: \(kept.count) elements from \(regions.count) regions in \(elapsed, privacy: .public)")
        return kept.map { index in
            ElementSnapshot(role: "VisionText", frame: regions[index].frame, searchText: regions[index].text, source: .vision)
        }
    }
}
