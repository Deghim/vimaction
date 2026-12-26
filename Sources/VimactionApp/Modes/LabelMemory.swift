// SPDX-License-Identifier: GPL-3.0-only

import Foundation
import VimactionCore

/// Keeps the remembered labels in the user defaults. The rules live in `StableLabelBook`.
@MainActor
final class LabelMemory {
    private static let key = "stableLabels"

    private let defaults: UserDefaults
    private(set) var book: StableLabelBook

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let stored = (try? JSONDecoder().decode([StableLabelEntry].self, from: defaults.data(forKey: Self.key) ?? Data())) ?? []
        book = StableLabelBook(entries: stored)
    }

    /// Notes that `element` was just clicked under `label`.
    func remember(_ label: String, for element: ElementSnapshot, bundleID: String) {
        if book.remember(label, for: element, bundleID: bundleID, now: .now) { save() }
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(book.entries) else { return }
        defaults.set(data, forKey: Self.key)
    }
}
