// SPDX-License-Identifier: GPL-3.0-only

import Foundation
import VimactionCore

/// Keeps the remembered labels in the user defaults. The rules live in `StableLabelBook`.
@MainActor
final class LabelMemory {
    private static let key = "rememberedLabels"
    private static let saltKey = "labelSalt"
    /// Held the text of clicked elements as it was, so it is removed.
    private static let obsoleteKey = "stableLabels"

    private let defaults: UserDefaults
    private(set) var book: StableLabelBook

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        defaults.removeObject(forKey: Self.obsoleteKey)
        var salt = defaults.data(forKey: Self.saltKey) ?? Data()
        if salt.count != 32 {
            salt = StableLabelBook.newSalt()
            defaults.set(salt, forKey: Self.saltKey)
        }
        book = StableLabelBook(salt: salt)

        // Decoded off the main thread, so that it does not hold up the launch.
        let stored = defaults.data(forKey: Self.key) ?? Data()
        Task {
            let entries = await Task.detached(priority: .utility) { StableLabelBook.entries(from: stored) }.value
            book.restore(entries)
        }
    }

    /// Notes that `element` was just clicked under `label`.
    func remember(_ label: String, for element: ElementSnapshot, bundleID: String) {
        if book.remember(label, for: element, bundleID: bundleID, now: .now) { save() }
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(book.entries), data.count <= StableLabelBook.maximumStoredSize else { return }
        defaults.set(data, forKey: Self.key)
    }
}
