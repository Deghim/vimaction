// SPDX-License-Identifier: GPL-3.0-only

/// Holds back the work that would compete with the front window. An application answers
/// accessibility one request at a time, so its other windows wait until the front one is read.
public struct FrontFirst<Work> {
    private var isFrontRead = false
    private var held: [Work] = []

    public init() {}

    /// Returns the work when it may start now.
    public mutating func submit(_ work: Work, sameApplication: Bool) -> Work? {
        guard sameApplication, !isFrontRead else { return work }
        held.append(work)
        return nil
    }

    /// The front window is read: returns what was waiting for it, in the order submitted.
    public mutating func frontFinished() -> [Work] {
        isFrontRead = true
        defer { held = [] }
        return held
    }
}
