// SPDX-License-Identifier: GPL-3.0-only

import CoreGraphics

/// How much of each window's capture is worth recognising, learnt from whether the text
/// arrived in time. A window that keeps missing is left alone until its size changes.
public struct RecognitionBudget: Sendable {
    private struct Record {
        let size: CGSize
        var lowered = 0
        var missesInARow = 0
    }

    private static let step = 0.6
    private static let mostLowered = 2
    private static let mostMisses = 3

    private var records: [UInt32: Record] = [:]

    public init() {}

    /// The fraction of the usual pixels to capture of this window, or nil to skip it.
    public mutating func share(window: UInt32, size: CGSize) -> Double? {
        let record = records[window].flatMap { $0.size == size ? $0 : nil } ?? Record(size: size)
        records[window] = record
        guard record.missesInARow < Self.mostMisses else { return nil }
        return (0..<record.lowered).reduce(1) { share, _ in share * Self.step }
    }

    public mutating func missed(window: UInt32) {
        guard var record = records[window] else { return }
        record.lowered = min(record.lowered + 1, Self.mostLowered)
        record.missesInARow += 1
        records[window] = record
    }

    public mutating func arrived(window: UInt32) {
        records[window]?.missesInARow = 0
    }
}
