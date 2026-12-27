// SPDX-License-Identifier: GPL-3.0-only

import CryptoKit
import Foundation

/// The label one element of one application keeps.
public struct StableLabelEntry: Codable, Equatable, Sendable {
    public var bundleID: String
    /// A salted hash of what identifies the element: its text is never stored.
    public var fingerprint: String
    public var label: String
    public var lastUsed: Date

    var id: String { "\(bundleID)|\(fingerprint)" }
}

/// The remembered labels of every application, and the rules for changing them.
public struct StableLabelBook: Equatable, Sendable {
    /// The most bytes of stored labels read back.
    public static let maximumStoredSize = 1 << 20
    private static let maximumEntries = 2000

    public private(set) var entries: [StableLabelEntry]
    /// The most entries kept. Beyond it, the ones unused longest go first.
    public let capacity: Int
    /// Random for each Mac, so that the hashes cannot be looked up elsewhere.
    private let salt: Data

    public init(entries: [StableLabelEntry] = [], capacity: Int = 2000, salt: Data = Data()) {
        self.entries = entries
        self.capacity = capacity
        self.salt = salt
        trim()
    }

    public static func newSalt() -> Data {
        Data((0..<32).map { _ in UInt8.random(in: .min ... .max) })
    }

    /// The entries stored in `data`. Anyone running as the user can write there, so data that
    /// is too large is not decoded, and what does not look like an entry is dropped.
    public static func entries(from data: Data) -> [StableLabelEntry] {
        guard data.count <= maximumStoredSize, let stored = try? JSONDecoder().decode([StableLabelEntry].self, from: data) else {
            return []
        }
        let valid = stored.filter {
            isBundleID($0.bundleID) && $0.fingerprint.count == 64 && $0.fingerprint.allSatisfy(\.isHexDigit) && isLabel($0.label)
        }
        return Array(valid.sorted { $0.lastUsed > $1.lastUsed }.prefix(maximumEntries))
    }

    private static func isBundleID(_ text: String) -> Bool {
        !text.isEmpty && text.count <= 200
    }

    private static func isLabel(_ text: String) -> Bool {
        (1...8).contains(text.count) && text.allSatisfy(\.isLetter)
    }

    /// Adds what was stored earlier. What was noted since then wins.
    public mutating func restore(_ stored: [StableLabelEntry]) {
        let known = Set(entries.map(\.id))
        entries += stored.filter { !known.contains($0.id) }
        trim()
    }

    private func hashed(_ fingerprint: String) -> String {
        SHA256.hash(data: salt + Data(fingerprint.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    /// Labels for `elements`, reusing remembered ones where possible.
    /// - Parameters:
    ///   - bundleIDs: the application each element belongs to, one per element.
    ///   - useMemory: false hands out fresh labels, as when stable labels are switched off.
    public func assign(to elements: [ElementSnapshot], bundleIDs: [String], alphabet: String, useMemory: Bool = true) -> [String] {
        var memory: [String: String] = [:]
        if useMemory {
            let involved = Set(bundleIDs)
            for entry in entries where involved.contains(entry.bundleID) {
                memory[entry.id] = entry.label
            }
        }
        // The same text in two applications is two different elements, so the application is part of the key.
        // Nothing is hashed when there is nothing to look up.
        let fingerprints: [String?] = zip(elements, bundleIDs).map { element, bundleID in
            memory.isEmpty ? nil : StableLabels.fingerprint(of: element).map { "\(bundleID)|\(hashed($0))" }
        }
        return StableLabels.assign(fingerprints: fingerprints, alphabet: alphabet, memory: memory)
    }

    /// Notes that `element` was just clicked under `label`. Returns false when the element
    /// cannot be told apart and nothing was noted.
    @discardableResult
    public mutating func remember(_ label: String, for element: ElementSnapshot, bundleID: String, now: Date) -> Bool {
        guard Self.isBundleID(bundleID), Self.isLabel(label), let plain = StableLabels.fingerprint(of: element) else { return false }
        let fingerprint = hashed(plain)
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
