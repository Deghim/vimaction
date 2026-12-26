// SPDX-License-Identifier: GPL-3.0-only

import Foundation

/// The label one element of one application keeps.
public struct StableLabelEntry: Codable, Equatable, Sendable {
    public var bundleID: String
    public var fingerprint: String
    public var label: String
    public var lastUsed: Date

    var id: String { "\(bundleID)|\(fingerprint)" }
}

/// The remembered labels of every application, and the rules for changing them.
public struct StableLabelBook: Equatable, Sendable {
    public private(set) var entries: [StableLabelEntry]
    /// The most entries kept. Beyond it, the ones unused longest go first.
    public let capacity: Int

    public init(entries: [StableLabelEntry] = [], capacity: Int = 2000) {
        self.entries = entries
        self.capacity = capacity
    }

    /// Labels for `elements`, reusing remembered ones where possible.
    /// `reserve` extra labels follow, for elements that are not known yet.
    /// - Parameters:
    ///   - bundleIDs: the application each element belongs to, one per element.
    ///   - useMemory: false hands out fresh labels, as when stable labels are switched off.
    ///   - excludedLead: a letter no label may start with; see `StableLabels.assign`.
    public func assign(
        to elements: [ElementSnapshot],
        bundleIDs: [String],
        alphabet: String,
        reserve: Int = 0,
        useMemory: Bool = true,
        excludedLead: Character? = nil
    ) -> [String] {
        var memory: [String: String] = [:]
        if useMemory {
            let involved = Set(bundleIDs)
            for entry in entries where involved.contains(entry.bundleID) {
                memory[entry.id] = entry.label
            }
        }
        // The same text in two applications is two different elements, so the application is part of the key.
        let fingerprints = zip(elements, bundleIDs).map { element, bundleID in
            StableLabels.fingerprint(of: element).map { "\(bundleID)|\($0)" }
        }
        return StableLabels.assign(
            fingerprints: fingerprints + [String?](repeating: nil, count: reserve),
            alphabet: alphabet,
            memory: memory,
            excludedLead: excludedLead
        )
    }

    /// Notes that `element` was just clicked under `label`. Returns false when the element
    /// cannot be told apart and nothing was noted.
    @discardableResult
    public mutating func remember(_ label: String, for element: ElementSnapshot, bundleID: String, now: Date) -> Bool {
        guard !bundleID.isEmpty, let fingerprint = StableLabels.fingerprint(of: element) else { return false }
        if let index = entries.firstIndex(where: { $0.bundleID == bundleID && $0.fingerprint == fingerprint }) {
            entries[index].label = label
            entries[index].lastUsed = now
        } else {
            entries.append(StableLabelEntry(bundleID: bundleID, fingerprint: fingerprint, label: label, lastUsed: now))
            trim()
        }
        return true
    }

    /// Drops the labels that went unused longest once there are too many.
    private mutating func trim() {
        let excess = entries.count - capacity
        guard excess > 0 else { return }
        let dropped = Set(entries.sorted { $0.lastUsed < $1.lastUsed }.prefix(excess).map(\.id))
        entries.removeAll { dropped.contains($0.id) }
    }
}
