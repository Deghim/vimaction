// SPDX-License-Identifier: GPL-3.0-only

/// Gathers what several sources find until the labels are shown, which happens once.
/// Whatever arrives later is turned away.
public struct RevealBatch<Item: Sendable>: Sendable {
    /// The ranks of the sources that have not answered yet.
    public private(set) var pending: Set<Int> = []
    public private(set) var isRevealed = false
    private var found: [Int: [Item]] = [:]

    public init() {}

    public var isComplete: Bool { pending.isEmpty }

    /// Announces a source. Sources with a lower rank come first and so get the shorter labels.
    public mutating func expect(_ rank: Int) {
        pending.insert(rank)
    }

    /// Takes a source's answer. Returns false when it is too late to be shown.
    @discardableResult
    public mutating func add(_ items: [Item], rank: Int) -> Bool {
        pending.remove(rank)
        guard !isRevealed else { return false }
        found[rank] = items
        return true
    }

    /// Everything that arrived in time, by rank. Nil after the first call.
    public mutating func reveal() -> [Item]? {
        guard !isRevealed else { return nil }
        isRevealed = true
        defer { found = [:] }
        return found.keys.sorted().flatMap { found[$0] ?? [] }
    }
}
