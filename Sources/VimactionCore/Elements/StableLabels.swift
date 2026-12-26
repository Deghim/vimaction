// SPDX-License-Identifier: GPL-3.0-only
/// Keeps the label of an element the same from one activation to the next.
public enum StableLabels {
    /// A key that identifies an element across activations, or nil when nothing tells it apart.
    ///
    /// An element with text is known by its role and that text, wherever it sits: the window
    /// title, the open document or a banner above it must not make it a different element.
    /// One without text, such as a toolbar icon, is known by its place in the window instead.
    public static func fingerprint(of element: ElementSnapshot) -> String? {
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
    /// - Parameters:
    ///   - memory: the label each fingerprint had when it was last used.
    ///   - excludedLead: a letter no generated label may start with, kept free for
    ///     `secondaryLabels(count:alphabet:lead:avoiding:)`.
    public static func assign(
        fingerprints: [String?],
        alphabet: String,
        memory: [String: String],
        excludedLead: Character? = nil
    ) -> [String] {
        var result = [String?](repeating: nil, count: fingerprints.count)
        let reserved = excludedLead.map { [String($0).uppercased()] } ?? []
        // The generator's labels differ in length by one at most; the short ones are handed out first.
        let generated = availableLabels(count: fingerprints.count, alphabet: alphabet, avoiding: reserved)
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

    /// The letter that starts every secondary label: the last label character, which is the
    /// least convenient one to reach.
    public static func secondaryLead(alphabet: String) -> Character? {
        alphabet.uppercased().last
    }

    /// Labels for elements that are found after the first labels are on screen and matter less,
    /// such as those on another display. Each starts with `lead`, which the first labels leave
    /// free, so they can be added at any time without one label beginning another.
    /// - Parameter existing: the labels already on screen or set aside. Any that starts with `lead`
    ///   is steered clear of.
    public static func secondaryLabels(count: Int, alphabet: String, lead: Character, avoiding existing: [String]) -> [String] {
        guard count > 0 else { return [] }
        let prefix = String(lead).uppercased()
        let taken = existing.filter { $0.hasPrefix(prefix) }
        // The generator keeps single letters until it needs this many labels. Asking for at
        // least that many makes the lead plus two letters the shortest secondary label, so
        // these never look like the first labels.
        let letters = Set(alphabet).count
        var candidateCount = max(count + taken.count, letters * (letters - 1) + 2)
        for _ in 0..<8 {
            let candidates = HintLabelGenerator.labels(count: candidateCount, alphabet: alphabet)
                .map { prefix + $0 }
                .filter { candidate in !taken.contains { $0.hasPrefix(candidate) || candidate.hasPrefix($0) } }
            if candidates.count >= count { return Array(candidates.prefix(count)) }
            candidateCount *= 2
        }
        return []
    }

    private static func availableLabels(count: Int, alphabet: String, avoiding reserved: [String]) -> [String] {
        guard count > 0 else { return [] }
        guard !reserved.isEmpty else { return HintLabelGenerator.labels(count: count, alphabet: alphabet) }
        var candidateCount = count + reserved.count + 1
        for _ in 0..<8 {
            let candidates = HintLabelGenerator.labels(count: candidateCount, alphabet: alphabet)
                .filter { candidate in
                    !reserved.contains { $0.hasPrefix(candidate) || candidate.hasPrefix($0) }
                }
            if candidates.count >= count { return Array(candidates.prefix(count)) }
            candidateCount = max(candidateCount * 2, count + reserved.count + 1)
        }
        return []
    }
}
