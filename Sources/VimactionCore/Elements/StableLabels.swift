// SPDX-License-Identifier: GPL-3.0-only
/// Keeps the label of an element the same from one activation to the next.
public enum StableLabels {
    /// A key that identifies an element across activations, or nil when nothing tells it apart.
    ///
    /// An element with text is known by its role and that text, wherever it sits: the window
    /// title, the open document or a banner above it must not make it a different element.
    /// One without text, such as a toolbar icon, is known by its place in the window instead.
    public static func fingerprint(of element: ElementSnapshot) -> String? {
        // Recognised text can be anything on screen, so nothing is remembered about it.
        guard element.source != .vision else { return nil }
        // Case and whitespace do not make it a different element.
        let text = element.searchText.lowercased().filter { !$0.isWhitespace }
        if !text.isEmpty { return "\(element.role)|\(text)" }
        if let path = element.stableIdentity, !path.isEmpty { return "\(element.role)@\(path)" }
        return nil
    }

    /// Generates labels for `fingerprints.count` elements.
    ///
    /// An element gets its remembered label when that one is in the generated set and still free.
    /// Where several elements share a fingerprint the first one wins.
    ///
    /// Shorter labels go to the elements that come first, so list the ones that matter most first.
    /// - Parameter memory: the label each fingerprint had when it was last used.
    public static func assign(fingerprints: [String?], alphabet: String, memory: [String: String]) -> [String] {
        var result = [String?](repeating: nil, count: fingerprints.count)
        // The generator's labels differ in length by one at most; the short ones are handed out first.
        let generated = HintLabelGenerator.labels(count: fingerprints.count, alphabet: alphabet)
            .enumerated()
            .sorted { ($0.element.count, $0.offset) < ($1.element.count, $1.offset) }
            .map(\.element)
        var free = Set(generated)

        for (index, fingerprint) in fingerprints.enumerated() {
            guard let fingerprint, let remembered = memory[fingerprint], free.remove(remembered) != nil else { continue }
            result[index] = remembered
        }

        var remaining = generated.filter(free.contains).makeIterator()
        return result.map { $0 ?? remaining.next() ?? "" }
    }
}
